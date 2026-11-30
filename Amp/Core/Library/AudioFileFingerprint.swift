import CryptoKit
import Foundation

/// Stream a content identity without retaining a file's temporary NSData buffers.
/// A scan can read many gigabytes on a device; each block owns its autorelease pool.
enum AudioFileFingerprint {
    static func digest(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while true {
            try Task.checkCancellation()
            let hasBytes = try autoreleasepool {
                guard let data = try handle.read(upToCount: 256 * 1024), !data.isEmpty else { return false }
                hash.update(data: data)
                return true
            }
            if !hasBytes { break }
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
