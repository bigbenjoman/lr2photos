import CryptoKit
import Foundation
import ImageIO

public enum Hashing {
    public static func sha256(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try autoreleasepool(invoking: { try handle.read(upToCount: 4 << 20) }), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hex(hasher.finalize())
    }
    public static func sha256(_ data: Data) -> String { hex(SHA256.hash(data: data)) }
    private static func hex<D: Sequence>(_ d: D) -> String where D.Element == UInt8 {
        d.map { String(format: "%02x", $0) }.joined()
    }

    /// Hashes many files at once with bounded I/O concurrency. Unreadable files map to nil.
    public static func sha256(_ urls: [URL], width: Int = 4) -> [URL: String] {
        var out: [URL: String] = [:]
        let lock = NSLock()
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = width
        for url in urls {
            queue.addOperation {
                guard let h = try? sha256(url) else { return }
                lock.lock(); out[url] = h; lock.unlock()
            }
        }
        queue.waitUntilAllOperationsAreFinished()
        return out
    }

    /// Hash of the decoded pixels. Lightroom's export rewrites metadata in HEIC/JPEG/PNG but not the picture,
    /// so this pairs an exported file with its byte-exact original.
    public static func pixels(_ url: URL) -> String? {
        guard let s = CGImageSourceCreateWithURL(url as CFURL, nil), let i = CGImageSourceCreateImageAtIndex(s, 0, nil),
              let d = i.dataProvider?.data as Data? else { return nil }
        return "\(i.width)x\(i.height)-" + sha256(d)
    }
}
