import Foundation

/// 汽水音乐的一整套登录设备身份。
/// 上游把三份东西分开：护照设备号（`device_id`，16 位）、安装号（`install_id`，15 位）、
/// 播放上报指纹（`report_device_id`）。三者必须稳定，否则服务端会把同一个账号看成每台设备
/// 每次启动都是一个新设备，最近播放、推荐和风控都会漂。
struct SodaIdentity: Codable, Equatable {
    var deviceId: String = ""
    var installId: String = ""
    var reportDeviceId: String = ""
    var updatedAt: String = ""

    var usable: Bool { !deviceId.isEmpty && !installId.isEmpty }
}

/// 网易云播放上报（weblog）的设备号，32 位随机串。
/// 它和 `MUSIC_U` 一起发，服务端按它把同账号的播放归并成最近播放/听歌排行。
struct NeteaseIdentity: Codable, Equatable {
    var deviceId: String = ""
    var updatedAt: String = ""

    var usable: Bool { !deviceId.isEmpty }
}

/// 登录设备身份的持久化与轮换。写入 UserDefaults（不是密钥，
/// 但和 Cookie 属于同一套凭据，同步时会跟着 Cookie 一起走）。
final class DeviceIdentityStore {
    static let shared = DeviceIdentityStore()

    private let lock = NSLock()
    private let sodaKey = "myMusic.identity.soda"
    private let neteaseKey = "myMusic.identity.netease"
    private var sodaValue: SodaIdentity
    private var neteaseValue: NeteaseIdentity

    private init() {
        let decoder = JSONDecoder()
        if let data = UserDefaults.standard.data(forKey: sodaKey),
           let value = try? decoder.decode(SodaIdentity.self, from: data) {
            sodaValue = value
        } else {
            sodaValue = SodaIdentity()
        }
        if let data = UserDefaults.standard.data(forKey: neteaseKey),
           let value = try? decoder.decode(NeteaseIdentity.self, from: data) {
            neteaseValue = value
        } else {
            neteaseValue = NeteaseIdentity()
        }
        if !sodaValue.usable { sodaValue = Self.makeSoda() }
        if !neteaseValue.usable { neteaseValue = Self.makeNetease() }
        persistSoda()
        persistNetease()
    }

    var soda: SodaIdentity {
        lock.lock(); defer { lock.unlock() }
        return sodaValue
    }

    var netease: NeteaseIdentity {
        lock.lock(); defer { lock.unlock() }
        return neteaseValue
    }

    /// 设置里的「重置登录设备」：换一套新身份，需要重新登录的平台会立刻掉登录。
    @discardableResult
    func rotateSoda() -> SodaIdentity {
        lock.lock()
        sodaValue = Self.makeSoda()
        let value = sodaValue
        lock.unlock()
        persistSoda()
        return value
    }

    @discardableResult
    func rotateNetease() -> NeteaseIdentity {
        lock.lock()
        neteaseValue = Self.makeNetease()
        let value = neteaseValue
        lock.unlock()
        persistNetease()
        return value
    }

    /// 同步合并时按 `updatedAt` 判新旧，晚的那份生效；空字段不覆盖本机已有值。
    func apply(soda: SodaIdentity?, netease: NeteaseIdentity?) {
        lock.lock()
        defer { lock.unlock() }
        if let soda, soda.usable {
            let incoming = ISO8601DateFormatter().date(from: soda.updatedAt) ?? Date(timeIntervalSince1970: 0)
            let current = ISO8601DateFormatter().date(from: sodaValue.updatedAt) ?? Date(timeIntervalSince1970: 0)
            if incoming >= current {
                var merged = soda
                if merged.reportDeviceId.isEmpty { merged.reportDeviceId = sodaValue.reportDeviceId }
                sodaValue = merged
                persistSodaLocked()
            }
        }
        if let netease, netease.usable {
            let incoming = ISO8601DateFormatter().date(from: netease.updatedAt) ?? Date(timeIntervalSince1970: 0)
            let current = ISO8601DateFormatter().date(from: neteaseValue.updatedAt) ?? Date(timeIntervalSince1970: 0)
            if incoming >= current {
                neteaseValue = netease
                persistNeteaseLocked()
            }
        }
    }

    private static func makeSoda() -> SodaIdentity {
        SodaIdentity(deviceId: randomDigits(16), installId: randomDigits(15),
                     reportDeviceId: randomDigits(16), updatedAt: nowISO())
    }

    private static func makeNetease() -> NeteaseIdentity {
        NeteaseIdentity(deviceId: randomHex(32), updatedAt: nowISO())
    }

    private static func randomDigits(_ count: Int) -> String {
        (0..<count).map { _ in String(Int.random(in: 0...9)) }.joined()
    }

    private static func randomHex(_ count: Int) -> String {
        let alphabet = Array("0123456789abcdef")
        return (0..<count).map { _ in String(alphabet[Int.random(in: 0..<alphabet.count)]) }.joined()
    }

    private static func nowISO() -> String { ISO8601DateFormatter().string(from: Date()) }

    private func persistSoda() {
        lock.lock(); defer { lock.unlock() }
        persistSodaLocked()
    }

    private func persistNetease() {
        lock.lock(); defer { lock.unlock() }
        persistNeteaseLocked()
    }

    private func persistSodaLocked() {
        if let data = try? JSONEncoder().encode(sodaValue) {
            UserDefaults.standard.set(data, forKey: sodaKey)
        }
    }

    private func persistNeteaseLocked() {
        if let data = try? JSONEncoder().encode(neteaseValue) {
            UserDefaults.standard.set(data, forKey: neteaseKey)
        }
    }
}
