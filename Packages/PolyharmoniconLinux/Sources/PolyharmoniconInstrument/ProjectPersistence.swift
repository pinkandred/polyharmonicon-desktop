import Foundation

/// Errors deliberately distinguish unreadable/corrupt input from encoding and write failures.
/// The UI maps these cases to the existing hardware-display messages in AppState.
enum ProjectPersistenceError: Error {
    case missing
    case unreadable(Error)
    case corrupt(Error)
    case encoding(Error)
    case recoveryCopy(Error)
    case write(Error)
}

/// Isolated project-file seam used by the app and by release regression tests.
/// All paths supplied by callers are testable directories; production passes Documents/Projects.
struct ProjectFileStore {
    typealias DataWriter = (Data, URL) throws -> Void
    typealias FileCopier = (URL, URL) throws -> Void

    let directory: URL
    private let fileManager: FileManager
    private let writer: DataWriter
    private let copier: FileCopier

    init(directory: URL,
         fileManager: FileManager = .default,
         writer: @escaping DataWriter = { data, url in
             try data.write(to: url, options: .atomic)
         },
         copier: @escaping FileCopier = { source, destination in
             try FileManager.default.copyItem(at: source, to: destination)
         }) {
        self.directory = directory
        self.fileManager = fileManager
        self.writer = writer
        self.copier = copier
    }

    func fileURL(slot: Int) -> URL {
        directory.appendingPathComponent("project_\(slot + 1).json")
    }

    func load(slot: Int) throws -> ProjectSnapshot {
        let url = fileURL(slot: slot)
        guard fileManager.fileExists(atPath: url.path) else { throw ProjectPersistenceError.missing }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw ProjectPersistenceError.unreadable(error)
        }
        do {
            return try JSONDecoder().decode(ProjectSnapshot.self, from: data)
        } catch {
            throw ProjectPersistenceError.corrupt(error)
        }
    }

    @discardableResult
    func save(_ snapshot: ProjectSnapshot, slot: Int) throws -> URL? {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = fileURL(slot: slot)
        let exists = fileManager.fileExists(atPath: url.path)

        // A preflight decode protects the last known-good project from accidental overwrite.
        // Read errors and decode errors stay distinct for the display.
        var existing: Data?
        if exists {
            let bytes: Data
            do { bytes = try Data(contentsOf: url) }
            catch { throw ProjectPersistenceError.unreadable(error) }
            do { _ = try JSONDecoder().decode(ProjectSnapshot.self, from: bytes) }
            catch { throw ProjectPersistenceError.corrupt(error) }
            existing = bytes
        }

        let data: Data
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            data = try encoder.encode(snapshot)
        } catch {
            throw ProjectPersistenceError.encoding(error)
        }

        // Nothing changed since the last save (the common background autosave): leave the file
        // and its recovery history alone rather than churning a full copy of the project.
        if let existing, existing == data { return nil }

        var recoveryURL: URL?
        if exists {
            let recovery = directory.appendingPathComponent(
                "\(recoveryPrefix(slot: slot))\(Self.recoveryStamp())-\(UUID().uuidString.prefix(8)).json")
            do {
                try copier(url, recovery)
                recoveryURL = recovery
            } catch {
                throw ProjectPersistenceError.recoveryCopy(error)
            }
        }

        do {
            try writer(data, url)
        } catch {
            throw ProjectPersistenceError.write(error)
        }
        pruneRecoveryCopies(slot: slot)
        return recoveryURL
    }

    // MARK: - Recovery history

    /// Previous versions kept per slot. Projects embed their samples, so each copy can be
    /// several MB — an unbounded history would silently fill the iPad.
    static let recoveryCopiesKept = 3

    private func recoveryPrefix(slot: Int) -> String { "project_\(slot + 1).recovery-" }

    private static func recoveryStamp() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyyMMdd'T'HHmmss.SSS"
        return f.string(from: Date())
    }

    /// Recovery copies for a slot, newest first.
    func recoveryCopies(slot: Int) -> [URL] {
        let prefix = recoveryPrefix(slot: slot)
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        let items = (try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)) ?? []
        return items
            .filter { $0.lastPathComponent.hasPrefix(prefix) && $0.pathExtension == "json" }
            .sorted { a, b in
                // Timestamped names sort chronologically; legacy UUID-only names fall back to mtime.
                let da = (try? a.resourceValues(forKeys: Set(keys)).contentModificationDate) ?? .distantPast
                let db = (try? b.resourceValues(forKeys: Set(keys)).contentModificationDate) ?? .distantPast
                return da != db ? da > db : a.lastPathComponent > b.lastPathComponent
            }
    }

    /// Best-effort: a failed prune never fails the save it follows.
    private func pruneRecoveryCopies(slot: Int) {
        for stale in recoveryCopies(slot: slot).dropFirst(Self.recoveryCopiesKept) {
            try? fileManager.removeItem(at: stale)
        }
    }
}
