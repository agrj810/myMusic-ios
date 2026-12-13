import Foundation

/// 一个逐字时间片。`time`/`end` 都是相对歌曲开头的秒。
struct LyricWord: Identifiable, Hashable, Equatable {
    var id: Int
    var time: Double
    var end: Double
    var text: String

    var duration: Double { max(0.001, end - time) }
}

struct LyricLine: Identifiable, Equatable {
    var id: Int
    var time: Double
    /// 行结束时间：逐字歌词取最后一个词的结束，普通歌词取下一行开始（由 LyricDoc 补齐）。
    var end: Double = 0
    var text: String
    var translation: String?
    var romaji: String?
    var words: [LyricWord] = []

    var hasWords: Bool { words.count > 1 || (words.first.map { $0.end > $0.time + 0.05 } ?? false) }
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

    /// 当前行内已唱到的比例（0…1）。逐字歌词按词时间精确计算，普通歌词按行时长线性估算。
    func progress(at time: Double, lineIndex: Int) -> (line: Double, word: Int, wordProgress: Double) {
        guard lines.indices.contains(lineIndex) else { return (0, 0, 0) }
        let line = lines[lineIndex]
        let lineEnd = line.end > line.time ? line.end : line.time + 1
        let lineProgress = min(1, max(0, (time - line.time) / max(0.001, lineEnd - line.time)))
        guard !line.words.isEmpty else { return (lineProgress, 0, lineProgress) }
        var activeWord = 0
        var wordProgress: Double = 0
        for (i, word) in line.words.enumerated() {
            if time >= word.end {
                activeWord = i + 1
                wordProgress = 0
            } else if time >= word.time {
                activeWord = i
                wordProgress = min(1, max(0, (time - word.time) / word.duration))
                break
            } else {
                activeWord = max(0, i - 1)
                break
            }
        }
        if activeWord >= line.words.count { activeWord = line.words.count - 1; wordProgress = 1 }
        return (lineProgress, activeWord, wordProgress)
    }

    /// 按设置做繁简、时间偏移；翻译/罗马音/逐字文本一起处理。
    func transformed(_ settings: LyricSettings) -> LyricDoc {
        var copy = self
        if settings.offsetMS != 0 {
            let delta = Double(settings.offsetMS) / 1000
            for i in copy.lines.indices {
                copy.lines[i].time = max(0, copy.lines[i].time + delta)
                copy.lines[i].end = max(copy.lines[i].time, copy.lines[i].end + delta)
                for j in copy.lines[i].words.indices {
                    copy.lines[i].words[j].time = max(0, copy.lines[i].words[j].time + delta)
                    copy.lines[i].words[j].end = max(copy.lines[i].words[j].time, copy.lines[i].words[j].end + delta)
                }
            }
        }
        if settings.traditional {
            for i in copy.lines.indices {
                copy.lines[i].text = ChineseScript.traditional(copy.lines[i].text)
                if let value = copy.lines[i].translation { copy.lines[i].translation = ChineseScript.traditional(value) }
                if let value = copy.lines[i].romaji { copy.lines[i].romaji = ChineseScript.traditional(value) }
                for j in copy.lines[i].words.indices {
                    copy.lines[i].words[j].text = ChineseScript.traditional(copy.lines[i].words[j].text)
                }
            }
        }
        return copy
    }
}

enum ChineseScript {
    /// 与上游「简体转繁体」一致：能用系统 ICU 就逐字转换，不能时保持原文。
    static func traditional(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        let transform = StringTransform(rawValue: "Hans-Hant")
        return text.applyingTransform(transform, reverse: false) ?? text
    }
}

enum LRCParser {
    /// `original` 为 LRC/逐字 LRC 原文，`translation`/`romaji` 为网易云 `tlyric`/`romalrc`。
    static func parse(original: String, translation: String?, romaji: String? = nil) -> LyricDoc {
        var lines = parseLines(original)
        guard !lines.isEmpty else { return LyricDoc(lines: []) }
        if let translation, !translation.isEmpty {
            merge(&lines, layer: parseLines(translation), keyPath: \.translation)
        }
        if let romaji, !romaji.isEmpty {
            merge(&lines, layer: parseLines(romaji), keyPath: \.romaji)
        }
        lines.sort { $0.time == $1.time ? $0.id < $1.id : $0.time < $1.time }
        // 去掉完全空白且没有任何副行的行
        lines = lines.filter {
            !$0.text.trimmingCharacters(in: .whitespaces).isEmpty || $0.translation != nil || $0.romaji != nil
        }
        for i in lines.indices {
            lines[i].id = i
            if i + 1 < lines.count, lines[i].end <= lines[i].time {
                lines[i].end = max(lines[i].time + 0.4, lines[i + 1].time)
            } else if lines[i].end <= lines[i].time {
                lines[i].end = lines[i].time + max(2.0, Double(lines[i].text.count) * 0.28)
            }
        }
        return LyricDoc(lines: lines)
    }

    private static func merge(_ lines: inout [LyricLine], layer: [LyricLine], keyPath: WritableKeyPath<LyricLine, String?>) {
        guard !layer.isEmpty else { return }
        var map: [Int: String] = [:]
        for line in layer where !line.text.trimmingCharacters(in: .whitespaces).isEmpty {
            map[timeKey(line.time)] = line.text
        }
        for i in lines.indices {
            if let value = map[timeKey(lines[i].time)] {
                lines[i][keyPath: keyPath] = value
                continue
            }
            // 平台偶尔有 10–120 ms 的误差，找最近的时间点
            var nearest: (key: Int, delta: Int)?
            for key in map.keys {
                let delta = abs(key - timeKey(lines[i].time))
                if delta <= 12, nearest == nil || delta < nearest!.delta { nearest = (key, delta) }
            }
            if let nearest, let value = map[nearest.key] { lines[i][keyPath: keyPath] = value }
        }
    }

    private static func timeKey(_ time: Double) -> Int { Int((time * 100).rounded()) }

    static func parseLines(_ text: String) -> [LyricLine] {
        var output: [LyricLine] = []
        var offset: Double = 0
        let rawLines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        for raw in rawLines {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            if trimmed.hasPrefix("[offset:"), let close = trimmed.firstIndex(of: "]") {
                let value = trimmed[trimmed.index(trimmed.startIndex, offsetBy: 8)..<close]
                offset = (Double(value) ?? 0) / 1000.0
                continue
            }
            var times: [Double] = []
            var cursor = trimmed.startIndex
            var contentStart = trimmed.startIndex
            while cursor < trimmed.endIndex, trimmed[cursor] == "[" {
                guard let close = trimmed[cursor...].firstIndex(of: "]") else { break }
                let tag = String(trimmed[trimmed.index(after: cursor)..<close])
                if let time = parseTimeTag(tag) {
                    times.append(time)
                    contentStart = trimmed.index(after: close)
                    cursor = contentStart
                } else {
                    // [ar:] [ti:] [by:] 等元信息整行跳过
                    contentStart = trimmed.endIndex
                    cursor = trimmed.endIndex
                    break
                }
            }
            guard !times.isEmpty else { continue }
            let content = String(trimmed[contentStart...]).trimmingCharacters(in: .whitespaces)
            for time in times {
                let adjusted = max(0, time + offset)
                let parsed = parseWords(content, lineTime: adjusted)
                var line = LyricLine(id: output.count, time: adjusted, text: parsed.text, translation: nil, romaji: nil)
                line.words = parsed.words
                if let last = parsed.words.last, last.end > adjusted {
                    line.end = last.end
                }
                output.append(line)
            }
        }
        return output
    }

    /// 逐字 LRC：`<mm:ss.xx>词<mm:ss.xx>词`；兼容 `<start,duration>` 的 YRC 片段。
    private static func parseWords(_ content: String, lineTime: Double) -> (text: String, words: [LyricWord]) {
        var words: [LyricWord] = []
        var plain = ""
        var cursor = content.startIndex
        var pendingTime: Double?
        var pendingEnd: Double?
        while cursor < content.endIndex {
            if content[cursor] == "<", let close = content[cursor...].firstIndex(of: ">") {
                let tag = String(content[content.index(after: cursor)..<close])
                if let parsed = parseWordTag(tag) {
                    if let time = pendingTime, !plain.isEmpty {
                        words.append(LyricWord(id: words.count, time: time, end: parsed.start, text: plain))
                        plain = ""
                    }
                    pendingTime = parsed.start
                    pendingEnd = parsed.end
                    cursor = content.index(after: close)
                    continue
                }
            }
            let ch = content[cursor]
            plain.append(ch)
            cursor = content.index(after: cursor)
        }
        if let time = pendingTime, !plain.isEmpty {
            words.append(LyricWord(id: words.count, time: time,
                                   end: pendingEnd ?? (time + max(0.16, Double(plain.count) * 0.18)),
                                   text: plain))
            plain = ""
        }
        if !words.isEmpty {
            for i in words.indices where i > 0 {
                if words[i].time < words[i - 1].end { words[i].time = words[i - 1].end }
                if words[i].end <= words[i].time { words[i].end = words[i].time + 0.16 }
            }
            return (words.map(\.text).joined(), words)
        }
        return (stripWordTags(content), [])
    }

    private static func stripWordTags(_ content: String) -> String {
        var result = ""
        var cursor = content.startIndex
        while cursor < content.endIndex {
            if content[cursor] == "<", let close = content[cursor...].firstIndex(of: ">") {
                if parseWordTag(String(content[content.index(after: cursor)..<close])) != nil {
                    cursor = content.index(after: close)
                    continue
                }
            }
            result.append(content[cursor])
            cursor = content.index(after: cursor)
        }
        return result.trimmingCharacters(in: .whitespaces)
    }

    /// `<00:12.34>` 或 `<0,520>`（YRC：开始毫秒, 持续毫秒）
    private static func parseWordTag(_ tag: String) -> (start: Double, end: Double)? {
        if tag.contains(":") {
            guard let start = parseTimeTag(tag) else { return nil }
            return (start, start + 0.3)
        }
        let parts = tag.split(separator: ",")
        guard let first = parts.first, let startMS = Double(first) else { return nil }
        let durationMS = parts.count > 1 ? (Double(parts[1]) ?? 300) : 300
        return (startMS / 1000, (startMS + durationMS) / 1000)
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

/// 把网易云 `yrc`（逐字行 `<start,dur>字`）转成逐字 LRC，供 `LRCParser` 使用。
enum YRCConverter {
    static func convert(_ raw: String) -> String {
        guard !raw.isEmpty else { return "" }
        var output: [String] = []
        for rawLine in raw.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("["), let close = line.firstIndex(of: "]") else { continue }
            let timeTag = String(line[line.index(after: line.startIndex)..<close])
            let content = String(line[line.index(after: close)...])
            guard !content.isEmpty else { continue }
            var rebuilt = "[\(normalize(timeTag))]"
            var cursor = content.startIndex
            while cursor < content.endIndex {
                guard content[cursor] == "<", let wordClose = content[cursor...].firstIndex(of: ">") else { break }
                let tag = String(content[content.index(after: cursor)..<wordClose])
                let pieces = tag.split(separator: ",")
                guard let startMS = pieces.first.flatMap({ Double($0) }) else { break }
                let durationMS = pieces.count > 1 ? (Double(pieces[1]) ?? 300) : 300
                var text = ""
                var index = content.index(after: wordClose)
                while index < content.endIndex, content[index] != "<" {
                    text.append(content[index])
                    index = content.index(after: index)
                }
                rebuilt += "<\(formatted(ms: startMS))>\(text)<\(formatted(ms: startMS + durationMS))>"
                cursor = index
            }
            output.append(rebuilt)
        }
        return output.joined(separator: "\n")
    }

    private static func normalize(_ tag: String) -> String {
        if tag.contains(":") { return tag }
        guard let ms = Double(tag) else { return tag }
        return formatted(ms: ms)
    }

    private static func formatted(ms: Double) -> String {
        let total = max(0, ms) / 1000
        let minutes = Int(total / 60)
        let seconds = total - Double(minutes * 60)
        return String(format: "%02d:%05.2f", minutes, seconds)
    }
}
