import SwiftUI

extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let red = Double((hex >> 16) & 0xFF) / 255.0
        let green = Double((hex >> 8) & 0xFF) / 255.0
        let blue = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }
}

enum Theme {
    static let bgCanvas = Color(hex: 0x0E1117)
    static let surfaceElevated = Color(hex: 0x181C24)
    static let buttonFill = Color(hex: 0x222834)
    static let buttonPressed = Color(hex: 0x2E3646)
    static let strokeSubtle = Color.white.opacity(0.08)
    static let strokeHighlight = Color.white.opacity(0.14)

    static let accentCyan = Color(hex: 0x38BDF8)
    static let accentEmerald = Color(hex: 0x10B981)
    static let accentAmber = Color(hex: 0xF59E0B)
    static let accentPower = Color(hex: 0xE11D48)

    static let textPrimary = Color(hex: 0xF8FAFC)
    static let textSecondary = Color(hex: 0x94A3B8)
}

extension View {
    /// Apply inside the button label so the space around the text is tappable too.
    func remoteTapTarget() -> some View {
        frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
    }
}

struct HardwareButtonStyle: ButtonStyle {
    var cornerRadius: CGFloat = 16
    var fillColor: Color = Theme.buttonFill
    var pressedColor: Color = Theme.buttonPressed
    var haptic: Bool = true
    var isCircular: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                Group {
                    if isCircular {
                        Circle()
                            .fill(configuration.isPressed ? pressedColor : fillColor)
                            .overlay(
                                Circle()
                                    .strokeBorder(
                                        LinearGradient(
                                            colors: [Theme.strokeHighlight, Color.clear],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        ),
                                        lineWidth: 1
                                    )
                            )
                    } else {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(configuration.isPressed ? pressedColor : fillColor)
                            .overlay(
                                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                    .strokeBorder(
                                        LinearGradient(
                                            colors: [Theme.strokeHighlight, Theme.strokeSubtle.opacity(0.4)],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        ),
                                        lineWidth: 1
                                    )
                            )
                    }
                }
            )
            .scaleEffect(configuration.isPressed ? 0.95 : 1.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.7), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed && haptic {
                    Haptics.tap()
                }
            }
    }
}
