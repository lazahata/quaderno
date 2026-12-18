import AppKit
import QuadernoKit
import SwiftUI
import UniformTypeIdentifiers

struct BookBrowserView: View {
    @Bindable var appState: AppState
    @State private var isDropTargeted = false
    @State private var booksPendingDelete: [QuadernoEntry] = []

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()

            ZStack {
                if appState.filteredBooks.isEmpty {
                    emptyStateView
                } else if appState.viewMode == .list {
                    listView
                } else {
                    gridView
                }

                if isDropTargeted {
                    dropOverlay
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .dropDestination(for: URL.self) { urls, _ in
                guard !urls.isEmpty else { return false }
                appState.uploadPDFs(from: urls, toFolderPath: appState.currentFolderPathForActions)
                return true
            } isTargeted: { targeted in
                isDropTargeted = targeted
            }
        }
        .confirmationDialog(
            "Delete \(booksPendingDelete.count == 1 ? "Book" : "\(booksPendingDelete.count) Books")?",
            isPresented: Binding(
                get: { !booksPendingDelete.isEmpty },
                set: { if !$0 { booksPendingDelete = [] } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete from Quaderno", role: .destructive) {
                let toDelete = booksPendingDelete
                booksPendingDelete = []
                Task { await appState.deleteBooks(toDelete) }
            }
            Button("Cancel", role: .cancel) {
                booksPendingDelete = []
            }
        } message: {
            if booksPendingDelete.count == 1, let book = booksPendingDelete.first {
                Text("\"\(book.entryName)\" and its handwritten annotations on the Quaderno will be permanently deleted.")
            } else {
                Text("\(booksPendingDelete.count) selected books will be permanently deleted from your Quaderno.")
            }
        }
    }

    private var headerBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(appState.currentHeaderTitle)
                    .font(.headline)
                HStack(spacing: 8) {
                    Text("\(appState.filteredBooks.count) \(appState.filteredBooks.count == 1 ? "book" : "books")")
                    if case .folder(let path) = appState.sidebarSelection {
                        Text("•").foregroundStyle(.tertiary)
                        Text(path).textSelection(.enabled)
                    }
                    if !appState.selectedBooks.isEmpty {
                        Text("•").foregroundStyle(.tertiary)
                        Text("\(appState.selectedBooks.count) selected")
                            .foregroundStyle(Color.accentColor)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer()

            if !appState.selectedBooks.isEmpty {
                HStack(spacing: 6) {
                    Button {
                        downloadSelectedBooks(appState.selectedBooks)
                    } label: {
                        Label("Download", systemImage: "square.and.arrow.down")
                    }
                    .controlSize(.small)

                    Button(role: .destructive) {
                        booksPendingDelete = appState.selectedBooks
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                    .controlSize(.small)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var listView: some View {
        List(appState.filteredBooks, selection: $appState.selectedBookIDs) { book in
            BookListRow(book: book)
                .tag(book.id)
                .contextMenu {
                    bookContextMenu(for: book)
                }
                .onTapGesture(count: 2) {
                    Task { await appState.openOnQuaderno(book) }
                }
        }
        .listStyle(.inset(alternatesRowBackgrounds: true))
    }

    private var gridView: some View {
        let columns = [GridItem(.adaptive(minimum: 155, maximum: 190), spacing: 16)]
        return ScrollView {
            LazyVGrid(columns: columns, spacing: 16) {
                ForEach(appState.filteredBooks) { book in
                    let isSelected = appState.selectedBookIDs.contains(book.id)
                    BookGridCard(book: book, isSelected: isSelected)
                        .onTapGesture {
                            if NSEvent.modifierFlags.contains(.command) {
                                if isSelected {
                                    appState.selectedBookIDs.remove(book.id)
                                } else {
                                    appState.selectedBookIDs.insert(book.id)
                                }
                            } else {
                                appState.selectedBookIDs = [book.id]
                            }
                        }
                        .onTapGesture(count: 2) {
                            Task { await appState.openOnQuaderno(book) }
                        }
                        .contextMenu {
                            bookContextMenu(for: book)
                        }
                }
            }
            .padding(16)
        }
    }

    @ViewBuilder
    private func bookContextMenu(for book: QuadernoEntry) -> some View {
        let targets = appState.selectedBookIDs.contains(book.id) && appState.selectedBooks.count > 1
            ? appState.selectedBooks
            : [book]

        if targets.count == 1 {
            Button {
                Task { await appState.openOnQuaderno(book) }
            } label: {
                Label("Open on Quaderno", systemImage: "ipad.and.arrow.forward")
            }

            Button {
                appState.selectedBookIDs = [book.id]
                appState.showInspector = true
                Task { _ = await appState.loadPreview(for: book) }
            } label: {
                Label("Load PDF Preview", systemImage: "doc.text.magnifyingglass")
            }

            Divider()
        }

        Button {
            downloadSelectedBooks(targets)
        } label: {
            Label(
                targets.count == 1 ? "Download to Mac…" : "Download \(targets.count) Books…",
                systemImage: "square.and.arrow.down"
            )
        }

        if targets.count == 1 {
            Button {
                appState.bookToRenameOrMove = book
            } label: {
                Label("Rename / Move…", systemImage: "folder.badge.gearshape")
            }

            Button {
                Task { await appState.duplicateBook(book) }
            } label: {
                Label("Duplicate", systemImage: "plus.square.on.square")
            }
        }

        Divider()

        Button(role: .destructive) {
            booksPendingDelete = targets
        } label: {
            Label(
                targets.count == 1 ? "Delete from Quaderno" : "Delete \(targets.count) Books",
                systemImage: "trash"
            )
        }
    }

    private var emptyStateView: some View {
        ContentUnavailableView {
            Label(
                appState.searchText.isEmpty ? "No Books Here" : "No Matching Books",
                systemImage: appState.searchText.isEmpty ? "doc.richtext" : "magnifyingglass"
            )
        } description: {
            if appState.searchText.isEmpty {
                Text("Drag and drop PDF files here to upload them to \(appState.currentFolderPathForActions).")
            } else {
                Text("No books matched \"\(appState.searchText)\".")
            }
        } actions: {
            if appState.searchText.isEmpty {
                Button("Upload PDFs…") {
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [.pdf]
                    panel.allowsMultipleSelection = true
                    panel.canChooseDirectories = true
                    panel.prompt = "Upload to Quaderno"
                    if panel.runModal() == .OK {
                        appState.uploadPDFs(from: panel.urls)
                    }
                }
            } else {
                Button("Clear Search") {
                    appState.searchText = ""
                }
            }
        }
    }

    private var dropOverlay: some View {
        RoundedRectangle(cornerRadius: 12)
            .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, dash: [8, 5]))
            .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                VStack(spacing: 8) {
                    Image(systemName: "arrow.up.doc.fill")
                        .font(.system(size: 36))
                        .foregroundStyle(Color.accentColor)
                    Text("Drop PDFs to Upload")
                        .font(.title3.bold())
                    Text("Destination: \(appState.currentFolderPathForActions)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .padding(24)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
            .padding(12)
            .allowsHitTesting(false)
    }

    private func downloadSelectedBooks(_ books: [QuadernoEntry]) {
        guard !books.isEmpty else { return }
        if books.count == 1, let single = books.first {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.pdf]
            panel.nameFieldStringValue = single.entryName
            if panel.runModal() == .OK, let dest = panel.url {
                let dir = dest.deletingLastPathComponent()
                if dest.lastPathComponent == single.entryName {
                    appState.downloadBooks([single], toDirectory: dir)
                } else {
                    // Preserve custom filename chosen by user
                    let customEntry = QuadernoEntry(
                        entryID: single.entryID,
                        entryName: dest.lastPathComponent,
                        entryPath: single.entryPath,
                        entryType: .document
                    )
                    appState.downloadBooks([customEntry], toDirectory: dir)
                }
            }
        } else {
            let panel = NSOpenPanel()
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.canCreateDirectories = true
            panel.prompt = "Download \(books.count) PDFs Here"
            if panel.runModal() == .OK, let dir = panel.url {
                appState.downloadBooks(books, toDirectory: dir)
            }
        }
    }
}

private struct BookListRow: View {
    let book: QuadernoEntry

    var body: some View {
        HStack(spacing: 12) {
            ZStack(alignment: .topTrailing) {
                Image(systemName: "doc.richtext.fill")
                    .font(.title2)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 28)
                if book.isUnread {
                    Circle()
                        .fill(Color.blue)
                        .frame(width: 7, height: 7)
                        .offset(x: 2, y: -2)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(book.displayTitle)
                    .font(.body.weight(.medium))
                    .lineLimit(1)

                HStack(spacing: 6) {
                    if let author = book.author, !author.isEmpty {
                        Text(author)
                        Text("•")
                    }
                    Text(book.parentPath)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }

            Spacer(minLength: 12)

            if let total = book.totalPage, total > 0 {
                VStack(alignment: .trailing, spacing: 3) {
                    Text("p. \(book.currentPage ?? 1) / \(total)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    if let progress = book.readingProgress {
                        ProgressView(value: progress)
                            .progressViewStyle(.linear)
                            .frame(width: 68)
                    }
                }
            }

            if let size = book.fileSize {
                Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 68, alignment: .trailing)
            }

            if let date = book.modifiedDate ?? book.createdDate {
                Text(date, style: .date)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 88, alignment: .trailing)
            }
        }
        .padding(.vertical, 3)
    }
}

private struct BookGridCard: View {
    let book: QuadernoEntry
    let isSelected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color(nsColor: .controlBackgroundColor))
                    .aspectRatio(0.74, contentMode: .fit)
                    .overlay {
                        VStack(spacing: 8) {
                            Image(systemName: "doc.richtext")
                                .font(.system(size: 34))
                                .foregroundStyle(Color.accentColor)
                            if let total = book.totalPage {
                                Text("\(total) pages")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(isSelected ? Color.accentColor : Color.secondary.opacity(0.2), lineWidth: isSelected ? 2 : 1)
                    )

                if book.isUnread {
                    Text("NEW")
                        .font(.system(size: 9, weight: .bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.accentColor, in: Capsule())
                        .foregroundStyle(.white)
                        .padding(6)
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(book.displayTitle)
                    .font(.callout.weight(.medium))
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if let author = book.author, !author.isEmpty {
                    Text(author)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                if let progress = book.readingProgress {
                    ProgressView(value: progress)
                        .progressViewStyle(.linear)
                }
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(isSelected ? Color.accentColor.opacity(0.12) : Color.clear)
        )
    }
}
