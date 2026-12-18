import Foundation
import Observation

/// Represents an active, queued, or completed PDF upload/download transfer.
public struct TransferItem: Identifiable, Sendable {
    public enum Kind: String, Sendable {
        case upload = "Upload"
        case download = "Download"
    }

    public enum Status: Sendable, Equatable {
        case queued
        case inProgress(Double)
        case completed
        case failed(String)
        case cancelled

        public var isActive: Bool {
            switch self {
            case .queued, .inProgress: return true
            case .completed, .failed, .cancelled: return false
            }
        }
    }

    public let id: UUID
    public let kind: Kind
    public let fileName: String
    public let remotePath: String
    public let localURL: URL
    public var status: Status
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        kind: Kind,
        fileName: String,
        remotePath: String,
        localURL: URL,
        status: Status = .queued,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.fileName = fileName
        self.remotePath = remotePath
        self.localURL = localURL
        self.status = status
        self.createdAt = createdAt
    }
}

/// Manages concurrent/sequential PDF transfers with progress tracking and cancellation.
@MainActor
@Observable
public final class TransferManager {
    public private(set) var items: [TransferItem] = []
    private var tasks: [UUID: Task<Void, Never>] = [:]

    public init() {}

    public var activeCount: Int {
        items.filter { $0.status.isActive }.count
    }

    public var hasActiveTransfers: Bool {
        activeCount > 0
    }

    public var overallProgress: Double {
        let active = items.filter { $0.status.isActive }
        guard !active.isEmpty else { return 0 }
        let sum = active.reduce(0.0) { acc, item in
            switch item.status {
            case .inProgress(let p): return acc + p
            default: return acc
            }
        }
        return sum / Double(active.count)
    }

    @discardableResult
    public func addTransfer(
        kind: TransferItem.Kind,
        fileName: String,
        remotePath: String,
        localURL: URL,
        operation: @escaping @Sendable (@escaping @Sendable (Double) -> Void) async throws -> Void,
        onComplete: (@MainActor () async -> Void)? = nil
    ) -> UUID {
        let item = TransferItem(
            kind: kind,
            fileName: fileName,
            remotePath: remotePath,
            localURL: localURL,
            status: .queued
        )
        items.insert(item, at: 0)
        let id = item.id

        let task = Task { [weak self] in
            guard let self else { return }
            self.updateStatus(id: id, status: .inProgress(0))
            do {
                try await operation { [weak self] progress in
                    Task { @MainActor [weak self] in
                        self?.updateProgress(id: id, progress: progress)
                    }
                }
                if Task.isCancelled {
                    self.updateStatus(id: id, status: .cancelled)
                } else {
                    self.updateStatus(id: id, status: .completed)
                    await onComplete?()
                }
            } catch is CancellationError {
                self.updateStatus(id: id, status: .cancelled)
            } catch {
                self.updateStatus(id: id, status: .failed(error.localizedDescription))
            }
            self.tasks.removeValue(forKey: id)
        }

        tasks[id] = task
        return id
    }

    public func cancel(id: UUID) {
        tasks[id]?.cancel()
        tasks.removeValue(forKey: id)
        updateStatus(id: id, status: .cancelled)
    }

    public func clearFinished() {
        items.removeAll { !$0.status.isActive }
    }

    private func updateProgress(id: UUID, progress: Double) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        if case .inProgress = items[idx].status {
            items[idx].status = .inProgress(min(max(progress, 0), 1))
        }
    }

    private func updateStatus(id: UUID, status: TransferItem.Status) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].status = status
    }
}
