import Foundation
import Combine

struct SubsonicServerProfile: Identifiable, Codable, Equatable, Hashable {
    var id: UUID = UUID()
    var name: String
    var server: String
    var username: String
    var password: String = ""
    var createdAt: Date = Date()

    var displayName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (URL(string: server)?.host ?? server) : name
    }
}

/// Subsonic 多服务器配置。服务器列表存 `myMusic.subsonic.profiles`，
/// 当前服务器存 `myMusic.subsonic.active`；同时把旧的三项 key 写成当前值，
/// 保证旧版本代码和已有的单服务器配置继续工作。
enum SubsonicConfig {
    static let profilesKey = "myMusic.subsonic.profiles"
    static let activeKey = "myMusic.subsonic.active"

    static func profiles() -> [SubsonicServerProfile] {
        migrateLegacyIfNeeded()
        guard let data = UserDefaults.standard.data(forKey: profilesKey),
              let list = try? JSONDecoder().decode([SubsonicServerProfile].self, from: data) else {
            return []
        }
        return list
    }

    static func activeProfile() -> SubsonicServerProfile? {
        let list = profiles()
        let active = UserDefaults.standard.string(forKey: activeKey) ?? ""
        if let id = UUID(uuidString: active), let found = list.first(where: { $0.id == id }) {
            return found
        }
        return list.first
    }

    static func save(profiles: [SubsonicServerProfile], activeID: UUID?) {
        if let data = try? JSONEncoder().encode(profiles) {
            UserDefaults.standard.set(data, forKey: profilesKey)
        }
        UserDefaults.standard.set(activeID?.uuidString ?? profiles.first?.id.uuidString ?? "",
                                  forKey: activeKey)
        if let active = activeID.flatMap({ id in profiles.first(where: { $0.id == id }) }) ?? profiles.first {
            UserDefaults.standard.set(active.server, forKey: "myMusic.subsonic.server")
            UserDefaults.standard.set(active.username, forKey: "myMusic.subsonic.username")
            UserDefaults.standard.set(active.password, forKey: "myMusic.subsonic.password")
        }
    }

    static func upsert(_ profile: SubsonicServerProfile) {
        var list = profiles()
        if let index = list.firstIndex(where: { $0.id == profile.id }) {
            list[index] = profile
        } else {
            list.append(profile)
        }
        save(profiles: list, activeID: profile.id)
    }

    static func delete(_ id: UUID) {
        var list = profiles()
        list.removeAll { $0.id == id }
        let next = list.first?.id
        save(profiles: list, activeID: next)
    }

    static func activate(_ id: UUID) {
        save(profiles: profiles(), activeID: id)
    }

    private static func migrateLegacyIfNeeded() {
        let defaults = UserDefaults.standard
        guard defaults.data(forKey: profilesKey) == nil else { return }
        let server = defaults.string(forKey: "myMusic.subsonic.server") ?? ""
        let user = defaults.string(forKey: "myMusic.subsonic.username") ?? ""
        guard !server.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let profile = SubsonicServerProfile(
            name: URL(string: server)?.host ?? "默认服务器",
            server: server, username: user,
            password: defaults.string(forKey: "myMusic.subsonic.password") ?? ""
        )
        save(profiles: [profile], activeID: profile.id)
    }
}

@MainActor
final class SubsonicServerStore: ObservableObject {
    static let shared = SubsonicServerStore()

    @Published private(set) var profiles: [SubsonicServerProfile] = []
    @Published private(set) var activeID: UUID?

    private init() { reload() }

    func reload() {
        profiles = SubsonicConfig.profiles()
        activeID = SubsonicConfig.activeProfile()?.id
    }

    @discardableResult
    func save(id: UUID? = nil, name: String, server: String, username: String, password: String) -> SubsonicServerProfile {
        let trimmedServer = server.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let profile = SubsonicServerProfile(id: id ?? UUID(), name: name, server: trimmedServer,
                                            username: username, password: password)
        SubsonicConfig.upsert(profile)
        reload()
        return profile
    }

    func activate(_ id: UUID) {
        SubsonicConfig.activate(id)
        reload()
    }

    func delete(_ id: UUID) {
        SubsonicConfig.delete(id)
        reload()
    }

    var active: SubsonicServerProfile? {
        profiles.first(where: { $0.id == activeID }) ?? profiles.first
    }
}
