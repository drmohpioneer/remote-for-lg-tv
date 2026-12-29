import SwiftUI

struct ContentView: View {
    @Bindable var client: LGTVClient
    @Bindable var airMouse: AirMouseController
    @Environment(\.scenePhase) private var scenePhase

    @State private var mode: RemoteMode = .pointer
    @State private var showKeyboardSheet = false
    @State private var showAppsSheet = false
    @State private var showInputsSheet = false
    @State private var showSettingsSheet = false
    @State private var showPINSheet = false

    var body: some View {
        // Anchor the remote at the safe area's top even when its controls need
        // more height than the sheet's keyboard leaves behind it.
        GeometryReader { _ in
            VStack(spacing: 12) {
                topBar

                if case .awaitingPIN = client.connectionState {
                    pinBanner
                        .transition(.move(edge: .top).combined(with: .opacity))
                } else if case .awaitingPairing = client.connectionState {
                    pairingBanner
                        .transition(.move(edge: .top).combined(with: .opacity))
                } else if case .error(let message) = client.connectionState {
                    offlineBanner(message: message)
                        .transition(.opacity)
                }

                modeSwitcher

                Group {
                    switch mode {
                    case .pointer:
                        PointerPadView(client: client, airMouse: airMouse)
                            .transition(.opacity.combined(with: .scale(scale: 0.98)))
                    case .classic:
                        ClassicRemoteView(client: client)
                            .transition(.opacity.combined(with: .scale(scale: 0.98)))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .animation(.spring(response: 0.28, dampingFraction: 0.82), value: mode)

                BottomDockView(
                    client: client,
                    onOpenKeyboard: { showKeyboardSheet = true },
                    onOpenApps: { showAppsSheet = true }
                )
            }
            .padding(.top, 6)
        }
        .background(Theme.bgCanvas.ignoresSafeArea())
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .onAppear {
            let activeClient = client
            airMouse.onMove = { dx, dy in
                activeClient.sendFastPointerMove(dx: dx, dy: dy)
            }
            if mode == .pointer {
                airMouse.arm()
            }
            if case .awaitingPIN = client.connectionState {
                showPINSheet = true
            }
            client.connect()
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                client.handleSceneActive()
                if mode == .pointer {
                    airMouse.arm()
                }
            case .background:
                airMouse.disarm()
                client.handleSceneBackground()
            default:
                break
            }
        }
        .onChange(of: mode) { _, newMode in
            if newMode == .pointer {
                airMouse.arm()
            } else {
                airMouse.disarm()
            }
        }
        .onChange(of: airMouse.isEnabled && mode == .pointer) { _, moving in
            // Air Mouse is used without touching the screen, so iOS would lock the phone mid use.
            UIApplication.shared.isIdleTimerDisabled = moving
        }
        .onChange(of: client.connectionState) { _, newState in
            if case .awaitingPIN = newState {
                showPINSheet = true
            } else if case .connected = newState {
                showPINSheet = false
            }
        }
        .sheet(isPresented: $showPINSheet) {
            PairingPINSheet(client: client)
                .presentationDetents([.medium])
        }
        .sheet(isPresented: $showKeyboardSheet) {
            KeyboardSheet(client: client)
                .presentationDetents([.medium])
        }
        .sheet(isPresented: $showAppsSheet) {
            AppsSheet(client: client)
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showInputsSheet) {
            InputsSheet(client: client)
                .presentationDetents([.medium])
        }
        .sheet(isPresented: $showSettingsSheet) {
            TVSettingsSheet(client: client, airMouse: airMouse)
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Button {
                showSettingsSheet = true
            } label: {
                HStack(spacing: 8) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 9, height: 9)
                        .shadow(color: statusColor.opacity(0.75), radius: 5)

                    VStack(alignment: .leading, spacing: 0) {
                        Text(client.currentTV.name)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.textPrimary)
                        Text(client.connectionState.statusLabel)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Theme.textSecondary)
                    }

                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Theme.textSecondary)
                }
                .padding(.horizontal, 14)
                .frame(height: 44)
            }
            .buttonStyle(HardwareButtonStyle(cornerRadius: 22, fillColor: Theme.surfaceElevated))

            Spacer()

            Button {
                showInputsSheet = true
            } label: {
                Image(systemName: "rectangle.connected.to.line.below")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(HardwareButtonStyle(fillColor: Theme.surfaceElevated, isCircular: true))
            .accessibilityLabel("Inputs")

            Button {
                Haptics.medium()
                client.powerToggle()
            } label: {
                Image(systemName: "power")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(client.connectionState.isConnected ? Theme.accentPower : Theme.textPrimary)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(
                HardwareButtonStyle(
                    fillColor: client.connectionState.isConnected ? Theme.accentPower.opacity(0.16) : Theme.surfaceElevated,
                    pressedColor: Theme.accentPower.opacity(0.32),
                    haptic: false,
                    isCircular: true
                )
            )
            .accessibilityLabel("Power")
        }
        .padding(.horizontal, 16)
    }

    private var statusColor: Color {
        switch client.connectionState {
        case .connected: return Theme.accentEmerald
        case .searching, .connecting, .awaitingPIN, .awaitingPairing: return Theme.accentAmber
        case .disconnected, .error: return Theme.accentPower
        }
    }

    private var pinBanner: some View {
        Button {
            showPINSheet = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "number.square.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.accentAmber)
                Text("Code shown on TV · Tap to enter")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Theme.accentAmber)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .remoteTapTarget()
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Theme.accentAmber.opacity(0.14))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Theme.accentAmber.opacity(0.45), lineWidth: 1)
                    )
            )
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
    }

    private var pairingBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "tv.badge.wifi")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.accentAmber)
            Text("Tap Accept on your TV screen to pair")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Theme.accentAmber.opacity(0.14))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Theme.accentAmber.opacity(0.45), lineWidth: 1)
                )
        )
        .padding(.horizontal, 16)
    }

    private func offlineBanner(message: String) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "wifi.exclamationmark")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
                Text(message)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if !client.currentTV.isSet {
                    Button { showSettingsSheet = true } label: {
                        Text("Choose").remoteTapTarget()
                    }
                }
                Button { client.connect() } label: {
                    Text("Retry").remoteTapTarget()
                }
            }
            if !client.currentTV.isSet && client.firstSearchResults.isEmpty {
                LocalNetworkHelp()
            }
        }
        .font(.system(size: 12, weight: .bold))
        .foregroundStyle(Theme.accentCyan)
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Theme.surfaceElevated)
        )
        .padding(.horizontal, 16)
    }

    private var modeSwitcher: some View {
        HStack(spacing: 4) {
            ForEach(RemoteMode.allCases) { item in
                Button {
                    Haptics.selection()
                    mode = item
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: item.symbol)
                            .font(.system(size: 13, weight: .semibold))
                        Text(item.title)
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .foregroundStyle(mode == item ? Theme.textPrimary : Theme.textSecondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 36)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(mode == item ? Theme.buttonFill : Color.clear)
                            .overlay(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .strokeBorder(mode == item ? Theme.strokeHighlight : Color.clear, lineWidth: 1)
                            )
                    )
                    .remoteTapTarget()
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 4)
        .background(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(Theme.surfaceElevated)
        )
        .padding(.horizontal, 16)
    }
}
