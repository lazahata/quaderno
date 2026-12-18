import AppKit
import SwiftUI

struct TransferQueueView: View {
    var transferManager: TransferManager

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Transfers")
                    .font(.headline)
                Spacer()
                if transferManager.items.contains(where: { !$0.status.isActive }) {
                    Button("Clear Finished") {
                        transferManager.clearFinished()
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider()

            if transferManager.items.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "arrow.up.arrow.down.circle")
                        .font(.title)
                        .foregroundStyle(.secondary)
                    Text("No recent transfers")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(28)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(transferManager.items) { item in
                            transferRow(item)
                            Divider()
                        }
                    }
                }
                .frame(maxHeight: 320)
            }
        }
        .frame(width: 350)
    }

    private func transferRow(_ item: TransferItem) -> some View {
        HStack(spacing: 10) {
            Image(systemName: item.kind == .upload ? "arrow.up.doc.fill" : "arrow.down.doc.fill")
                .font(.title3)
                .foregroundStyle(item.kind == .upload ? .blue : .green)

            VStack(alignment: .leading, spacing: 4) {
                Text(item.fileName)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)

                switch item.status {
                case .queued:
                    Text("Queued…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                case .inProgress(let progress):
                    ProgressView(value: progress)
                        .progressViewStyle(.linear)
                    Text("\(item.kind.rawValue)ing • \(Int(progress * 100))%")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                case .completed:
                    Text("\(item.kind.rawValue) completed")
                        .font(.caption)
                        .foregroundStyle(.green)
                case .failed(let message):
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                case .cancelled:
                    Text("Cancelled")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            if item.status.isActive {
                Button {
                    transferManager.cancel(id: item.id)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("Cancel transfer")
            } else if case .completed = item.status, item.kind == .download {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([item.localURL])
                } label: {
                    Image(systemName: "magnifyingglass.circle")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("Reveal in Finder")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}
