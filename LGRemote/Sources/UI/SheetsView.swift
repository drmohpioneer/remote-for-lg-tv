import SwiftUI
import Network

struct PairingPINSheet: View {
    @Bindable var client: LGTVClient
    @Environment(\.dismiss) private var dismiss
    @State private var pinCode = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    Image(systemName: "tv.badge.wifi")
                        .font(.system(size: 36, weight: .semibold))
                        .foregroundStyle(Theme.accentCyan)
                        .padding(.top, 10)

                    Text("Type the code shown on your LG TV screen")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .multilineTextAlignment(.center)

                    Text("Pairing is saved for recognized TVs.")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.center)

                    TextField("TV code", text: $pinCode)
                        .font(.system(size: 28, weight: .bold, design: .monospaced))
                        .foregroundStyle(Theme.textPrimary)
                        .multilineTextAlignment(.center)
                        .keyboardType(.numberPad)
                        .padding(16)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(Theme.surfaceElevated)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .strokeBorder(Theme.accentCyan.opacity(0.5), lineWidth: 1.5)
                                )
                        )
                        .focused($isFocused)

                    if let error = client.lastError, !error.isEmpty {
                        Text(error)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Theme.accentPower)
                            .multilineTextAlignment(.center)
                    }

                    Button {
                        client.submitPairingPIN(pinCode)
                    } label: {
                        Text("Pair with TV")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(Theme.bgCanvas)
                            .frame(maxWidth: .infinity)
                            .frame(height: 54)
                    }
                    .buttonStyle(
                        HardwareButtonStyle(
                            cornerRadius: 16,
                            fillColor: Theme.accentCyan,
                            pressedColor: Theme.accentCyan.opacity(0.8)
                        )
                    )
                    .disabled(pinCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    HStack(spacing: 18) {
                        Button {
                            pinCode = ""
                            client.connect()
                        } label: {
                            Text("Get a new code")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Theme.accentCyan)
                                .remoteTapTarget()
                        }

                        Button {
                            client.switchToPromptPairing()
                            dismiss()
                        } label: {
                            Text("Use Accept popup instead")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Theme.textSecondary)
                                .remoteTapTarget()
                        }
                    }
                }
                .padding(20)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(Theme.bgCanvas.ignoresSafeArea())
            .navigationTitle("Pair with TV")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { dismiss() }
                        .foregroundStyle(Theme.accentCyan)
                }
            }
            .onAppear {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    isFocused = true
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

/// One field for every app. Each letter goes to the TV as it is typed.
struct KeyboardSheet: View {
    @Bindable var client: LGTVClient
    @Environment(\.dismiss) private var dismiss

    @State private var text = ""
    @State private var recentSearches: [String] = []
    @FocusState private var isFocused: Bool

    private let recentKey = "lgremote.youtube.recent"

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                statusLine
                textField

                if client.textTarget == .youtube && !recentSearches.isEmpty {
                    recentRow
                }

                Spacer(minLength: 0)
            }
            .padding(18)
            .background(Theme.bgCanvas.ignoresSafeArea())
            .navigationTitle("Keyboard")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(Theme.accentCyan)
                }
            }
            .onAppear {
                recentSearches = UserDefaults.standard.stringArray(forKey: recentKey) ?? []
                client.beginLiveText()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    isFocused = true
                }
            }
            .onChange(of: text) { _, newText in
                client.updateLiveText(newText)
            }
        }
        .preferredColorScheme(.dark)
    }

    private var statusLine: some View {
        let ready = client.textTarget != .none
        return HStack(spacing: 8) {
            Circle()
                .fill(ready ? Theme.accentEmerald : Theme.accentAmber)
                .frame(width: 8, height: 8)
            Text(statusText)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
        }
    }

    private var statusText: String {
        switch client.textTarget {
        case .youtube:
            return "Typing live in YouTube search"
        case .tvTextBox:
            return "Typing live in the TV text box"
        case .none:
            return client.connectionState.isConnected ? "Select a text box on the TV first" : "TV is not connected"
        }
    }

    @Environment(\.layoutDirection) private var layoutDirection

    // Use the first strong character, even with an English keyboard or leading digits.
    private var naturalAlignment: TextAlignment {
        guard let first = text.range(of: #"[\p{bc=L}\p{bc=R}\p{bc=AL}]"#, options: .regularExpression) else {
            return .leading
        }
        let rtl = text[first].range(of: #"[\p{bc=R}\p{bc=AL}]"#, options: .regularExpression) != nil
        return rtl == (layoutDirection == .rightToLeft) ? .leading : .trailing
    }

    private var textField: some View {
        HStack(spacing: 10) {
            TextField("Type here", text: $text)
                .multilineTextAlignment(naturalAlignment)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(Theme.textPrimary)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .focused($isFocused)
                .submitLabel(.search)
                .onSubmit(submit)

            Button {
                text = ""
                client.clearLiveText()
                isFocused = true
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Clear")
        }
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .frame(height: 60)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Theme.surfaceElevated)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Theme.accentCyan.opacity(0.45), lineWidth: 1)
                )
        )
    }

    private var recentRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(recentSearches, id: \.self) { item in
                    Button {
                        text = item
                        submit()
                    } label: {
                        Text(item)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                            .padding(.horizontal, 14)
                            .remoteTapTarget()
                    }
                    .buttonStyle(HardwareButtonStyle(cornerRadius: 14, fillColor: Theme.surfaceElevated))
                }
            }
        }
    }

    private func submit() {
        client.updateLiveText(text)
        if client.textTarget == .youtube {
            saveRecent(text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        guard client.textTarget != .none else { return }
        dismiss()
        Task { await client.submitLiveText() }
    }

    private func saveRecent(_ query: String) {
        guard !query.isEmpty else { return }
        var updated = recentSearches.filter { $0.caseInsensitiveCompare(query) != .orderedSame }
        updated.insert(query, at: 0)
        recentSearches = Array(updated.prefix(5))
        UserDefaults.standard.set(recentSearches, forKey: recentKey)
    }
}

struct AppsSheet: View {
    @Bindable var client: LGTVClient
    @Environment(\.dismiss) private var dismiss

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(client.apps) { app in
                        Button {
                            client.launchApp(app.id)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: app.systemIcon)
                                    .font(.system(size: 20, weight: .semibold))
                                    .foregroundStyle(Color(hex: app.accentHex))
                                    .frame(width: 40, height: 40)
                                    .background(
                                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                                            .fill(Color(hex: app.accentHex).opacity(0.15))
                                    )

                                Text(app.title)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(Theme.textPrimary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(HardwareButtonStyle(cornerRadius: 18, fillColor: Theme.surfaceElevated))
                    }
                }
                .padding(16)
            }
            .background(Theme.bgCanvas.ignoresSafeArea())
            .navigationTitle("TV Apps")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(Theme.accentCyan)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

struct InputsSheet: View {
    @Bindable var client: LGTVClient
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                ForEach(client.inputs) { input in
                    Button {
                        client.switchInput(input.id)
                        dismiss()
                    } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "cable.connector")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(input.connected ? Theme.accentEmerald : Theme.textSecondary)
                                .frame(width: 38, height: 38)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(Theme.buttonFill)
                                )

                            VStack(alignment: .leading, spacing: 2) {
                                Text(input.label)
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(Theme.textPrimary)
                                Text(input.connected ? "Connected" : "Not connected")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(input.connected ? Theme.accentEmerald : Theme.textSecondary)
                            }

                            Spacer()

                            Image(systemName: "chevron.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.textSecondary)
                        }
                        .padding(14)
                    }
                    .buttonStyle(HardwareButtonStyle(cornerRadius: 18, fillColor: Theme.surfaceElevated))
                }
                Spacer()
            }
            .padding(16)
            .background(Theme.bgCanvas.ignoresSafeArea())
            .navigationTitle("Inputs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(Theme.accentCyan)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

struct LocalNetworkHelp: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(spacing: 10) {
            Text("Check iPhone Settings > Privacy & Security > Local Network > TV Remote")
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    openURL(url)
                }
            } label: {
                Text("Open Settings")
                    .font(.caption.bold())
                    .foregroundStyle(Theme.accentCyan)
                    .remoteTapTarget()
            }
            .buttonStyle(.plain)
        }
    }
}

struct TVSettingsSheet: View {
    @Bindable var client: LGTVClient
    @Bindable var airMouse: AirMouseController
    @Environment(\.dismiss) private var dismiss

    @State private var ipAddress = ""
    @State private var macAddress = ""
    @State private var tvName = ""
    @State private var isScanning = false
    @State private var discovered: [TVDevice] = []
    @State private var scanMessage: String?

    private var address: String {
        ipAddress.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Find TV on WiFi") {
                    Button {
                        runDiscovery()
                    } label: {
                        HStack {
                            if isScanning {
                                ProgressView()
                                    .tint(Theme.accentCyan)
                                    .padding(.trailing, 6)
                                Text("Scanning your WiFi...")
                            } else {
                                Image(systemName: "wifi")
                                    .foregroundStyle(Theme.accentCyan)
                                Text("Scan for LG TVs")
                            }
                            Spacer()
                        }
                    }
                    .disabled(isScanning)

                    if let scanMessage {
                        Text(scanMessage)
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                        LocalNetworkHelp()
                    }

                    ForEach(discovered) { tv in
                        Button {
                            tvName = tv.name
                            ipAddress = tv.ip
                            if let mac = tv.mac { macAddress = mac }
                            client.updateTV(tv, connectImmediately: true)
                            dismiss()
                        } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(tv.name)
                                        .foregroundStyle(Theme.textPrimary)
                                    Text(tv.ip)
                                        .font(.caption)
                                        .foregroundStyle(Theme.textSecondary)
                                }
                                Spacer()
                                Text("Use")
                                    .font(.caption.bold())
                                    .foregroundStyle(Theme.accentCyan)
                            }
                        }
                    }
                }

                Section("TV Details") {
                    detailField("Name", text: $tvName)
                    detailField("TV Address (IP)", text: $ipAddress)
                        .keyboardType(.decimalPad)
                        .autocorrectionDisabled()
                    detailField("Wake address (MAC, optional)", text: $macAddress)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)

                    Button {
                        // A new address typed by hand can be a different TV: pair it from the start.
                        var updated = address == client.currentTV.ip
                            ? client.currentTV
                            : TVDevice(id: "manual-\(address)", name: "", ip: address, mac: nil, port: 3000, clientKey: nil)
                        let changedTV = address != client.currentTV.ip
                        updated.name = changedTV && tvName == client.currentTV.name ? "" : tvName
                        updated.mac = changedTV && macAddress == client.currentTV.mac ? nil : macAddress
                        client.updateTV(updated, connectImmediately: true)
                        dismiss()
                    } label: {
                        Text("Save & Connect")
                            .fontWeight(.semibold)
                            .foregroundStyle(Theme.accentCyan)
                    }
                    .disabled(IPv4Address(address) == nil)

                    Button {
                        client.wakeTV()
                    } label: {
                        Label("Send Wake Signal", systemImage: "bolt.fill")
                            .foregroundStyle(Theme.accentAmber)
                    }
                }

                Section("Air Mouse") {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Pointer Speed")
                            Spacer()
                            Text(String(format: "%.1fx", airMouse.sensitivity))
                                .foregroundStyle(Theme.textSecondary)
                        }
                        Slider(value: $airMouse.sensitivity, in: 0.4...2.2, step: 0.1)
                            .tint(Theme.accentCyan)
                    }

                    Toggle("Invert Up and Down", isOn: $airMouse.invertY)
                        .tint(Theme.accentCyan)
                }

                Section("Pairing") {
                    Button(role: .destructive) {
                        client.forgetPairing()
                    } label: {
                        Text("Forget Saved Pairing")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.bgCanvas.ignoresSafeArea())
            .navigationTitle("TV Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(Theme.accentCyan)
                }
            }
            .onAppear {
                discovered = client.firstSearchResults
                tvName = client.currentTV.isSet ? client.currentTV.name : ""
                ipAddress = client.currentTV.ip
                macAddress = client.currentTV.mac ?? ""
            }
        }
        .preferredColorScheme(.dark)
    }

    private func detailField(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                .accessibilityHidden(true)
            TextField(title, text: text, prompt: Text(""))
                .accessibilityLabel(title)
        }
    }

    private func runDiscovery() {
        isScanning = true
        scanMessage = nil
        discovered = []
        Task {
            let results = await SSDPDiscovery.discoverTVs(timeout: 3.0)
            await MainActor.run {
                discovered = results
                isScanning = false
                if results.isEmpty {
                    scanMessage = "No TV answered yet. Make sure the TV is switched on and on the same WiFi."
                }
            }
        }
    }
}
