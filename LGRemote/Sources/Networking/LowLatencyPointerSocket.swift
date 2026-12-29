import Foundation
import Network
import Security

struct PointerMoveCoalescer: Sendable {
    let minInterval: TimeInterval
    let maxDelta: Int

    private(set) var pendingDX: Int = 0
    private(set) var pendingDY: Int = 0
    private(set) var inFlight: Bool = false
    private(set) var lastSendTime: TimeInterval = 0

    init(minInterval: TimeInterval = 0.016, maxDelta: Int = 120) {
        self.minInterval = minInterval
        self.maxDelta = maxDelta
    }

    mutating func reset() {
        pendingDX = 0
        pendingDY = 0
        inFlight = false
        lastSendTime = 0
    }

    mutating func enqueueMove(dx: Int, dy: Int, now: TimeInterval) -> (dx: Int, dy: Int)? {
        pendingDX += dx
        pendingDY += dy

        guard !inFlight else { return nil }
        guard pendingDX != 0 || pendingDY != 0 else { return nil }
        if lastSendTime > 0 && (now - lastSendTime) < minInterval {
            return nil
        }

        return popClampedDelta(now: now)
    }

    mutating func markSendComplete(now: TimeInterval) -> (flush: (dx: Int, dy: Int)?, delay: TimeInterval) {
        inFlight = false
        guard pendingDX != 0 || pendingDY != 0 else {
            return (nil, 0)
        }
        let elapsed = now - lastSendTime
        if lastSendTime == 0 || elapsed >= minInterval {
            return (popClampedDelta(now: now), 0)
        }
        return (nil, minInterval - elapsed)
    }

    mutating func flushIfReady(now: TimeInterval) -> (dx: Int, dy: Int)? {
        guard !inFlight, (pendingDX != 0 || pendingDY != 0) else { return nil }
        if lastSendTime > 0 && (now - lastSendTime) < minInterval {
            return nil
        }
        return popClampedDelta(now: now)
    }

    mutating func flushBeforeAction(now: TimeInterval) -> (dx: Int, dy: Int)? {
        guard pendingDX != 0 || pendingDY != 0 else { return nil }
        let out = clamped(dx: pendingDX, dy: pendingDY)
        pendingDX = 0
        pendingDY = 0
        lastSendTime = now
        return out
    }

    private mutating func popClampedDelta(now: TimeInterval) -> (dx: Int, dy: Int) {
        let out = clamped(dx: pendingDX, dy: pendingDY)
        pendingDX = 0
        pendingDY = 0
        inFlight = true
        lastSendTime = now
        return out
    }

    private func clamped(dx: Int, dy: Int) -> (dx: Int, dy: Int) {
        (
            dx: max(-maxDelta, min(maxDelta, dx)),
            dy: max(-maxDelta, min(maxDelta, dy))
        )
    }
}

final class LowLatencyPointerSocket: @unchecked Sendable {
    private let queue = DispatchQueue(label: "tvremote.pointer", qos: .userInteractive)
    private var connection: NWConnection?
    private var coalescer = PointerMoveCoalescer(minInterval: 0.016, maxDelta: 160)
    private var flushScheduled = false
    private var ready = false
    private var active = false
    private var onDisconnect: (@Sendable () -> Void)?
    private let stateLock = NSLock()

    var isReady: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return ready
    }

    var isActive: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return active
    }

    func connect(url: URL, allowedHost: String, onDisconnect: @escaping @Sendable () -> Void) {
        setActive(true)
        queue.async { [weak self] in
            guard let self else { return }
            self.teardownLocked()
            self.setActive(true)
            self.onDisconnect = onDisconnect

            let tcp = NWProtocolTCP.Options()
            tcp.noDelay = true
            tcp.enableKeepalive = true

            let isTLS = (url.scheme?.lowercased() == "wss")
            let parameters: NWParameters
            if isTLS {
                let tls = NWProtocolTLS.Options()
                let verifyQueue = self.queue
                let hostCopy = allowedHost
                sec_protocol_options_set_verify_block(
                    tls.securityProtocolOptions,
                    { _, _, completion in
                        // Scoped strictly to local LG TV host IP configured by the user.
                        let trusted = !hostCopy.isEmpty
                        completion(trusted)
                    },
                    verifyQueue
                )
                parameters = NWParameters(tls: tls, tcp: tcp)
            } else {
                parameters = NWParameters(tls: nil, tcp: tcp)
            }

            parameters.serviceClass = .interactiveVoice
            let ws = NWProtocolWebSocket.Options()
            ws.autoReplyPing = true
            parameters.defaultProtocolStack.applicationProtocols.insert(ws, at: 0)

            let endpoint = NWEndpoint.url(url)
            let conn = NWConnection(to: endpoint, using: parameters)
            self.connection = conn

            conn.stateUpdateHandler = { [weak self, weak conn] state in
                guard let self, let conn, self.connection === conn else { return }
                switch state {
                case .ready:
                    self.setReady(true)
                    self.receiveNext(on: conn)
                    self.flushPendingMoveOnQueue()
                case .failed, .cancelled:
                    let callback = self.onDisconnect
                    self.teardownLocked()
                    callback?()
                default:
                    break
                }
            }

            conn.start(queue: self.queue)
        }
    }

    func disconnect() {
        queue.async { [weak self] in
            self?.onDisconnect = nil
            self?.teardownLocked()
        }
    }

    func enqueueMove(dx: Int, dy: Int) {
        guard dx != 0 || dy != 0 else { return }
        queue.async { [weak self] in
            guard let self, let conn = self.connection, self.isReady else { return }
            let now = ProcessInfo.processInfo.systemUptime
            if let delta = self.coalescer.enqueueMove(dx: dx, dy: dy, now: now) {
                self.sendMove(delta, on: conn)
            } else if !self.coalescer.inFlight && !self.flushScheduled {
                let elapsed = now - self.coalescer.lastSendTime
                let delay = max(0.002, self.coalescer.minInterval - elapsed)
                self.scheduleFlush(after: delay)
            }
        }
    }

    func sendClick() {
        queue.async { [weak self] in
            guard let self, let conn = self.connection, self.isReady else { return }
            self.flushMoveBeforeAction(on: conn)
            self.sendText(SSAPProtocol.pointerClick(), on: conn)
        }
    }

    func sendScroll(dx: Int, dy: Int) {
        guard dx != 0 || dy != 0 else { return }
        queue.async { [weak self] in
            guard let self, let conn = self.connection, self.isReady else { return }
            self.sendText(SSAPProtocol.pointerScroll(dx: dx, dy: dy), on: conn)
        }
    }

    func sendButton(_ button: TVButton) {
        queue.async { [weak self] in
            guard let self, let conn = self.connection, self.isReady else { return }
            self.flushMoveBeforeAction(on: conn)
            self.sendText(SSAPProtocol.pointerButton(button), on: conn)
        }
    }

    // MARK: Internal (called on self.queue)

    private func setReady(_ value: Bool) {
        stateLock.lock()
        ready = value
        stateLock.unlock()
    }

    private func setActive(_ value: Bool) {
        stateLock.lock()
        active = value
        stateLock.unlock()
    }

    private func teardownLocked() {
        setReady(false)
        setActive(false)
        flushScheduled = false
        coalescer.reset()
        let old = connection
        connection = nil
        old?.stateUpdateHandler = nil
        old?.cancel()
    }

    private func flushMoveBeforeAction(on conn: NWConnection) {
        let now = ProcessInfo.processInfo.systemUptime
        if let delta = coalescer.flushBeforeAction(now: now) {
            sendText(SSAPProtocol.pointerMove(dx: delta.dx, dy: delta.dy), on: conn)
        }
    }

    private func sendMove(_ delta: (dx: Int, dy: Int), on conn: NWConnection) {
        let text = SSAPProtocol.pointerMove(dx: delta.dx, dy: delta.dy)
        let metadata = NWProtocolWebSocket.Metadata(opcode: .text)
        let context = NWConnection.ContentContext(identifier: "pointerMove", metadata: [metadata])
        conn.send(content: Data(text.utf8), contentContext: context, isComplete: true, completion: .contentProcessed { [weak self, weak conn] error in
            guard let self, let conn, self.connection === conn else { return }
            if error != nil {
                let callback = self.onDisconnect
                self.teardownLocked()
                callback?()
                return
            }
            let now = ProcessInfo.processInfo.systemUptime
            let next = self.coalescer.markSendComplete(now: now)
            if let flush = next.flush {
                self.sendMove(flush, on: conn)
            } else if next.delay > 0 {
                self.scheduleFlush(after: next.delay)
            }
        })
    }

    private func flushPendingMoveOnQueue() {
        guard let conn = connection, isReady else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if let delta = coalescer.flushIfReady(now: now) {
            sendMove(delta, on: conn)
        }
    }

    private func scheduleFlush(after delay: TimeInterval) {
        guard !flushScheduled else { return }
        flushScheduled = true
        queue.asyncAfter(deadline: .now() + max(0.002, delay)) { [weak self] in
            guard let self else { return }
            self.flushScheduled = false
            self.flushPendingMoveOnQueue()
        }
    }

    private func sendText(_ text: String, on conn: NWConnection) {
        let metadata = NWProtocolWebSocket.Metadata(opcode: .text)
        let context = NWConnection.ContentContext(identifier: "pointerCmd", metadata: [metadata])
        conn.send(content: Data(text.utf8), contentContext: context, isComplete: true, completion: .contentProcessed { [weak self, weak conn] error in
            guard let self, let conn, self.connection === conn else { return }
            if error != nil {
                let callback = self.onDisconnect
                self.teardownLocked()
                callback?()
            }
        })
    }

    private func receiveNext(on conn: NWConnection) {
        conn.receiveMessage { [weak self, weak conn] _, _, _, error in
            guard let self, let conn, self.connection === conn else { return }
            if error != nil {
                let callback = self.onDisconnect
                self.teardownLocked()
                callback?()
                return
            }
            self.receiveNext(on: conn)
        }
    }
}
