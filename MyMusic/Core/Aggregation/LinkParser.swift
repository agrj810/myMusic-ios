import Foundation

/// 把各平台分享链接解析成「音源 + 类型 + 原始 id」。
/// 搜索框、剪贴板和外部 URL 都走这里，避免每个页面各写一套正则。
struct MusicLink: Equatable, Sendable {
    enum Kind: String, Sendable {
        case song, playlist, album, artist
    }

    var source: String
    var kind: Kind
    var id: String
    var url: String
}

enum LinkParser {
    static func parse(_ text: String) -> MusicLink? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let direct = parseProviderScheme(trimmed) { return direct }
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host?.lowercased() else { return nil }

        if host.contains("music.163.com") || host.contains("163cn.tv") {
            return netease(url)
        }
        if host.contains("y.qq.com") || host.contains("qqmusic.qq.com") {
            return qq(url)
        }
        if host.contains("kugou.com") {
            return kugou(url)
        }
        if host.contains("kuwo.cn") {
            return kuwo(url)
        }
        if host.contains("migu.cn") {
            return migu(url)
        }
        if host.contains("bilibili.com") || host.hasSuffix("b23.tv") {
            return bilibili(url)
        }
        if host.contains("spotify.com") {
            return spotify(url)
        }
        if host.contains("music.apple.com") || host.contains("itunes.apple.com") {
            return apple(url)
        }
        if host.contains("music.youtube.com") || host.contains("youtu.be") {
            return youtube(url)
        }
        return nil
    }

    // MARK: - 平台

    private static func netease(_ url: URL) -> MusicLink? {
        let fragment = url.fragment ?? ""
        let path = url.path
        let haystack = fragment.isEmpty ? path : "\(path)?\(fragment)"
        let kind: MusicLink.Kind
        if haystack.contains("playlist") || haystack.contains("my/music") {
            kind = .playlist
        } else if haystack.contains("album") {
            kind = .album
        } else if haystack.contains("artist") || haystack.contains("singer") {
            kind = .artist
        } else {
            kind = .song
        }
        guard let id = queryValue(in: haystack, key: "id") ?? lastNumber(in: haystack) else { return nil }
        return MusicLink(source: "netease", kind: kind, id: id, url: url.absoluteString)
    }

    private static func qq(_ url: URL) -> MusicLink? {
        let parts = url.path.split(separator: "/").map(String.init)
        guard let marker = parts.firstIndex(where: {
            ["songDetail", "song", "playlist", "albumDetail", "album", "singer", "artist"].contains($0)
        }), parts.indices.contains(marker + 1) else { return nil }
        let token = parts[marker]
        let id = parts[marker + 1].split(separator: ".").first.map(String.init) ?? parts[marker + 1]
        let kind: MusicLink.Kind
        switch token {
        case "playlist": kind = .playlist
        case "albumDetail", "album": kind = .album
        case "singer", "artist": kind = .artist
        default: kind = .song
        }
        return MusicLink(source: "qq", kind: kind, id: id, url: url.absoluteString)
    }

    private static func kugou(_ url: URL) -> MusicLink? {
        let text = url.absoluteString
        if let range = text.range(of: "hash=") {
            let hash = String(text[range.upperBound...]).split(separator: "&").first.map(String.init) ?? ""
            if !hash.isEmpty {
                return MusicLink(source: "kugou", kind: .song, id: hash, url: url.absoluteString)
            }
        }
        if url.path.contains("special/single"), let id = lastNumber(in: url.path) {
            return MusicLink(source: "kugou", kind: .playlist, id: id, url: url.absoluteString)
        }
        if url.path.contains("song"), let id = lastNumber(in: url.path) {
            return MusicLink(source: "kugou", kind: .song, id: id, url: url.absoluteString)
        }
        return nil
    }

    private static func kuwo(_ url: URL) -> MusicLink? {
        guard let id = lastNumber(in: url.path) else { return nil }
        let kind: MusicLink.Kind = url.path.contains("playlist") ? .playlist
            : (url.path.contains("album") ? .album : .song)
        return MusicLink(source: "kuwo", kind: kind, id: id, url: url.absoluteString)
    }

    private static func migu(_ url: URL) -> MusicLink? {
        let text = url.absoluteString
        let kind: MusicLink.Kind = text.contains("playlist") ? .playlist
            : (text.contains("album") ? .album : .song)
        // 咪咕分享链接同时有 /playlist/{id} 和 ?id={id} 两种形态。
        guard let id = queryValue(in: text, key: "id") ?? lastNumber(in: url.path) else { return nil }
        return MusicLink(source: "migu", kind: kind, id: id, url: text)
    }

    private static func bilibili(_ url: URL) -> MusicLink? {
        if let bv = firstMatch(in: url.absoluteString, pattern: "BV[0-9A-Za-z]+") {
            return MusicLink(source: "bilibili", kind: .song, id: bv, url: url.absoluteString)
        }
        return nil
    }

    private static func spotify(_ url: URL) -> MusicLink? {
        let parts = url.path.split(separator: "/").map(String.init)
        guard parts.count >= 2 else { return nil }
        let kind: MusicLink.Kind
        switch parts[0] {
        case "playlist": kind = .playlist
        case "album": kind = .album
        case "artist": kind = .artist
        default: kind = .song
        }
        return MusicLink(source: "spotify", kind: kind, id: parts[1], url: url.absoluteString)
    }

    private static func apple(_ url: URL) -> MusicLink? {
        let parts = url.path.split(separator: "/").map(String.init)
        let kind: MusicLink.Kind = url.path.contains("playlist") ? .playlist
            : (url.path.contains("artist") ? .artist : (url.path.contains("album") ? .album : .song))
        let id = queryValue(in: url.absoluteString, key: "i")
            ?? parts.last(where: { $0.allSatisfy { $0.isNumber } })
        guard let id, !id.isEmpty else { return nil }
        return MusicLink(source: "apple", kind: kind, id: id, url: url.absoluteString)
    }

    private static func youtube(_ url: URL) -> MusicLink? {
        let id = queryValue(in: url.absoluteString, key: "v")
            ?? (url.host?.hasSuffix("youtu.be") == true ? url.path.split(separator: "/").first.map(String.init) : nil)
        guard let id, !id.isEmpty else { return nil }
        return MusicLink(source: "youtubemusic", kind: .song, id: id, url: url.absoluteString)
    }

    // MARK: - 工具

    /// 支持 `myMusic://source/kind/id` 与 `lx://song/id` 这种内部链接。
    private static func parseProviderScheme(_ text: String) -> MusicLink? {
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(),
              scheme == "mymusic" || scheme == "lx" else { return nil }
        if scheme == "lx" {
            guard let hostKind = url.host,
                  let kind = MusicLink.Kind(rawValue: hostKind),
                  let id = url.path.split(separator: "/").first.map(String.init), !id.isEmpty else { return nil }
            return MusicLink(source: "lx", kind: kind, id: id, url: text)
        }
        let parts = url.path.split(separator: "/").map(String.init)
        guard parts.count >= 3 else { return nil }
        guard let kind = MusicLink.Kind(rawValue: parts[1]), !parts[2].isEmpty else { return nil }
        return MusicLink(source: parts[0], kind: kind, id: parts[2], url: text)
    }

    private static func queryValue(in text: String, key: String) -> String? {
        let parts = text.split(separator: "?").dropFirst().joined(separator: "?")
        for pair in parts.split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
            if kv.count == 2, kv[0] == key, !kv[1].isEmpty { return kv[1] }
        }
        return nil
    }

    private static func lastNumber(in text: String) -> String? {
        firstMatch(in: text, pattern: "[0-9]{3,}")
            .flatMap { _ in
                let matches = text.components(separatedBy: CharacterSet.decimalDigits.inverted)
                    .filter { !$0.isEmpty }
                return matches.last
            }
    }

    private static func firstMatch(in text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              let valueRange = Range(match.range, in: text) else { return nil }
        return String(text[valueRange])
    }
}
