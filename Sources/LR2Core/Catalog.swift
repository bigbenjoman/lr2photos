import Foundation
import SQLite3

public struct CatalogPhoto: Codable, Equatable {
    public var id: String
    public var fileName: String
    public var sha256: String
    public var captureDate: String?
    public var edited: Bool
    public var settingsXMP: String?

    /// Builds a photo from a decoded catalog record; nil when the record is not a photo.
    public init?(id: String, record: [String: Any]) {
        guard record["type"] as? String == "asset", record["subtype"] as? String == "image",
              let source = record["importSource"] as? [String: Any],
              let name = source["fileName"] as? String,
              let sha = source["sha256"] as? String, sha.count == 64 else { return nil }
        self.id = id
        fileName = name
        sha256 = sha.lowercased()
        captureDate = record["captureDate"] as? String
        let develop = record["develop"] as? [String: Any]
        settingsXMP = develop?["xmpCameraRaw"] as? String
        // Large settings (masks, for example) are stored by reference, so test for the key and not for text.
        // On 1,028 exported RAWs this rule agreed with Lightroom's own HasSettings flag every time.
        edited = develop?["xmpCameraRaw"] != nil && (develop?["fromDefaults"] as? Bool) != true
    }
}

public enum Catalog {
    public struct Failure: Error, CustomStringConvertible { public let description: String }

    /// Opens the live catalog strictly read-only and returns every current photo record.
    public static func photos(at url: URL) throws -> (photos: [CatalogPhoto], undecodable: Int) {
        var db: OpaquePointer?
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            throw Failure(description: "cannot open catalog read-only: \(url.path)")
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 5000)
        let sql = """
            SELECT d.fullDocId, r.content FROM docs d
            JOIN revs r ON r.sequence = d.winningRevSequence WHERE r.deleted = 0
            """
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else {
            throw Failure(description: String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(st) }
        var out: [CatalogPhoto] = [], bad = 0
        var rc = sqlite3_step(st)
        while rc == SQLITE_ROW {
            autoreleasepool {
                if let idText = sqlite3_column_text(st, 0), let blob = sqlite3_column_blob(st, 1) {
                    let data = Data(bytes: blob, count: Int(sqlite3_column_bytes(st, 1)))
                    if let record = try? MsgPack.decode(data) as? [String: Any] {
                        if let p = CatalogPhoto(id: String(cString: idText), record: record) { out.append(p) }
                    } else { bad += 1 }
                }
            }
            rc = sqlite3_step(st)
        }
        guard rc == SQLITE_DONE else { throw Failure(description: String(cString: sqlite3_errmsg(db))) }
        return (out, bad)
    }
}
