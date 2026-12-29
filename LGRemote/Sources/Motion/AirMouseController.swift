import Foundation
import CoreMotion
import Observation

// Reduce incidental cross-axis input without delaying the main movement.
// Both axes are independent of past frames so a stop or turn is immediate.
enum PointerDirection {
    static func weight(along value: Double, across other: Double, threshold: Double = 0.08) -> Double {
        guard abs(value) < abs(other) * (threshold + 0.20) else { return 1 }
        let ratio = abs(value) / abs(other)
        let t = max(0, (ratio - threshold) / 0.20)
        return t * t * (3 - 2 * t)
    }

    static func component(_ value: Double, across other: Double) -> Double {
        value * weight(along: value, across: other)
    }
}

// Ignore the lift and tap impulse when handing control back to Core Motion.
// Use a monotonic clock and drop samples. Nothing is replayed on resume.
struct MotionHandoff {
    private var liftTime: TimeInterval?
    private var quietSamples = 0

    init(liftTime: TimeInterval? = nil) { self.liftTime = liftTime }

    mutating func accepts(now: TimeInterval, speed: Double) -> Bool {
        guard let liftTime else { return true }
        guard now >= liftTime else { return false }
        let elapsed = now - liftTime
        quietSamples = speed < 0.03 ? quietSamples + 1 : 0
        guard elapsed >= 0.15 || (elapsed >= 0.06 && quietSamples >= 2) else { return false }
        self.liftTime = nil
        return true
    }
}

struct AirMouseMath: Sendable {
    static let sampleInterval: TimeInterval = 1.0 / 60
    var sensitivity: Double
    var deadzone: Double
    var invertY: Bool
    var baseScale: Double
    var maxDeltaPerFrame: Int

    private var remainderX: Double = 0
    private var remainderY: Double = 0

    init(
        sensitivity: Double = 1.0,
        deadzone: Double = 0.020,
        invertY: Bool = false,
        baseScale: Double = 15.0,
        maxDeltaPerFrame: Int = 80
    ) {
        self.sensitivity = sensitivity
        self.deadzone = deadzone
        self.invertY = invertY
        self.baseScale = baseScale
        self.maxDeltaPerFrame = maxDeltaPerFrame
    }

    mutating func resetRemainder() {
        remainderX = 0
        remainderY = 0
    }

    mutating func process(
        rotationRate: (x: Double, y: Double, z: Double),
        gravity: (x: Double, y: Double, z: Double),
        interval: TimeInterval = 0.01
    ) -> (dx: Int, dy: Int) {
        // Core Motion supplies angular velocity in device axes. The phone's
        // right edge may be tilted, so remove its vertical component before
        // measuring pitch. Otherwise a pure turn produces a diagonal move.
        let norm = hypot(gravity.x, hypot(gravity.y, gravity.z))
        guard norm.isFinite, norm > 0.5, interval > 0, interval <= 0.05 else {
            resetRemainder()
            return (0, 0)
        }
        let yaw = (rotationRate.x * gravity.x + rotationRate.y * gravity.y
                   + rotationRate.z * gravity.z) / norm
        let horizontal = hypot(gravity.y, gravity.z) / norm
        let pitch = horizontal > 0.1
            ? (rotationRate.x - yaw * gravity.x / norm) / horizontal : 0
        let speed = hypot(yaw, pitch)
        guard speed.isFinite, speed > deadzone else {
            resetRemainder()
            return (0, 0)
        }

        // Keep full diagonal movement outside the small axis bands. Integrate only
        // this sample, with no momentum or smoothing tail after stopping.
        let scale = (1 - 0.5 * deadzone / speed) * baseScale * sensitivity * (interval / 0.01)
        let x = PointerDirection.component(yaw, across: pitch) * scale
        let y = PointerDirection.component(pitch, across: yaw) * (invertY ? scale : -scale)
        // Scale both axes together when a fast turn reaches the transport limit.
        let limit = min(160, Double(maxDeltaPerFrame) * (interval / 0.01))
        let largest = max(abs(x), abs(y))
        let factor = largest > limit ? limit / largest : 1
        func step(_ delta: Double, remainder: inout Double) -> Int {
            guard delta.isFinite, abs(delta) > 1e-9 else {
                remainder = 0
                return 0
            }
            if delta.sign != remainder.sign { remainder = 0 }
            let displacement = max(-limit, min(limit, delta + remainder))
            let whole = displacement.rounded(.towardZero)
            remainder = displacement - whole
            return Int(whole)
        }
        return (step(x * factor, remainder: &remainderX), step(y * factor, remainder: &remainderY))
    }
}

private final class MotionPipeline: @unchecked Sendable {
    private let lock = NSLock()
    private var math: AirMouseMath
    private var transmitting = false
    private var handoff = MotionHandoff()
    private var lastSample: TimeInterval?
    private var onMove: (@Sendable (Int, Int) -> Void)?

    init(math: AirMouseMath) {
        self.math = math
    }

    func updateSensitivity(_ value: Double) {
        lock.lock()
        math.sensitivity = value
        lock.unlock()
    }

    func updateInvertY(_ value: Bool) {
        lock.lock()
        math.invertY = value
        lock.unlock()
    }

    func updateOnMove(_ handler: (@Sendable (Int, Int) -> Void)?) {
        lock.lock()
        onMove = handler
        lock.unlock()
    }

    func setTransmitting(_ active: Bool, afterTouch: Bool = false) {
        lock.lock()
        transmitting = active
        handoff = MotionHandoff(liftTime: active && afterTouch ? ProcessInfo.processInfo.systemUptime : nil)
        lastSample = nil
        math.resetRemainder()
        lock.unlock()
    }

    func handleSample(rotationRate: CMRotationRate, gravity: CMAcceleration, timestamp: TimeInterval) {
        lock.lock()
        guard transmitting, let handler = onMove else {
            lock.unlock()
            return
        }
        let speed = hypot(rotationRate.x, hypot(rotationRate.y, rotationRate.z))
        // A delayed callback must still be evaluated at the instant the sensor sampled it.
        guard handoff.accepts(now: timestamp, speed: speed) else {
            lock.unlock()
            return
        }
        let interval = lastSample.map { timestamp - $0 } ?? AirMouseMath.sampleInterval
        lastSample = timestamp
        let delta = math.process(
            rotationRate: (rotationRate.x, rotationRate.y, rotationRate.z),
            gravity: (gravity.x, gravity.y, gravity.z),
            interval: interval
        )
        lock.unlock()

        if delta.dx != 0 || delta.dy != 0 {
            handler(delta.dx, delta.dy)
        }
    }
}

@MainActor
@Observable
final class AirMouseController {
    var isEnabled: Bool = false

    var sensitivity: Double {
        didSet {
            pipeline.updateSensitivity(sensitivity)
            UserDefaults.standard.set(sensitivity, forKey: "lgremote.sensitivity")
        }
    }

    var invertY: Bool {
        didSet {
            pipeline.updateInvertY(invertY)
            UserDefaults.standard.set(invertY, forKey: "lgremote.invertY")
        }
    }

    var onMove: (@Sendable (Int, Int) -> Void)? {
        didSet {
            pipeline.updateOnMove(onMove)
        }
    }

    private let motionManager = CMMotionManager()
    private let motionQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "tvremote.motion"
        q.qualityOfService = .userInteractive
        q.maxConcurrentOperationCount = 1
        return q
    }()
    private let pipeline: MotionPipeline
    private var isArmed = false
    enum ManualInput: Hashable { case touchpad, scrollStrip }
    private var manualInputs: Set<ManualInput> = []

    func setManualInput(_ input: ManualInput, active: Bool) {
        if active {
            guard manualInputs.insert(input).inserted else { return }
        } else {
            guard manualInputs.remove(input) != nil else { return }
        }
        pipeline.setTransmitting(isTransmitting, afterTouch: !active && manualInputs.isEmpty)
    }

    var isTransmitting: Bool { isArmed && isEnabled && manualInputs.isEmpty }

    private func updateTransmission() {
        pipeline.setTransmitting(isTransmitting)
    }

    init() {
        let savedSens = UserDefaults.standard.double(forKey: "lgremote.sensitivity")
        let initialSens = savedSens > 0 ? savedSens : 1.0
        let initialInvert = UserDefaults.standard.bool(forKey: "lgremote.invertY")
        self.sensitivity = initialSens
        self.invertY = initialInvert
        self.pipeline = MotionPipeline(math: AirMouseMath(sensitivity: initialSens, invertY: initialInvert))
    }

    /// Requests one sample per 60 Hz pointer frame on a dedicated high-priority queue so toggling
    /// Air Mouse ON starts moving the TV cursor immediately with zero sensor cold-start lag.
    func arm() {
        guard !isArmed else { return }
        isArmed = true
        updateTransmission()

        guard motionManager.isDeviceMotionAvailable else { return }
        motionManager.deviceMotionUpdateInterval = AirMouseMath.sampleInterval
        let pipe = pipeline
        motionManager.startDeviceMotionUpdates(to: motionQueue) { motion, _ in
            guard let motion else { return }
            pipe.handleSample(rotationRate: motion.rotationRate, gravity: motion.gravity, timestamp: motion.timestamp)
        }
    }

    func disarm() {
        guard isArmed else { return }
        isArmed = false
        manualInputs.removeAll()
        pipeline.setTransmitting(false)
        motionManager.stopDeviceMotionUpdates()
    }

    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        updateTransmission()
    }

    func toggle() {
        setEnabled(!isEnabled)
    }
}
