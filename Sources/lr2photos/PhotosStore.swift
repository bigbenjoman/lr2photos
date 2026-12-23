import CoreLocation
import Foundation
import LR2Core
import Photos
import PhotosBridge

struct Stop: Error, CustomStringConvertible { let description: String; init(_ d: String) { description = d } }

/// What lr2photos stores inside Photos with each edit, so an edited photo can be traced to its Lightroom source.
struct Provenance: Codable {
    static let format = "com.lr2photos.lightroom-render", version = "1"
    var sha256: String
    var fileName: String
    var renderSHA256: String
}

final class PhotosStore {
    let library: PHPhotoLibrary
    let isTest: Bool
    let name: String

    private init(_ l: PHPhotoLibrary, isTest: Bool, name: String) { library = l; self.isTest = isTest; self.name = name }

    static func authorize() throws {
        let gate = DispatchSemaphore(value: 0)
        var status = PHAuthorizationStatus.notDetermined
        PHPhotoLibrary.requestAuthorization(for: .readWrite) { status = $0; gate.signal() }
        gate.wait()
        guard status == .authorized else {
            throw Stop("Photos access is not granted (status \(status.rawValue)). System Settings > Privacy & Security > Photos.")
        }
    }
    static func test(_ url: URL) throws -> PhotosStore {
        try authorize()
        return PhotosStore(try LR2TestLibrary.openTest(at: url), isTest: true, name: url.standardizedFileURL.path)
    }
    static func system() throws -> PhotosStore {
        try authorize()
        return PhotosStore(.shared(), isTest: false, name: "system")
    }

    func options() throws -> PHFetchOptions {
        guard isTest else { return PHFetchOptions() }
        guard let o = LR2TestLibrary.fetchOptions(for: library) else { throw Stop("cannot bind fetches to the test library") }
        return o
    }
    func all() throws -> PHFetchResult<PHAsset> { PHAsset.fetchAssets(with: try options()) }
    func asset(_ id: String) throws -> PHAsset? {
        PHAsset.fetchAssets(withLocalIdentifiers: [id], options: try options()).firstObject
    }

    /// Creates one asset: untouched original plus, for edited photos, Adobe's render as a revertible edit.
    func add(_ item: PlanItem, album: PHAssetCollection? = nil, willCommit: @escaping (String) throws -> Void) throws -> String {
        guard let path = item.original else { throw Stop("no original") }
        let original = URL(fileURLWithPath: path)
        guard try Hashing.sha256(original) == item.sha256 else { throw Stop("original changed on disk since planning") }
        var provenance: Data?
        if let r = item.render {
            provenance = try JSONEncoder().encode(Provenance(sha256: item.sha256, fileName: item.fileName,
                                                             renderSHA256: Hashing.sha256(URL(fileURLWithPath: r))))
        }
        let undated = captureTime(original) == nil ? item.captureDate.flatMap { CaptureDate.parse($0) } : nil
        var id: String?, inner: Error?
        do {
            try library.performChangesAndWait {
                let req = PHAssetCreationRequest.forAsset()
                let o = PHAssetResourceCreationOptions()
                o.originalFilename = item.fileName
                o.shouldMoveFile = false
                req.addResource(with: .photo, fileURL: original, options: o)
                // With no date inside the file, Photos would use the time of import; Lightroom knows better.
                if let undated { req.creationDate = undated }
                guard let ph = req.placeholderForCreatedAsset else { inner = Stop("no placeholder"); return }
                do {
                    try willCommit(ph.localIdentifier)
                    id = ph.localIdentifier
                    if let album {
                        guard let c = PHAssetCollectionChangeRequest(for: album) else { throw Stop("cannot change album") }
                        c.addAssets([ph] as NSArray)
                    }
                    if let r = item.render, let provenance {
                        let out = PHContentEditingOutput(placeholderForCreatedAsset: ph)
                        out.adjustmentData = PHAdjustmentData(formatIdentifier: Provenance.format,
                                                              formatVersion: Provenance.version, data: provenance)
                        try FileManager.default.copyItem(at: URL(fileURLWithPath: r), to: out.renderedContentURL)
                        req.contentEditingOutput = out
                    }
                } catch { inner = error }
            }
        } catch { throw inner ?? error }
        // The change block cannot be cancelled; report the asset so it is never silently orphaned.
        if let inner { throw Stop("edit could not be attached; inspect the last imported asset: \(inner)") }
        guard let id else { throw Stop("Photos returned no identifier") }
        return id
    }

    /// The user's album with this title, created if there is none.
    func album(_ title: String) throws -> PHAssetCollection {
        func find() throws -> PHAssetCollection? {
            var hit: PHAssetCollection?
            PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: try options())
                .enumerateObjects { c, _, stop in if c.localizedTitle == title { hit = c; stop.pointee = true } }
            return hit
        }
        if let a = try find() { return a }
        try library.performChangesAndWait { _ = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title) }
        guard let a = try find() else { throw Stop("could not create album \(title)") }
        return a
    }

    /// Attaches Adobe's render to a photo already in the library. The original is untouched and revertible.
    /// Refuses if the photo has any edit, so work done in Photos is never replaced.
    func attachEdit(_ item: PlanItem, to id: String) throws {
        guard let r = item.render else { throw Stop("no render") }
        let render = URL(fileURLWithPath: r)
        let provenance = try JSONEncoder().encode(Provenance(sha256: item.sha256, fileName: item.fileName,
                                                             renderSHA256: Hashing.sha256(render)))
        guard let before = try asset(id) else { throw Stop("photo is gone") }
        guard before.canPerform(.content) else { throw Stop("Photos does not allow editing this photo") }
        let o = PHContentEditingInputRequestOptions(); o.isNetworkAccessAllowed = true
        var input: PHContentEditingInput?, info: [AnyHashable: Any] = [:], answered = false
        let request = before.requestContentEditingInput(with: o) { input = $0; info = $1; answered = true }
        // Photos answers on the main thread, so keep the main run loop turning instead of blocking it.
        let deadline = Date(timeIntervalSinceNow: 300)
        while !answered, Date() < deadline { RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.1)) }
        guard answered else { before.cancelContentEditingInputRequest(request); throw Stop("timed out fetching the original") }
        guard let input else { throw Stop("Photos did not provide the original: \(info[PHContentEditingInputErrorKey] ?? "no reason")") }
        let out = PHContentEditingOutput(contentEditingInput: input)
        out.adjustmentData = PHAdjustmentData(formatIdentifier: Provenance.format, formatVersion: Provenance.version, data: provenance)
        try FileManager.default.copyItem(at: render, to: out.renderedContentURL)
        // Fetch again at the last moment: it may have been edited while we waited for iCloud.
        guard let now = try asset(id), !now.hasAdjustments else { throw Stop("already edited in Photos; left alone") }
        try library.performChangesAndWait { PHAssetChangeRequest(for: now).contentEditingOutput = out }
    }

    func revert(_ asset: PHAsset) throws {
        guard isTest else { throw Stop("revert test only runs in a test library") }
        try library.performChangesAndWait { PHAssetChangeRequest(for: asset).revertAssetContentToOriginal() }
    }

    /// Bytes of a resource; downloads from iCloud when Optimise Mac Storage has removed the local copy.
    func data(_ r: PHAssetResource, network: Bool = true) throws -> Data {
        let o = PHAssetResourceRequestOptions(); o.isNetworkAccessAllowed = network
        let gate = DispatchSemaphore(value: 0); var d = Data(), err: Error?
        PHAssetResourceManager.default().requestData(for: r, options: o, dataReceivedHandler: { d.append($0) },
                                                     completionHandler: { err = $0; gate.signal() })
        gate.wait()
        if let err { throw err }
        return d
    }
}
