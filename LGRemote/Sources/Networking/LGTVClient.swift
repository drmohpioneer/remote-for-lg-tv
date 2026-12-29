import Foundation
import Observation

final class LocalTVSessionDelegate: NSObject, URLSessionDelegate, URLSessionTaskDelegate {
    private let allowedHost: String

    init(allowedHost: String) {
        self.allowedHost = allowedHost
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        handleChallenge(challenge, completionHandler: completionHandler)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        handleChallenge(challenge, completionHandler: completionHandler)
    }

    private func handleChallenge(
        _ challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        let space = challenge.protectionSpace
        if space.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           space.host == allowedHost,
           let trust = space.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }
}

@MainActor
@Observable
final class LGTVClient {
    var connectionState: ConnectionState = .disconnected
    var currentTV: TVDevice
    var volume: Int = 0
    var isMuted: Bool = false
    var apps: [TVAppItem] = TVAppItem.fallbackApps
    var inputs: [TVInputItem] = TVInputItem.fallbackInputs
    var isKeyboardActiveOnTV: Bool = false
    var foregroundAppId: String? = nil
    var lastError: String?

    private(set) var firstSearchResults: [TVDevice] = []
    private let discover: (String?) async -> [TVDevice]
    private let defaults: UserDefaults
    private let savedTVKey = "lgremote.savedTV"

    private var session: URLSession?
    private var mainSocket: URLSessionWebSocketTask?
    private nonisolated let pointerTransport = LowLatencyPointerSocket()
    private var mainListenTask: Task<Void, Never>?
    private var connectTask: Task<Void, Never>?
    private var nextRequestNumber: Int = 1
    private var requestURIByID: [String: String] = [:]
    private var lastAttemptedPort: Int = 3001
    private var forcePlainWebSocket: Bool = false
    private var didFallbackPort: Bool = false
    private var shouldReconnectOnForeground: Bool = false
    private var isManualDisconnect: Bool = false
    private var registerRequestID: String?
    private var didFallbackToPrompt: Bool = false
    private var lastPointerRequestAt: TimeInterval = 0
    private var isPoweringOff: Bool = false
    private var canSearchForMovedTV: Bool = false
    private var reconnectTask: Task<Void, Never>?

    private var pendingReplies: [String: CheckedContinuation<Bool, Never>] = [:]
    private var liveText: String = ""
    private var liveTextOnTV: String = ""
    private var liveTextTask: Task<Void, Never>?

    var isPointerReady: Bool {
        pointerTransport.isReady
    }

    init(defaults: UserDefaults = .standard,
         discover: @escaping (String?) async -> [TVDevice] = { await SSDPDiscovery.discoverTVs(priorityIP: $0) }) {
        self.discover = discover
        self.defaults = defaults
        if let data = defaults.data(forKey: savedTVKey),
           var decoded = try? JSONDecoder().decode(TVDevice.self, from: data) {
            if !decoded.hasPermanentID {
                decoded.clientKey = nil
            } else if let key = defaults.string(forKey: decoded.storageKey), !key.isEmpty {
                decoded.clientKey = key
            }
            self.currentTV = decoded
        } else {
            self.currentTV = .none
        }
    }

    // MARK: Persistence

    func updateTV(_ device: TVDevice, connectImmediately: Bool = true) {
        var updated = device
        updated.ip = device.ip.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.name = device.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "LG TV" : device.name
        updated.mac = device.mac?.trimmingCharacters(in: .whitespacesAndNewlines)
        firstSearchResults = []
        if updated.hasPermanentID && updated.id == currentTV.id {
            updated.mac = updated.mac ?? currentTV.mac
            updated.wiredMac = updated.wiredMac ?? currentTV.wiredMac
        }
        // A typed address may now belong to someone else's TV.
        if updated.hasPermanentID, let storedKey = defaults.string(forKey: updated.storageKey), !storedKey.isEmpty {
            updated.clientKey = storedKey
        }
        currentTV = updated
        persistCurrentTV()
        if connectImmediately {
            connect(to: updated)
        }
    }

    func forgetPairing() {
        defaults.removeObject(forKey: currentTV.storageKey)
        currentTV.clientKey = nil
        persistCurrentTV()
        disconnect()
    }

    private func persistCurrentTV() {
        if let data = try? JSONEncoder().encode(currentTV) {
            defaults.set(data, forKey: savedTVKey)
        }
        if currentTV.hasPermanentID, let key = currentTV.clientKey, !key.isEmpty {
            defaults.set(key, forKey: currentTV.storageKey)
        }
    }

    // MARK: Connection Lifecycle

    func connect(to device: TVDevice? = nil, usePlainWebSocket: Bool = false, allowPortFallback: Bool = true) {
        let target = device ?? currentTV
        guard target.isSet else {
            findFirstTV()
            return
        }
        currentTV = target
        if !currentTV.hasPermanentID { currentTV.clientKey = nil }
        persistCurrentTV()

        isManualDisconnect = false
        shouldReconnectOnForeground = true
        forcePlainWebSocket = usePlainWebSocket
        didFallbackPort = !allowPortFallback
        didFallbackToPrompt = false
        registerRequestID = nil
        lastError = nil
        isPoweringOff = false
        canSearchForMovedTV = allowPortFallback && target.hasPermanentID

        teardownSockets()
        connectionState = .connecting

        let firstPort = target.port == 3000 ? 3000 : (target.port == 3001 ? 3001 : target.port)
        openMainSocket(host: target.ip, port: firstPort, plain: usePlainWebSocket)
    }

    /// First start: look for the TV instead of asking for its address. iOS shows its Local Network
    /// question during the first pass, so an empty pass is repeated before giving up.
    private func findFirstTV() {
        guard connectionState != .searching else { return }
        isManualDisconnect = false
        shouldReconnectOnForeground = true
        lastError = nil
        teardownSockets()
        firstSearchResults = []
        connectionState = .searching
        let discover = self.discover
        connectTask = Task { [weak self] in
            for _ in 0..<4 {
                guard !Task.isCancelled else { return }
                let found = await discover(nil)
                guard let self, !Task.isCancelled, self.connectionState == .searching else { return }
                if found.count == 1 {
                    self.updateTV(found[0])
                    return
                }
                if found.count > 1 {
                    self.firstSearchResults = found
                    self.failSearch("Found \(found.count) LG TVs. Choose yours.")
                    return
                }
                try? await Task.sleep(for: .seconds(1))
            }
            guard let self, !Task.isCancelled, self.connectionState == .searching else { return }
            self.failSearch("TV not found. Check Wi-Fi and Local Network access.")
        }
    }

    private func failSearch(_ message: String) {
        connectionState = .error(message)
        lastError = message
    }

    func disconnect() {
        isManualDisconnect = true
        shouldReconnectOnForeground = false
        reconnectTask?.cancel()
        reconnectTask = nil
        teardownSockets()
        connectionState = .disconnected
    }

    func handleSceneActive() {
        // Allow may arrive after the first addresses were already skipped.
        if connectionState == .searching {
            teardownSockets()
            connectionState = .disconnected
        }
        if shouldReconnectOnForeground && !isManualDisconnect && !connectionState.isConnected
            && connectionState != .awaitingPIN && connectionState != .awaitingPairing && firstSearchResults.isEmpty {
            connect(to: currentTV, usePlainWebSocket: forcePlainWebSocket)
        }
    }

    func handleSceneBackground() {
        // Keep sockets graceful; iOS may suspend them.
    }

    private func teardownSockets() {
        connectTask?.cancel()
        connectTask = nil
        mainListenTask?.cancel()
        mainListenTask = nil

        pointerTransport.disconnect()
        mainSocket?.cancel(with: .normalClosure, reason: nil)
        mainSocket = nil

        session?.invalidateAndCancel()
        session = nil
        requestURIByID.removeAll()
        isKeyboardActiveOnTV = false
        let waiting = pendingReplies
        pendingReplies.removeAll()
        waiting.values.forEach { $0.resume(returning: false) }
    }

    /// The link dropped while the app is open (WiFi hiccup, TV restart): come back without a tap.
    private func reconnectAfterDrop() {
        guard !isPoweringOff, reconnectTask == nil else { return }
        reconnectTask = Task { [weak self] in
            for delay in [1.0, 2.0, 4.0, 8.0] {
                try? await Task.sleep(for: .seconds(delay))
                guard let self, !Task.isCancelled, !self.isManualDisconnect, !self.connectionState.isConnected else { break }
                if self.connectionState == .awaitingPIN || self.connectionState == .awaitingPairing { break }
                if self.connectionState == .connecting { continue }
                self.connect(to: self.currentTV, usePlainWebSocket: self.forcePlainWebSocket)
            }
            self?.reconnectTask = nil
        }
    }

    /// The router can give the TV a new address (for example after moving it from WiFi to a cable).
    /// Find it again and keep the saved pairing.
    private func searchForMovedTV(orFail message: String) {
        canSearchForMovedTV = false
        let oldIP = currentTV.ip
        let discover = self.discover
        connectTask = Task { [weak self] in
            let found = await discover(oldIP)
            guard let self, !Task.isCancelled, self.connectionState == .connecting else { return }
            // Never hand this TV's pairing to another TV in the house.
            let known = self.currentTV
            let moved = found.filter {
                $0.hasPermanentID && $0.ip != oldIP && $0.id == known.id
            }
            guard moved.count == 1 else {
                self.connectionState = .error(message)
                self.lastError = message
                return
            }
            self.currentTV.ip = moved[0].ip
            self.currentTV.port = moved[0].port
            self.persistCurrentTV()
            self.didFallbackPort = false
            self.openMainSocket(host: self.currentTV.ip, port: self.currentTV.port, plain: self.currentTV.port == 3000)
        }
    }

    private func openMainSocket(host: String, port: Int, plain: Bool) {
        lastAttemptedPort = port
        let scheme = (plain || port == 3000) ? "ws" : "wss"
        guard let url = URL(string: "\(scheme)://\(host):\(port)") else {
            connectionState = .error("Invalid TV address")
            lastError = "Invalid TV address"
            return
        }

        let config = URLSessionConfiguration.default
        config.waitsForConnectivity = false
        config.timeoutIntervalForRequest = 4.0
        let delegate = LocalTVSessionDelegate(allowedHost: host)
        let newSession = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        self.session = newSession

        let task = newSession.webSocketTask(with: url)
        self.mainSocket = task
        task.resume()

        // Timeout fallback between 3000 (plain) and 3001 (TLS).
        // 5.5s gives the user time to tap Allow on iOS's first-run Local Network prompt.
        connectTask?.cancel()
        connectTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(5500))
            guard let self, !Task.isCancelled else { return }
            if case .connecting = self.connectionState {
                self.attemptPortFallbackOrFail(message: "TV did not respond")
            }
        }

        startListeningMain(task: task)
        if currentTV.hasPermanentID || currentTV.id.hasPrefix("manual-") {
            // Check the identity on this socket before sending any saved key.
            registerRequestID = nil
            sendMain(#"{"type":"hello","id":"hello"}"#)
        } else {
            registerTV()
        }
    }

    private func registerTV() {
        let regId = nextID()
        registerRequestID = regId
        let pairingType = didFallbackToPrompt ? "PROMPT" : "PIN"
        let regMsg = SSAPProtocol.registerMessage(id: regId, clientKey: currentTV.clientKey, pairingType: pairingType)
        sendMain(regMsg)
    }

    private func attemptPortFallbackOrFail(message: String) {
        guard !isManualDisconnect else { return }
        if !didFallbackPort && !forcePlainWebSocket {
            didFallbackPort = true
            let altPort = lastAttemptedPort == 3001 ? 3000 : 3001
            teardownSockets()
            connectionState = .connecting
            openMainSocket(host: currentTV.ip, port: altPort, plain: altPort == 3000)
            return
        }
        teardownSockets()
        if canSearchForMovedTV {
            connectionState = .connecting
            searchForMovedTV(orFail: message)
            return
        }
        connectionState = .error(message)
        lastError = message
    }

    private func startListeningMain(task: URLSessionWebSocketTask) {
        mainListenTask?.cancel()
        mainListenTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    let msg = try await task.receive()
                    guard let self, !Task.isCancelled, self.mainSocket === task else { return }
                    let text: String?
                    switch msg {
                    case .string(let s): text = s
                    case .data(let d): text = String(data: d, encoding: .utf8)
                    @unknown default: text = nil
                    }
                    if let text {
                        self.handleMainMessage(text)
                    }
                } catch {
                    guard let self, !Task.isCancelled else { return }
                    if self.mainSocket === task {
                        if case .connecting = self.connectionState {
                            self.attemptPortFallbackOrFail(message: Self.friendlyConnectionError(error))
                        } else if !self.isManualDisconnect {
                            self.teardownSockets()
                            self.connectionState = .disconnected
                            self.reconnectAfterDrop()
                        }
                    }
                    return
                }
            }
        }
    }

    private static func friendlyConnectionError(_ error: Error) -> String {
        let nsError = error as NSError
        if (nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorNotConnectedToInternet)
            || (nsError.domain == NSPOSIXErrorDomain && nsError.code == 1) {
            return "Allow Local Network in iPhone Settings"
        }
        return "TV is turned off or unreachable"
    }

    private func handleMainMessage(_ text: String) {
        if connectionState == .connecting && registerRequestID == nil {
            if let uuid = SSDPDiscovery.parseHello(text) {
                let identity = "webos-\(uuid)"
                guard !currentTV.hasPermanentID || identity == currentTV.id else {
                    attemptPortFallbackOrFail(message: "TV changed. Tap the TV name to scan again.")
                    return
                }
                if !currentTV.hasPermanentID {
                    currentTV.id = identity
                    currentTV.clientKey = defaults.string(forKey: currentTV.storageKey)
                    persistCurrentTV()
                }
            } else if currentTV.hasPermanentID {
                attemptPortFallbackOrFail(message: "Could not verify this TV. Try again.")
                return
            } else {
                // An older TV may reject hello. Pair from scratch, never by address.
                currentTV.clientKey = nil
            }
            registerTV()
            return
        }
        let event = SSAPProtocol.parseIncomingJSON(text, requestURIByID: requestURIByID)
        switch event {
        case .pinPrompt:
            connectTask?.cancel()
            connectionState = .awaitingPIN

        case .pairingPrompt:
            connectTask?.cancel()
            connectionState = .awaitingPairing

        case .registered(let key):
            connectTask?.cancel()
            currentTV.clientKey = key
            currentTV.port = lastAttemptedPort
            persistCurrentTV()
            connectionState = .connected
            lastError = nil
            onConnectedBootstrap()

        case .pointerSocket(let socketURL):
            openPointerSocket(urlString: socketURL)

        case .volumeUpdate(let level, let muted):
            volume = level
            isMuted = muted

        case .appsList(let items):
            apps = mergeApps(live: items)

        case .inputsList(let items):
            if !items.isEmpty {
                inputs = items
            }

        case .keyboardFocus(let active):
            isKeyboardActiveOnTV = active
            sendLiveText()

        case .foregroundApp(let appId):
            foregroundAppId = appId

        case .hardwareAddresses(let wired, let wifi):
            // Learned from the TV itself, so it can be switched on later without typing anything.
            var updated = currentTV
            updated.wiredMac = wired ?? updated.wiredMac
            updated.mac = wifi ?? updated.mac
            if updated != currentTV {
                currentTV = updated
                persistCurrentTV()
            }

        case .powerOffAck:
            teardownSockets()
            connectionState = .disconnected

        case .error(let id, let message):
            if let id { pendingReplies.removeValue(forKey: id)?.resume(returning: false) }
            if id == registerRequestID && !didFallbackToPrompt && !connectionState.isConnected {
                // Firmware rejected PIN pairing type; automatically fall back to Accept popup
                didFallbackToPrompt = true
                lastError = nil
                let regId = nextID()
                registerRequestID = regId
                sendMain(SSAPProtocol.registerMessage(id: regId, clientKey: currentTV.clientKey, pairingType: "PROMPT"))
            } else {
                lastError = message
            }

        case .responseOK(let id):
            pendingReplies.removeValue(forKey: id)?.resume(returning: true)
            if id == registerRequestID && !connectionState.isConnected {
                connectTask?.cancel()
                connectionState = didFallbackToPrompt ? .awaitingPairing : .awaitingPIN
            }

        case .ignored:
            break
        }
    }

    private func onConnectedBootstrap() {
        requestPointerSocket()
        subscribe(uri: "ssap://audio/getVolume")
        subscribe(uri: "ssap://com.webos.service.ime/registerRemoteKeyboard")
        subscribe(uri: "ssap://com.webos.applicationManager/getForegroundAppInfo")
        sendRequest(uri: "ssap://com.webos.applicationManager/listLaunchPoints")
        sendRequest(uri: "ssap://tv/getExternalInputList")
        sendRequest(uri: "ssap://com.webos.service.connectionmanager/getinfo")
    }

    private func requestPointerSocket() {
        let now = ProcessInfo.processInfo.systemUptime
        guard !pointerTransport.isActive || (now - lastPointerRequestAt) > 3.0 else { return }
        lastPointerRequestAt = now
        sendRequest(uri: "ssap://com.webos.service.networkinput/getPointerInputSocket")
    }

    private func openPointerSocket(urlString: String) {
        guard let url = URL(string: urlString), url.host == currentTV.ip,
              url.scheme == "ws" || url.scheme == "wss" else { return }
        pointerTransport.connect(url: url, allowedHost: currentTV.ip) { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.connectionState.isConnected else { return }
                try? await Task.sleep(for: .milliseconds(350))
                if self.connectionState.isConnected && !self.pointerTransport.isReady {
                    self.requestPointerSocket()
                }
            }
        }
    }

    private func mergeApps(live: [TVAppItem]) -> [TVAppItem] {
        let preferredKeywords = ["youtube", "netflix", "prime", "shahid", "apple tv", "disney", "browser", "settings"]
        return live.sorted { a, b in
            let ia = preferredKeywords.firstIndex(where: { a.title.lowercased().contains($0) || a.id.lowercased().contains($0) }) ?? 99
            let ib = preferredKeywords.firstIndex(where: { b.title.lowercased().contains($0) || b.id.lowercased().contains($0) }) ?? 99
            if ia != ib { return ia < ib }
            return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
        }
    }

    // MARK: Sending Helpers

    private func nextID() -> String {
        let current = nextRequestNumber
        nextRequestNumber += 1
        return "req_\(current)"
    }

    private func sendMain(_ text: String) {
        guard let mainSocket else { return }
        mainSocket.send(.string(text)) { [weak self] error in
            if let error {
                Task { @MainActor in
                    self?.lastError = error.localizedDescription
                }
            }
        }
    }

    private func sendRequest(uri: String, payload: [String: Any]? = nil) {
        let id = nextID()
        requestURIByID[id] = uri
        sendMain(SSAPProtocol.requestMessage(id: id, uri: uri, payload: payload))
    }

    /// Sends a request and waits for the TV's own answer (false = refused, dropped or no answer).
    private func requestAndWait(uri: String, payload: [String: Any]? = nil) async -> Bool {
        guard connectionState.isConnected else { return false }
        let id = nextID()
        requestURIByID[id] = uri
        return await withCheckedContinuation { continuation in
            pendingReplies[id] = continuation
            sendMain(SSAPProtocol.requestMessage(id: id, uri: uri, payload: payload))
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(2))
                self?.pendingReplies.removeValue(forKey: id)?.resume(returning: false)
            }
        }
    }

    private func subscribe(uri: String) {
        let id = nextID()
        requestURIByID[id] = uri
        sendMain(SSAPProtocol.subscribeMessage(id: id, uri: uri))
    }

    // MARK: Commands

    nonisolated func sendFastPointerMove(dx: Int, dy: Int) {
        guard dx != 0 || dy != 0 else { return }
        pointerTransport.enqueueMove(dx: dx, dy: dy)
    }

    func movePointer(dx: Int, dy: Int) {
        guard dx != 0 || dy != 0 else { return }
        if !pointerTransport.isReady && !pointerTransport.isActive && connectionState.isConnected {
            requestPointerSocket()
            return
        }
        pointerTransport.enqueueMove(dx: dx, dy: dy)
    }

    func clickPointer() {
        if !pointerTransport.isReady && !pointerTransport.isActive && connectionState.isConnected {
            requestPointerSocket()
            return
        }
        pointerTransport.sendClick()
    }

    func scrollPointer(dx: Int, dy: Int) {
        guard dx != 0 || dy != 0 else { return }
        if !pointerTransport.isReady && !pointerTransport.isActive && connectionState.isConnected {
            requestPointerSocket()
            return
        }
        pointerTransport.sendScroll(dx: dx, dy: dy)
    }

    func pressButton(_ button: TVButton) {
        if pointerTransport.isReady {
            pointerTransport.sendButton(button)
            return
        }
        switch button {
        case .volumeUp: volumeUp()
        case .volumeDown: volumeDown()
        case .mute: toggleMute()
        case .play: sendRequest(uri: "ssap://media.controls/play")
        case .pause: sendRequest(uri: "ssap://media.controls/pause")
        case .stop: sendRequest(uri: "ssap://media.controls/stop")
        case .rewind: sendRequest(uri: "ssap://media.controls/rewind")
        case .fastForward: sendRequest(uri: "ssap://media.controls/fastForward")
        case .channelUp: sendRequest(uri: "ssap://tv/channelUp")
        case .channelDown: sendRequest(uri: "ssap://tv/channelDown")
        default:
            requestPointerSocket()
        }
    }

    func volumeUp() {
        sendRequest(uri: "ssap://audio/volumeUp")
    }

    func volumeDown() {
        sendRequest(uri: "ssap://audio/volumeDown")
    }

    func toggleMute() {
        sendRequest(uri: "ssap://audio/setMute", payload: ["mute": !isMuted])
    }

    func powerToggle() {
        if connectionState.isConnected {
            isPoweringOff = true
            sendRequest(uri: "ssap://system/turnOff")
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                self.teardownSockets()
                self.connectionState = .disconnected
            }
        } else {
            wakeTV()
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(1200))
                if !self.connectionState.isConnected {
                    self.connect(to: self.currentTV)
                }
            }
        }
    }

    func wakeTV() {
        for mac in [currentTV.mac, currentTV.wiredMac].compactMap({ $0 }) where !mac.isEmpty {
            WakeOnLAN.wake(macAddress: mac, ipAddress: currentTV.ip)
        }
    }

    func launchApp(_ appId: String) {
        sendRequest(uri: "ssap://system.launcher/launch", payload: ["id": appId])
    }

    func switchInput(_ inputId: String) {
        sendRequest(uri: "ssap://tv/switchInput", payload: ["inputId": inputId])
    }

    // MARK: Live typing

    /// Where typed text can land right now.
    var textTarget: LiveTextTarget {
        guard connectionState.isConnected else { return .none }
        if foregroundAppId == SSAPProtocol.youtubeAppID { return .youtube }
        return isKeyboardActiveOnTV ? .tvTextBox : .none
    }

    func beginLiveText() {
        liveText = ""
        liveTextOnTV = ""
    }

    /// Call on every change of the phone's text field. The newest text always wins: while the TV is
    /// still answering the previous update, letters in between are merged instead of queued.
    func updateLiveText(_ text: String) {
        liveText = text
        sendLiveText()
    }

    private func sendLiveText() {
        guard liveTextTask == nil, liveText != liveTextOnTV, textTarget != .none else { return }
        liveTextTask = Task { [weak self] in
            var failures = 0
            while let self, self.liveText != self.liveTextOnTV, failures < 3 {
                let wanted = self.liveText
                let delivered: Bool
                switch self.textTarget {
                case .youtube:
                    delivered = await self.showInYouTubeSearch(wanted)
                case .tvTextBox:
                    delivered = await self.editTVTextBox(from: self.liveTextOnTV, to: wanted)
                case .none:
                    self.liveTextTask = nil
                    return
                }
                if delivered {
                    self.liveTextOnTV = wanted
                    failures = 0
                } else {
                    failures += 1
                }
            }
            self?.liveTextTask = nil
        }
    }

    private func showInYouTubeSearch(_ text: String) async -> Bool {
        // Nothing to search for yet, or a link that is still being typed.
        guard let target = SSAPProtocol.youtubeLiveTarget(for: text) else { return true }
        let sent = await requestAndWait(
            uri: "ssap://system.launcher/launch",
            payload: ["id": SSAPProtocol.youtubeAppID, "params": ["contentTarget": target]]
        )
        // YouTube needs a short breath between updates; letters typed meanwhile go in the next one.
        try? await Task.sleep(for: .milliseconds(200))
        return sent
    }

    private func editTVTextBox(from old: String, to new: String) async -> Bool {
        let edit = LiveTextEdit(from: old, to: new)
        if edit.deleteCount > 0 {
            guard await requestAndWait(
                uri: "ssap://com.webos.service.ime/deleteCharacters",
                payload: ["count": edit.deleteCount]
            ) else { return false }
            liveTextOnTV = String(old.prefix(edit.keptCount))
        }
        guard !edit.insert.isEmpty else { return true }
        return await requestAndWait(
            uri: "ssap://com.webos.service.ime/insertText",
            payload: ["text": edit.insert, "replace": 0]
        )
    }

    /// Empties the box on the TV, including text that was there before the phone started typing.
    func clearLiveText() {
        liveText = ""
        guard textTarget == .tvTextBox else { return }
        liveTextOnTV = ""
        sendRequest(uri: "ssap://com.webos.service.ime/deleteCharacters", payload: ["count": 100])
    }

    /// The phone keyboard's Search key: finish sending, then press Enter where the TV needs it.
    func submitLiveText() async {
        sendLiveText()
        await liveTextTask?.value
        if textTarget == .tvTextBox {
            sendRequest(uri: "ssap://com.webos.service.ime/sendEnterKey")
        }
    }

    func submitPairingPIN(_ pin: String) {
        guard connectionState == .awaitingPIN else { return }
        let cleaned = pin.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        connectTask?.cancel()
        lastError = nil
        let id = nextID()
        requestURIByID[id] = "ssap://pairing/setPin"
        sendMain(SSAPProtocol.setPinMessage(id: id, pin: cleaned))
    }

    func switchToPromptPairing() {
        guard connectionState == .awaitingPIN else { return }
        didFallbackToPrompt = true
        lastError = nil
        let regId = nextID()
        registerRequestID = regId
        connectionState = .awaitingPairing
        sendMain(SSAPProtocol.registerMessage(id: regId, clientKey: currentTV.clientKey, pairingType: "PROMPT"))
    }
}
