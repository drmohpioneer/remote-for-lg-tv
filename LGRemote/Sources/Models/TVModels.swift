import Foundation

struct TVDevice: Identifiable, Codable, Equatable, Hashable {
    var id: String
    var name: String
    var ip: String
    var mac: String?
    var port: Int
    var clientKey: String?
    /// The TV's cable port has its own hardware address; needed to wake it when it runs on a cable.
    var wiredMac: String? = nil

    /// Before the first search: no TV chosen yet.
    static let none = TVDevice(id: "none", name: "Find your TV", ip: "", mac: nil, port: 3000, clientKey: nil)

    var isSet: Bool { !ip.isEmpty }

    /// The TV introduced itself with its own permanent identity.
    var hasPermanentID: Bool { id.hasPrefix("webos-") }

    var storageKey: String {
        // The identity survives a new network address, so the pairing does too.
        if hasPermanentID { return "lgremote.key.\(id)" }
        let normalizedMAC = (mac ?? "").lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if !normalizedMAC.isEmpty {
            return "lgremote.key.\(normalizedMAC)"
        }
        return "lgremote.key.\(ip.trimmingCharacters(in: .whitespacesAndNewlines))"
    }
}

enum ConnectionState: Equatable {
    case disconnected
    case searching
    case connecting
    case awaitingPIN
    case awaitingPairing
    case connected
    case error(String)

    var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    var statusLabel: String {
        switch self {
        case .disconnected: return "Offline"
        case .searching: return "Searching your Wi-Fi"
        case .connecting: return "Connecting"
        case .awaitingPIN: return "Enter TV PIN"
        case .awaitingPairing: return "Pair on TV"
        case .connected: return "Connected"
        case .error: return "Offline"
        }
    }
}

enum LiveTextTarget: Equatable {
    case youtube
    case tvTextBox
    case none
}

/// The smallest change that turns the text already on the TV into the text on the phone.
struct LiveTextEdit: Equatable {
    let keptCount: Int
    let deleteCount: Int
    let insert: String

    init(from old: String, to new: String) {
        let common = zip(old, new).prefix { $0 == $1 }.count
        keptCount = common
        deleteCount = old.dropFirst(common).unicodeScalars.count
        insert = String(new.dropFirst(common))
    }
}

enum RemoteMode: String, CaseIterable, Identifiable {
    case pointer
    case classic

    var id: String { rawValue }

    var title: String {
        switch self {
        case .pointer: return "Pointer"
        case .classic: return "Remote"
        }
    }

    var symbol: String {
        switch self {
        case .pointer: return "cursorarrow.motionlines"
        case .classic: return "tv.and.mediabox"
        }
    }
}

enum TVButton: String, CaseIterable {
    case home = "HOME"
    case back = "BACK"
    case up = "UP"
    case down = "DOWN"
    case left = "LEFT"
    case right = "RIGHT"
    case enter = "ENTER"
    case exit = "EXIT"
    case menu = "MENU"
    case info = "INFO"
    case volumeUp = "VOLUMEUP"
    case volumeDown = "VOLUMEDOWN"
    case mute = "MUTE"
    case channelUp = "CHANNELUP"
    case channelDown = "CHANNELDOWN"
    case play = "PLAY"
    case pause = "PAUSE"
    case stop = "STOP"
    case rewind = "REWIND"
    case fastForward = "FASTFORWARD"
    case guide = "GUIDE"
    case list = "LIST"
    case num0 = "0"
    case num1 = "1"
    case num2 = "2"
    case num3 = "3"
    case num4 = "4"
    case num5 = "5"
    case num6 = "6"
    case num7 = "7"
    case num8 = "8"
    case num9 = "9"
    case red = "RED"
    case green = "GREEN"
    case yellow = "YELLOW"
    case blue = "BLUE"
}

struct TVAppItem: Identifiable, Equatable, Hashable {
    var id: String
    var title: String
    var systemIcon: String
    var accentHex: UInt32

    static let fallbackApps: [TVAppItem] = [
        TVAppItem(id: "youtube.leanback.v4", title: "YouTube", systemIcon: "play.rectangle.fill", accentHex: 0xEF4444),
        TVAppItem(id: "netflix", title: "Netflix", systemIcon: "film.fill", accentHex: 0xE11D48),
        TVAppItem(id: "amazon", title: "Prime Video", systemIcon: "tv.fill", accentHex: 0x0EA5E9),
        TVAppItem(id: "com.mbc.shahid", title: "Shahid", systemIcon: "sparkles.tv.fill", accentHex: 0x10B981),
        TVAppItem(id: "com.apple.appletv", title: "Apple TV", systemIcon: "appletv.fill", accentHex: 0xE2E8F0),
        TVAppItem(id: "com.disney.disneyplus-prod", title: "Disney+", systemIcon: "star.circle.fill", accentHex: 0x6366F1),
        TVAppItem(id: "com.webos.app.browser", title: "Browser", systemIcon: "globe", accentHex: 0x38BDF8),
        TVAppItem(id: "com.palm.app.settings", title: "Settings", systemIcon: "gearshape.fill", accentHex: 0x94A3B8)
    ]

    static func style(for id: String, title: String) -> (icon: String, accentHex: UInt32) {
        let key = (id + " " + title).lowercased()
        if key.contains("youtube") { return ("play.rectangle.fill", 0xEF4444) }
        if key.contains("netflix") { return ("film.fill", 0xE11D48) }
        if key.contains("prime") || key.contains("amazon") { return ("tv.fill", 0x0EA5E9) }
        if key.contains("shahid") { return ("sparkles.tv.fill", 0x10B981) }
        if key.contains("apple tv") || key.contains("appletv") { return ("appletv.fill", 0xE2E8F0) }
        if key.contains("disney") { return ("star.circle.fill", 0x6366F1) }
        if key.contains("browser") { return ("globe", 0x38BDF8) }
        if key.contains("setting") { return ("gearshape.fill", 0x94A3B8) }
        if key.contains("spotify") || key.contains("music") { return ("music.note", 0x22C55E) }
        if key.contains("plex") || key.contains("media") || key.contains("photo") { return ("play.square.stack.fill", 0xF59E0B) }
        if key.contains("osn") || key.contains("watchit") || key.contains("starz") { return ("tv.circle.fill", 0xF97316) }
        return ("app.fill", 0x38BDF8)
    }
}

struct TVInputItem: Identifiable, Equatable, Hashable {
    var id: String
    var label: String
    var connected: Bool

    static let fallbackInputs: [TVInputItem] = [
        TVInputItem(id: "HDMI_1", label: "HDMI 1", connected: false),
        TVInputItem(id: "HDMI_2", label: "HDMI 2", connected: false),
        TVInputItem(id: "HDMI_3", label: "HDMI 3", connected: false),
        TVInputItem(id: "HDMI_4", label: "HDMI 4", connected: false)
    ]
}
