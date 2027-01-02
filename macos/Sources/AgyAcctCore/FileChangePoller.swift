import Foundation

public struct FileFingerprint: Equatable, Sendable {
    public let exists: Bool
    public let mtime: TimeInterval
    public let size: UInt64
    public let inode: UInt64

    public static let missing = FileFingerprint(exists: false, mtime: 0, size: 0, inode: 0)

    public static func capture(atPath path: String, fileManager: FileManager = .default) -> FileFingerprint {
        guard let attrs = try? fileManager.attributesOfItem(atPath: path) else {
            return .missing
        }
        let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let size = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        let inode = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
        return FileFingerprint(exists: true, mtime: mtime, size: size, inode: inode)
    }
}

public enum WatchedFileKind: Hashable, Sendable {
    case quota
    case meta
}

/// Lightweight atomic-rename-safe file poller active strictly while the popover is open.
@MainActor
public final class FileChangePoller {
    private let paths: [WatchedFileKind: String]
    private let intervalSeconds: TimeInterval
    private let onChange: @MainActor (Set<WatchedFileKind>) -> Void

    private var snapshots: [WatchedFileKind: FileFingerprint] = [:]
    private var pollTask: Task<Void, Never>?

    public var isRunning: Bool {
        pollTask != nil
    }

    public init(
        paths: [WatchedFileKind: String] = FileChangePoller.defaultWatchedPaths(),
        intervalSeconds: TimeInterval = 2.0,
        onChange: @escaping @MainActor (Set<WatchedFileKind>) -> Void
    ) {
        self.paths = paths
        self.intervalSeconds = max(0.1, intervalSeconds)
        self.onChange = onChange
    }

    public static func defaultWatchedPaths(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [WatchedFileKind: String] {
        let cacheBase: URL
        if let xdg = environment["XDG_CACHE_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !xdg.isEmpty
        {
            cacheBase = URL(fileURLWithPath: xdg)
        } else {
            cacheBase = homeDirectory.appendingPathComponent(".cache")
        }
        let quotaPath = cacheBase.appendingPathComponent("agy-acct/quota.json").path
        let metaPath = homeDirectory.appendingPathComponent(".gemini/antigravity-cli/accounts/.meta.json").path
        return [
            .quota: quotaPath,
            .meta: metaPath,
        ]
    }

    public func start() {
        stop()
        snapshots = captureAll()
        let sleepNs = UInt64(intervalSeconds * 1_000_000_000)
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(nanoseconds: sleepNs)
                } catch {
                    break
                }
                guard let self, !Task.isCancelled else { break }
                self.checkOnce()
            }
        }
    }

    public func stop() {
        pollTask?.cancel()
        pollTask = nil
    }

    /// Refresh stored fingerprints without firing `onChange` (suppresses self-triggered reloads).
    public func syncSnapshots() {
        snapshots = captureAll()
    }

    public func checkOnce() {
        let current = captureAll()
        var changed: Set<WatchedFileKind> = []
        for (kind, fp) in current {
            if snapshots[kind] != fp {
                changed.insert(kind)
            }
        }
        snapshots = current
        if !changed.isEmpty {
            onChange(changed)
        }
    }

    private func captureAll() -> [WatchedFileKind: FileFingerprint] {
        var result: [WatchedFileKind: FileFingerprint] = [:]
        for (kind, path) in paths {
            result[kind] = FileFingerprint.capture(atPath: path)
        }
        return result
    }
}
