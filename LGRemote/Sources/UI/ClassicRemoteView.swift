import SwiftUI

struct ClassicRemoteView: View {
    @Bindable var client: LGTVClient
    @State private var showNumberPad = false

    var body: some View {
        // Tighten only the gaps before allowing the controls to scroll on short screens.
        ViewThatFits(in: .vertical) {
            controls(compact: false)
            controls(compact: true)
            ScrollView { controls(compact: true) }
        }
    }

    private func controls(compact: Bool) -> some View {
        VStack(spacing: compact ? 6 : 16) {
            if showNumberPad {
                numberPadSection
                    .padding(.vertical, compact ? 0 : 6)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            } else {
                dPadSection(compact: compact)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }

            mediaRow
            utilityToggleRow
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.spring(response: 0.28, dampingFraction: 0.8), value: showNumberPad)
    }

    private func dPadSection(compact: Bool) -> some View {
        VStack(spacing: compact ? 6 : 14) {
            HStack {
                cornerButton(title: "Back", symbol: "arrow.uturn.backward") {
                    client.pressButton(.back)
                }
                Spacer()
                cornerButton(title: "Home", symbol: "house.fill") {
                    client.pressButton(.home)
                }
            }
            .padding(.horizontal, 10)

            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color(hex: 0x242B38), Color(hex: 0x161A22)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: 224, height: 224)
                    .overlay(
                        Circle()
                            .strokeBorder(Theme.strokeHighlight, lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.45), radius: 14, y: 8)

                // Up
                dPadArrow(symbol: "chevron.up", alignment: .top, padding: EdgeInsets(top: 14, leading: 0, bottom: 0, trailing: 0)) {
                    client.pressButton(.up)
                }
                // Down
                dPadArrow(symbol: "chevron.down", alignment: .bottom, padding: EdgeInsets(top: 0, leading: 0, bottom: 14, trailing: 0)) {
                    client.pressButton(.down)
                }
                // Left
                dPadArrow(symbol: "chevron.left", alignment: .leading, padding: EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 0)) {
                    client.pressButton(.left)
                }
                // Right
                dPadArrow(symbol: "chevron.right", alignment: .trailing, padding: EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 14)) {
                    client.pressButton(.right)
                }

                // OK Center Button
                Button {
                    Haptics.medium()
                    client.pressButton(.enter)
                } label: {
                    Text("OK")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(Theme.textPrimary)
                        .frame(width: 82, height: 82)
                }
                .buttonStyle(
                    HardwareButtonStyle(
                        fillColor: Color(hex: 0x2C3444),
                        pressedColor: Theme.accentCyan.opacity(0.45),
                        haptic: false,
                        isCircular: true
                    )
                )
            }
            .frame(width: 224, height: 224)

            HStack {
                cornerButton(title: "Settings", symbol: "gearshape.fill") {
                    client.launchApp("com.palm.app.settings")
                }
                Spacer()
                cornerButton(title: "Info", symbol: "info.circle") {
                    client.pressButton(.info)
                }
            }
            .padding(.horizontal, 10)
        }
    }

    private func dPadArrow(symbol: String, alignment: Alignment, padding: EdgeInsets, action: @escaping () -> Void) -> some View {
        VStack {
            if alignment == .bottom { Spacer() }
            HStack {
                if alignment == .trailing { Spacer() }
                Button(action: action) {
                    Image(systemName: symbol)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary.opacity(0.92))
                        .frame(width: 58, height: 58)
                        .contentShape(Circle())
                }
                .buttonStyle(HardwareButtonStyle(fillColor: .clear, pressedColor: Color.white.opacity(0.10), isCircular: true))
                if alignment == .leading { Spacer() }
            }
            if alignment == .top { Spacer() }
        }
        .padding(padding)
    }

    private func cornerButton(title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .semibold))
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(Theme.textPrimary)
            .padding(.horizontal, 16)
            .frame(height: 44)
        }
        .buttonStyle(HardwareButtonStyle(cornerRadius: 14))
    }

    private var numberPadSection: some View {
        VStack(spacing: 10) {
            let rows: [[TVButton]] = [
                [.num1, .num2, .num3],
                [.num4, .num5, .num6],
                [.num7, .num8, .num9]
            ]
            ForEach(rows.indices, id: \.self) { rowIdx in
                HStack(spacing: 10) {
                    ForEach(rows[rowIdx], id: \.rawValue) { btn in
                        Button {
                            client.pressButton(btn)
                        } label: {
                            Text(btn.rawValue)
                                .font(.system(size: 22, weight: .semibold, design: .rounded))
                                .foregroundStyle(Theme.textPrimary)
                                .frame(maxWidth: .infinity)
                                .frame(height: 58)
                        }
                        .buttonStyle(HardwareButtonStyle(cornerRadius: 16))
                    }
                }
            }

            HStack(spacing: 10) {
                Button {
                    client.pressButton(.guide)
                } label: {
                    Text("Guide")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 58)
                }
                .buttonStyle(HardwareButtonStyle(cornerRadius: 16))

                Button {
                    client.pressButton(.num0)
                } label: {
                    Text("0")
                        .font(.system(size: 22, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.textPrimary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 58)
                }
                .buttonStyle(HardwareButtonStyle(cornerRadius: 16))

                Button {
                    client.pressButton(.exit)
                } label: {
                    Text("Exit")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 58)
                }
                .buttonStyle(HardwareButtonStyle(cornerRadius: 16))
            }

            // 4 LG color buttons
            HStack(spacing: 10) {
                colorButton(hex: 0xEF4444, button: .red, label: "Red")
                colorButton(hex: 0x22C55E, button: .green, label: "Green")
                colorButton(hex: 0xEAB308, button: .yellow, label: "Yellow")
                colorButton(hex: 0x3B82F6, button: .blue, label: "Blue")
            }
            .padding(.top, 4)
        }
    }

    private func colorButton(hex: UInt32, button: TVButton, label: String) -> some View {
        Button {
            client.pressButton(button)
        } label: {
            Capsule()
                .fill(Color(hex: hex))
                .frame(height: 12)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
        }
        .buttonStyle(HardwareButtonStyle(cornerRadius: 12, fillColor: Theme.surfaceElevated))
        .accessibilityLabel(label)
    }

    private var mediaRow: some View {
        HStack(spacing: 10) {
            mediaButton(symbol: "backward.fill", label: "Rewind") { client.pressButton(.rewind) }
            mediaButton(symbol: "play.fill", label: "Play") { client.pressButton(.play) }
            mediaButton(symbol: "pause.fill", label: "Pause") { client.pressButton(.pause) }
            mediaButton(symbol: "forward.fill", label: "Fast Forward") { client.pressButton(.fastForward) }
        }
    }

    private func mediaButton(symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .frame(maxWidth: .infinity)
                .frame(height: 46)
        }
        .buttonStyle(HardwareButtonStyle(cornerRadius: 14, fillColor: Theme.surfaceElevated))
        .accessibilityLabel(label)
    }

    private var utilityToggleRow: some View {
        HStack(spacing: 10) {
            Button {
                Haptics.selection()
                showNumberPad.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: showNumberPad ? "circle.grid.cross" : "number")
                        .font(.system(size: 14, weight: .semibold))
                    Text(showNumberPad ? "Arrows" : "123 Pad")
                        .font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(showNumberPad ? Theme.accentCyan : Theme.textPrimary)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
            }
            .buttonStyle(HardwareButtonStyle(cornerRadius: 12, fillColor: Theme.surfaceElevated, haptic: false))

            Button {
                client.pressButton(.list)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "list.bullet")
                        .font(.system(size: 14, weight: .semibold))
                    Text("Channels")
                        .font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(Theme.textPrimary)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
            }
            .buttonStyle(HardwareButtonStyle(cornerRadius: 12, fillColor: Theme.surfaceElevated))
        }
    }
}
