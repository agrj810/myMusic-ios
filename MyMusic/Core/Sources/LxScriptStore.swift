import Foundation

/// 洛雪解析源。与 Coda 的 `LXMusicUnblockSource` 对齐：不跑 QuickJS，
/// 而是把用户启用的解析服务（默认海棠）当成“脚本”，列表顺序就是取流顺序。
struct LxScript: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var baseURL: String
    var author: String
    var note: String
    var enabled: Bool
}

final class LxScriptStore {
    static let shared = LxScriptStore()

    private let key = "myMusic.lxScripts"

    private init() {
        if load().isEmpty { resetToDefaults() }
    }

    var scripts: [LxScript] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let value = try? JSONDecoder().decode([LxScript].self, from: data) else {
            return Self.defaults
        }
        return value
    }

    var enabledScripts: [LxScript] {
        scripts.filter(\.enabled)
    }

    var hasEnabledScripts: Bool { !enabledScripts.isEmpty }

    static var defaults: [LxScript] {
        [
            LxScript(id: "haitang-main", name: "海棠解析 · 主站",
                     baseURL: "https://musicapi.haitangw.net/music",
                     author: "haitang", note: "Coda 同款端点，网易云 / 酷狗换源", enabled: true),
            LxScript(id: "haitang-mirror", name: "海棠解析 · 镜像",
                     baseURL: "https://music.haitangw.cc/music",
                     author: "haitang", note: "主站不可用时自动尝试", enabled: true)
        ]
    }

    func resetToDefaults() {
        save(Self.defaults)
    }

    @discardableResult
    func add(name: String, baseURL: String, author: String = "自定义",
             note: String = "") -> LxScript? {
        let trimmed = normalize(baseURL)
        guard !trimmed.isEmpty else { return nil }
        let item = LxScript(id: UUID().uuidString, name: name.isEmpty ? "自定义解析源" : name,
                            baseURL: trimmed, author: author, note: note, enabled: true)
        var values = scripts
        values.append(item)
        save(values)
        return item
    }

    func setEnabled(_ id: String, _ enabled: Bool) {
        var values = scripts
        guard let index = values.firstIndex(where: { $0.id == id }) else { return }
        values[index].enabled = enabled
        save(values)
    }

    func remove(_ id: String) {
        save(scripts.filter { $0.id != id })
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
        save(values)
    }

    /// 把用户粘贴的完整端点归一化成 base，例如
    /// `https://musicapi.haitangw.net/music/wy_song_kw.php` → `.../music`。
    func normalize(_ value: String) -> String {
        var text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }
        if text.hasPrefix("//") { text = "https:" + text }
        if !text.lowercased().hasPrefix("http") { text = "https://" + text }
        for suffix in ["/wy_song_kw.php", "/kg_song_kw.php"] {
            if text.lowercased().hasSuffix(suffix) {
                text = String(text.dropLast(suffix.count))
            }
        }
        while text.hasSuffix("/") { text.removeLast() }
        guard let url = URL(string: text), url.host != nil else { return "" }
        return text
    }

    private func load() -> [LxScript] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let value = try? JSONDecoder().decode([LxScript].self, from: data) else {
            return []
        }
        return value
    }

    private func save(_ values: [LxScript]) {
        if let data = try? JSONEncoder().encode(values) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}
