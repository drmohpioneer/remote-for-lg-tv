import XCTest
import Network
import CryptoKit
@testable import LGRemote

final class LGRemoteTests: XCTestCase {

    // MARK: - SSAPProtocol Tests

    func testRegisterPayloadIncludesPermissionsAndOptionalClientKey() {
        let withoutKey = SSAPProtocol.registerPayload(clientKey: nil)
        XCTAssertNil(withoutKey["client-key"])
        XCTAssertEqual(withoutKey["pairingType"] as? String, "PIN")
        let withPrompt = SSAPProtocol.registerPayload(clientKey: nil, pairingType: "PROMPT")
        XCTAssertEqual(withPrompt["pairingType"] as? String, "PROMPT")
        let pinMsg = SSAPProtocol.setPinMessage(id: "p1", pin: "12345678")
        XCTAssertTrue(pinMsg.contains("ssap://pairing/setPin"))
        XCTAssertTrue(pinMsg.contains("12345678"))
        let manifest = withoutKey["manifest"] as? [String: Any]
        let permissions = manifest?["permissions"] as? [String] ?? []
        let signed = manifest?["signed"] as? [String: Any]
        let signedPermissions = signed?["permissions"] as? [String] ?? []
        let signatures = manifest?["signatures"] as? [[String: Any]] ?? []
        XCTAssertEqual(signatures.count, 1)
        XCTAssertEqual(signatures.first?["signatureVersion"] as? Int, 1)
        XCTAssertFalse((signatures.first?["signature"] as? String ?? "").isEmpty)
        // The exact block LG signed. Swapping the two lists made the real TV answer
        // "401 insufficient permissions" to every app launch.
        XCTAssertEqual(signedPermissions, [
            "TEST_SECURE", "CONTROL_INPUT_TEXT", "CONTROL_MOUSE_AND_KEYBOARD", "READ_INSTALLED_APPS",
            "READ_LGE_SDX", "READ_NOTIFICATIONS", "SEARCH", "WRITE_SETTINGS", "WRITE_NOTIFICATION_ALERT",
            "CONTROL_POWER", "READ_CURRENT_CHANNEL", "READ_RUNNING_APPS", "READ_UPDATE_INFO",
            "UPDATE_FROM_REMOTE_APP", "READ_LGE_TV_INPUT_EVENTS", "READ_TV_CURRENT_TIME"
        ])
        XCTAssertEqual((signed?["localizedAppNames"] as? [String: String])?[""], "LG Remote App")
        for needed in ["LAUNCH", "CONTROL_AUDIO", "CONTROL_POWER", "CONTROL_INPUT_TV", "READ_INPUT_DEVICE_LIST"] {
            XCTAssertTrue(permissions.contains(needed), needed)
        }

        let withKey = SSAPProtocol.registerPayload(clientKey: "abc123")
        XCTAssertEqual(withKey["client-key"] as? String, "abc123")
    }

    func testPointerFrameFormatting() {
        XCTAssertEqual(
            SSAPProtocol.pointerMove(dx: 12, dy: -5),
            "type:move\ndx:12\ndy:-5\ndown:0\n\n"
        )
        XCTAssertEqual(
            SSAPProtocol.pointerClick(),
            "type:click\n\n"
        )
        XCTAssertEqual(
            SSAPProtocol.pointerScroll(dx: 0, dy: -3),
            "type:scroll\ndx:0\ndy:-3\n\n"
        )
        XCTAssertEqual(
            SSAPProtocol.pointerButton(.home),
            "type:button\nname:HOME\n\n"
        )
    }

    func testParseIncomingSSAPEvents() {
        XCTAssertEqual(
            SSAPProtocol.parseIncomingJSON(#"{"type":"response","id":"r1","payload":{"pairingType":"PIN"}}"#),
            .pinPrompt
        )

        XCTAssertEqual(
            SSAPProtocol.parseIncomingJSON(#"{"type":"response","id":"r1","payload":{"pairingType":"PROMPT"}}"#),
            .pairingPrompt
        )

        XCTAssertEqual(
            SSAPProtocol.parseIncomingJSON(#"{"type":"registered","id":"r1","payload":{"client-key":"key_999"}}"#),
            .registered(clientKey: "key_999")
        )

        XCTAssertEqual(
            SSAPProtocol.parseIncomingJSON(#"{"type":"response","id":"r2","payload":{"socketPath":"ws://192.168.1.50:3000/pointer"}}"#),
            .pointerSocket(url: "ws://192.168.1.50:3000/pointer")
        )

        XCTAssertEqual(
            SSAPProtocol.parseIncomingJSON(#"{"type":"response","id":"r3","payload":{"volumeStatus":{"volume":18,"muteStatus":true}}}"#),
            .volumeUpdate(level: 18, muted: true)
        )

        let appsJSON = #"{"type":"response","id":"r4","payload":{"launchPoints":[{"id":"youtube.leanback.v4","title":"YouTube"},{"id":"netflix","title":"Netflix"}]}}"#
        if case .appsList(let apps) = SSAPProtocol.parseIncomingJSON(appsJSON) {
            XCTAssertEqual(apps.count, 2)
            XCTAssertEqual(apps.first?.title, "YouTube")
        } else {
            XCTFail("Expected appsList event")
        }

        let inputsJSON = #"{"type":"response","id":"r5","payload":{"devices":[{"id":"HDMI_1","label":"PlayStation","connected":true}]}}"#
        if case .inputsList(let inputs) = SSAPProtocol.parseIncomingJSON(inputsJSON) {
            XCTAssertEqual(inputs, [TVInputItem(id: "HDMI_1", label: "PlayStation", connected: true)])
        } else {
            XCTFail("Expected inputsList event")
        }

        let fgJSON = #"{"type":"response","id":"r6","payload":{"appId":"youtube.leanback.v4","windowId":"_Window_Id_1"}}"#
        XCTAssertEqual(
            SSAPProtocol.parseIncomingJSON(fgJSON, requestURIByID: ["r6": "ssap://com.webos.applicationManager/getForegroundAppInfo"]),
            .foregroundApp(appId: "youtube.leanback.v4")
        )
    }

    func testYouTubeContentTargetForArabicEnglishAndLinks() {
        XCTAssertEqual(SSAPProtocol.youtubeContentTarget(for: "funny cats"), "q=funny%20cats")
        XCTAssertEqual(
            SSAPProtocol.youtubeContentTarget(for: "سورة الكهف"),
            "q=%D8%B3%D9%88%D8%B1%D8%A9%20%D8%A7%D9%84%D9%83%D9%87%D9%81"
        )
        XCTAssertEqual(
            SSAPProtocol.youtubeContentTarget(for: "https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=5"),
            "v=dQw4w9WgXcQ"
        )
        XCTAssertEqual(
            SSAPProtocol.youtubeContentTarget(for: "https://youtu.be/dQw4w9WgXcQ"),
            "v=dQw4w9WgXcQ"
        )
        XCTAssertEqual(
            SSAPProtocol.youtubeContentTarget(for: "https://www.youtube.com/shorts/dQw4w9WgXcQ"),
            "v=dQw4w9WgXcQ"
        )
    }

    // MARK: - WakeOnLAN Tests

    func testWakeOnLANMagicPacket() {
        let packet = WakeOnLAN.buildMagicPacket(macAddress: "02:00:00:aa:bb:cc")
        XCTAssertNotNil(packet)
        XCTAssertEqual(packet?.count, 102)
        if let packet {
            XCTAssertEqual(Array(packet[0..<6]), [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF])
            let macBytes: [UInt8] = [0x02, 0x00, 0x00, 0xAA, 0xBB, 0xCC]
            for i in 0..<16 {
                let start = 6 + i * 6
                XCTAssertEqual(Array(packet[start..<(start + 6)]), macBytes)
            }
        }

        XCTAssertNotNil(WakeOnLAN.buildMagicPacket(macAddress: "02-00-00-AA-BB-CC"))
        XCTAssertNil(WakeOnLAN.buildMagicPacket(macAddress: "invalid-mac"))
        XCTAssertNil(WakeOnLAN.buildMagicPacket(macAddress: "02:00:00"))
    }

    // MARK: - SSDP Tests

    func testSSDPParserMatchesLGAndIgnoresOthers() {
        let lgRaw = [
            "HTTP/1.1 200 OK",
            "LOCATION: http://192.168.1.50:1525/desc.xml",
            "SERVER: WebOS/1.5 UPnP/1.0 webOSTV/1.0",
            "ST: urn:lge-com:service:webos-second-screen:1",
            "USN: uuid:12345::urn:lge-com:service:webos-second-screen:1",
            ""
        ].joined(separator: "\r\n")

        let parsed = SSDPDiscovery.parseResponse(lgRaw, sourceIP: "192.168.1.50")
        XCTAssertNotNil(parsed)
        XCTAssertEqual(parsed?.ip, "192.168.1.50")
        XCTAssertEqual(parsed?.location, "http://192.168.1.50:1525/desc.xml")

        let routerRaw = [
            "HTTP/1.1 200 OK",
            "LOCATION: http://192.168.1.1:80/router.xml",
            "SERVER: Linux/3.10 UPnP/1.0 MiniUPnPd/1.9",
            "ST: urn:schemas-upnp-org:device:InternetGatewayDevice:1",
            ""
        ].joined(separator: "\r\n")
        XCTAssertNil(SSDPDiscovery.parseResponse(routerRaw, sourceIP: "192.168.1.1"))

        let xml = "<root><device><friendlyName>[LG] webOS TV OLED55</friendlyName></device></root>"
        XCTAssertEqual(SSDPDiscovery.extractFriendlyName(fromXML: xml), "[LG] webOS TV OLED55")

        let hosts = SSDPDiscovery.subnetHosts(for: "192.168.1.5", priorityIP: "192.168.1.50")
        XCTAssertEqual(hosts.first, "192.168.1.50")
        XCTAssertFalse(hosts.contains("192.168.1.5"))
        XCTAssertEqual(hosts.count, 253)
    }

    // MARK: - AirMouseMath Tests

    func testAirMouseMathWorldVerticalYawAcrossTiltAngles() {
        var math = AirMouseMath(sensitivity: 1.0, deadzone: 0.025, invertY: false)

        // Flat (gravity along -Z): turning right rotates around Z
        let flat = math.process(rotationRate: (0, 0, -1.0), gravity: (0, 0, -1.0))
        XCTAssertGreaterThan(flat.dx, 0)
        XCTAssertEqual(flat.dy, 0)

        math.resetRemainder()
        // Vertical (gravity along -Y): turning right rotates around Y
        let vertical = math.process(rotationRate: (0, -1.0, 0), gravity: (0, -1.0, 0))
        XCTAssertGreaterThan(vertical.dx, 0)
        XCTAssertEqual(vertical.dy, 0)

        math.resetRemainder()
        // 45 degrees tilted: combined Y and Z
        let invSqrt2 = 1.0 / sqrt(2.0)
        let tilted = math.process(
            rotationRate: (0, -invSqrt2, -invSqrt2),
            gravity: (0, -invSqrt2, -invSqrt2)
        )
        XCTAssertGreaterThan(tilted.dx, 0)
        XCTAssertEqual(tilted.dy, 0)
    }

    func testAirMouseRightTurnStaysHorizontalWithRolledGrip() {
        for x in [-0.6, 0.6] {
            let gravity = (x, -0.48, -0.64)
            var math = AirMouseMath()
            let right = math.process(rotationRate: gravity, gravity: gravity)
            XCTAssertGreaterThan(right.dx, 0)
            XCTAssertEqual(right.dy, 0)
            let left = math.process(rotationRate: (-x, 0.48, 0.64), gravity: gravity)
            XCTAssertLessThan(left.dx, 0)
            XCTAssertEqual(left.dy, 0)
            let pitch = math.process(rotationRate: (0.8, 0.6 * x, 0.8 * x), gravity: gravity)
            XCTAssertEqual(pitch.dx, 0)
            XCTAssertLessThan(pitch.dy, 0)
        }
    }

    func testAirMouseRestAndReversalHaveNoCarryFromPreviousMove() {
        var used = AirMouseMath()
        var fresh = AirMouseMath()
        let flat = (0.0, 0.0, -1.0)
        for i in 1...40 {
            let speed = Double(i) * 0.017
            _ = used.process(rotationRate: (0, 0, -0.104), gravity: flat)
            let rest = used.process(rotationRate: (0, 0, 0.008), gravity: flat)
            XCTAssertEqual(rest.dx, 0)
            fresh.resetRemainder()
            let turn = used.process(rotationRate: (0, 0, speed), gravity: flat)
            XCTAssertEqual(turn.dx, fresh.process(rotationRate: (0, 0, speed), gravity: flat).dx)
            used.resetRemainder()
        }
    }

    @MainActor
    func testAirMousePausesDuringManualControlAndResetsAfterInterruption() {
        let controller = AirMouseController()
        controller.setEnabled(true)
        controller.arm()
        defer { controller.disarm() }
        XCTAssertTrue(controller.isTransmitting)
        controller.setManualInput(.touchpad, active: true)
        controller.setManualInput(.scrollStrip, active: true)
        controller.setManualInput(.touchpad, active: false)
        XCTAssertFalse(controller.isTransmitting)
        controller.disarm()
        controller.arm()
        XCTAssertTrue(controller.isTransmitting)
        controller.setEnabled(false)
        controller.setManualInput(.scrollStrip, active: false)
        XCTAssertFalse(controller.isTransmitting)
    }

    func testAirMouseTimeAndStaleSamples() {
        func pan(hz: Int) -> Int {
            var math = AirMouseMath()
            return (0..<hz).reduce(0) { total, _ in
                total + math.process(rotationRate: (0, -0.25, 0), gravity: (0, -1, 0),
                                     interval: 1.0 / Double(hz)).dx
            }
        }
        XCTAssertEqual(pan(hz: 50), pan(hz: 100), accuracy: 1)
        var math = AirMouseMath()
        XCTAssertEqual(math.process(rotationRate: (0, -3, 0), gravity: (0, -1, 0), interval: 0.3).dx, 0)
        XCTAssertEqual(math.process(rotationRate: (0, -3, 0), gravity: (0, 0, 0)).dx, 0)
        XCTAssertEqual(math.process(rotationRate: (1, 0, 0), gravity: (1, 0, 0)).dy, 0)
        XCTAssertEqual(math.process(rotationRate: (.nan, 0, 0), gravity: (0, 0, -1)).dy, 0)
    }

    func testAirMouseMathPitchInvertAndDeadzoneAndAccumulator() {
        var math = AirMouseMath(sensitivity: 1.0, deadzone: 0.025, invertY: false)

        // Deadzone suppresses tiny jitter
        let tiny = math.process(rotationRate: (0.01, 0.01, 0.01), gravity: (0, 0, 1))
        XCTAssertEqual(tiny.dx, 0)
        XCTAssertEqual(tiny.dy, 0)

        // Pitching nose up (positive rotationRate.x) gives negative dy (moves cursor up)
        let pitchUp = math.process(rotationRate: (0.8, 0, 0), gravity: (0, 0, 1))
        XCTAssertLessThan(pitchUp.dy, 0)

        // Inverted Y flips pitch direction
        var invertedMath = AirMouseMath(sensitivity: 1.0, deadzone: 0.025, invertY: true)
        let pitchUpInverted = invertedMath.process(rotationRate: (0.8, 0, 0), gravity: (0, 0, 1))
        XCTAssertGreaterThan(pitchUpInverted.dy, 0)

        // Sub-pixel fractional remainder accumulates across frames
        var accumMath = AirMouseMath(sensitivity: 0.5, deadzone: 0.015, invertY: false, baseScale: 10.0)
        var emittedNonZero = false
        for _ in 0..<15 {
            let d = accumMath.process(rotationRate: (0, 0, 0.08), gravity: (0, 0, 1))
            if d.dx > 0 {
                emittedNonZero = true
                break
            }
        }
        XCTAssertTrue(emittedNonZero, "Expected fractional remainder to accumulate into a whole pixel move")
    }

    // MARK: - PointerMoveCoalescer & TouchpadMath Tests

    func testPointerMoveCoalescerMergesInFlightMovesAndFlushes() {
        var coalescer = PointerMoveCoalescer(minInterval: 0.016, maxDelta: 120)

        // First move goes out immediately
        let first = coalescer.enqueueMove(dx: 5, dy: -2, now: 1.000)
        XCTAssertEqual(first?.dx, 5)
        XCTAssertEqual(first?.dy, -2)
        XCTAssertTrue(coalescer.inFlight)

        // Multiple moves while in-flight accumulate into ONE pending delta
        XCTAssertNil(coalescer.enqueueMove(dx: 3, dy: 4, now: 1.004))
        XCTAssertNil(coalescer.enqueueMove(dx: 7, dy: 6, now: 1.008))
        XCTAssertEqual(coalescer.pendingDX, 10)
        XCTAssertEqual(coalescer.pendingDY, 10)

        // Completion after minInterval immediately emits merged delta
        let after = coalescer.markSendComplete(now: 1.020)
        XCTAssertEqual(after.flush?.dx, 10)
        XCTAssertEqual(after.flush?.dy, 10)
        XCTAssertEqual(after.delay, 0)

        // Flush before action clears pending moves
        XCTAssertNil(coalescer.enqueueMove(dx: 4, dy: -3, now: 1.024))
        let beforeClick = coalescer.flushBeforeAction(now: 1.025)
        XCTAssertEqual(beforeClick?.dx, 4)
        XCTAssertEqual(beforeClick?.dy, -3)
        XCTAssertEqual(coalescer.pendingDX, 0)
        XCTAssertEqual(coalescer.pendingDY, 0)
    }

    func testTouchpadMathVelocityAccelerationAndRemainders() {
        var slowMath = TouchpadMath(sensitivity: 1.0, minGain: 1.7, maxGain: 4.2, accelVelocity: 900.0)
        let slow = slowMath.process(dx: 1.0, dy: 0, dt: 0.05) // 20 pt/s -> ~1.7x

        var fastMath = TouchpadMath(sensitivity: 1.0, minGain: 1.7, maxGain: 4.2, accelVelocity: 900.0)
        let fast = fastMath.process(dx: 15.0, dy: 0, dt: 0.01) // 1500 pt/s -> 4.2x
        XCTAssertGreaterThan(Double(fast.dx) / 15.0, Double(slow.dx) / 1.0 + 1.5)
        XCTAssertGreaterThanOrEqual(fast.dx, 60)

        // Sub-pixel carry over
        var subMath = TouchpadMath(sensitivity: 1.0, minGain: 0.4, maxGain: 1.0, accelVelocity: 900.0)
        let a = subMath.process(dx: 1.0, dy: 0, dt: 0.05)
        let b = subMath.process(dx: 1.0, dy: 0, dt: 0.05)
        let c = subMath.process(dx: 1.0, dy: 0, dt: 0.05)
        XCTAssertGreaterThan(a.dx + b.dx + c.dx, 0)
    }

    func testTouchpadNearAxisDriftAtPhoneFrameRates() {
        for hz in [60, 120] {
            for duration in [0.2, 0.4, 1.0] {
                let count = Int(Double(hz) * duration)
                var horizontal = TouchpadMath(), vertical = TouchpadMath()
                var x = 0, y = 0, peak = 0, previous = 0.0
                for i in 1...count {
                    let next = 4 * sin(2 * Double.pi * Double(i) / Double(count))
                    let dx = 180.0 / Double(count), dy = next - previous
                    let a = horizontal.process(dx: dx, dy: dy, dt: 1.0 / Double(hz))
                    let b = vertical.process(dx: dy, dy: dx, dt: 1.0 / Double(hz))
                    XCTAssertEqual(a.dx, b.dy)
                    XCTAssertEqual(a.dy, b.dx)
                    previous = next
                    x += a.dx
                    y += a.dy
                    peak = max(peak, abs(y))
                }
                XCTAssertLessThanOrEqual(peak, 4)
                XCTAssertGreaterThan(x, 270)
                XCTAssertLessThanOrEqual(x, 760)
                let stop = horizontal.process(dx: 0, dy: 0, dt: 0.016)
                XCTAssertEqual(abs(stop.dx) + abs(stop.dy), 0)
            }
        }
    }

    func testTouchpadDiagonalCornerAndReversalAreImmediate() {
        var pad = TouchpadMath()
        for _ in 0..<20 {
            let d = pad.process(dx: 4, dy: -4, dt: 0.016)
            XCTAssertEqual(d.dx, -d.dy)
            XCTAssertGreaterThan(d.dx, 0)
        }
        let horizontal = pad.process(dx: -4, dy: 0.1, dt: 0.016)
        XCTAssertLessThan(horizontal.dx, 0)
        XCTAssertEqual(horizontal.dy, 0)
        let corner = pad.process(dx: 0, dy: 4, dt: 0.016)
        XCTAssertEqual(corner.dx, 0)
        XCTAssertGreaterThan(corner.dy, 0)
        XCTAssertLessThan(pad.process(dx: 0, dy: -2, dt: 0.016).dy, 0)
    }

    func testAirMouseMinorWristWobbleAndDeliberateDiagonal() {
        var math = AirMouseMath()
        var x = 0, y = 0
        for _ in 0..<100 {
            let d = math.process(rotationRate: (0.04, 0, -0.5), gravity: (0, 0, -1))
            x += d.dx
            y += d.dy
        }
        XCTAssertGreaterThan(x, 500)
        XCTAssertLessThanOrEqual(abs(y), 3)
        let d = math.process(rotationRate: (0.5, 0, -0.5), gravity: (0, 0, -1))
        XCTAssertEqual(d.dx, -d.dy, accuracy: 1)
        XCTAssertGreaterThan(d.dx, 0)
    }

    func testFingerLiftAndTapCannotReplayWristMotion() {
        var delayed = MotionHandoff(liftTime: 10)
        XCTAssertFalse(delayed.accepts(now: 9.99, speed: 0))
        XCTAssertFalse(delayed.accepts(now: 10.07, speed: 0))
        XCTAssertTrue(delayed.accepts(now: 10.08, speed: 0))
        var moving = MotionHandoff(liftTime: 10)
        for ms in 0..<150 {
            XCTAssertFalse(moving.accepts(now: 10 + Double(ms) / 1000, speed: 1.1))
        }
        XCTAssertTrue(moving.accepts(now: 10.151, speed: 1.1))
        var quiet = MotionHandoff(liftTime: 10)
        XCTAssertFalse(quiet.accepts(now: 10.04, speed: 0.01))
        XCTAssertFalse(quiet.accepts(now: 10.05, speed: 0.01))
        XCTAssertFalse(quiet.accepts(now: 10.061, speed: 0.2))
        XCTAssertFalse(quiet.accepts(now: 10.07, speed: 0.01))
        XCTAssertTrue(quiet.accepts(now: 10.08, speed: 0.01))
        XCTAssertTrue(quiet.accepts(now: 10.09, speed: 0.3))
    }

    func testFingerDragsCannotClickEvenWhenReturningToTheStart() {
        var finger = TouchpadContact(at: .zero, time: 1)
        XCTAssertNil(finger.move(to: CGPoint(x: 1, y: -1), time: 1.02))
        XCTAssertTrue(finger.isTap(at: CGPoint(x: 2, y: 0), time: 1.1))
        XCTAssertFalse(finger.isTap(at: .zero, time: 1.5))
        let first = finger.move(to: CGPoint(x: 5, y: 0), time: 1.04)
        XCTAssertEqual(first?.dx, 2.5)
        XCTAssertFalse(finger.isTap(at: CGPoint(x: 5, y: 0), time: 1.06))
        XCTAssertEqual(finger.move(to: .zero, time: 1.08)?.dx, -5)
        XCTAssertFalse(finger.isTap(at: .zero, time: 1.1))
    }

    func testCurvedThumbStrokesAndSmallCorrections() {
        for hz in [60, 120] {
            for sign in [-1.0, 1.0] {
                for (arc, offset) in [(9.0, 5.0), (0.063 * 180, 0.04 * 180)] {
                    var pad = TouchpadMath()
                    let n = hz / 2
                    var x = 0, y = 0, peak = 0
                    var px = 0.0, py = 0.0
                    for frame in 1...n {
                        let t = Double(frame) / Double(n)
                        let u = t * t * t * (10 + t * (-15 + 6 * t))
                        let nx = (180 * u * 3).rounded() / 3
                        let wobble = 0.36 * sin(9 * Double.pi * t)
                        let ny = sign * ((arc * sin(Double.pi * u) + offset * u + wobble) * 3).rounded() / 3
                        let step = pad.process(dx: nx - px, dy: ny - py, dt: 1 / Double(hz))
                        px = nx
                        py = ny
                        x += step.dx
                        y += step.dy
                        peak = max(peak, abs(y))
                    }
                    XCTAssertGreaterThan(x, 300)
                    XCTAssertLessThanOrEqual(peak, 12)
                    let turn = pad.process(dx: 0, dy: -2, dt: 0.016)
                    XCTAssertLessThan(turn.dy, 0)
                    XCTAssertEqual(turn.dx, 0)
                    let correction = pad.process(dx: 2, dy: 0, dt: 0.15)
                    XCTAssertGreaterThan(correction.dx, 0)
                    XCTAssertEqual(correction.dy, 0)
                }
            }
        }
    }

    func testShallowIntentionalDiagonalAndReversing() {
        var pad = TouchpadMath()
        for sign in [-1.0, 1.0] {
            var x = 0, y = 0
            for _ in 0..<40 {
                let d = pad.process(dx: 4 * sign, dy: 1.5, dt: 1.0 / 60)
                x += d.dx
                y += d.dy
            }
            XCTAssertEqual(Double(y) / Double(x), sign * 0.375, accuracy: 0.015)
        }
    }

    func testSlowFingerAdjustmentsSurviveTouchEventGaps() {
        var pad = TouchpadMath()
        let dx = (0..<30).reduce(0) { distance, _ in
            distance + pad.process(dx: 1.0 / 3.0, dy: 0, dt: 0.08).dx
        }
        XCTAssertEqual(dx, 17, accuracy: 1)
        pad.reset()
        XCTAssertEqual(pad.process(dx: 0.25, dy: 0, dt: 0.08).dx, 0)
    }

    func testWristTravelAndFastDiagonalAtSixtyUpdates() {
        var math = AirMouseMath()
        let flat = (0.0, 0.0, -1.0)
        let moves = (0..<60).map { _ in
            math.process(rotationRate: (0, 0, -0.3), gravity: flat, interval: 1.0 / 60).dx
        }
        XCTAssertTrue((425...445).contains(moves.reduce(0, +)))
        XCTAssertLessThanOrEqual((moves.max() ?? 0) - (moves.min() ?? 0), 1)
        let fast = math.process(rotationRate: (-4, 0, -8), gravity: flat, interval: 1.0 / 60)
        XCTAssertEqual(Double(fast.dy) / Double(fast.dx), 0.5, accuracy: 0.015)
        XCTAssertLessThanOrEqual(fast.dx, 160)
        let stop = math.process(rotationRate: (0, 0, 0), gravity: flat)
        XCTAssertEqual(abs(stop.dx) + abs(stop.dy), 0)
    }

    func testLiveTextSendsOnlyTheDifference() {
        XCTAssertEqual(LiveTextEdit(from: "", to: "م").insert, "م")
        let typo = LiveTextEdit(from: "mashq", to: "masha")
        XCTAssertEqual(typo.keptCount, 4)
        XCTAssertEqual(typo.deleteCount, 1)
        XCTAssertEqual(typo.insert, "a")
        let erased = LiveTextEdit(from: "سورة", to: "سو")
        XCTAssertEqual(erased.deleteCount, 2)
        XCTAssertEqual(erased.insert, "")
        XCTAssertEqual(LiveTextEdit(from: "abc", to: "abc").deleteCount, 0)
    }

    func testYouTubeLiveTargetWaitsForACompleteLink() {
        XCTAssertNil(SSAPProtocol.youtubeLiveTarget(for: "  "))
        XCTAssertEqual(SSAPProtocol.youtubeLiveTarget(for: "m"), "q=m")
        XCTAssertNil(SSAPProtocol.youtubeLiveTarget(for: "https://youtu.be/dQw4w9"))
        XCTAssertEqual(SSAPProtocol.youtubeLiveTarget(for: "https://youtu.be/dQw4w9WgXcQ"), "v=dQw4w9WgXcQ")
    }

    func testWebOSHelloIdentifiesOnlyARealTV() {
        XCTAssertEqual(SSDPDiscovery.parseHello(#"{"type":"hello","payload":{"deviceOS":"webOS","deviceUUID":"u-1"}}"#), "u-1")
        XCTAssertNil(SSDPDiscovery.parseHello(#"{"type":"hello","payload":{"deviceOS":"linux","deviceUUID":"u-1"}}"#))
        XCTAssertNil(SSDPDiscovery.parseHello("Hello world"))
    }

    func testPortScanFindsOnlyTheOpenPortAndIsFast() async throws {
        let server = try MockWebOSTVServer()
        defer { server.stop() }
        let port = try await server.start()
        let started = Date()
        // 198.51.100.x is a reserved range where nobody ever answers, like empty home addresses.
        let hosts = ["127.0.0.1"] + (1...60).map { "198.51.100.\($0)" }
        let open = SSDPDiscovery.openPorts(on: hosts, ports: [UInt16(port)], timeoutMs: 700)
        XCTAssertEqual(open, ["127.0.0.1:\(port)"])
        XCTAssertLessThan(Date().timeIntervalSince(started), 1.5)
    }

    func testTVSavedByTheOldVersionStillLoads() throws {
        let old = #"{"id":"a","name":"LG TV","ip":"192.168.1.50","mac":"02:00:00:aa:bb:cc","port":3000,"clientKey":"k"}"#
        let tv = try JSONDecoder().decode(TVDevice.self, from: Data(old.utf8))
        XCTAssertEqual(tv.clientKey, "k")
        XCTAssertNil(tv.wiredMac)
    }

    @MainActor
    func testFreshInstallHasNoTVBuiltIn() {
        let suiteName = "lgremote.test.fresh.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let client = LGTVClient(defaults: defaults)
        XCTAssertFalse(client.currentTV.isSet)
        XCTAssertNil(client.currentTV.mac)
        XCTAssertNil(client.currentTV.clientKey)
    }

    @MainActor
    func testPairingSurvivesANewAddressAndARestart() {
        let suiteName = "lgremote.test.key.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let paired = TVDevice(id: "webos-u1", name: "TV", ip: "192.168.1.50", mac: nil, port: 3000, clientKey: "k1")
        LGTVClient(defaults: defaults).updateTV(paired, connectImmediately: false)

        // Found again by a scan at another address: no key in the scan result.
        let client = LGTVClient(defaults: defaults)
        XCTAssertEqual(client.currentTV.clientKey, "k1")
        client.updateTV(TVDevice(id: "webos-u1", name: "TV", ip: "192.168.1.88", mac: nil, port: 3000, clientKey: nil), connectImmediately: false)
        XCTAssertEqual(client.currentTV.clientKey, "k1")

        // Another TV in the same house never receives that key.
        client.updateTV(TVDevice(id: "webos-u2", name: "TV 2", ip: "192.168.1.50", mac: nil, port: 3000, clientKey: nil), connectImmediately: false)
        XCTAssertNil(client.currentTV.clientKey)
    }

    func testTVTellsItsOwnHardwareAddresses() {
        let both = #"{"type":"response","id":"n","payload":{"wiredInfo":{"macAddress":"02:00:00:00:00:01"},"wifiInfo":{"macAddress":"02:00:00:00:00:02"}}}"#
        XCTAssertEqual(SSAPProtocol.parseIncomingJSON(both), .hardwareAddresses(wired: "02:00:00:00:00:01", wifi: "02:00:00:00:00:02"))
        let wifiOnly = #"{"type":"response","id":"n","payload":{"wifiInfo":{"macAddress":"02:00:00:00:00:02"}}}"#
        XCTAssertEqual(SSAPProtocol.parseIncomingJSON(wifiOnly), .hardwareAddresses(wired: nil, wifi: "02:00:00:00:00:02"))
    }

    @MainActor
    func testReselectingSameTVKeepsWakeAddresses() {
        let suite = "lgremote.test.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let client = LGTVClient(defaults: defaults)
        let tv = TVDevice(id: "webos-one", name: "TV", ip: "192.168.1.50", mac: "02:00:00:00:00:01",
                          port: 3000, clientKey: "saved", wiredMac: "02:00:00:00:00:02")
        client.updateTV(tv, connectImmediately: false)
        var result = tv
        result.ip = "192.168.1.51"
        result.mac = nil
        result.wiredMac = nil
        result.clientKey = nil
        client.updateTV(result, connectImmediately: false)
        XCTAssertEqual(client.currentTV.mac, tv.mac)
        XCTAssertEqual(client.currentTV.wiredMac, tv.wiredMac)
        result.id = "webos-other"
        client.updateTV(result, connectImmediately: false)
        XCTAssertNil(client.currentTV.mac)
        XCTAssertNil(client.currentTV.wiredMac)
    }

    @MainActor
    func testReassignedAddressDoesNotReceivePairingKey() async throws {
        let server = MockWebOSTVServer()
        defer { server.stop() }
        let port = try await server.start()
        let suite = "lgremote.test.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let client = LGTVClient(defaults: defaults)
        defer { client.disconnect() }
        let saved = TVDevice(id: "webos-original", name: "TV", ip: "127.0.0.1", mac: nil,
                             port: port, clientKey: "private")
        client.connect(to: saved, usePlainWebSocket: true, allowPortFallback: false)
        let finished = await waitUntil(timeout: 3) { client.connectionState != .connecting }
        XCTAssertTrue(finished)
        XCTAssertFalse(server.sawRegistration)
        if case .error = client.connectionState {} else { XCTFail("Unexpected state: \(client.connectionState)") }
    }

    @MainActor
    func testFirstSearchRestartsAfterPermissionAndKeepsBothChoices() async {
        let suite = "lgremote.test.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var scans = 0
        let tvs = (1...2).map { TVDevice(id: "webos-\($0)", name: "TV", ip: "127.0.0.\($0)",
                                        mac: nil, port: 3000, clientKey: nil) }
        let client = LGTVClient(defaults: defaults) { _ in
            scans += 1
            return scans == 1 ? [] : tvs
        }
        client.connect()
        XCTAssertEqual(client.connectionState, .searching)
        let started = await waitUntil(timeout: 2) { scans == 1 }
        XCTAssertTrue(started)
        client.handleSceneActive()
        let chose = await waitUntil(timeout: 2) { client.firstSearchResults == tvs }
        XCTAssertTrue(chose)
        XCTAssertFalse(client.currentTV.isSet)
        client.handleSceneActive()
        XCTAssertEqual(client.firstSearchResults, tvs)
        XCTAssertEqual(scans, 2)
        client.disconnect()
    }

    @MainActor
    func testEmptySearchStopsAndCanRetry() async {
        let suite = "lgremote.test.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var scans = 0
        let client = LGTVClient(defaults: defaults) { _ in scans += 1; return [] }
        client.connect()
        let stopped = await waitUntil(timeout: 7) { client.lastError != nil }
        XCTAssertTrue(stopped)
        XCTAssertEqual(scans, 4)
        XCTAssertFalse(client.currentTV.isSet)
        client.connect()
        XCTAssertEqual(client.connectionState, .searching)
        client.disconnect()
    }

    @MainActor
    func testManualAddressLearnsIdentityBeforePairing() async throws {
        let server = MockWebOSTVServer()
        defer { server.stop() }
        let port = try await server.start()
        let suite = "lgremote.test.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let client = LGTVClient(defaults: defaults)
        defer { client.disconnect() }
        let tv = TVDevice(id: "manual-127.0.0.1", name: "TV", ip: "127.0.0.1", mac: nil, port: port, clientKey: nil)
        defaults.set("stale", forKey: tv.storageKey)
        client.connect(to: tv, usePlainWebSocket: true, allowPortFallback: false)
        let ready = await waitUntil(timeout: 3) { client.connectionState == .awaitingPIN }
        XCTAssertTrue(ready)
        XCTAssertEqual(client.currentTV.id, "webos-other")
        XCTAssertNil(client.currentTV.clientKey)
        client.submitPairingPIN("12345678")
        let paired = await waitUntil(timeout: 3) { client.connectionState.isConnected }
        XCTAssertTrue(paired)
        XCTAssertEqual(LGTVClient(defaults: defaults).currentTV.clientKey, "mock-key-123")
    }

    @MainActor
    func testUnverifiedAddressCannotRestoreAKey() throws {
        let suite = "lgremote.test.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let old = TVDevice(id: "uuid:old", name: "TV", ip: "127.0.0.1", mac: nil, port: 3000, clientKey: "old")
        defaults.set(try JSONEncoder().encode(old), forKey: "lgremote.savedTV")
        defaults.set("stale", forKey: old.storageKey)
        XCTAssertNil(LGTVClient(defaults: defaults).currentTV.clientKey)
    }

    // MARK: - Live Loopback WebSocket Integration Test

    @MainActor
    func testLiveLocalWebSocketHandshakeAndPointerCommands() async throws {
        let server = try MockWebOSTVServer()
        defer { server.stop() }
        let port = try await server.start()

        let suiteName = "lgremote.test.\(UUID().uuidString)"
        let testDefaults = UserDefaults(suiteName: suiteName)!
        defer { testDefaults.removePersistentDomain(forName: suiteName) }

        let client = LGTVClient(defaults: testDefaults)
        let mockTV = TVDevice(
            id: "mock-tv",
            name: "Mock LG TV",
            ip: "127.0.0.1",
            mac: nil,
            port: port,
            clientKey: nil
        )

        client.connect(to: mockTV, usePlainWebSocket: true, allowPortFallback: false)

        // Wait for PIN prompt, then submit PIN
        let sawPIN = await waitUntil(timeout: 5.0) {
            client.connectionState == .awaitingPIN
        }
        XCTAssertTrue(sawPIN, "Client should enter awaitingPIN state. State: \(client.connectionState)")
        client.submitPairingPIN("12345678")

        // Wait for connected state (goes through PIN -> registered -> pointer socket -> volume)
        let connected = await waitUntil(timeout: 5.0) {
            client.connectionState == .connected && client.volume == 24 && client.isMuted == false
        }
        XCTAssertTrue(connected, "Client should complete PIN pairing handshake and receive volume update. State: \(client.connectionState)")
        XCTAssertEqual(client.currentTV.clientKey, "mock-key-123")

        // Wait for both server and client pointer WebSocket to finish transitioning to ready
        let pointerReady = await waitUntil(timeout: 3.0) {
            server.hasPointerConnection && client.isPointerReady
        }
        XCTAssertTrue(pointerReady, "Pointer WebSocket should connect after getPointerInputSocket response")

        // Send pointer move, click, and button commands
        client.movePointer(dx: 7, dy: -4)
        client.clickPointer()
        client.pressButton(.home)

        let framesReceived = await waitUntil(timeout: 3.0) {
            server.receivedPointerFrames.contains("type:move\ndx:7\ndy:-4\ndown:0\n\n")
                && server.receivedPointerFrames.contains("type:click\n\n")
                && server.receivedPointerFrames.contains("type:button\nname:HOME\n\n")
        }
        XCTAssertTrue(framesReceived, "Mock TV should receive move, click, and HOME frames. Got: \(server.receivedPointerFrames)")

        client.disconnect()
        XCTAssertEqual(client.connectionState, .disconnected)
    }

    @MainActor
    func testFastTypingOnASlowTVEndsExactAndADropReconnects() async throws {
        let server = try MockWebOSTVServer()
        defer { server.stop() }
        let port = try await server.start()
        let suiteName = "lgremote.test.live.\(UUID().uuidString)"
        let testDefaults = UserDefaults(suiteName: suiteName)!
        defer { testDefaults.removePersistentDomain(forName: suiteName) }

        let client = LGTVClient(defaults: testDefaults)
        client.connect(
            to: TVDevice(id: "mock-live", name: "Mock", ip: "127.0.0.1", mac: nil, port: port, clientKey: nil),
            usePlainWebSocket: true,
            allowPortFallback: false
        )
        _ = await waitUntil(timeout: 5) { client.connectionState == .awaitingPIN }
        client.submitPairingPIN("12345678")
        let ready = await waitUntil(timeout: 5) { client.textTarget == .tvTextBox }
        XCTAssertTrue(ready, "Keyboard focus from the TV should make the text box the target")

        // Typed every 40 ms while the mock TV needs 150 ms per answer, with a typo fixed on the way.
        client.beginLiveText()
        for step in ["س", "سو", "سور", "سورس", "سور", "سورة", "سورة ا", "سورة ال", "سورة الك", "سورة الكهف"] {
            client.updateLiveText(step)
            try await Task.sleep(for: .milliseconds(40))
        }
        await client.submitLiveText()
        let exact = await waitUntil(timeout: 5) { server.textBox == "سورة الكهف" && server.enterCount == 1 }
        XCTAssertTrue(exact, "TV shows '\(server.textBox)', enter pressed \(server.enterCount) times")

        server.dropConnections()
        _ = await waitUntil(timeout: 3) { client.connectionState != .connected }
        let back = await waitUntil(timeout: 6) { client.connectionState == .awaitingPIN || client.connectionState == .connected }
        XCTAssertTrue(back, "The app must come back by itself after a drop. State: \(client.connectionState)")
        client.disconnect()
    }

    @MainActor
    func testWebOS4ReturnValueTrueTriggersPINState() async throws {
        let server = try MockWebOSTVServer(omitPairingTypeOnRegister: true)
        defer { server.stop() }
        let port = try await server.start()

        let suiteName = "lgremote.test.webos4.\(UUID().uuidString)"
        let testDefaults = UserDefaults(suiteName: suiteName)!
        defer { testDefaults.removePersistentDomain(forName: suiteName) }

        let client = LGTVClient(defaults: testDefaults)
        let mockTV = TVDevice(
            id: "mock-tv-4",
            name: "Mock webOS 4 TV",
            ip: "127.0.0.1",
            mac: nil,
            port: port,
            clientKey: nil
        )

        client.connect(to: mockTV, usePlainWebSocket: true, allowPortFallback: false)

        let sawPIN = await waitUntil(timeout: 5.0) {
            client.connectionState == .awaitingPIN
        }
        XCTAssertTrue(sawPIN, "webOS 4.x returnValue:true response must enter awaitingPIN state. Got: \(client.connectionState)")

        client.submitPairingPIN("12345678")

        let connected = await waitUntil(timeout: 5.0) {
            client.connectionState == .connected
        }
        XCTAssertTrue(connected, "Client should complete pairing after submitting PIN")
        XCTAssertEqual(client.currentTV.clientKey, "mock-key-123")
        client.disconnect()
    }

    @MainActor
    private func waitUntil(timeout: TimeInterval, condition: @escaping () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(40))
        }
        return condition()
    }
}

// MARK: - Minimal RFC 6455 Mock LG webOS Server on 127.0.0.1

private final class MockWebOSTVServer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "mock.webos.server")
    private var listener: NWListener?
    private var port: Int = 0
    private var connections: [NWConnection] = []
    private let lock = NSLock()
    private let omitPairingTypeOnRegister: Bool

    private(set) var hasPointerConnection: Bool = false
    private(set) var receivedPointerFrames: [String] = []
    private(set) var textBox = ""
    private(set) var enterCount = 0
    private var registrations = 0
    var sawRegistration: Bool { queue.sync { registrations > 0 } }

    func dropConnections() {
        lock.lock()
        let active = connections
        connections.removeAll()
        lock.unlock()
        for c in active { c.cancel() }
    }

    init(omitPairingTypeOnRegister: Bool = false) {
        self.omitPairingTypeOnRegister = omitPairingTypeOnRegister
    }

    func start() async throws -> Int {
        let params = NWParameters.tcp
        let listener = try NWListener(using: params, on: .any)
        self.listener = listener

        return try await withCheckedThrowingContinuation { continuation in
            var resumed = false
            listener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    if !resumed, let assignedPort = listener.port?.rawValue {
                        resumed = true
                        self.port = Int(assignedPort)
                        continuation.resume(returning: Int(assignedPort))
                    }
                case .failed(let error):
                    if !resumed {
                        resumed = true
                        continuation.resume(throwing: error)
                    }
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] conn in
                self?.handleNewConnection(conn)
            }
            listener.start(queue: queue)
        }
    }

    func stop() {
        listener?.cancel()
        lock.lock()
        let active = connections
        connections.removeAll()
        lock.unlock()
        for c in active { c.cancel() }
    }

    private func handleNewConnection(_ conn: NWConnection) {
        lock.lock()
        connections.append(conn)
        lock.unlock()

        conn.start(queue: queue)
        readHTTPUpgrade(conn: conn, buffer: Data())
    }

    private func readHTTPUpgrade(conn: NWConnection, buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if error != nil || (isComplete && (data == nil || data!.isEmpty)) {
                conn.cancel()
                return
            }
            var acc = buffer
            if let data { acc.append(data) }
            guard let raw = String(data: acc, encoding: .utf8),
                  let headerEnd = raw.range(of: "\r\n\r\n") else {
                self.readHTTPUpgrade(conn: conn, buffer: acc)
                return
            }

            let headerPart = String(raw[..<headerEnd.lowerBound])
            let isPointerPath = headerPart.contains("GET /pointer")
            var wsKey = ""
            for line in headerPart.components(separatedBy: "\r\n") {
                if line.lowercased().hasPrefix("sec-websocket-key:") {
                    wsKey = line.dropFirst("sec-websocket-key:".count).trimmingCharacters(in: .whitespaces)
                }
            }

            let acceptInput = wsKey + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
            let hash = Insecure.SHA1.hash(data: Data(acceptInput.utf8))
            let accept = Data(hash).base64EncodedString()

            let response = [
                "HTTP/1.1 101 Switching Protocols",
                "Upgrade: websocket",
                "Connection: Upgrade",
                "Sec-WebSocket-Accept: \(accept)",
                "",
                ""
            ].joined(separator: "\r\n")

            conn.send(content: Data(response.utf8), completion: .contentProcessed { _ in
                if isPointerPath {
                    self.lock.lock()
                    self.hasPointerConnection = true
                    self.lock.unlock()
                }
                self.readWSFrames(conn: conn, isPointer: isPointerPath, buffer: Data())
            })
        }
    }

    private func readWSFrames(conn: NWConnection, isPointer: Bool, buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if error != nil || (isComplete && (data == nil || data!.isEmpty)) {
                return
            }
            var acc = buffer
            if let data { acc.append(data) }

            while let (text, consumed, opcode) = self.decodeClientFrame(from: acc) {
                acc.removeFirst(consumed)
                if opcode == 0x8 {
                    conn.cancel()
                    return
                }
                if opcode == 0x1 {
                    if isPointer {
                        self.lock.lock()
                        self.receivedPointerFrames.append(text)
                        self.lock.unlock()
                    } else {
                        self.handleMainJSON(conn: conn, text: text)
                    }
                }
            }

            self.readWSFrames(conn: conn, isPointer: isPointer, buffer: acc)
        }
    }

    private func handleMainJSON(conn: NWConnection, text: String) {
        guard let data = text.data(using: .utf8),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return
        }
        let type = json["type"] as? String ?? ""
        let id = json["id"] as? String ?? "r1"
        let uri = json["uri"] as? String ?? ""

        if type == "hello" {
            sendTextFrame(conn: conn, text: #"{"type":"hello","id":"hello","payload":{"deviceOS":"webOS","deviceUUID":"other"}}"#)
        } else if type == "register" {
            registrations += 1
            if omitPairingTypeOnRegister {
                sendTextFrame(conn: conn, text: #"{"type":"response","id":"\#(id)","payload":{"returnValue":true}}"#)
            } else {
                sendTextFrame(conn: conn, text: #"{"type":"response","id":"\#(id)","payload":{"pairingType":"PIN"}}"#)
            }
        } else if uri.contains("pairing/setPin") {
            let payload = json["payload"] as? [String: Any]
            if (payload?["pin"] as? String) == "12345678" {
                sendTextFrame(conn: conn, text: #"{"type":"registered","id":"\#(id)","payload":{"client-key":"mock-key-123"}}"#)
            } else {
                sendTextFrame(conn: conn, text: #"{"type":"error","id":"\#(id)","error":"Invalid PIN"}"#)
            }
        } else if uri.contains("getPointerInputSocket") {
            let wsURL = "ws://127.0.0.1:\(port)/pointer"
            sendTextFrame(conn: conn, text: #"{"type":"response","id":"\#(id)","payload":{"socketPath":"\#(wsURL)"}}"#)
        } else if uri.contains("registerRemoteKeyboard") {
            sendTextFrame(conn: conn, text: #"{"type":"response","id":"\#(id)","payload":{"currentWidget":{"focus":true}}}"#)
        } else if uri.contains("service.ime") {
            // Behaves like the TV: applies the edit, then answers late.
            let payload = json["payload"] as? [String: Any]
            if uri.contains("insertText") { textBox += payload?["text"] as? String ?? "" }
            if uri.contains("deleteCharacters") { textBox = String(textBox.dropLast(payload?["count"] as? Int ?? 0)) }
            if uri.contains("sendEnterKey") { enterCount += 1 }
            queue.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                self?.sendTextFrame(conn: conn, text: #"{"type":"response","id":"\#(id)","payload":{"returnValue":true}}"#)
            }
        } else if uri.contains("getVolume") {
            sendTextFrame(conn: conn, text: #"{"type":"response","id":"\#(id)","payload":{"volumeStatus":{"volume":24,"muteStatus":false}}}"#)
        }
    }

    private func sendTextFrame(conn: NWConnection, text: String) {
        let payload = Array(text.utf8)
        var frame: [UInt8] = [0x81]
        if payload.count < 126 {
            frame.append(UInt8(payload.count))
        } else {
            frame.append(126)
            frame.append(UInt8((payload.count >> 8) & 0xFF))
            frame.append(UInt8(payload.count & 0xFF))
        }
        frame.append(contentsOf: payload)
        conn.send(content: Data(frame), completion: .contentProcessed { _ in })
    }

    private func decodeClientFrame(from data: Data) -> (String, Int, UInt8)? {
        let bytes = Array(data)
        guard bytes.count >= 2 else { return nil }
        let opcode = bytes[0] & 0x0F
        let masked = (bytes[1] & 0x80) != 0
        var length = Int(bytes[1] & 0x7F)
        var offset = 2

        if length == 126 {
            guard bytes.count >= 4 else { return nil }
            length = (Int(bytes[2]) << 8) | Int(bytes[3])
            offset = 4
        } else if length == 127 {
            guard bytes.count >= 10 else { return nil }
            length = 0
            for i in 2..<10 {
                length = (length << 8) | Int(bytes[i])
            }
            offset = 10
        }

        let maskLen = masked ? 4 : 0
        guard bytes.count >= offset + maskLen + length else { return nil }

        var payload = [UInt8](repeating: 0, count: length)
        if masked {
            let mask = Array(bytes[offset..<(offset + 4)])
            offset += 4
            for i in 0..<length {
                payload[i] = bytes[offset + i] ^ mask[i % 4]
            }
        } else {
            payload = Array(bytes[offset..<(offset + length)])
        }

        let totalConsumed = offset + length
        let text = String(bytes: payload, encoding: .utf8) ?? ""
        return (text, totalConsumed, opcode)
    }
}
