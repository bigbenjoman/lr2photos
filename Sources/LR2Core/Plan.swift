import Foundation

public struct PlanItem: Codable, Equatable {
    public enum Status: String, Codable {
        case ready
        case needsOriginal      // no byte-exact original found on disk
        case needsRender        // edited in Lightroom, no full-size render supplied
        case ambiguousRender    // more than one render could belong to it
    }
    public var sha256: String
    public var catalogIDs: [String]
    public var fileName: String
    public var captureDate: String?
    public var edited: Bool
    public var original: String?
    public var render: String?
    public var sidecar: String?
    public var exported: String?
    public var status: Status
}

public enum Planner {
    /// - originals: SHA-256 to path, computed from file contents (never from names).
    /// - renders:   SHA-256 of the original to candidate render paths (see RenderMatcher).
    /// - exported:  SHA-256 of a catalog photo to its file in the Original + Settings export.
    /// - editedOverride: Lightroom's own HasSettings flag, by SHA-256, where the export has it.
    public static func plan(photos: [CatalogPhoto], originals: [String: String], renders: [String: [String]],
                            exported: [String: String] = [:], sidecars: [String: String] = [:],
                            editedOverride: [String: Bool] = [:]) -> [PlanItem] {
        return Dictionary(grouping: photos, by: \.sha256).map { sha, group in
            // Identical bytes imported twice become one photo; prefer the edited record.
            let p = group.sorted { ($0.edited ? 0 : 1, $0.id) < ($1.edited ? 0 : 1, $1.id) }[0]
            let edited = editedOverride[sha] ?? p.edited
            let candidates = edited ? (renders[sha] ?? []) : []
            let status: PlanItem.Status
            if originals[sha] == nil { status = .needsOriginal }
            else if !edited { status = .ready }
            else if candidates.isEmpty { status = .needsRender }
            else if candidates.count > 1 { status = .ambiguousRender }
            else { status = .ready }
            return PlanItem(sha256: sha, catalogIDs: group.map(\.id).sorted(), fileName: p.fileName,
                            captureDate: p.captureDate, edited: edited, original: originals[sha],
                            render: status == .ready && edited ? candidates[0] : nil,
                            sidecar: sidecars[sha], exported: exported[sha], status: status)
        }.sorted { ($0.fileName, $0.sha256) < ($1.fileName, $1.sha256) }
    }
}

/// Decides which original a rendered file belongs to. Camera counters restart, so one filename often means
/// several photos; a name alone is accepted only when it can mean just one.
public struct RenderMatcher {
    private var byExportName: [String: Set<String>] = [:]
    private var byName: [String: Set<String>] = [:]
    private var byStem: [String: Set<String>] = [:]
    private var hashes: Set<String> = []

    /// - exportOwners: exported file name and the SHA-256 of the photo its contents were proven to be.
    public init(catalog: [CatalogPhoto], exportOwners: [(name: String, sha256: String)]) {
        for e in exportOwners { byExportName[e.name.lowercased(), default: []].insert(e.sha256) }
        for p in catalog {
            let n = p.fileName.lowercased()
            hashes.insert(p.sha256)
            byName[n, default: []].insert(p.sha256)
            byStem[(n as NSString).deletingPathExtension, default: []].insert(p.sha256)
        }
    }
    /// "DSC1-2.ARW.jpg" was rendered from exported file "DSC1-2.ARW"; "DSC1.jpg" is a plain Lightroom export.
    public func owner(ofRender file: String) -> String? {
        let base = (file.lowercased() as NSString).deletingPathExtension
        // render-plan.py names files by the original's SHA-256, which cannot be mistaken for another photo.
        if base.count == 64, base.allSatisfy(\.isHexDigit) { return hashes.contains(base) ? base : nil }
        for table in [byExportName, byName, byStem] {
            if let s = table[base] { return s.count == 1 ? s.first : nil }
        }
        return nil
    }
}
