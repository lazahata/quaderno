import QuadernoKit
import SwiftUI

struct PairingWizardView: View {
    @Bindable var appState: AppState
    let initialAddress: String

    @Environment(\.dismiss) private var dismiss
    @State private var address: String = ""
    @State private var displayName: String = "Quaderno A4"
    @State private var pin: String = ""
    @State private var pendingState: RegistrationSession.PendingPINState?
    @State private var isWorking: Bool = false
    @State private var errorMessage: String?

    private let registration = RegistrationSession()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "lock.shield.fill")
                    .font(.title)
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Pair Fujitsu Quaderno A4 (Gen 1)")
                        .font(.headline)
                    Text(pendingState == nil
                         ? "Step 1 of 2: Enter the Quaderno address to display a PIN on the tablet."
                         : "Step 2 of 2: Enter the PIN currently shown on your Quaderno screen.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            if pendingState == nil {
                stepOneView
            } else {
                stepTwoView
            }

            if let errorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                }
            }

            Divider()

            HStack {
                Button("Cancel") {
                    cancelAndDismiss()
                }
                .keyboardShortcut(.cancelAction)
                .disabled(isWorking)

                Spacer()

                if pendingState == nil {
                    Button {
                        Task { await requestPIN() }
                    } label: {
                        if isWorking {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("Requesting PIN…")
                            }
                        } else {
                            Text("Request PIN on Quaderno")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isWorking || address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .keyboardShortcut(.defaultAction)
                } else {
                    Button {
                        Task { await submitPIN() }
                    } label: {
                        if isWorking {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("Pairing…")
                            }
                        } else {
                            Text("Complete Pairing")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isWorking || pin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .frame(width: 460)
        .onAppear {
            address = initialAddress.isEmpty ? "digitalpaper.local" : initialAddress
        }
    }

    private var stepOneView: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Device Address (USB or Wi-Fi IP)")
                    .font(.callout.weight(.medium))
                TextField("digitalpaper.local or 192.168.1.50", text: $address)
                    .textFieldStyle(.roundedBorder)
                    .font(.body.monospaced())
                HStack(spacing: 6) {
                    Text("Quick fill:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("digitalpaper.local") { address = "digitalpaper.local" }
                        .controlSize(.mini)
                    Button("Android.local") { address = "Android.local" }
                        .controlSize(.mini)
                    Button("172.25.47.1 (BT)") { address = "172.25.47.1" }
                        .controlSize(.mini)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Device Name")
                    .font(.callout.weight(.medium))
                TextField("Quaderno A4", text: $displayName)
                    .textFieldStyle(.roundedBorder)
            }

            Text("Make sure your Quaderno is awake and connected via USB cable or on the same Wi-Fi network. Pairing generates an RSA-2048 key stored securely in your macOS Keychain.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var stepTwoView: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "ipad.landscape")
                    .font(.title2)
                    .foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text("PIN Prompt Active on Quaderno")
                        .font(.callout.weight(.semibold))
                    if let serial = pendingState?.serialNumber {
                        Text("Address: \(address) • S/N \(serial)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Address: \(address)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.green.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 4) {
                Text("Enter PIN from Quaderno Screen")
                    .font(.callout.weight(.medium))
                TextField("e.g. 12345", text: $pin)
                    .textFieldStyle(.roundedBorder)
                    .font(.title3.monospaced())
            }
        }
    }

    private func requestPIN() async {
        errorMessage = nil
        isWorking = true
        defer { isWorking = false }

        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let state = try await registration.startPairing(address: trimmed)
            pendingState = state
            if let model = state.modelName, !model.isEmpty, displayName == "Quaderno A4" {
                displayName = model
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func submitPIN() async {
        guard let state = pendingState else { return }
        errorMessage = nil
        isWorking = true
        defer { isWorking = false }

        do {
            let creds = try await registration.completePairing(
                pin: pin,
                state: state,
                displayName: displayName
            )
            pendingState = nil
            dismiss()
            await appState.saveAndConnect(creds)
            appState.showToast("Paired and connected to \(creds.displayName)")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func cancelAndDismiss() {
        if let state = pendingState {
            Task { await registration.cancelPairing(address: state.address, port: state.port) }
        }
        dismiss()
    }
}
