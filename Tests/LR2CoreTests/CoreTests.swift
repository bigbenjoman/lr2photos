import Foundation
import Testing
@testable import LR2Core

private func photo(_ id: String, _ name: String, _ sha: Character, edited: Bool = false) -> CatalogPhoto {
    var develop: [String: Any] = ["fromDefaults": !edited]
    if edited { develop["xmpCameraRaw"] = "<x/>" }
    return CatalogPhoto(id: id, record: ["type": "asset", "subtype": "image", "develop": develop,
        "importSource": ["fileName": name, "sha256": String(repeating: sha, count: 64)]])!
}
private let A = String(repeating: "a", count: 64), B = String(repeating: "b", count: 64)
private func temp() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }

@Test func msgPackDecodesCatalogShapes() throws {
    let d = Data([0x83, 0xa1, 0x61, 0xcd, 0x1f, 0x10, 0xa1, 0x62, 0xd9, 0x02, 0x68, 0x69, 0xa1, 0x63, 0x92, 0xc3, 0xff])
    let m = try #require(try MsgPack.decode(d) as? [String: Any])
    #expect(m["a"] as? Int == 7952 && m["b"] as? String == "hi")
    #expect((m["c"] as? [Any])?.last as? Int == -1)
}
@Test func msgPackRejectsTruncation() { #expect(throws: (any Error).self) { try MsgPack.decode(Data([0xd9, 0x40, 0x61])) } }
@Test func nonPhotosAreIgnored() { #expect(CatalogPhoto(id: "x", record: ["type": "album"]) == nil) }

@Test func sha256KnownVector() throws {
    let u = temp(); try Data("abc".utf8).write(to: u); defer { try? FileManager.default.removeItem(at: u) }
    #expect(try Hashing.sha256(u) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
}
@Test func identicalBytesBecomeOneItemKeepingTheEdit() {
    let p = Planner.plan(photos: [photo("1", "a.arw", "a"), photo("2", "copy.arw", "a", edited: true)],
                         originals: [A: "/o"], renders: [A: ["/r"]])
    #expect(p.count == 1 && p[0].edited && p[0].render == "/r" && p[0].catalogIDs == ["1", "2"])
}
@Test func editedWithoutRenderIsNeverReady() {
    #expect(Planner.plan(photos: [photo("1", "a.arw", "a", edited: true)], originals: [A: "/o"], renders: [:])[0].status == .needsRender)
}
@Test func twoRendersForOnePhotoIsAmbiguous() {
    #expect(Planner.plan(photos: [photo("1", "a.arw", "a", edited: true)], originals: [A: "/o"], renders: [A: ["/r", "/s"]])[0].status == .ambiguousRender)
}
@Test func sharedFilenameNeverGuessesARender() {
    let c = [photo("1", "a.arw", "a"), photo("2", "A.ARW", "b"), photo("3", "z.arw", "c")]
    let blind = RenderMatcher(catalog: c, exportOwners: [])
    #expect(blind.owner(ofRender: "a.arw.jpg") == nil && blind.owner(ofRender: "a.jpg") == nil)
    #expect(blind.owner(ofRender: "z.jpg") == String(repeating: "c", count: 64))
    let proven = RenderMatcher(catalog: c, exportOwners: [("a.arw", A), ("a-2.arw", B)])
    #expect(proven.owner(ofRender: "a.ARW.jpg") == A && proven.owner(ofRender: "a-2.arw.jpg") == B)
}
@Test func settingsStoredByReferenceStillCountAsEdited() {
    let p = CatalogPhoto(id: "1", record: ["type": "asset", "subtype": "image", "importSource": ["fileName": "a", "sha256": A],
                                           "develop": ["xmpCameraRaw": ["sha256": B, "href": "/x"]]])
    #expect(p?.edited == true && p?.settingsXMP == nil)
}
@Test func missingOriginalIsReported() {
    #expect(Planner.plan(photos: [photo("1", "a.arw", "a")], originals: [:], renders: [:])[0].status == .needsOriginal)
}
@Test func lastXMPPacketWins() {
    let d = Data("..<x:xmpmeta a>cam</x:xmpmeta>..<x:xmpmeta b crs:HasSettings=\"True\"></x:xmpmeta>".utf8)
    #expect(XMP.embeddedPacket(in: d).flatMap(XMP.hasSettings) == true)
}
@Test func ledgerSurvivesReopenAndTornLine() throws {
    let u = temp(); defer { try? FileManager.default.removeItem(at: u) }
    do { let l = try Ledger(url: u, library: "L"); try l.record(A, id: "id1", .pending); try l.record(A, id: "id1", .done) }
    let h = try FileHandle(forWritingTo: u); try h.seekToEnd(); try h.write(contentsOf: Data("{\"sha".utf8)); try h.close()
    do { let l = try Ledger(url: u, library: "L"); #expect(l.entry(for: A)?.state == .done); try l.record(B, id: "id2", .done) }
    let l = try Ledger(url: u, library: "L")
    #expect(l.entry(for: A)?.localIdentifier == "id1" && l.entry(for: B)?.localIdentifier == "id2")
    #expect(try Ledger(url: u, library: "Other").entry(for: A) == nil)
}

@Test func catalogDatesParse() {
    let z = TimeZone(secondsFromGMT: 3600)!, t = Date(timeIntervalSince1970: 1_678_032_312)
    for s in ["2023-03-05T16:05:12.083Z", "2023-03-05T19:05:12.402+03:00", "2023-03-05T17:05:12"] {
        #expect(CaptureDate.parse(s, localZone: z) == t)
    }
    #expect(CaptureDate.parse("nonsense") == nil)
}

@Test func badBytesDoNotHideTheEditFlag() {
    let d = Data("<x:xmpmeta crs:HasSettings=\"False\">".utf8) + Data([0xff, 0xe9]) + Data("</x:xmpmeta>".utf8)
    #expect(XMP.embeddedPacket(in: d).flatMap(XMP.hasSettings) == false)
}

@Test func aLaterCameraPacketDoesNotHideLightrooms() {
    let d = Data("<x:xmpmeta crs:HasSettings=\"True\"></x:xmpmeta>..<x:xmpmeta depth></x:xmpmeta>".utf8)
    #expect(XMP.embeddedPacket(in: d).flatMap(XMP.hasSettings) == true)
    #expect(XMP.embeddedPacket(in: Data("<x:xmpmeta depth></x:xmpmeta>".utf8)) == "<x:xmpmeta depth></x:xmpmeta>")
}

@Test func rendersNamedByHashAreUnmistakable() {
    let m = RenderMatcher(catalog: [photo("1", "a.arw", "a"), photo("2", "a.arw", "b")], exportOwners: [("a.arw", A), ("a.arw", B)])
    #expect(m.owner(ofRender: "a.arw.jpg") == nil)
    #expect(m.owner(ofRender: A + ".jpg") == A && m.owner(ofRender: B + ".jpg") == B)
    #expect(m.owner(ofRender: String(repeating: "f", count: 64) + ".jpg") == nil)
}
