import Foundation

/// Append-only, fsynced record of imports. A "pending" line is written before Photos commits, so a
/// crash can never lead to a silent second import.
public final class Ledger {
    public struct Entry: Codable, Equatable {
        public enum State: String, Codable { case pending, done, failed }
        public var sha256: String
        public var localIdentifier: String
        public var library: String
        public var state: State
        public init(sha256: String, localIdentifier: String, library: String, state: State) {
            self.sha256 = sha256; self.localIdentifier = localIdentifier
            self.library = library; self.state = state
        }
    }
    private let handle: FileHandle
    private var latest: [String: Entry] = [:]
    private let library: String

    public init(url: URL, library: String) throws {
        self.library = library
        if !FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        }
        for line in try Data(contentsOf: url).split(separator: 0x0a) {
            // A torn final line is the only expected damage; anything it described was never committed.
            if let e = try? JSONDecoder().decode(Entry.self, from: Data(line)), e.library == library { latest[e.sha256] = e }
        }
        handle = try FileHandle(forUpdating: url)
        let end = try handle.seekToEnd()
        if end > 0 {
            try handle.seek(toOffset: end - 1)
            let last = try handle.read(upToCount: 1)
            if last != Data([0x0a]) { try handle.write(contentsOf: Data([0x0a])) }
        }
    }
    public func entry(for sha: String) -> Entry? { latest[sha] }
    public func record(_ sha: String, id: String, _ state: Entry.State) throws {
        let e = Entry(sha256: sha, localIdentifier: id, library: library, state: state)
        try handle.write(contentsOf: try JSONEncoder().encode(e) + Data([0x0a]))
        try handle.synchronize()
        latest[sha] = e
    }
}
