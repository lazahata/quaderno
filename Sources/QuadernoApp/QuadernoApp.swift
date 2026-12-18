import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class QuadernoAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Ensure unbundled launches (e.g. `swift run`) get a Dock icon, menu bar, and foreground focus.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }
}

@main
struct QuadernoManagerApp: App {
    @NSApplicationDelegateAdaptor(QuadernoAppDelegate.self) private var appDelegate
    @State private var appState = AppState()

    var body: some Scene {
        WindowGroup("Quaderno Manager") {
            ContentView(appState: appState)
                .frame(minWidth: 960, minHeight: 620)
        }
        .defaultSize(width: 1180, height: 740)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Upload PDFs…") {
                    presentUploadPanel()
                }
                .keyboardShortcut("u", modifiers: .command)
                .disabled(!appState.connectionState.isConnected)

                Button("New Folder…") {
                    appState.newFolderParentPath = appState.currentFolderPathForActions
                    appState.showNewFolderSheet = true
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(!appState.connectionState.isConnected)

                Divider()

                Button("Connect / Switch Device…") {
                    appState.showConnectionSheet = true
                }
                .keyboardShortcut("k", modifiers: .command)

                Button("Pair New Quaderno…") {
                    appState.pairingPrefillAddress = ""
                    appState.showPairingSheet = true
                }
            }

            CommandMenu("Device") {
                Button("Refresh Library") {
                    Task { await appState.refreshAll() }
                }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(!appState.connectionState.isConnected)

                Button("Sync Device Clock") {
                    Task { await appState.syncDeviceClock() }
                }
                .disabled(!appState.connectionState.isConnected)

                Button("Capture Screen…") {
                    Task { await appState.captureScreenshot() }
                }
                .disabled(!appState.connectionState.isConnected)

                Divider()

                Button("Disconnect") {
                    appState.disconnect()
                }
                .disabled(!appState.connectionState.isConnected)
            }
        }
    }

    @MainActor
    private func presentUploadPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.prompt = "Upload to Quaderno"
        if panel.runModal() == .OK {
            appState.uploadPDFs(from: panel.urls)
        }
    }
}
