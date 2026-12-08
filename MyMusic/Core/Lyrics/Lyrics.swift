import Foundation

struct LyricLine: Identifiable, Equatable {
    var id: Int
    var time: Double
    var text: String
    var translation: String?
}

struct LyricDoc: Equatable {
    var lines: [LyricLine] = []

    var isEmpty: Bool { lines.isEmpty }

    /// 二分查找当前行：最后一个 `time <= 播放时间` 的行。
    func index(at time: Double) -> Int {
        guard !lines.isEmpty else { return 0 }
        var low = 0
        var high = lines.count - 1
        var result = 0
        while low <= high {
            let mid = (low + high) / 2
            if lines[mid].time <= time + 0.02 {
                result = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return result
    }

    func line(at index: Int) -> LyricLine? {
        guard lines.indices.contains(index) else { return nil }
        return lines[index]
    }
}

enum LRCParser {
    /// `original` 为 LRC 原文，`translation` 为网易云的 `tlyric`。
    /// 按时间把译文叠到原文行上；对不上时间时按行序兜底。
    static func parse(original: String, translation: String?) -> LyricDoc {
        var lines = parseLines(original)
        guard !lines.isEmpty else { return LyricDoc(lines: []) }
        if let translation, !translation.isEmpty {
            let translated = parseLines(translation)
            if translated.count == lines.count {
                for i in lines.indices { lines[i].translation = translated[i].text }
            } else if !translated.isEmpty {
                var map: [Int: String] = [:]
                for line in translated { map[timeKey(line.time)] = line.text }
                for i in lines.indices { lines[i].translation = map[timeKey(lines[i].time)] }
            }
        }
        lines.sort { $0.time < $1.time }
        // 去掉完全空白且没有译文的行
        lines = lines.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty || $0.translation != nil }
        for i in lines.indices { lines[i].id = i }
        return LyricDoc(lines: lines)
    }

    private static func timeKey(_ time: Double) -> Int { Int((time * 100).rounded()) }

    static func parseLines(_ text: String) -> [LyricLine] {
        var output: [LyricLine] = []
        var offset: Double = 0
        let rawLines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        for raw in rawLines {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            if trimmed.hasPrefix("[offset:") , let close = trimmed.firstIndex(of: "]") {
                let value = trimmed[trimmed.index(trimmed.startIndex, offsetBy: 8)..<close]
                offset = (Double(value) ?? 0) / 1000.0
                continue
            }
            var times: [Double] = []
            var cursor = trimmed.startIndex
            var textStart = trimmed.startIndex
            while cursor < trimmed.endIndex, trimmed[cursor] == "[" {
                guard let close = trimmed[cursor...].firstIndex(of: "]") else { break }
                let tag = String(trimmed[trimmed.index(after: cursor)..<close])
                if let time = parseTimeTag(tag) {
                    times.append(time)
                    textStart = trimmed.index(after: close)
                    cursor = textStart
                } else {
                    // [ar:] [ti:] 之类的元信息整行跳过
                    textStart = trimmed.endIndex
                    cursor = trimmed.endIndex
                    break
                }
            }
            guard !times.isEmpty else { continue }
            let content = String(trimmed[textStart...]).trimmingCharacters(in: .whitespaces)
            for time in times {
                output.append(LyricLine(id: output.count, time: max(0, time + offset), text: content, translation: nil))
            }
        }
        return output
    }

    private static func parseTimeTag(_ tag: String) -> Double? {
        let parts = tag.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let minutes = Double(parts[0]) else { return nil }
        let secondsPart = String(parts[1])
        let secParts = secondsPart.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "." || $0 == ":" })
        guard let seconds = Double(secParts.first ?? "0") else { return nil }
        var fraction: Double = 0
        if secParts.count > 1, let value = Double(secParts[1]) {
            let digits = secParts[1].count
            fraction = value / pow(10, Double(digits))
        }
        return minutes * 60 + seconds + fraction
    }
}
