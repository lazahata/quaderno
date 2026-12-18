import SwiftUI

struct NewFolderSheet: View {
    @Bindable var appState: AppState
    let parentPath: String

    @Environment(\.dismiss) private var dismiss
    @State private var folderName: String = ""
    @State private var isCreating: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("New Folder")
                .font(.headline)

            Text("Create inside: \(parentPath)")
                .font(.caption)
                .foregroundStyle(.secondary)

            TextField("Folder name", text: $folderName)
                .textFieldStyle(.roundedBorder)

            HStack {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Create") {
                    isCreating = true
                    Task {
                        await appState.createFolder(name: folderName, parentPath: parentPath)
                        isCreating = false
                        dismiss()
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(isCreating || folderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 360)
    }
}
