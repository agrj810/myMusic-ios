import Foundation
import Compression

/// 酷狗 KRC：Base64 → 去掉 4 字节头 → 16 字节循环 XOR → zlib inflate → 逐字行。
/// 上游用 `java.util.zip.Inflater`，对应 iOS 的 `COMPRESSION_ZLIB`。
enum KRCConverter {
    private static let key: [UInt8] = [
        0x40, 0x47, 0x61, 0x77, 0x5e, 0x32, 0x74, 0x47,
        0x51, 0x36, 0x31, 0x2d, 0xce, 0xd2, 0x6e, 0x69
    ]

    static func document(fromBase64 base64: String) -> LyricDoc? {
        guard let raw = decode(base64) else { return nil }
        return parse(raw)
    }

    static func decode(_ base64: String) -> String? {
        guard let data = Data(base64Encoded: base64), data.count > 4 else { return nil }
        let encrypted = [UInt8](data.dropFirst(4))
        var plain = [UInt8](repeating: 0, count: encrypted.count)
        for i in encrypted.indices {
            plain[i] = encrypted[i] ^ key[i % key.count]
        }
        guard let inflated = inflate(Data(plain)), !inflated.isEmpty else { return nil }
        return String(data: inflated, encoding: .utf8)
    }

    private static func inflate(_ data: Data) -> Data? {
        // 歌词文本通常几 KB；给足 2 MB，避免 compression_decode_buffer 因目标太小返回 0。
        var output = [UInt8](repeating: 0, count: max(2_000_000, data.count * 16))
        let written: Int = data.withUnsafeBytes { src in
            output.withUnsafeMutableBytes { dst in
                guard let srcBase = src.baseAddress?.assumingMemoryBound(to: UInt8.self),
                      let dstBase = dst.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return 0 }
                return compression_decode_buffer(dstBase, dst.count, srcBase, src.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written > 0 else { return nil }
        return Data(output.prefix(written))
    }

    static func parse(_ raw: String) -> LyricDoc? {
        let lineRegex = try? NSRegularExpression(pattern: #"^\[(\d+),(\d+)\](.*)$"#)
        let wordRegex = try? NSRegularExpression(pattern: #"(?:\[\d+,\d+\])?<(\d+),(\d+),\d+>([^<]*)"#)
        var lines: [LyricLine] = []

        for rawLine in raw.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            let ns = line as NSString
            let range = NSRange(location: 0, length: ns.length)
            guard let match = lineRegex?.firstMatch(in: line, options: [], range: range),
                  match.numberOfRanges >= 4 else { continue }
            let start = Double(ns.substring(with: match.range(at: 1))) ?? 0
            let duration = Double(ns.substring(with: match.range(at: 2))) ?? 0
            let content = ns.substring(with: match.range(at: 3))

            var words: [LyricWord] = []
            if let wordRegex {
                let matches = wordRegex.matches(in: content, options: [],
                                                range: NSRange(location: 0, length: (content as NSString).length))
                let contentNS = content as NSString
                for (index, wordMatch) in matches.enumerated() {
                    guard wordMatch.numberOfRanges >= 4 else { continue }
                    let offset = Double(contentNS.substring(with: wordMatch.range(at: 1))) ?? 0
                    let span = Double(contentNS.substring(with: wordMatch.range(at: 2))) ?? 0
                    let text = contentNS.substring(with: wordMatch.range(at: 3))
                    guard !text.isEmpty else { continue }
                    let time = (start + offset) / 1000
                    let end = (start + offset + span) / 1000
                    words.append(LyricWord(id: index, time: time, end: max(time + 0.05, end), text: text))
                }
            }

            let text: String
            if words.isEmpty {
                text = content.replacingOccurrences(of: #"<[^>]*>"#, with: "", options: .regularExpression)
                    .trimmingCharacters(in: .whitespaces)
                guard !text.isEmpty else { continue }
            } else {
                text = words.map(\.text).joined()
            }
            lines.append(LyricLine(id: lines.count, time: start / 1000,
                                   end: (start + duration) / 1000,
                                   text: text, words: words))
        }
        guard !lines.isEmpty else { return nil }
        // 补齐每行结束时间，避免最后一行 end 为 0。
        for index in lines.indices {
            if lines[index].end <= lines[index].time {
                lines[index].end = index + 1 < lines.count ? lines[index + 1].time : lines[index].time + 4
            }
        }
        return LyricDoc(lines: lines)
    }
}
