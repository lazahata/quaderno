import QuadernoKit
import SwiftUI

struct ConnectionHubView: View {
    @Bindable var appState: AppState
    let isModal: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var overrideAddressByDevice: [String: String] = [:]

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 14) {
                Image(systemName: "ipad.landscape")
                    .font(.system(size: 34))
                    .foregroundStyle(Color.accentColor)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Quaderno Manager")
                        .font(.title2.bold())
                    Text("Connect to your Fujitsu Quaderno A4 (Gen 1) over USB or Wi-Fi")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if isModal {
                    Button("Close") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
            }
            .padding(20)

            if let errorBanner = appState.errorBanner {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(errorBanner)
                        .font(.callout)
                        .textSelection(.enabled)
                    Spacer()
                    Button("Dismiss") { appState.errorBanner = nil }
                        .buttonStyle(.borderless)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Color.orange.opacity(0.14))
            }

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    savedDevicesSection
                    discoveredDevicesSection
                    setupActionsSection
                }
                .padding(20)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            if !appState.isDiscovering {
                appState.startDiscovery()
            }
        }
    }

    private var savedDevicesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Paired Devices")
                .font(.headline)

            if appState.savedDevices.isEmpty {
                HStack(spacing: 12) {
                    Image(systemName: "key.horizontal")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("No paired Quaderno devices yet")
                            .font(.callout.weight(.medium))
                        Text("Pair with a PIN or import existing dpt-rp1-py credentials below.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(14)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            } else {
                ForEach(appState.savedDevices) { device in
                    savedDeviceRow(device)
                }
            }
        }
    }

    private func savedDeviceRow(_ device: QuadernoCredentials) -> some View {
        let isConnectingThis: Bool = {
            if case .connecting = appState.connectionState { return true }
            return false
        }()
        let addrBinding = Binding<String>(
            get: { overrideAddressByDevice[device.id] ?? device.lastKnownAddress },
            set: { overrideAddressByDevice[device.id] = $0 }
        )

        return HStack(spacing: 12) {
            Image(systemName: "ipad.landscape")
                .font(.title2)
                .foregroundStyle(Color.accentColor)
                .frame(width: 30)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(device.displayName)
                        .font(.body.weight(.semibold))
                    if let serial = device.serialNumber {
                        Text("S/N \(serial)")
                            .font(.caption2)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.secondary.opacity(0.15), in: Capsule())
                    }
                }

                HStack(spacing: 6) {
                    TextField("Host or IP (e.g. digitalpaper.local)", text: addrBinding)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption.monospaced())
                        .frame(maxWidth: 260)

                    // Quick-fill discovered IP if serial matches
                    if let match = appState.discoveredDevices.first(where: {
                        ($0.serialNumber != nil && $0.serialNumber == device.serialNumber)
                            || $0.address == device.lastKnownAddress
                    }), match.address != addrBinding.wrappedValue {
                        Button("Use \(match.address)") {
                            overrideAddressByDevice[device.id] = match.address
                        }
                        .controlSize(.mini)
                    }
                }
            }

            Spacer()

            Button("Connect") {
                let targetAddr = addrBinding.wrappedValue
                Task { await appState.connect(to: device, overrideAddress: targetAddr) }
            }
            .buttonStyle(.borderedProminent)
            .disabled(isConnectingThis)

            Button(role: .destructive) {
                appState.deleteSavedDevice(device)
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help("Forget saved credentials from Keychain")
        }
        .padding(12)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
    }

    private var discoveredDevicesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Discovered on USB / Wi-Fi")
                    .font(.headline)
                if appState.isDiscovering {
                    ProgressView()
                        .controlSize(.small)
                        .padding(.leading, 4)
                }
                Spacer()
                Button("Rescan") {
                    appState.startDiscovery()
                }
                .controlSize(.small)
            }

            if appState.discoveredDevices.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Listening for _dp_fujitsu._tcp and USB hostnames (digitalpaper.local, Android.local)…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Text("Tip: Plug in your Quaderno via USB or turn on Wi-Fi on the tablet, or enter its IP manually during pairing.")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            } else {
                ForEach(appState.discoveredDevices) { found in
                    discoveredDeviceRow(found)
                }
            }
        }
    }

    private func discoveredDeviceRow(_ found: DiscoveredDevice) -> some View {
        let matchingSaved = appState.savedDevices.first { saved in
            (found.serialNumber != nil && saved.serialNumber == found.serialNumber)
                || saved.lastKnownAddress == found.address
        }

        return HStack(spacing: 12) {
            Image(systemName: found.transport == .usbHostname ? "cable.connector" : "wifi")
                .font(.title3)
                .foregroundStyle(.green)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text(found.name)
                    .font(.body.weight(.medium))
                HStack(spacing: 8) {
                    Text(found.address)
                        .font(.caption.monospaced())
                    Text("•")
                    Text(found.transport.rawValue)
                        .font(.caption)
                    if let serial = found.serialNumber {
                        Text("• S/N \(serial)")
                            .font(.caption)
                    }
                }
                .foregroundStyle(.secondary)
            }

            Spacer()

            if let saved = matchingSaved {
                Button("Connect") {
                    Task { await appState.connect(to: saved, overrideAddress: found.address) }
                }
                .buttonStyle(.borderedProminent)
            } else {
                Button("Pair…") {
                    appState.pairingPrefillAddress = found.address
                    appState.showPairingSheet = true
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(12)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
    }

    private var setupActionsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Add a Quaderno")
                .font(.headline)

            HStack(spacing: 12) {
                Button {
                    appState.pairingPrefillAddress = appState.discoveredDevices.first?.address ?? "digitalpaper.local"
                    appState.showPairingSheet = true
                } label: {
                    Label("Pair New Quaderno with PIN…", systemImage: "lock.shield")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Button {
                    appState.showImportSheet = true
                } label: {
                    Label("Import dpt-rp1-py Credentials…", systemImage: "square.and.arrow.down.on.square")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
        }
    }
}
