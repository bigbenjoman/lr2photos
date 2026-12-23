import Foundation

public enum XMP {
    /// Lightroom's XMP packet in a file. Cameras and phones add packets of their own, before or after it,
    /// so prefer the last one that carries Lightroom's edit flag, and otherwise take the last packet.
    public static func embeddedPacket(in data: Data) -> String? {
        let open = Data("<x:xmpmeta".utf8), close = Data("</x:xmpmeta>".utf8)
        var last: String?, limit = data.endIndex
        while let end = data.range(of: close, options: .backwards, in: data.startIndex..<limit),
              let start = data.range(of: open, options: .backwards, in: data.startIndex..<end.lowerBound) {
            // Decode leniently: one bad byte in a caption must not hide the flag.
            let packet = String(decoding: data[start.lowerBound..<end.upperBound], as: UTF8.self)
            if hasSettings(packet) != nil { return packet }
            if last == nil { last = packet }
            limit = start.lowerBound
        }
        return last
    }
    /// Whether Lightroom itself says the photo carries develop settings. nil when it does not say.
    public static func hasSettings(_ xmp: String) -> Bool? {
        if xmp.contains("crs:HasSettings=\"True\"") { return true }
        if xmp.contains("crs:HasSettings=\"False\"") { return false }
        return nil
    }
}
