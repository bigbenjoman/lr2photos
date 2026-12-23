import Foundation
import ImageIO
import LR2Core
import Photos

func say(_ s: String) { print(s); fflush(stdout) }

struct Args {
    private var values: [String: [String]] = [:]
    init(_ raw: ArraySlice<String>) throws {
        var i = raw.startIndex
        while i < raw.endIndex {
            guard raw[i].hasPrefix("--") else { throw Stop("unexpected argument \(raw[i])") }
            let k = String(raw[i].dropFirst(2)); i += 1
            if i < raw.endIndex, !raw[i].hasPrefix("--") { values[k, default: []].append(raw[i]); i += 1 } else { values[k, default: []].append("") }
        }
    }
    subscript(k: String) -> String? { values[k]?.last }
    func all(_ k: String) -> [String] { values[k] ?? [] }
    func need(_ k: String) throws -> String {
        guard let v = self[k], !v.isEmpty else { throw Stop("missing --\(k)") }
        return v
    }
}

func loadPlan(_ a: Args) throws -> [PlanItem] {
    // --plan runs part of a plan (a trial, say) against the same ledger, so nothing is repeated later.
    let u = try a["plan"].map { URL(fileURLWithPath: $0) } ?? URL(fileURLWithPath: a.need("work")).appendingPathComponent("plan.json")
    return try JSONDecoder().decode([PlanItem].self, from: Data(contentsOf: u))
}
func openLedger(_ a: Args, _ s: PhotosStore) throws -> Ledger {
    try Ledger(url: URL(fileURLWithPath: try a.need("work")).appendingPathComponent("ledger.jsonl"), library: s.name)
}

/// Finds photos already in the library. Exact file size (or, failing that, capture time) narrows the search,
/// then original bytes decide. Size matters because undated or re-dated photos cannot be found by time. Read-only.
struct ExistingIndex {
    private var byQuarter: [Int: [(TimeInterval, PHAsset)]] = [:]
    private var bySize: [Int: [PHAsset]] = [:]
    private(set) var unsized = 0
    init(_ s: PhotosStore) throws {
        var m: [Int: [(TimeInterval, PHAsset)]] = [:], sized: [Int: [PHAsset]] = [:], noSize = 0
        try s.all().enumerateObjects { a, _, _ in
            autoreleasepool {
                let sizes = PHAssetResource.assetResources(for: a).filter(isOriginal).map(fileSize)
                for n in Set(sizes) where n > 0 { sized[n, default: []].append(a) }
                if sizes.isEmpty || sizes.contains(0) { noSize += 1 }
            }
            guard let t = a.creationDate?.timeIntervalSince1970 else { return }
            m[Self.key(t), default: []].append((t, a))
        }
        byQuarter = m; bySize = sized; unsized = noSize
    }
    private static func key(_ t: TimeInterval) -> Int { let s = Int(t.rounded(.down)); return ((s % 900) + 900) % 900 }

    func sameSize(_ n: Int) -> [PHAsset] { bySize[n] ?? [] }
    func sameMoment(_ t: TimeInterval) -> [PHAsset] {
        let k = Self.key(t)
        var out: [PHAsset] = []
        for bucket in [(k + 899) % 900, k, (k + 1) % 900] {
            for (time, asset) in byQuarter[bucket] ?? [] where abs(time - t) < 15 * 3600 { out.append(asset) }
        }
        return out
    }
}

func isOriginal(_ r: PHAssetResource) -> Bool { r.type == .photo || r.type == .alternatePhoto }
/// 0 when this macOS does not report a size. The key is undocumented, so ask before using it.
func fileSize(_ r: PHAssetResource) -> Int {
    r.responds(to: NSSelectorFromString("fileSize")) ? (r.value(forKey: "fileSize") as? Int ?? 0) : 0
}

enum Match { case none, exact(PHAsset), unknown(PHAsset), sameMoment(PHAsset) }
func findExisting(_ item: PlanItem, _ idx: ExistingIndex, _ s: PhotosStore, network: Bool) -> Match {
    guard let p = item.original else { return .none }
    let size = (try? FileManager.default.attributesOfItem(atPath: p)[.size] as? Int) ?? -1
    var result = Match.none
    var candidates = idx.sameSize(size)
    if let t = captureTime(URL(fileURLWithPath: p)) { candidates += idx.sameMoment(t.timeIntervalSince1970) }
    for a in candidates {
        for r in PHAssetResource.assetResources(for: a) where isOriginal(r) {
            let n = fileSize(r)
            if n > 0, n != size { if case .none = result { result = .sameMoment(a) }; continue }
            guard let d = try? s.data(r, network: network) else { result = .unknown(a); continue }
            if Hashing.sha256(d) == item.sha256 { return .exact(a) }
            if case .none = result { result = .sameMoment(a) }
        }
    }
    return result
}

func imageProperties(_ s: CGImageSource?) -> [CFString: Any] {
    s.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] } ?? [:]
}
func captureTime(_ u: URL) -> Date? { captureTime(imageProperties(CGImageSourceCreateWithURL(u as CFURL, nil))) }
func captureTime(_ p: [CFString: Any]) -> Date? {
    guard let e = p[kCGImagePropertyExifDictionary] as? [CFString: Any], let s = e[kCGImagePropertyExifDateTimeOriginal] as? String else { return nil }
    let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy:MM:dd HH:mm:ss"
    f.timeZone = (e[kCGImagePropertyExifOffsetTimeOriginal] as? String).flatMap(zone) ?? .current
    return f.date(from: s)
}
func zone(_ s: String) -> TimeZone? {
    let p = s.dropFirst().split(separator: ":").compactMap { Int($0) }
    guard p.count == 2, let c = s.first, "+-".contains(c) else { return nil }
    return TimeZone(secondsFromGMT: (c == "-" ? -1 : 1) * (p[0] * 3600 + p[1] * 60))
}

func importCommand(_ a: Args) throws {
    let plan = try loadPlan(a), ready = plan.filter { $0.status == .ready }
    let s: PhotosStore
    if let t = a["test-library"], !t.isEmpty { s = try .test(URL(fileURLWithPath: t)) }
    else {
        // The main library needs the exact number of photos typed out, so it can never happen by default.
        guard a["main-library-add"] == String(ready.count) else {
            throw Stop("name a --test-library, or to add to your main library pass --main-library-add \(ready.count)")
        }
        s = try .system()
    }
    let ledger = try openLedger(a, s), index = try ExistingIndex(s)
    say("library: \(s.name); assets before: \(try s.all().count); ready: \(ready.count) of \(plan.count)")
    var added = 0, skipped = 0, held = 0, failed = 0, editsLeft = 0
    var review: PHAssetCollection?, reviewed = 0
    for i in ready {
        var twin = false
        if let e = ledger.entry(for: i.sha256), try s.asset(e.localIdentifier) != nil {
            if e.state == .done { skipped += 1 } else { held += 1; say("HELD \(i.fileName): an earlier run stopped part-way; asset \(e.localIdentifier) exists, check it") }
            continue
        }
        switch findExisting(i, index, s, network: true) {
        case .exact(let x): skipped += 1; say("DUPLICATE \(i.fileName): already in library as \(x.localIdentifier)")
            if i.edited && !x.hasAdjustments { editsLeft += 1; say("  its Lightroom edit was NOT added: the existing photo is left alone") }
            continue
        case .unknown(let x): held += 1; say("HELD \(i.fileName): could not read possible duplicate \(x.localIdentifier)"); continue
        case .sameMoment: twin = true
        case .none: break
        }
        guard let free = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage, free > 50_000_000_000 else {
            throw Stop("less than 50 GB free; stopping so iCloud can catch up")
        }
        var pending: String?
        do {
            if twin, review == nil, let title = a["review-album"] { review = try s.album(title) }
            let id = try autoreleasepool { try s.add(i, album: twin ? review : nil) { pending = $0; try ledger.record(i.sha256, id: $0, .pending) } }
            try ledger.record(i.sha256, id: id, .done); added += 1; if twin { reviewed += 1 }
            say("ADDED \(i.fileName)\(i.edited ? " + Lightroom edit" : "")")
        } catch {
            failed += 1; say("FAILED \(i.fileName): \(error)")
            if let pending { try ledger.record(i.sha256, id: pending, .failed) }
        }
    }
    say("added \(added), already present \(skipped), held \(held), failed \(failed); assets after: \(try s.all().count)")
    if reviewed > 0 { say("another version from the same second was already there for \(reviewed)\(review == nil ? "" : "; these are in the review album")") }
    if editsLeft > 0 { say("edits not added because the original was already in Photos: \(editsLeft)") }
    if failed + held > 0 { throw Stop("some photos need attention") }
}

func psnr(_ a: CGImage, _ b: CGImage) -> Double? {
    guard a.width == b.width, a.height == b.height else { return nil }
    func px(_ i: CGImage) -> [UInt8] {
        let w = min(i.width, 2000), h = i.height * w / i.width
        var d = [UInt8](repeating: 0, count: w * h * 4)
        let c = CGContext(data: &d, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.interpolationQuality = .none; c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h)); return d
    }
    let x = px(a), y = px(b); var e = 0.0
    for i in x.indices { let d = Double(x[i]) - Double(y[i]); e += d * d }
    e /= Double(x.count)
    return e == 0 ? .infinity : 10 * log10(255 * 255 / e)
}
func image(_ d: Data) -> CGImage? { CGImageSourceCreateWithData(d as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) } }

/// Reads everything back out of Photos and compares with the sources. expectEdit false = after revert.
func check(_ i: PlanItem, _ s: PhotosStore, _ id: String, reverted: Bool = false) throws -> [String] {
    guard let a = try s.asset(id) else { return ["asset missing"] }
    var bad: [String] = []
    let res = PHAssetResource.assetResources(for: a)
    guard let o = res.first(where: { $0.type == .photo }) else { return ["no original resource"] }
    let od = try s.data(o)
    if Hashing.sha256(od) != i.sha256 { bad.append("original bytes differ") }
    if o.originalFilename != i.fileName { bad.append("filename \(o.originalFilename)") }
    // Read metadata from the file, not from bytes: ImageIO cannot recognise many RAW formats without a name.
    let source = i.original.map { URL(fileURLWithPath: $0) }
    let p = imageProperties(source.flatMap { CGImageSourceCreateWithURL($0 as CFURL, nil) })
    if p.isEmpty { bad.append("could not read the original's metadata, so dates were not checked") }
    if let t = captureTime(p) ?? i.captureDate.flatMap({ CaptureDate.parse($0) }), abs((a.creationDate ?? .distantPast).timeIntervalSince(t)) > 1 { bad.append("capture date \(String(describing: a.creationDate)) expected \(t)") }
    if let g = p[kCGImagePropertyGPSDictionary] as? [CFString: Any], let la = g[kCGImagePropertyGPSLatitude] as? Double, la != 0 {
        if abs(abs(a.location?.coordinate.latitude ?? 999) - la) > 0.001 { bad.append("location missing or wrong") }
    }
    if !i.edited || reverted {
        if a.hasAdjustments { bad.append("unexpected edit") }
        if res.contains(where: { $0.type == .fullSizePhoto }) { bad.append("rendered version still present") }
        return bad
    }
    if !a.hasAdjustments { bad.append("no edit attached") }
    guard let f = res.first(where: { $0.type == .fullSizePhoto }), let r = i.render else { return bad + ["no rendered version"] }
    let fd = try s.data(f), rd = try Data(contentsOf: URL(fileURLWithPath: r))
    if fd != rd {
        guard let x = image(fd), let y = image(rd), let q = psnr(x, y) else { return bad + ["rendered version has different dimensions"] }
        say("  \(i.fileName): Photos re-encoded the render, PSNR \(String(format: "%.1f", q)) dB")
        if q < 45 { bad.append("rendered version lost quality") }
    }
    if let x = image(rd), (a.pixelWidth, a.pixelHeight) != (x.width, x.height) { bad.append("visible size \(a.pixelWidth)x\(a.pixelHeight), render \(x.width)x\(x.height)") }
    guard let ad = res.first(where: { $0.type == .adjustmentData }), let raw = try? s.data(ad) else { return bad + ["no adjustment data"] }
    if raw.range(of: Data(i.sha256.utf8)) == nil {
        let plist = try? PropertyListSerialization.propertyList(from: raw, format: nil) as? [String: Any]
        let inner = plist?.values.compactMap { $0 as? Data }.contains { $0.range(of: Data(i.sha256.utf8)) != nil } ?? false
        if !inner { bad.append("source hash not in adjustment data") }
    }
    return bad
}

func verifyCommand(_ a: Args, revert: Bool) throws {
    let s: PhotosStore = try a["test-library"].map { try .test(URL(fileURLWithPath: $0)) } ?? .system()
    if revert && !s.isTest { throw Stop("revert-test needs --test-library") }
    let ledger = try openLedger(a, s); var ok = 0, bad = 0, missing = 0, ids = Set<String>()
    for i in try loadPlan(a) where i.status == .ready && (!revert || i.edited) {
        guard let e = ledger.entry(for: i.sha256) else { missing += 1; continue }
        if !ids.insert(e.localIdentifier).inserted { bad += 1; say("BAD \(i.fileName): shares an asset with another photo"); continue }
        try autoreleasepool {
            if revert, let x = try s.asset(e.localIdentifier) { try s.revert(x) }
            let p = try check(i, s, e.localIdentifier, reverted: revert)
            if p.isEmpty { ok += 1; say("OK \(i.fileName)") } else { bad += 1; say("BAD \(i.fileName): \(p.joined(separator: "; "))") }
        }
    }
    say("\(revert ? "reverted and checked" : "verified") \(ok), bad \(bad), not imported \(missing); assets in library: \(try s.all().count)")
    if bad > 0 { throw Stop("verification failed") }
}

/// Read-only comparison of the plan with the main library, without downloading anything from iCloud.
func duplicatesCommand(_ a: Args) throws {
    let s: PhotosStore = try a["test-library"].map { try .test(URL(fileURLWithPath: $0)) } ?? .system()
    let idx = try ExistingIndex(s)
    say("compared against \(try s.all().count) items; \(idx.unsized) report no size and are matched by time only")
    var n = [String: Int]()
    for i in try loadPlan(a) where i.original != nil {
        switch findExisting(i, idx, s, network: false) {
        case .none: n["new", default: 0] += 1
        case .exact: n["identical original already in library", default: 0] += 1; say("DUPLICATE \(i.fileName)\(i.edited ? " (edited in Lightroom)" : "")")
        case .unknown: n["possible duplicate, original only in iCloud", default: 0] += 1; say("UNKNOWN \(i.fileName)")
        case .sameMoment: n["different file taken at the same second", default: 0] += 1; say("SAME-MOMENT \(i.fileName)")
        }
    }
    for (k, v) in n.sorted(by: { $0.key < $1.key }) { say("\(k): \(v)") }
}

/// For edited photos whose exact original is already in the library. Lists them unless --apply COUNT matches.
func attachCommand(_ a: Args) throws {
    let s: PhotosStore = try a["test-library"].map { try .test(URL(fileURLWithPath: $0)) } ?? .system()
    let index = try ExistingIndex(s), ledger = try openLedger(a, s)
    var todo: [(PlanItem, String)] = [], own = 0, unknown = 0
    for i in try loadPlan(a) where i.status == .ready && i.edited {
        switch findExisting(i, index, s, network: a["apply"] != nil) {
        case .exact(let x) where x.hasAdjustments: own += 1; say("KEEP \(i.fileName): already has an edit in Photos")
        case .exact(let x): todo.append((i, x.localIdentifier)); say("WOULD ADD EDIT \(i.fileName) (\(x.creationDate.map { "\($0)" } ?? "undated")) \(x.localIdentifier)")
        case .unknown: unknown += 1; say("UNKNOWN \(i.fileName): possible match is only in iCloud")
        case .none, .sameMoment: break
        }
    }
    say("edits to add: \(todo.count); already edited, kept: \(own); could not check: \(unknown)")
    guard let n = a["apply"] else { say("nothing changed; repeat with --apply \(todo.count) to add them"); return }
    guard n == String(todo.count) else { throw Stop("--apply \(n) does not match \(todo.count); nothing changed") }
    var ok = 0, bad = 0
    for (i, id) in todo {
        do {
            try autoreleasepool { try s.attachEdit(i, to: id) }
            try ledger.record(i.sha256, id: id, .done); ok += 1; say("EDIT ADDED \(i.fileName)")
        } catch { bad += 1; say("FAILED \(i.fileName): \(error)") }
    }
    say("edits added \(ok), failed \(bad); assets: \(try s.all().count)")
    if bad > 0 { throw Stop("some edits were not added") }
}

let usage = """
    lr2photos plan --catalog MCAT --originals DIR --export DIR [--renders DIR] [--only LIST] --work DIR
    lr2photos duplicates --work DIR [--test-library LIB]       read-only
    lr2photos import --work DIR --test-library LIB [--plan FILE] [--review-album TITLE]
    lr2photos attach-edits --work DIR [--test-library LIB] [--apply COUNT]   lists only, without --apply
    lr2photos verify --work DIR [--test-library LIB]
    lr2photos revert-test --work DIR --test-library LIB
    """
do {
    let argv = CommandLine.arguments
    let a = try Args(argv.dropFirst(2))
    switch argv.dropFirst().first {
    case "plan": try planCommand(a)
    case "import": try importCommand(a)
    case "verify": try verifyCommand(a, revert: false)
    case "revert-test": try verifyCommand(a, revert: true)
    case "attach-edits": try attachCommand(a)
    case "duplicates": try duplicatesCommand(a)
    default: say(usage); exit(2)
    }
    say("RESULT: OK")
} catch { say("RESULT: FAILED: \(error)"); exit(1) }
