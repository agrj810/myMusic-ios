import Foundation

/// 一个导入的洛雪 JS 自定义音源脚本。
struct LXJSScript: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var summary: String = ""
    var version: String = ""
    var author: String = ""
    var script: String
    var sourceURL: String?
    var enabled: Bool = true
    var capabilities: [String: [String]]?
    var importedAt: Date = Date()

    var info: [String: String] {
        ["name": name, "description": summary, "version": version, "author": author,
         "homepage": "", "rawScript": script]
    }
}

/// 用户导入的洛雪 JS 音源：脚本存在 Application Support，按列表顺序尝试。
/// JavaScriptCore 是系统框架，不需要内置 QuickJS。
@MainActor
final class LXJSSourceStore: ObservableObject {
    static let shared = LXJSSourceStore()

    enum ImportError: LocalizedError {
        case empty, tooLarge, notScript, invalidURL, download(Int)

        var errorDescription: String? {
            switch self {
            case .empty: return "脚本内容为空"
            case .tooLarge: return "脚本超过 5 MB"
            case .notScript: return "不像有效的洛雪音源脚本（没有引用 lx 接口）"
            case .invalidURL: return "请输入 http 或 https 链接"
            case .download(let status): return "下载失败（HTTP \(status)）"
            }
        }
    }

    static let maximumScriptSize = 5 * 1024 * 1024

    @Published private(set) var scripts: [LXJSScript] = []
    @Published private(set) var statuses: [String: String] = [:]

    private var runtimes: [String: LXScriptRuntime] = [:]
    private var loading: [String: Task<(LXScriptRuntime, LXScriptRuntime.Capabilities), Error>] = [:]
    private let fileURL: URL

    private init() {
        let root = (try? FileManager.default.url(for: .applicationSupportDirectory,
                                                in: .userDomainMask,
                                                appropriateFor: nil,
                                                create: true))
            ?? FileManager.default.temporaryDirectory
        let folder = root.appendingPathComponent("MyMusic/LXJS", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        fileURL = folder.appendingPathComponent("sources.json")
        if let data = try? Data(contentsOf: fileURL),
           let stored = try? JSONDecoder().decode([LXJSScript].self, from: data) {
            scripts = stored
        }
    }

    var enabledScripts: [LXJSScript] { scripts.filter(\.enabled) }
    var hasEnabledScripts: Bool { scripts.contains(where: \.enabled) }

    // MARK: - 导入 / 管理

    @discardableResult
    func add(script text: String, name: String, sourceURL: String? = nil) throws -> LXJSScript {
        guard !text.isEmpty else { throw ImportError.empty }
        guard text.utf8.count <= Self.maximumScriptSize else { throw ImportError.tooLarge }
        guard text.contains("lx") || text.contains("LX") else { throw ImportError.notScript }
        let header = Self.header(of: text)
        let resolvedName = String((header["name"].flatMap { $0.isEmpty ? nil : $0 }
                                   ?? (name.isEmpty ? "未命名音源" : name)).prefix(48))
        var item = LXJSScript(id: UUID().uuidString, name: resolvedName, script: text,
                              sourceURL: sourceURL, enabled: true, importedAt: Date())
        item.summary = String((header["description"] ?? "").prefix(200))
        item.version = String((header["version"] ?? "").prefix(24))
        item.author = String((header["author"] ?? "").prefix(48))
        if let index = scripts.firstIndex(where: { $0.name == resolvedName }) {
            item.id = scripts[index].id
            item.enabled = scripts[index].enabled
            scripts[index] = item
        } else {
            scripts.append(item)
        }
        save()
        return item
    }

    func add(remote urlString: String) async throws -> LXJSScript {
        let text = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme) else { throw ImportError.invalidURL }
        let (data, response) = try await URLSession.shared.data(from: url)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw ImportError.download(http.statusCode)
        }
        guard data.count <= Self.maximumScriptSize else { throw ImportError.tooLarge }
        guard let script = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) else {
            throw ImportError.notScript
        }
        return try add(script: script, name: url.deletingPathExtension().lastPathComponent, sourceURL: text)
    }

    func setEnabled(_ id: String, _ enabled: Bool) {
        guard let index = scripts.firstIndex(where: { $0.id == id }) else { return }
        scripts[index].enabled = enabled
        if !enabled {
            runtimes[id]?.close()
            runtimes[id] = nil
            loading[id] = nil
        }
        save()
    }

    func remove(_ id: String) {
        runtimes[id]?.close()
        runtimes.removeValue(forKey: id)
        loading.removeValue(forKey: id)
        scripts.removeAll { $0.id == id }
        // 墓碑：让别的设备同步时也能删掉，不然下次合并又把它带回来。
        var tombstones = Self.tombstones
        tombstones[id] = ISO8601DateFormatter().string(from: Date())
        Self.tombstones = tombstones
        save()
    }

    /// 同步合并用：按 id 写入脚本正文与启用状态、顺序。本机已有的不覆盖正文（用户可能本地改过）。
    func applySynced(_ items: [LXJSScript]) {
        var values = scripts
        var known = Set(values.map(\.id))
        for item in items {
            if let index = values.firstIndex(where: { $0.id == item.id }) {
                values[index].enabled = item.enabled
                if values[index].version.isEmpty { values[index].version = item.version }
            } else if !known.contains(item.id) {
                values.append(item)
                known.insert(item.id)
            }
        }
        scripts = values
        save()
    }

    static var tombstones: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: "myMusic.lx.deleted") as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "myMusic.lx.deleted") }
    }

    func move(from offsets: IndexSet, to destination: Int) {
        var values = scripts
        let moving = offsets.compactMap { values.indices.contains($0) ? values[$0] : nil }
        var target = destination
        for index in offsets where index < destination { target -= 1 }
        for index in offsets.sorted(by: >) where values.indices.contains(index) {
            values.remove(at: index)
        }
        values.insert(contentsOf: moving, at: max(0, min(target, values.count)))
        scripts = values
        save()
    }

    // MARK: - 运行时

    func runtime(for id: String) async throws -> (LXScriptRuntime, LXScriptRuntime.Capabilities) {
        if let runtime = runtimes[id],
           let caps = scripts.first(where: { $0.id == id })?.capabilities {
            return (runtime, caps)
        }
        if let task = loading[id] { return try await task.value }
        guard let index = scripts.firstIndex(where: { $0.id == id }) else {
            throw LXScriptRuntime.RuntimeError.notLoaded
        }
        let item = scripts[index]
        let task = Task<(LXScriptRuntime, LXScriptRuntime.Capabilities), Error> {
            let runtime = LXScriptRuntime(name: item.name)
            let caps = try await runtime.load(script: item.script, info: item.info)
            return (runtime, caps)
        }
        loading[id] = task
        do {
            let (runtime, caps) = try await task.value
            runtimes[id] = runtime
            loading.removeValue(forKey: id)
            if let idx = scripts.firstIndex(where: { $0.id == id }) {
                scripts[idx].capabilities = caps
                save()
            }
            return (runtime, caps)
        } catch {
            loading.removeValue(forKey: id)
            throw error
        }
    }

    func test(_ id: String) async -> String {
        statuses[id] = "加载中…"
        do {
            let (_, caps) = try await runtime(for: id)
            let platforms = caps.keys.sorted().joined(separator: "/")
            let result = platforms.isEmpty ? "已加载，但脚本没有声明 musicUrl 能力" : "可用：\(platforms)"
            statuses[id] = result
            return result
        } catch {
            let text = "失败：\(error.localizedDescription)"
            statuses[id] = text
            return text
        }
    }

    // MARK: - 解析

    /// 用已启用的 JS 脚本换一个可播放地址；全部失败返回 nil。
    func resolve(song: Song, quality: AudioQuality) async -> PlayableStream? {
        for script in enabledScripts {
            do {
                let (runtime, caps) = try await runtime(for: script.id)
                let platforms = Self.platformOrder(source: song.source, declared: caps)
                for platform in platforms {
                    let info = Self.musicInfo(song: song, platform: platform)
                    for token in Self.tokens(for: quality, declared: caps[platform] ?? []) {
                        if let url = try? await runtime.musicURL(platform: platform, quality: token,
                                                                 musicInfo: info),
                           !url.isEmpty {
                            return PlayableStream(url: url,
                                                  ext: (url as NSString).pathExtension,
                                                  quality: quality == .auto ? .high : quality)
                        }
                    }
                }
            } catch {
                AppLog.shared.warning("洛雪JS", "「\(script.name)」取流失败：\(error.localizedDescription)")
                continue
            }
        }
        return nil
    }

    private static func platformOrder(source: String, declared: [String: [String]]) -> [String] {
        let canonical = SourceCatalog.canonical(source)
        let own: String?
        switch canonical {
        case "netease": own = "wy"
        case "qq": own = "tx"
        case "kugou": own = "kg"
        case "kuwo": own = "kw"
        case "migu": own = "mg"
        default: own = nil
        }
        var order: [String] = []
        if let own { order.append(own) }
        for platform in ["wy", "tx", "kg", "kw", "mg"] where platform != own {
            order.append(platform)
        }
        return order.filter { declared[$0] != nil }
    }

    private static func musicInfo(song: Song, platform: String) -> [String: Any] {
        var info: [String: Any] = [
            "name": song.name,
            "singer": song.artist,
            "albumName": song.album,
            "interval": song.durationMS > 0 ? String(song.durationMS / 1000) : "0",
            "source": platform,
            "img": song.cover,
            "albumId": song.albumID,
            "types": [] as [Any],
            "_types": [:] as [String: Any],
            "typeUrl": [:] as [String: Any]
        ]
        let hash = song.extra["hash"] ?? song.extra["kugou_hash"] ?? ""
        let mid = song.extra["songmid"] ?? song.extra["mid"] ?? ""
        switch platform {
        case "wy", "kw", "mg":
            info["songmid"] = song.nativeID
        case "kg":
            info["hash"] = hash.isEmpty ? song.nativeID : hash.uppercased()
            info["songmid"] = hash.isEmpty ? song.nativeID : hash.uppercased()
        case "tx":
            info["songmid"] = mid.isEmpty ? song.nativeID : mid
            info["strMediaMid"] = song.extra["media_mid"] ?? mid
        default:
            info["songmid"] = song.nativeID
        }
        return info
    }

    private static let tokenOrder = ["128k", "320k", "flac", "flac24bit"]

    private static func tokens(for quality: AudioQuality, declared: [String]) -> [String] {
        let wanted: String
        switch quality {
        case .standard, .preview: wanted = "128k"
        case .high: wanted = "320k"
        case .lossless: wanted = "flac"
        case .hires, .spatial: wanted = "flac24bit"
        case .auto: wanted = "320k"
        }
        let available = tokenOrder.filter { declared.isEmpty || declared.contains($0) }
        guard let limit = tokenOrder.firstIndex(of: wanted) else { return [wanted] }
        let below = available.filter { (tokenOrder.firstIndex(of: $0) ?? 99) <= limit }.reversed()
        return Array(below)
    }

    // MARK: - 头部信息

    private static func header(of script: String) -> [String: String] {
        let head = String(script.prefix(4000))
        var result: [String: String] = [:]
        let pattern = #"@(name|description|version|author|homepage)\s+([^\r\n*]+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return result }
        let range = NSRange(head.startIndex..<head.endIndex, in: head)
        for match in regex.matches(in: head, range: range) {
            guard match.numberOfRanges == 3,
                  let keyRange = Range(match.range(at: 1), in: head),
                  let valueRange = Range(match.range(at: 2), in: head) else { continue }
            result[String(head[keyRange])] = head[valueRange].trimmingCharacters(in: .whitespaces)
        }
        return result
    }

    private func save() {
        if let data = try? JSONEncoder().encode(scripts) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
