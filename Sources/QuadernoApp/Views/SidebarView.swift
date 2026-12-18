import QuadernoKit
import SwiftUI
import UniformTypeIdentifiers

struct SidebarView: View {
    @Bindable var appState: AppState
    @State private var folderPendingDelete: String?

    var body: some View {
        VStack(spacing: 0) {
            deviceStatusCard
                .padding(10)

            Divider()

            List(selection: $appState.sidebarSelection) {
                Section("Library") {
                    sidebarRow(
                        title: "All Books",
                        systemImage: "books.vertical",
                        count: appState.allDocuments.count
                    )
                    .tag(SidebarSelection.allBooks)

                    sidebarRow(
                        title: "Recently Modified",
                        systemImage: "clock",
                        count: appState.recentCount
                    )
                    .tag(SidebarSelection.recent)

                    sidebarRow(
                        title: "Unread",
                        systemImage: "circle.badge",
                        count: appState.unreadCount
                    )
                    .tag(SidebarSelection.unread)
                }

                Section("Folders") {
                    OutlineGroup([appState.folderTree], children: \.optionalChildren) { node in
                        FolderSidebarRow(
                            node: node,
                            onDropPDFs: { urls in
                                appState.uploadPDFs(from: urls, toFolderPath: node.path)
                            },
                            onCreateSubfolder: {
                                appState.newFolderParentPath = node.path
                                appState.showNewFolderSheet = true
                            },
                            onDeleteFolder: node.path == "Document" ? nil : {
                                folderPendingDelete = node.path
                            }
                        )
                        .tag(SidebarSelection.folder(node.path))
                    }
                }
            }
            .listStyle(.sidebar)
        }
        .confirmationDialog(
            "Delete Folder?",
            isPresented: Binding(
                get: { folderPendingDelete != nil },
                set: { if !$0 { folderPendingDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let path = folderPendingDelete {
                Button("Delete \"\(path)\"", role: .destructive) {
                    Task { await appState.deleteFolder(path: path) }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This deletes the folder on your Quaderno. Only empty folders can be removed by the device.")
        }
    }

    private var deviceStatusCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: "ipad.landscape")
                    .font(.title2)
                    .foregroundStyle(Color.accentColor)

                VStack(alignment: .leading, spacing: 1) {
                    Text(appState.connectionState.activeCredentials?.displayName ?? "Quaderno A4")
                        .font(.headline)
                        .lineLimit(1)
                    Text(appState.connectionState.activeCredentials?.lastKnownAddress ?? "")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                Menu {
                    Button("Switch Device…") {
                        appState.showConnectionSheet = true
                    }
                    Button("Sync Device Clock") {
                        Task { await appState.syncDeviceClock() }
                    }
                    Button("Capture Screen…") {
                        Task { await appState.captureScreenshot() }
                    }
                    Divider()
                    Button("Disconnect", role: .destructive) {
                        appState.disconnect()
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .frame(width: 22)
            }

            if let status = appState.deviceStatus {
                HStack(spacing: 12) {
                    Label {
                        Text("\(status.battery.level)%")
                            .font(.caption.monospacedDigit())
                    } icon: {
                        Image(systemName: batteryIconName(for: status.battery))
                            .foregroundStyle(batteryColor(for: status.battery))
                    }

                    if let fw = status.firmwareVersion {
                        Text("FW \(fw)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    ProgressView(value: status.storage.usedFraction)
                        .progressViewStyle(.linear)
                    HStack {
                        Text("\(formatBytes(status.storage.usedBytes)) used")
                        Spacer()
                        Text("\(formatBytes(status.storage.availableBytes)) free")
                    }
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
            } else if appState.isRefreshingLibrary {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Loading device status…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(10)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
    }

    private func sidebarRow(title: String, systemImage: String, count: Int) -> some View {
        HStack {
            Label(title, systemImage: systemImage)
            Spacer()
            if count > 0 {
                Text("\(count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func batteryIconName(for battery: BatteryStatus) -> String {
        if battery.isCharging { return "battery.100.bolt" }
        switch battery.level {
        case 85...: return "battery.100"
        case 60..<85: return "battery.75"
        case 35..<60: return "battery.50"
        case 15..<35: return "battery.25"
        default: return "battery.0"
        }
    }

    private func batteryColor(for battery: BatteryStatus) -> Color {
        if battery.isCharging { return .green }
        if battery.level <= 15 { return .red }
        if battery.level <= 30 { return .orange }
        return .primary
    }

    private func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

private struct FolderSidebarRow: View {
    let node: FolderNode
    let onDropPDFs: ([URL]) -> Void
    let onCreateSubfolder: () -> Void
    let onDeleteFolder: (() -> Void)?
    @State private var isDropTargeted = false

    var body: some View {
        HStack {
            Label(node.name, systemImage: node.path == "Document" ? "internaldrive" : "folder")
            Spacer()
            if node.documentCount > 0 {
                Text("\(node.documentCount)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 1)
        .background(
            isDropTargeted
                ? RoundedRectangle(cornerRadius: 5).fill(Color.accentColor.opacity(0.22))
                : nil
        )
        .dropDestination(for: URL.self) { items, _ in
            guard !items.isEmpty else { return false }
            onDropPDFs(items)
            return true
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
        .contextMenu {
            Button("New Subfolder…") {
                onCreateSubfolder()
            }
            if let onDeleteFolder {
                Divider()
                Button("Delete Folder", role: .destructive) {
                    onDeleteFolder()
                }
            }
        }
    }
}
