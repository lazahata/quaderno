import QuadernoKit
import SwiftUI

struct RenameMoveSheet: View {
    @Bindable var appState: AppState
    let book: QuadernoEntry

    @Environment(\.dismiss) private var dismiss
    @State private var fileName: String = ""
    @State private var selectedFolderPath: String = "Document"
    @State private var isSaving: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Rename or Move Book")
                .font(.headline)

            VStack(alignment: .leading, spacing: 4) {
                Text("File Name")
                    .font(.callout.weight(.medium))
                TextField("Book.pdf", text: $fileName)
                    .textFieldStyle(.roundedBorder)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Destination Folder")
                    .font(.callout.weight(.medium))
                Picker("Folder", selection: $selectedFolderPath) {
                    ForEach(appState.folderPathsSorted, id: \.self) { path in
                        Text(path).tag(path)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: .infinity)
            }

            HStack {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Save") {
                    isSaving = true
                    Task {
                        await appState.moveOrRenameBook(
                            book,
                            destinationFolderPath: selectedFolderPath,
                            newFileName: fileName
                        )
                        isSaving = false
                        dismiss()
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(isSaving || fileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 400)
        .onAppear {
            fileName = book.entryName
            selectedFolderPath = book.parentPath.isEmpty ? "Document" : book.parentPath
        }
    }
}
