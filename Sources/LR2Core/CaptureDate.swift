import Foundation

public enum CaptureDate {
    /// Parses the forms Lightroom's catalog uses: with or without fractions, and with Z, an offset or no zone.
    public static func parse(_ s: String, localZone: TimeZone = .current) -> Date? {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = localZone
        let plain = s.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        for format in ["yyyy-MM-dd'T'HH:mm:ssXXXXX", "yyyy-MM-dd'T'HH:mm:ss"] {
            f.dateFormat = format
            if let d = f.date(from: plain) { return d }
        }
        return nil
    }
}
