import AppKit
import QuadernoKit
import SwiftUI

struct ImportCredentialsSheet: View {
    @Bindable var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var clientIDURL: URL?
    @State private var privateKeyURL: URL?
    @State private var address: String = "digitalpaper.local"
    @State private var displayName: String = "Quaderno A4"
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Import dpt-rp1-py Credentials")
                .font(.headline)
            Text("Import an existing deviceid.dat and privatekey.dat pair (from dpt-rp1-py or Sony/Fujitsu Digital Paper App) into your macOS Keychain.")
                .font(.caption)
                .foregroundStyle(.secondary)

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                filePickerRow(
                    label: "Client ID file (deviceid.dat)",
                    url: clientIDURL,
                    onPick: { clientIDURL = pickFile(title: "Select deviceid.dat") }
                )
                filePickerRow(
                    label: "Private Key file (privatekey.dat)",
                    url: privateKeyURL,
                    onPick: { privateKeyURL = pickFile(title: "Select privatekey.dat") }
                )

                VStack(alignment: .leading, spacing: 4) {
                    Text("Device Address")
                        .font(.callout.weight(.medium))
                    TextField("digitalpaper.local or 192.168.1.50", text: $address)
                        .textFieldStyle(.roundedBorder)
                        .font(.body.monospaced())
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Device Name")
                        .font(.callout.weight(.medium))
                    TextField("Quaderno A4", text: $displayName)
                        .textFieldStyle(.roundedBorder)
                }
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            Divider()

            HStack {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Import & Connect") {
                    importAndConnect()
                }
                .buttonStyle(.borderedProminent)
                .disabled(clientIDURL == nil || privateKeyURL == nil || address.trimmingCharacters(in: .whitespaces).isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 460)
        .onAppear {
            if let detected = CredentialStore.detectDefaultDPTRP1Files() {
                clientIDURL = detected.clientIDURL
                privateKeyURL = detected.privateKeyURL
            }
            if let firstDiscovered = appState.discoveredDevices.first {
                address = firstDiscovered.address
            }
        }
    }

    private func filePickerRow(label: String, url: URL?, onPick: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.callout.weight(.medium))
            HStack {
                Text(url?.path ?? "Not selected")
                    .font(.caption.monospaced())
                    .foregroundStyle(url == nil ? .secondary : .primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 5))
                Button("Choose…", action: onPick)
            }
        }
    }

    private func pickFile(title: String) -> URL? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.showsHiddenFiles = true
        return panel.runModal() == .OK ? panel.url : nil
    }

    private func importAndConnect() {
        guard let clientIDURL, let privateKeyURL else { return }
        errorMessage = nil
        do {
            let creds = try CredentialStore.importFromFiles(
                clientIDURL: clientIDURL,
                privateKeyURL: privateKeyURL,
                address: address.trimmingCharacters(in: .whitespacesAndNewlines),
                displayName: displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "Quaderno A4"
                    : displayName
            )
            dismiss()
            Task { await appState.saveAndConnect(creds) }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
