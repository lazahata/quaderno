import AppKit
import PDFKit
import QuadernoKit
import QuickLookUI
import SwiftUI

struct BookInspectorView: View {
    @Bindable var appState: AppState

    var body: some View {
        Group {
            if let book = appState.primarySelectedBook {
                singleBookInspector(book)
            } else if appState.selectedBooks.count > 1 {
                multiSelectionInspector(appState.selectedBooks)
            } else {
                ContentUnavailableView(
                    "No Book Selected",
                    systemImage: "sidebar.right",
                    description: Text("Select a book to inspect its metadata, reading progress, and PDF preview.")
                )
            }
        }
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.4))
    }

    private func singleBookInspector(_ book: QuadernoEntry) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Header
                VStack(alignment: .leading, spacing: 4) {
                    Text(book.displayTitle)
                        .font(.title3.bold())
                        .textSelection(.enabled)
                    if let author = book.author, !author.isEmpty {
                        Text(author)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Text(book.entryName)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .textSelection(.enabled)
                }

                // Quick actions
                HStack(spacing: 8) {
                    Button {
                        Task { await appState.openOnQuaderno(book) }
                    } label: {
                        Label("Open on Device", systemImage: "ipad.and.arrow.forward")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button {
                        saveSingleBook(book)
                    } label: {
                        Label("Export", systemImage: "square.and.arrow.down")
                    }
                    .controlSize(.small)
                }

                // Embedded PDFKit preview area
                pdfPreviewSection(for: book)

                Divider()

                // Metadata table
                VStack(alignment: .leading, spacing: 8) {
                    Text("Details")
                        .font(.headline)

                    if let total = book.totalPage, total > 0 {
                        let current = book.currentPage ?? 1
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Reading Progress")
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text("Page \(current) of \(total)")
                                    .monospacedDigit()
                            }
                            .font(.caption)
                            ProgressView(value: book.readingProgress ?? 0)
                                .progressViewStyle(.linear)
                        }
                    }

                    metadataRow("Folder", book.parentPath)
                    if let size = book.fileSize {
                        metadataRow("Size", ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                    }
                    if let created = book.createdDate {
                        metadataRow("Added", formattedDate(created))
                    }
                    if let modified = book.modifiedDate {
                        metadataRow("Modified", formattedDate(modified))
                    }
                    if let read = book.readingDate {
                        metadataRow("Last Read", formattedDate(read))
                    }
                    if let revision = book.fileRevision {
                        metadataRow("Revision", revision)
                    }
                }

                Divider()

                HStack {
                    Button("Rename / Move…") {
                        appState.bookToRenameOrMove = book
                    }
                    .controlSize(.small)

                    Spacer()

                    Button("Duplicate") {
                        Task { await appState.duplicateBook(book) }
                    }
                    .controlSize(.small)
                }
            }
            .padding(14)
        }
    }

    private func pdfPreviewSection(for book: QuadernoEntry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let cachedURL = appState.cachedPreviewURL(for: book) {
                PDFKitPreview(url: cachedURL, initialPage: max(1, book.currentPage ?? 1))
                    .frame(height: 300)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
                    )

                HStack {
                    Button {
                        NSWorkspace.shared.open(cachedURL)
                    } label: {
                        Label("Open in Preview.app", systemImage: "arrow.up.forward.app")
                    }
                    .controlSize(.small)

                    Spacer()

                    Button {
                        QuickLookHelper.shared.preview(url: cachedURL)
                    } label: {
                        Label("Quick Look", systemImage: "eye")
                    }
                    .controlSize(.small)
                }
            } else if appState.loadingPreviewID == book.entryID {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color(nsColor: .textBackgroundColor))
                    .frame(height: 180)
                    .overlay {
                        VStack(spacing: 10) {
                            ProgressView()
                            Text("Downloading PDF preview…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
            } else {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color(nsColor: .textBackgroundColor))
                    .frame(height: 160)
                    .overlay {
                        VStack(spacing: 10) {
                            Image(systemName: "doc.text.magnifyingglass")
                                .font(.title)
                                .foregroundStyle(.secondary)
                            Text("Preview includes handwritten Quaderno notes")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                            Button("Load PDF Preview") {
                                Task { _ = await appState.loadPreview(for: book) }
                            }
                            .controlSize(.small)
                        }
                        .padding()
                    }
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
                    )
            }
        }
    }

    private func multiSelectionInspector(_ books: [QuadernoEntry]) -> some View {
        let totalBytes = books.compactMap(\.fileSize).reduce(0, +)
        return VStack(spacing: 14) {
            Image(systemName: "doc.on.doc")
                .font(.system(size: 40))
                .foregroundStyle(Color.accentColor)
            Text("\(books.count) Books Selected")
                .font(.title3.bold())
            Text("Total size: \(ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file))")
                .font(.callout)
                .foregroundStyle(.secondary)

            Button {
                let panel = NSOpenPanel()
                panel.canChooseFiles = false
                panel.canChooseDirectories = true
                panel.canCreateDirectories = true
                panel.prompt = "Download \(books.count) PDFs Here"
                if panel.runModal() == .OK, let dir = panel.url {
                    appState.downloadBooks(books, toDirectory: dir)
                }
            } label: {
                Label("Download All Selected…", systemImage: "square.and.arrow.down")
            }
            .buttonStyle(.borderedProminent)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func metadataRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 72, alignment: .leading)
            Text(value)
                .font(.caption)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func formattedDate(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }

    private func saveSingleBook(_ book: QuadernoEntry) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = book.entryName
        if panel.runModal() == .OK, let dest = panel.url {
            let custom = QuadernoEntry(
                entryID: book.entryID,
                entryName: dest.lastPathComponent,
                entryPath: book.entryPath,
                entryType: .document
            )
            appState.downloadBooks([custom], toDirectory: dest.deletingLastPathComponent())
        }
    }
}

/// Embedded `PDFView` wrapper for inspecting cached Quaderno PDFs.
private struct PDFKitPreview: NSViewRepresentable {
    let url: URL
    let initialPage: Int

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.backgroundColor = .textBackgroundColor
        loadDocument(into: view)
        return view
    }

    func updateNSView(_ nsView: PDFView, context: Context) {
        if nsView.document?.documentURL != url {
            loadDocument(into: nsView)
        }
    }

    private func loadDocument(into view: PDFView) {
        guard let doc = PDFDocument(url: url) else { return }
        view.document = doc
        let pageIndex = min(max(0, initialPage - 1), max(0, doc.pageCount - 1))
        if let page = doc.page(at: pageIndex) {
            view.go(to: page)
        }
    }
}

/// Lightweight Quick Look panel controller for single cached PDF URLs.
@MainActor
private final class QuickLookHelper: NSObject, QLPreviewPanelDataSource {
    static let shared = QuickLookHelper()
    private var previewURL: URL?

    func preview(url: URL) {
        self.previewURL = url
        guard let panel = QLPreviewPanel.shared() else { return }
        panel.dataSource = self
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)
    }

    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated { previewURL == nil ? 0 : 1 }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        MainActor.assumeIsolated { previewURL as NSURL? }
    }
}
