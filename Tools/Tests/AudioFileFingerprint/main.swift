import CryptoKit
import Darwin
import Foundation

let file = FileManager.default.temporaryDirectory.appendingPathComponent("amp-fingerprint-\(UUID().uuidString)")
defer { try? FileManager.default.removeItem(at: file) }
FileManager.default.createFile(atPath: file.path, contents: nil)
let writer = try FileHandle(forWritingTo: file)
let chunk = Data(repeating: 0x5A, count: 1024 * 1024)
var expected = SHA256()
for _ in 0..<256 {
    try writer.write(contentsOf: chunk)
    expected.update(data: chunk)
}
try writer.close()
var before = rusage()
getrusage(RUSAGE_SELF, &before)
let started = Date()
let legacy = CommandLine.arguments.contains("--legacy")
let actual: String
if legacy {
    let reader = try FileHandle(forReadingFrom: file)
    var hash = SHA256()
    while let data = try reader.read(upToCount: 1024 * 1024), !data.isEmpty { hash.update(data: data) }
    try reader.close()
    actual = hash.finalize().map { String(format: "%02x", $0) }.joined()
} else {
    actual = try AudioFileFingerprint.digest(file)
}
var after = rusage()
getrusage(RUSAGE_SELF, &after)
precondition(actual == expected.finalize().map { String(format: "%02x", $0) }.joined(), "Streamed digest must match all bytes")
let growth = max(after.ru_maxrss - before.ru_maxrss, 0)
if !legacy { precondition(growth < 32 * 1024 * 1024, "A 256 MB file must not retain its read buffers: \(growth) extra bytes") }
let result: [String: Any] = ["mode": legacy ? "legacy" : "bounded", "file_bytes": 256 * 1024 * 1024,
                           "extra_peak_rss_bytes": growth, "seconds": Date().timeIntervalSince(started), "digest_correct": true]
print(String(data: try JSONSerialization.data(withJSONObject: result, options: .sortedKeys), encoding: .utf8)!)
