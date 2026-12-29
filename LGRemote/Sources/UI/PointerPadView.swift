import SwiftUI
import UIKit

// A short tap can have a little finger movement. Once a drag starts it
// stays a drag even if the finger returns to its starting point.
struct TouchpadContact {
    private let origin: CGPoint
    private let startTime: TimeInterval
    private let slop: CGFloat = 2.5
    private var dragging = false
    private var last: CGPoint
    private var lastTime: TimeInterval

    init(at point: CGPoint, time: TimeInterval) {
        origin = point
        last = point
        startTime = time
        lastTime = time
    }

    mutating func move(to point: CGPoint, time: TimeInterval) -> (dx: CGFloat, dy: CGFloat, dt: TimeInterval)? {
        var dx = point.x - last.x, dy = point.y - last.y
        if !dragging {
            let distance = hypot(dx, dy)
            guard distance > slop else { return nil }
            dragging = true
            // Send only the distance beyond the tap threshold on the first frame.
            dx *= 1 - slop / distance
            dy *= 1 - slop / distance
        }
        let dt = time - lastTime
        last = point
        lastTime = time
        return (dx, dy, dt)
    }

    func isTap(at point: CGPoint, time: TimeInterval) -> Bool {
        !dragging && time - startTime < 0.28 && hypot(point.x - origin.x, point.y - origin.y) <= slop
    }
}

struct TouchpadMath: Sendable {
    var sensitivity: Double
    var minGain: Double
    var maxGain: Double
    var accelVelocity: Double

    private var trendX: Double = 0
    private var trendY: Double = 0
    private var remX: Double = 0
    private var remY: Double = 0

    init(
        sensitivity: Double = 1.0,
        minGain: Double = 1.7,
        maxGain: Double = 4.2,
        accelVelocity: Double = 900.0
    ) {
        self.sensitivity = sensitivity
        self.minGain = minGain
        self.maxGain = maxGain
        self.accelVelocity = accelVelocity
    }

    mutating func reset() {
        trendX = 0
        trendY = 0
        remX = 0
        remY = 0
    }

    mutating func process(dx: CGFloat, dy: CGFloat, dt: TimeInterval) -> (dx: Int, dy: Int) {
        guard dx.isFinite, dy.isFinite, dt.isFinite, dt > 0 else {
            reset()
            return (0, 0)
        }
        // Use the last few raw samples only to estimate direction. Output
        // always comes from this frame, so there is no glide after stopping.
        let rawX = Double(dx), rawY = Double(dy)
        guard rawX != 0 || rawY != 0 else {
            reset()
            return (0, 0)
        }
        let dot = rawX * trendX + rawY * trendY
        let cross = rawX * trendY - rawY * trendX
        if dt > 0.075 || (hypot(rawX, rawY) >= 0.9 && (dot <= 0 || abs(cross) > dot * 0.45)) {
            // Slow subpixel steps can arrive far apart. Forget the angle,
            // but preserve fractional distance until rest or a sign change.
            trendX = 0
            trendY = 0
        }
        let decay = exp(-dt / 0.045)
        trendX = trendX * decay + rawX
        trendY = trendY * decay + rawY
        let x = rawX * PointerDirection.weight(along: trendX, across: trendY, threshold: 0.16)
        let y = rawY * PointerDirection.weight(along: trendY, across: trendX, threshold: 0.16)
        let clampedDT = max(0.004, min(0.1, dt))
        let velocity = hypot(x, y) / clampedDT
        let ratio = min(1.0, velocity / accelVelocity)
        let curved = ratio * ratio * (3.0 - 2.0 * ratio) // smoothstep
        let gain = (minGain + (maxGain - minGain) * curved) * sensitivity

        if x == 0 || x.sign != remX.sign { remX = 0 }
        if y == 0 || y.sign != remY.sign { remY = 0 }
        let totalX = x * gain + remX
        let totalY = y * gain + remY

        let stepX = Int(totalX.rounded(.towardZero))
        let stepY = Int(totalY.rounded(.towardZero))

        remX = totalX - Double(stepX)
        remY = totalY - Double(stepY)

        return (dx: stepX, dy: stepY)
    }
}

struct PointerPadView: View {
    @Bindable var client: LGTVClient
    @Bindable var airMouse: AirMouseController

    @GestureState private var scrolling = false
    @State private var lastScrollY: CGFloat?
    @State private var scrollRem: CGFloat = 0

    var body: some View {
        VStack(spacing: 10) {
            airMouseToggleButton

            HStack(spacing: 10) {
                touchpadSurface
                scrollStrip
            }
        }
        .padding(.horizontal, 16)
        .onChange(of: scrolling) { _, active in
            airMouse.setManualInput(.scrollStrip, active: active)
            if !active {
                lastScrollY = nil
                scrollRem = 0
            }
        }
        .onDisappear {
            airMouse.setManualInput(.touchpad, active: false)
            airMouse.setManualInput(.scrollStrip, active: false)
        }
    }

    private var touchpadSurface: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color(hex: 0x1A1F2A), Color(hex: 0x141820)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(
                            airMouse.isEnabled ? Theme.accentCyan.opacity(0.45) : Theme.strokeSubtle,
                            lineWidth: airMouse.isEnabled ? 1.5 : 1
                        )
                )

            DotGridPattern()
                .drawingGroup()
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .opacity(0.35)
                .allowsHitTesting(false)

            VStack(spacing: 8) {
                Image(systemName: airMouse.isEnabled ? "cursorarrow.click.2" : "hand.point.up.left")
                    .font(.system(size: 28, weight: .light))
                    .foregroundStyle(airMouse.isEnabled ? Theme.accentCyan.opacity(0.8) : Theme.textSecondary.opacity(0.55))
                Text(airMouse.isEnabled ? "Tap to click · Slide to fine tune" : "Slide to move · Tap to click")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.textSecondary.opacity(0.75))
            }
            .allowsHitTesting(false)

            HighPrecisionTouchpadView(
                sensitivity: airMouse.sensitivity,
                onContact: { airMouse.setManualInput(.touchpad, active: $0) },
                onMove: { dx, dy in
                    client.sendFastPointerMove(dx: dx, dy: dy)
                },
                onClick: {
                    Haptics.tap()
                    client.clickPointer()
                },
                onScroll: { dy in
                    client.scrollPointer(dx: 0, dy: dy)
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var scrollStrip: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Theme.surfaceElevated)
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(Theme.strokeSubtle, lineWidth: 1)
                )

            VStack(spacing: 12) {
                Image(systemName: "chevron.up")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                VStack(spacing: 5) {
                    ForEach(0..<4, id: \.self) { _ in
                        Capsule()
                            .fill(Theme.textSecondary.opacity(0.35))
                            .frame(width: 14, height: 2.5)
                    }
                }
                Text("Scroll")
                    .font(.system(size: 10, weight: .medium))
                Spacer()
                Image(systemName: "chevron.down")
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(Theme.textSecondary.opacity(0.75))
            .padding(.vertical, 16)
        }
        .frame(width: 52)
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($scrolling) { _, active, _ in active = true }
                .onChanged { value in
                    if let prevY = lastScrollY {
                        let dyRaw = -(value.location.y - prevY) * 0.45 + scrollRem
                        let dy = Int(dyRaw.rounded(.towardZero))
                        scrollRem = dyRaw - CGFloat(dy)
                        if dy != 0 {
                            client.scrollPointer(dx: 0, dy: dy)
                        }
                    }
                    lastScrollY = value.location.y
                }
                .onEnded { _ in
                    lastScrollY = nil
                    scrollRem = 0
                }
        )
    }

    private var airMouseToggleButton: some View {
        Button {
            Haptics.medium()
            airMouse.toggle()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "cursorarrow.motionlines")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(airMouse.isEnabled ? Theme.accentCyan : Theme.textPrimary)

                Text("Air Mouse")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)

                Spacer()

                Text(airMouse.isEnabled ? "ON" : "OFF")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(airMouse.isEnabled ? Theme.bgCanvas : Theme.textSecondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        Capsule()
                            .fill(airMouse.isEnabled ? Theme.accentCyan : Theme.surfaceElevated)
                    )
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
        }
        .buttonStyle(
            HardwareButtonStyle(
                cornerRadius: 14,
                fillColor: airMouse.isEnabled ? Theme.accentCyan.opacity(0.18) : Theme.buttonFill,
                pressedColor: airMouse.isEnabled ? Theme.accentCyan.opacity(0.28) : Theme.buttonPressed,
                haptic: false
            )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(airMouse.isEnabled ? Theme.accentCyan : Color.clear, lineWidth: 1.5)
                .allowsHitTesting(false)
        )
        .shadow(
            color: airMouse.isEnabled ? Theme.accentCyan.opacity(0.25) : .clear,
            radius: airMouse.isEnabled ? 8 : 0
        )
        .animation(.spring(response: 0.22, dampingFraction: 0.78), value: airMouse.isEnabled)
        .accessibilityLabel(airMouse.isEnabled ? "Turn Air Mouse Off" : "Turn Air Mouse On")
    }
}

private struct DotGridPattern: View {
    var body: some View {
        Canvas { context, size in
            let spacing: CGFloat = 22
            let dotSize: CGFloat = 2.2
            var y: CGFloat = spacing
            while y < size.height {
                var x: CGFloat = spacing
                while x < size.width {
                    let rect = CGRect(x: x - dotSize / 2, y: y - dotSize / 2, width: dotSize, height: dotSize)
                    context.fill(Path(ellipseIn: rect), with: .color(.white.opacity(0.22)))
                    x += spacing
                }
                y += spacing
            }
        }
    }
}

// MARK: - Native UIKit High Precision Touchpad

private struct HighPrecisionTouchpadView: UIViewRepresentable {
    var sensitivity: Double
    var onContact: (Bool) -> Void
    var onMove: (Int, Int) -> Void
    var onClick: () -> Void
    var onScroll: (Int) -> Void

    func makeUIView(context: Context) -> TouchpadUIView {
        let view = TouchpadUIView()
        view.sensitivity = sensitivity
        view.onContact = onContact
        view.onMove = onMove
        view.onClick = onClick
        view.onScroll = onScroll
        return view
    }

    func updateUIView(_ uiView: TouchpadUIView, context: Context) {
        uiView.sensitivity = sensitivity
        uiView.onContact = onContact
        uiView.onMove = onMove
        uiView.onClick = onClick
        uiView.onScroll = onScroll
    }
}

private final class TouchpadUIView: UIView {
    var sensitivity: Double = 1.0 {
        didSet { math.sensitivity = sensitivity }
    }
    var onContact: ((Bool) -> Void)?
    var onMove: ((Int, Int) -> Void)?
    var onClick: (() -> Void)?
    var onScroll: ((Int) -> Void)?

    private var math = TouchpadMath()
    private var primaryTouch: UITouch?
    private var contact: TouchpadContact?
    private var didScrollWithTwoFingers = false
    private var scrollRemainder: CGFloat = 0

    private let dotLayer: CALayer = {
        let layer = CALayer()
        layer.bounds = CGRect(x: 0, y: 0, width: 42, height: 42)
        layer.cornerRadius = 21
        layer.backgroundColor = UIColor(red: 56/255, green: 189/255, blue: 248/255, alpha: 0.26).cgColor
        layer.borderColor = UIColor(red: 56/255, green: 189/255, blue: 248/255, alpha: 0.72).cgColor
        layer.borderWidth = 1.5
        layer.opacity = 0
        return layer
    }()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isMultipleTouchEnabled = true
        layer.addSublayer(dotLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        onContact?(true)
        let activeCount = event?.touches(for: self)?.filter { $0.phase != .ended && $0.phase != .cancelled }.count ?? touches.count
        if activeCount >= 2 {
            didScrollWithTwoFingers = true
            scrollRemainder = 0
            hideDot()
            return
        }

        guard let touch = touches.first else { return }
        primaryTouch = touch
        let loc = touch.location(in: self)
        contact = TouchpadContact(at: loc, time: touch.timestamp)
        didScrollWithTwoFingers = false
        math.reset()
        showDot(at: loc)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        let activeTouches = event?.touches(for: self)?.filter { $0.phase != .ended && $0.phase != .cancelled } ?? []
        if activeTouches.count >= 2 {
            didScrollWithTwoFingers = true
            hideDot()
            let currentY = activeTouches.reduce(CGFloat(0)) { $0 + $1.location(in: self).y } / CGFloat(activeTouches.count)
            let prevY = activeTouches.reduce(CGFloat(0)) { $0 + $1.previousLocation(in: self).y } / CGFloat(activeTouches.count)
            let dyRaw = -(currentY - prevY) * 0.55 + scrollRemainder
            let dy = Int(dyRaw.rounded(.towardZero))
            scrollRemainder = dyRaw - CGFloat(dy)
            if dy != 0 {
                onScroll?(dy)
            }
            return
        }

        guard !didScrollWithTwoFingers, let touch = primaryTouch, touches.contains(touch) else { return }
        let loc = touch.location(in: self)
        moveDot(to: loc)
        guard let move = contact?.move(to: loc, time: touch.timestamp) else { return }
        let step = math.process(dx: move.dx, dy: move.dy, dt: move.dt)
        if step.dx != 0 || step.dy != 0 {
            onMove?(step.dx, step.dy)
        }
    }

    private func releaseIfFinished(_ event: UIEvent?) {
        let stillDown = event?.touches(for: self)?.contains { $0.phase != .ended && $0.phase != .cancelled } ?? false
        if !stillDown { onContact?(false) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        defer { releaseIfFinished(event) }
        guard let touch = primaryTouch, touches.contains(touch) else {
            if (event?.touches(for: self)?.filter { $0.phase != .ended && $0.phase != .cancelled }.count ?? 0) == 0 {
                didScrollWithTwoFingers = false
                scrollRemainder = 0
                hideDot()
            }
            return
        }

        let loc = touch.location(in: self)
        if !didScrollWithTwoFingers && contact?.isTap(at: loc, time: touch.timestamp) == true {
            onClick?()
        }

        contact = nil
        primaryTouch = nil
        didScrollWithTwoFingers = false
        scrollRemainder = 0
        math.reset()
        hideDot()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        defer { releaseIfFinished(event) }
        contact = nil
        primaryTouch = nil
        didScrollWithTwoFingers = false
        scrollRemainder = 0
        math.reset()
        hideDot()
    }

    private func showDot(at point: CGPoint) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dotLayer.position = point
        CATransaction.commit()
        dotLayer.opacity = 1
    }

    private func moveDot(to point: CGPoint) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dotLayer.position = point
        CATransaction.commit()
    }

    private func hideDot() {
        dotLayer.opacity = 0
    }
}
