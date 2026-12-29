import Foundation

enum SSAPEvent: Equatable {
    case pinPrompt
    case pairingPrompt
    case registered(clientKey: String)
    case pointerSocket(url: String)
    case volumeUpdate(level: Int, muted: Bool)
    case appsList([TVAppItem])
    case inputsList([TVInputItem])
    case keyboardFocus(Bool)
    case foregroundApp(appId: String)
    case hardwareAddresses(wired: String?, wifi: String?)
    case powerOffAck
    case responseOK(id: String)
    case error(id: String?, message: String)
    case ignored
}

enum SSAPProtocol {
    static let youtubeAppID = "youtube.leanback.v4"

    /// Must match, in this exact order, the block LG signed (`canonicalSignature`). Any change here
    /// makes the TV ignore the signature and answer "401 insufficient permissions" to app launches.
    static let signedPermissions: [String] = [
        "TEST_SECURE",
        "CONTROL_INPUT_TEXT",
        "CONTROL_MOUSE_AND_KEYBOARD",
        "READ_INSTALLED_APPS",
        "READ_LGE_SDX",
        "READ_NOTIFICATIONS",
        "SEARCH",
        "WRITE_SETTINGS",
        "WRITE_NOTIFICATION_ALERT",
        "CONTROL_POWER",
        "READ_CURRENT_CHANNEL",
        "READ_RUNNING_APPS",
        "READ_UPDATE_INFO",
        "UPDATE_FROM_REMOTE_APP",
        "READ_LGE_TV_INPUT_EVENTS",
        "READ_TV_CURRENT_TIME"
    ]

    static let manifestPermissions: [String] = [
        "LAUNCH",
        "LAUNCH_WEBAPP",
        "APP_TO_APP",
        "CLOSE",
        "TEST_OPEN",
        "TEST_PROTECTED",
        "CONTROL_AUDIO",
        "CONTROL_DISPLAY",
        "CONTROL_INPUT_JOYSTICK",
        "CONTROL_INPUT_MEDIA_RECORDING",
        "CONTROL_INPUT_MEDIA_PLAYBACK",
        "CONTROL_INPUT_TV",
        "CONTROL_POWER",
        "READ_APP_STATUS",
        "READ_CURRENT_CHANNEL",
        "READ_INPUT_DEVICE_LIST",
        "READ_NETWORK_STATE",
        "READ_RUNNING_APPS",
        "READ_TV_CHANNEL_LIST",
        "WRITE_NOTIFICATION_TOAST",
        "READ_POWER_STATE",
        "READ_COUNTRY_INFO",
        "READ_SETTINGS",
        "CONTROL_TV_SCREEN",
        "CONTROL_TV_STANBY",
        "CONTROL_FAVORITE_GROUP",
        "CONTROL_USER_INFO",
        "CHECK_BLUETOOTH_DEVICE",
        "CONTROL_BLUETOOTH",
        "CONTROL_TIMER_INFO",
        "STB_INTERNAL_CONNECTION",
        "CONTROL_RECORDING",
        "READ_RECORDING_STATE",
        "WRITE_RECORDING_LIST",
        "READ_RECORDING_LIST",
        "READ_RECORDING_SCHEDULE",
        "WRITE_RECORDING_SCHEDULE",
        "READ_STORAGE_DEVICE_LIST",
        "READ_TV_PROGRAM_INFO",
        "CONTROL_BOX_CHANNEL",
        "READ_TV_ACR_AUTH_TOKEN",
        "READ_TV_CONTENT_STATE",
        "READ_TV_CURRENT_TIME",
        "ADD_LAUNCHER_CHANNEL",
        "SET_CHANNEL_SKIP",
        "RELEASE_CHANNEL_SKIP",
        "CONTROL_CHANNEL_BLOCK",
        "DELETE_SELECT_CHANNEL",
        "CONTROL_CHANNEL_GROUP",
        "SCAN_TV_CHANNELS",
        "CONTROL_TV_POWER",
        "CONTROL_WOL"
    ]

    static let canonicalSignature = "eyJhbGdvcml0aG0iOiJSU0EtU0hBMjU2Iiwia2V5SWQiOiJ0ZXN0LXNpZ25pbmctY2VydCIsInNpZ25hdHVyZVZlcnNpb24iOjF9.hrVRgjCwXVvE2OOSpDZ58hR+59aFNwYDyjQgKk3auukd7pcegmE2CzPCa0bJ0ZsRAcKkCTJrWo5iDzNhMBWRyaMOv5zWSrthlf7G128qvIlpMT0YNY+n/FaOHE73uLrS/g7swl3/qH/BGFG2Hu4RlL48eb3lLKqTt2xKHdCs6Cd4RMfJPYnzgvI4BNrFUKsjkcu+WD4OO2A27Pq1n50cMchmcaXadJhGrOqH5YmHdOCj5NSHzJYrsW0HPlpuAx/ECMeIZYDh6RMqaFM2DXzdKX9NmmyqzJ3o/0lkk/N97gfVRLW5hA29yeAwaCViZNCP8iC9aO0q9fQojoa7NQnAtw=="

    static func registerPayload(clientKey: String?, pairingType: String = "PIN") -> [String: Any] {
        var payload: [String: Any] = [
            "forcePairing": false,
            "pairingType": pairingType,
            "manifest": [
                "manifestVersion": 1,
                "appVersion": "1.1",
                "signed": [
                    "created": "20140509",
                    "appId": "com.lge.test",
                    "vendorId": "com.lge",
                    "localizedAppNames": [
                        "": "LG Remote App",
                        "ko-KR": "리모컨 앱",
                        "zxx-XX": "ЛГ Rэмotэ AПП"
                    ],
                    "localizedVendorNames": [
                        "": "LG Electronics"
                    ],
                    "permissions": signedPermissions,
                    "serial": "2f930e2d2cfe083771f68e4fe7bb07"
                ],
                "permissions": manifestPermissions,
                "signatures": [
                    [
                        "signatureVersion": 1,
                        "signature": canonicalSignature
                    ]
                ]
            ]
        ]
        if let key = clientKey, !key.isEmpty {
            payload["client-key"] = key
        }
        return payload
    }

    static func registerMessage(id: String, clientKey: String?, pairingType: String = "PIN") -> String {
        let message: [String: Any] = [
            "type": "register",
            "id": id,
            "payload": registerPayload(clientKey: clientKey, pairingType: pairingType)
        ]
        return encodeJSON(message)
    }

    static func setPinMessage(id: String, pin: String) -> String {
        requestMessage(id: id, uri: "ssap://pairing/setPin", payload: ["pin": pin])
    }

    static func youtubeContentTarget(for input: String) -> String {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        if let videoID = extractYouTubeVideoID(from: trimmed) {
            return "v=\(videoID)"
        }

        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+#?")
        let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: allowed) ?? trimmed
        return "q=\(encoded)"
    }

    /// What to show in YouTube while the user is still typing. Nil when there is nothing useful to
    /// send yet: empty text, or a YouTube link whose 11 character video id is not complete.
    static func youtubeLiveTarget(for input: String) -> String? {
        let target = youtubeContentTarget(for: input)
        guard !target.isEmpty else { return nil }
        let lower = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let isLink = lower.hasPrefix("http") && lower.contains(":") || lower.contains("youtu.be") || lower.contains("youtube.com")
        if isLink {
            return target.hasPrefix("v=") && target.count == 13 ? target : nil
        }
        return target
    }

    private static func extractYouTubeVideoID(from input: String) -> String? {
        let normalized = input.hasPrefix("http://") || input.hasPrefix("https://")
            ? input
            : "https://\(input)"
        guard let url = URL(string: normalized),
              let host = url.host?.lowercased(),
              host.contains("youtube.com") || host.contains("youtu.be") else {
            return nil
        }

        if host.contains("youtu.be") {
            let id = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            return id.isEmpty ? nil : id.components(separatedBy: "/").first
        }

        if let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let v = components.queryItems?.first(where: { $0.name == "v" })?.value,
           !v.isEmpty {
            return v
        }

        let pathParts = url.path.split(separator: "/").map(String.init)
        if pathParts.count >= 2 && (pathParts[0] == "shorts" || pathParts[0] == "embed" || pathParts[0] == "live") {
            return pathParts[1]
        }

        return nil
    }

    static func requestMessage(id: String, uri: String, payload: [String: Any]? = nil) -> String {
        var message: [String: Any] = [
            "type": "request",
            "id": id,
            "uri": uri
        ]
        if let payload {
            message["payload"] = payload
        }
        return encodeJSON(message)
    }

    static func subscribeMessage(id: String, uri: String) -> String {
        let message: [String: Any] = [
            "type": "subscribe",
            "id": id,
            "uri": uri
        ]
        return encodeJSON(message)
    }

    // MARK: Pointer Input Socket Frames

    static func pointerMove(dx: Int, dy: Int, down: Bool = false) -> String {
        "type:move\ndx:\(dx)\ndy:\(dy)\ndown:\(down ? 1 : 0)\n\n"
    }

    static func pointerClick() -> String {
        "type:click\n\n"
    }

    static func pointerScroll(dx: Int, dy: Int) -> String {
        "type:scroll\ndx:\(dx)\ndy:\(dy)\n\n"
    }

    static func pointerButton(_ button: TVButton) -> String {
        "type:button\nname:\(button.rawValue)\n\n"
    }

    // MARK: Parsing

    static func parseIncomingJSON(_ text: String, requestURIByID: [String: String] = [:]) -> SSAPEvent {
        guard let data = text.data(using: .utf8),
              let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return .ignored
        }

        let type = (dict["type"] as? String ?? "").lowercased()
        let id = dict["id"] as? String
        let payload = dict["payload"] as? [String: Any] ?? [:]

        if type == "error" {
            let errText = (dict["error"] as? String)
                ?? (payload["errorText"] as? String)
                ?? "TV rejected the request"
            return .error(id: id, message: errText)
        }

        if type == "registered" {
            if let key = payload["client-key"] as? String, !key.isEmpty {
                return .registered(clientKey: key)
            }
            return .ignored
        }

        if type == "response" {
            if let pairingType = payload["pairingType"] as? String {
                let upper = pairingType.uppercased()
                if upper == "PIN" {
                    return .pinPrompt
                }
                if upper == "PROMPT" {
                    return .pairingPrompt
                }
            }

            if let socketPath = payload["socketPath"] as? String, !socketPath.isEmpty {
                return .pointerSocket(url: socketPath)
            }

            if let volume = extractVolume(from: payload) {
                return .volumeUpdate(level: volume.level, muted: volume.muted)
            }

            if let launchPoints = payload["launchPoints"] as? [[String: Any]] {
                let items = parseLaunchPoints(launchPoints)
                if !items.isEmpty {
                    return .appsList(items)
                }
            }

            if let devices = payload["devices"] as? [[String: Any]] {
                let items = parseInputDevices(devices)
                if !items.isEmpty {
                    return .inputsList(items)
                }
            }

            let wired = hardwareAddress(in: payload["wiredInfo"])
            let wifi = hardwareAddress(in: payload["wifiInfo"])
            if wired != nil || wifi != nil {
                return .hardwareAddresses(wired: wired, wifi: wifi)
            }

            if let currentWidget = payload["currentWidget"] as? [String: Any],
               let focus = currentWidget["focus"] as? Bool {
                return .keyboardFocus(focus)
            }

            if let focus = payload["focusChanged"] as? Bool {
                return .keyboardFocus(focus)
            }

            if let appId = payload["appId"] as? String, !appId.isEmpty {
                let isForegroundReq = id.flatMap { requestURIByID[$0]?.contains("getForegroundAppInfo") } ?? false
                if isForegroundReq || payload["windowId"] != nil || payload["processId"] != nil {
                    return .foregroundApp(appId: appId)
                }
            }

            if let id, let uri = requestURIByID[id], uri.contains("turnOff") {
                return .powerOffAck
            }

            if let id {
                return .responseOK(id: id)
            }
        }

        return .ignored
    }

    private static func hardwareAddress(in info: Any?) -> String? {
        guard let mac = (info as? [String: Any])?["macAddress"] as? String, !mac.isEmpty else { return nil }
        return mac
    }

    private static func extractVolume(from payload: [String: Any]) -> (level: Int, muted: Bool)? {
        let volStatus = (payload["volumeStatus"] as? [String: Any]) ?? payload
        var level: Int?
        if let v = volStatus["volume"] as? Int {
            level = v
        } else if let v = volStatus["volume"] as? Double {
            level = Int(v.rounded())
        }
        guard let finalLevel = level, finalLevel >= 0 else { return nil }
        let muted = (volStatus["muteStatus"] as? Bool)
            ?? (volStatus["muted"] as? Bool)
            ?? false
        return (finalLevel, muted)
    }

    private static func parseLaunchPoints(_ list: [[String: Any]]) -> [TVAppItem] {
        var result: [TVAppItem] = []
        var seen = Set<String>()
        for entry in list {
            guard let id = entry["id"] as? String, !id.isEmpty, !seen.contains(id) else { continue }
            if let systemApp = entry["systemApp"] as? Bool, systemApp, id.contains("tv.input") {
                continue
            }
            let title = (entry["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !title.isEmpty else { continue }
            seen.insert(id)
            let style = TVAppItem.style(for: id, title: title)
            result.append(TVAppItem(id: id, title: title, systemIcon: style.icon, accentHex: style.accentHex))
        }
        return result
    }

    private static func parseInputDevices(_ list: [[String: Any]]) -> [TVInputItem] {
        var items: [TVInputItem] = []
        for entry in list {
            guard let id = entry["id"] as? String, !id.isEmpty else { continue }
            let rawLabel = (entry["label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let label = (rawLabel?.isEmpty == false) ? rawLabel! : id.replacingOccurrences(of: "_", with: " ")
            let connected = (entry["connected"] as? Bool) ?? false
            items.append(TVInputItem(id: id, label: label, connected: connected))
        }
        return items
    }

    private static func encodeJSON(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]),
              let str = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return str
    }
}
