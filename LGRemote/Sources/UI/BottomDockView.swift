import SwiftUI

struct BottomDockView: View {
    @Bindable var client: LGTVClient
    var onOpenKeyboard: () -> Void
    var onOpenApps: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            volumeRocker

            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    dockButton(symbol: "arrow.uturn.backward", label: "Back") {
                        client.pressButton(.back)
                    }
                    dockButton(symbol: "house.fill", label: "Home") {
                        client.pressButton(.home)
                    }
                }
                HStack(spacing: 10) {
                    dockButton(
                        symbol: "keyboard",
                        label: "Keyboard",
                        tint: client.isKeyboardActiveOnTV ? Theme.accentCyan : Theme.textPrimary
                    ) {
                        onOpenKeyboard()
                    }
                    dockButton(symbol: "square.grid.2x2.fill", label: "Apps") {
                        onOpenApps()
                    }
                }
                dockButton(
                    symbol: client.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                    label: client.isMuted ? "Unmute" : "Mute",
                    tint: client.isMuted ? Theme.accentAmber : Theme.textSecondary,
                    height: 44
                ) {
                    client.toggleMute()
                }
            }
            .frame(maxWidth: .infinity)

            channelRocker
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(Theme.surfaceElevated)
                .overlay(
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .strokeBorder(Theme.strokeSubtle, lineWidth: 1)
                )
        )
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
    }

    private var volumeRocker: some View {
        VStack(spacing: 0) {
            Button {
                client.volumeUp()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .buttonStyle(HardwareButtonStyle(cornerRadius: 18, fillColor: .clear, pressedColor: Theme.buttonPressed))
            .accessibilityLabel("Volume Up")

            VStack(spacing: 2) {
                Text(client.isMuted ? "MUTE" : (client.connectionState.isConnected ? "\(client.volume)" : "VOL"))
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(client.isMuted ? Theme.accentAmber : Theme.textSecondary)
            }
            .frame(height: 28)

            Button {
                client.volumeDown()
            } label: {
                Image(systemName: "minus")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .buttonStyle(HardwareButtonStyle(cornerRadius: 18, fillColor: .clear, pressedColor: Theme.buttonPressed))
            .accessibilityLabel("Volume Down")
        }
        .frame(width: 68, height: 158)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Theme.buttonFill)
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(Theme.strokeHighlight, lineWidth: 1)
                )
        )
    }

    private var channelRocker: some View {
        VStack(spacing: 0) {
            Button {
                client.pressButton(.channelUp)
            } label: {
                Image(systemName: "chevron.up")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .buttonStyle(HardwareButtonStyle(cornerRadius: 18, fillColor: .clear, pressedColor: Theme.buttonPressed))
            .accessibilityLabel("Channel Up")

            Text("CH")
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.textSecondary)
                .frame(height: 28)

            Button {
                client.pressButton(.channelDown)
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .buttonStyle(HardwareButtonStyle(cornerRadius: 18, fillColor: .clear, pressedColor: Theme.buttonPressed))
            .accessibilityLabel("Channel Down")
        }
        .frame(width: 68, height: 158)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Theme.buttonFill)
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(Theme.strokeHighlight, lineWidth: 1)
                )
        )
    }

    private func dockButton(
        symbol: String,
        label: String,
        tint: Color = Theme.textPrimary,
        height: CGFloat = 50,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(tint)
                .frame(maxWidth: .infinity)
                .frame(height: height)
        }
        .buttonStyle(HardwareButtonStyle(cornerRadius: 15))
        .accessibilityLabel(label)
    }
}
