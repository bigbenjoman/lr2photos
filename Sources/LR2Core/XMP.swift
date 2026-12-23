import Foundation

public enum XMP {
    /// Last complete XMP packet in a file: Lightroom appends its own after a camera's.
    public static func embeddedPacket(in data: Data) -> String? {
        let open = Data("<x:xmpmeta".utf8), close = Data("</x:xmpmeta>".utf8)
        guard let end = data.range(of: close, options: .backwards),
              let start = data.range(of: open, options: .backwards, in: data.startIndex..<end.lowerBound)
        else { return nil }
        return String(data: data[start.lowerBound..<end.upperBound], encoding: .utf8)
    }
    /// Whether Lightroom itself says the photo carries develop settings. nil when it does not say.
    public static func hasSettings(_ xmp: String) -> Bool? {
        if xmp.contains("crs:HasSettings=\"True\"") { return true }
        if xmp.contains("crs:HasSettings=\"False\"") { return false }
        return nil
    }
}
