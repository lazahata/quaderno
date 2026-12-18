import AppKit
import QuadernoKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Bindable var appState: AppState

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                if appState.connectionState.isConnected {
                    connectedWorkspace
                } else {
                    ConnectionHubView(appState: appState, isModal: false)
                }
            }

            if let toast = appState.toastMessage {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text(toast)
                        .font(.callout)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.regularMaterial, in: Capsule())
                .shadow(color: .black.opacity(0.15), radius: 8, y: 4)
                .padding(.bottom, 16)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: appState.toastMessage)
        .sheet(isPresented: $appState.showConnectionSheet) {
            ConnectionHubView(appState: appState, isModal: true)
                .frame(minWidth: 560, minHeight: 460)
        }
        .sheet(isPresented: $appState.showPairingSheet) {
            PairingWizardView(
                appState: appState,
                initialAddress: appState.pairingPrefillAddress
            )
        }
        .sheet(isPresented: $appState.showImportSheet) {
            ImportCredentialsSheet(appState: appState)
        }
        .sheet(isPresented: $appState.showNewFolderSheet) {
            NewFolderSheet(
                appState: appState,
                parentPath: appState.newFolderParentPath
            )
        }
        .sheet(item: $appState.bookToRenameOrMove) { book in
            RenameMoveSheet(appState: appState, book: book)
        }
    }

    private var connectedWorkspace: some View {
        NavigationSplitView {
            SidebarView(appState: appState)
                .navigationSplitViewColumnWidth(min: 230, ideal: 260, max: 320)
        } detail: {
            HSplitView {
                VStack(spacing: 0) {
                    if let errorBanner = appState.errorBanner {
                        errorBannerView(errorBanner)
                    }
                    BookBrowserView(appState: appState)
                }
                .frame(minWidth: 460, maxWidth: .infinity, maxHeight: .infinity)

                if appState.showInspector {
                    BookInspectorView(appState: appState)
                        .frame(minWidth: 280, idealWidth: 340, maxWidth: 480)
                }
            }
        }
        .searchable(text: $appState.searchText, placement: .toolbar, prompt: "Search books, authors, paths")
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button {
                    Task { await appState.refreshAll() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .help("Refresh library and device status (⌘R)")
                .disabled(appState.isRefreshingLibrary)
            }

            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    presentUploadPicker()
                } label: {
                    Label("Upload PDF", systemImage: "square.and.arrow.up")
                }
                .help("Upload PDF books to \(appState.currentFolderPathForActions) (⌘U)")

                Button {
                    appState.newFolderParentPath = appState.currentFolderPathForActions
                    appState.showNewFolderSheet = true
                } label: {
                    Label("New Folder", systemImage: "folder.badge.plus")
                }
                .help("Create a new folder inside \(appState.currentFolderPathForActions)")

                Picker("View Mode", selection: $appState.viewMode) {
                    Label("List", systemImage: "list.bullet").tag(BrowserViewMode.list)
                    Label("Grid", systemImage: "square.grid.2x2").tag(BrowserViewMode.grid)
                }
                .pickerStyle(.segmented)
                .help("Switch between List and Grid view")

                Menu {
                    ForEach(BookSortField.allCases) { field in
                        Button {
                            if appState.sortField == field {
                                appState.sortAscending.toggle()
                            } else {
                                appState.sortField = field
                                appState.sortAscending = (field == .title || field == .author)
                            }
                        } label: {
                            HStack {
                                Text(field.rawValue)
                                if appState.sortField == field {
                                    Image(systemName: appState.sortAscending ? "chevron.up" : "chevron.down")
                                }
                            }
                        }
                    }
                } label: {
                    Label("Sort", systemImage: "arrow.up.arrow.down")
                }
                .help("Sort books")

                Button {
                    appState.showTransferPopover.toggle()
                } label: {
                    if appState.transferManager.hasActiveTransfers {
                        HStack(spacing: 4) {
                            ProgressView(value: appState.transferManager.overallProgress)
                                .progressViewStyle(.circular)
                                .controlSize(.small)
                            Text("\(appState.transferManager.activeCount)")
                                .font(.caption.monospacedDigit())
                        }
                    } else {
                        Label("Transfers", systemImage: "arrow.up.arrow.down.circle")
                    }
                }
                .help("Show upload/download transfer queue")
                .popover(isPresented: $appState.showTransferPopover, arrowEdge: .bottom) {
                    TransferQueueView(transferManager: appState.transferManager)
                }

                Button {
                    appState.showInspector.toggle()
                } label: {
                    Label("Inspector", systemImage: "sidebar.right")
                }
                .help("Toggle book inspector & PDF preview")
            }
        }
    }

    private func errorBannerView(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(.callout)
                .lineLimit(2)
            Spacer()
            Button("Dismiss") {
                appState.errorBanner = nil
            }
            .buttonStyle(.borderless)
            .font(.callout)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(0.14))
    }

    private func presentUploadPicker() {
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
