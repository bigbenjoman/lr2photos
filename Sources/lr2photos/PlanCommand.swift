import Foundation
import LR2Core

private struct CachedHash: Codable { var size: Int; var mtime: Double; var sha: String }
private let photoTypes: Set<String> = ["arw", "nef", "cr2", "cr3", "dng", "raf", "orf", "rw2", "heic", "heif", "jpg", "jpeg", "png", "tif", "tiff", "psd"]
private let rawTypes: Set<String> = ["arw", "nef", "cr2", "cr3", "raf", "orf", "rw2"]

/// Photo files below a folder. Skips anything written in the last minute: an export may still be running.
private func photoFiles(_ dir: String) -> [(url: URL, size: Int, mtime: Double)] {
    let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
    guard let e = FileManager.default.enumerator(at: URL(fileURLWithPath: dir), includingPropertiesForKeys: Array(keys),
                                                 options: [.skipsHiddenFiles]) else { return [] }
    return e.compactMap { any in
        guard let u = any as? URL, photoTypes.contains(u.pathExtension.lowercased()),
              let v = try? u.resourceValues(forKeys: keys), v.isRegularFile == true, let s = v.fileSize, s > 0,
              let m = v.contentModificationDate else { return nil }
        let changed = (try? FileManager.default.attributesOfItem(atPath: u.path)[.creationDate] as? Date) ?? m
        guard max(m, changed) < Date(timeIntervalSinceNow: -60) else { return nil }
        return (u, s, m.timeIntervalSince1970)
    }
}

/// Lightroom adds -2, -3... when exported names clash: "DSC1-2.ARW" came from a photo called "DSC1.ARW".
private func plainName(_ u: URL) -> String {
    u.lastPathComponent.lowercased().replacingOccurrences(of: #"-\d{1,2}(\.[a-z0-9]+)$"#, with: "$1", options: .regularExpression)
}

func planCommand(_ a: Args) throws {
    let catalog = try a.need("catalog"), work = URL(fileURLWithPath: try a.need("work"))
    try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
    var (photos, bad) = try Catalog.photos(at: URL(fileURLWithPath: catalog))
    say("catalog: \(photos.count) photos, \(photos.filter(\.edited).count) with develop settings, \(bad) unreadable records")
    let sharedNames = Dictionary(grouping: photos, by: { $0.fileName.lowercased() }).mapValues { Set($0.map(\.sha256)) }
    let everyone = photos
    if let only = a["only"] {
        // Each line is a filename or the start of a SHA-256.
        let want = try String(contentsOfFile: only, encoding: .utf8).split(separator: "\n").map { $0.lowercased() }
        photos = photos.filter { p in want.contains { $0 == p.fileName.lowercased() || ($0.count >= 8 && p.sha256.hasPrefix($0)) } }
        say("limited to \(photos.count) photos listed in \(only)")
    }

    // Hash source files, remembering results so a second run is quick.
    let cacheURL = work.appendingPathComponent("hashes.json")
    var cache = (try? JSONDecoder().decode([String: CachedHash].self, from: Data(contentsOf: cacheURL))) ?? [:]
    var names: Set<String>?
    if a["only"] != nil { names = Set(photos.map { $0.fileName.lowercased() }) }
    var files: [(url: URL, size: Int, mtime: Double)] = []
    for d in a.all("originals") + a.all("export") { files += photoFiles(d) }
    if let names { files = files.filter { names.contains(plainName($0.url)) || names.contains($0.url.lastPathComponent.lowercased()) } }
    let stale = files.filter { f in cache[f.url.path].map { $0.size != f.size || $0.mtime != f.mtime } ?? true }
    let fresh = Hashing.sha256(stale.map(\.url))
    for f in stale { if let h = fresh[f.url] { cache[f.url.path] = CachedHash(size: f.size, mtime: f.mtime, sha: h) } }
    try JSONEncoder().encode(cache).write(to: cacheURL, options: .atomic)
    say("source files: \(files.count) (\(stale.count) newly hashed, \(stale.count - fresh.count) unreadable)")

    let known = Set(photos.map(\.sha256))
    var originals: [String: String] = [:], exported: [String: String] = [:], sidecars: [String: String] = [:]
    var edited: [String: Bool] = [:], unmatched = 0
    var owners: [(name: String, sha256: String)] = []
    let exportRoots = a.all("export").map { URL(fileURLWithPath: $0).standardizedFileURL.path + "/" }
    for f in files {
        let sha = cache[f.url.path]?.sha
        if let sha, known.contains(sha), originals[sha] == nil { originals[sha] = f.url.path }
        guard exportRoots.contains(where: { f.url.standardizedFileURL.path.hasPrefix($0) }) else { continue }
        // RAW exports are byte-exact, so match by hash. Lightroom rewrites metadata inside HEIC/JPEG/PNG,
        // so those match by name when only one photo has it, and by decoded pixels otherwise.
        var owner = sha.flatMap { known.contains($0) ? $0 : nil }
        if owner == nil, !rawTypes.contains(f.url.pathExtension.lowercased()) {
            let literal = f.url.lastPathComponent.lowercased(), plain = plainName(f.url)
            let same = (sharedNames[literal] ?? []).union(sharedNames[plain] ?? [])
            if same.count == 1, plain == literal { owner = same.first }
            else if !same.isEmpty, let px = Hashing.pixels(f.url) {
                let hits = same.filter { sha in files.contains { cache[$0.url.path]?.sha == sha && Hashing.pixels($0.url) == px } }
                if hits.count == 1 { owner = hits.first }
            }
        }
        guard let owner, known.contains(owner) else { unmatched += 1; continue }
        exported[owner] = f.url.path
        owners.append((f.url.lastPathComponent, owner))
        let side = f.url.deletingPathExtension().appendingPathExtension("xmp")
        if rawTypes.contains(f.url.pathExtension.lowercased()), let x = try? String(contentsOf: side, encoding: .utf8) {
            sidecars[owner] = side.path; edited[owner] = XMP.hasSettings(x)
        } else if let d = try? Data(contentsOf: f.url, options: .mappedIfSafe), let x = XMP.embeddedPacket(in: d) {
            edited[owner] = XMP.hasSettings(x)
        }
    }

    var renders: [String: [String]] = [:]
    let matcher = RenderMatcher(catalog: everyone, exportOwners: owners)
    for d in a.all("renders") {
        for f in photoFiles(d) {
            if let sha = matcher.owner(ofRender: f.url.lastPathComponent) { renders[sha, default: []].append(f.url.path) }
            else { say("warning: cannot tell which photo render \(f.url.lastPathComponent) belongs to; ignored") }
        }
    }
    let plan = Planner.plan(photos: photos, originals: originals, renders: renders, exported: exported,
                            sidecars: sidecars, editedOverride: edited)

    // Keep Adobe settings outside Photos, named by content hash so they can always be re-paired.
    let archive = work.appendingPathComponent("adobe-settings")
    try FileManager.default.createDirectory(at: archive, withIntermediateDirectories: true)
    let settings = Dictionary(photos.map { ($0.sha256, $0.settingsXMP) }, uniquingKeysWith: { $0 ?? $1 })
    var archived = 0
    for i in plan {
        let base = archive.appendingPathComponent("\((i.fileName as NSString).deletingPathExtension)_\(i.sha256.prefix(16))")
        var xmp = i.sidecar.flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) }
        if xmp == nil, let e = i.exported, let d = try? Data(contentsOf: URL(fileURLWithPath: e), options: .mappedIfSafe) {
            xmp = XMP.embeddedPacket(in: d).map { Data($0.utf8) }
        }
        if xmp == nil, let s = settings[i.sha256] ?? nil { xmp = Data(s.utf8) }
        if let xmp { try xmp.write(to: base.appendingPathExtension("xmp"), options: .atomic); archived += 1 }
        if let s = i.sidecar {
            let acr = URL(fileURLWithPath: s).deletingPathExtension().appendingPathExtension("acr")
            if let d = try? Data(contentsOf: acr) { try d.write(to: base.appendingPathExtension("acr"), options: .atomic) }
        }
    }
    let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    try enc.encode(plan).write(to: work.appendingPathComponent("plan.json"), options: .atomic)
    say("plan: \(plan.count) unique photos from \(photos.count) records; \(plan.filter(\.edited).count) edited; settings archived for \(archived)")
    for (s, n) in Dictionary(grouping: plan, by: { $0.status.rawValue }).mapValues(\.count).sorted(by: { $0.key < $1.key }) { say("  \(s): \(n)") }
    if unmatched > 0 { say("  exported files not matched to a photo: \(unmatched)") }
}
