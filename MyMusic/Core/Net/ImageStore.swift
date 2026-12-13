import os
import SwiftUI
import UIKit
import ImageIO

/// 封面解码/降采样。放在 @MainActor 类外面，才能安全地在后台线程调用。
private enum ImageDownsampler {
    /// 封面最终只会显示在 60–350pt 的格子里，512px 已经够 Retina 看；
    /// 保留全尺寸只会让内存和解码时间翻几倍。
    static let thumbnailPixelSize: CGFloat = 512

    static func downsample(_ data: Data, maxPixel: CGFloat) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData,
                                                       [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return UIImage(data: data)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return UIImage(data: data)
        }
        return UIImage(cgImage: cgImage)
    }
}

/// 网络封面 + 本地文件封面统一入口。内存 NSCache + 磁盘 URLCache。
@MainActor
final class ImageStore {
    static let shared = ImageStore()

    private let memory = NSCache<NSString, UIImage>()
    private let session: URLSession
    private var failedAt: [String: Date] = [:]
    /// 同一张封面在列表、头部、取色器里会被同时请求；共享同一个 Task，
    /// 避免一次渲染对同一 URL 打三遍。
    private var inFlight: [String: Task<UIImage?, Never>] = [:]
    /// 网易云 CDN 在一次性拉上百张图时会返回 404 HTML（限流页），
    /// 不是图片真的失效。命中后整台主机冷却，先显示占位，避免把请求风暴放大。
    private var hostFailures: [String: Int] = [:]
    private var hostCooldownUntil: [String: Date] = [:]

    private init() {
        // 列表里的封面实际只显示 44–56pt，384px 足够 3x 屏；
        // 之前 512px × 100 行会把内存顶到 100MB 以上并触发系统内存警告。
        memory.countLimit = 400
        memory.totalCostLimit = 64 * 1024 * 1024
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(memoryCapacity: 32 * 1024 * 1024,
                                   diskCapacity: 256 * 1024 * 1024,
                                   diskPath: "myMusic-images")
        config.requestCachePolicy = .useProtocolCachePolicy
        config.timeoutIntervalForRequest = 8
        // 每个图片 CDN 同时只发 2 条请求。100 行列表一次性并发 20+ 张图，
        // 网易云会直接回 404 HTML；串行一点反而更快全部加载完。
        config.httpMaximumConnectionsPerHost = 2
        session = URLSession(configuration: config)
    }

    func cached(_ key: String?) -> UIImage? {
        guard let key else { return nil }
        return memory.object(forKey: key as NSString)
    }

    /// 主机限流冷却还剩多久；RemoteImage 用它在冷却结束后补一次，避免一直空白。
    func retryAfter(for urlString: String?) -> TimeInterval {
        guard let urlString, let host = Self.url(from: urlString)?.host?.lowercased(),
              let until = hostCooldownUntil[host] else { return 0 }
        return max(0, until.timeIntervalSinceNow)
    }

    /// 不再用额外的信号量/中转 Task 包一层：
    /// SwiftUI 的 `.task(id:)` 取消时会直接把取消传给 `URLSession.data`，
    /// 列表快速滚动时不会留下一堆离屏封面继续排队、把可见封面堵住。
    func image(for urlString: String?) async -> UIImage? {
        guard let urlString, !urlString.isEmpty else { return nil }
        if let hit = memory.object(forKey: urlString as NSString) { return hit }
        if urlString.hasPrefix("/") || urlString.hasPrefix("file://") {
            let path = urlString.hasPrefix("file://") ? (URL(string: urlString)?.path ?? urlString) : urlString
            if let image = UIImage(contentsOfFile: path) {
                memory.setObject(image, forKey: urlString as NSString)
                return image
            }
            return nil
        }
        if let date = failedAt[urlString], Date().timeIntervalSince(date) < 20 { return nil }
        guard let url = Self.url(from: urlString), let rawHost = url.host, !rawHost.isEmpty else { return nil }
        let host = rawHost.lowercased()
        if let until = hostCooldownUntil[host], until > Date() { return nil }
        if let running = inFlight[urlString] { return await running.value }

        let task = Task<UIImage?, Never> { [weak self] in
            guard let self else { return nil }
            return await self.load(urlString: urlString, url: url, host: host)
        }
        inFlight[urlString] = task
        let image = await task.value
        inFlight[urlString] = nil
        return image
    }

    private func load(urlString: String, url: URL, host: String) async -> UIImage? {
        let accepts = "image/jpeg,image/png,image/webp,image/*;q=0.8"
        var lastStatus = 0
        var lastError = ""
        var attemptsLeft = 3
        // 只给 3 次机会：原地址 / 换一个网易云 CDN 节点 / 加尺寸参数。
        // 之前一个封面最多打 5 个串行请求，100 行列表会把网络和主线程都拖死。
        outer: for candidate in Self.candidates(for: url) {
            if attemptsLeft <= 0 || Task.isCancelled { break }
            for referer in Self.referers(for: candidate) {
                if attemptsLeft <= 0 || Task.isCancelled { break }
                attemptsLeft -= 1
                var request = URLRequest(url: candidate)
                request.timeoutInterval = 6
                request.cachePolicy = .useProtocolCachePolicy
                request.setValue(Self.browserUA, forHTTPHeaderField: "User-Agent")
                request.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")
                request.setValue(accepts, forHTTPHeaderField: "Accept")
                if let referer { request.setValue(referer, forHTTPHeaderField: "Referer") }
                do {
                    let (data, response) = try await session.data(for: request)
                    try Task.checkCancellation()
                    guard let http = response as? HTTPURLResponse else { continue }
                    lastStatus = http.statusCode
                    if !(200..<300).contains(http.statusCode) {
                        session.configuration.urlCache?.removeCachedResponse(for: request)
                        let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
                        // 404 HTML / 403 / 429 是 CDN 或 WAF 的限流页，不是这张图单独坏了。
                        // 继续换 p1/p2/尺寸参数只会让整台主机被限得更久。
                        if http.statusCode == 403 || http.statusCode == 429 {
                            hostCooldownUntil[host] = Date().addingTimeInterval(30)
                            hostFailures[host] = 0
                            lastError = "CDN 限流，封面暂停 30 秒"
                            break outer
                        }
                        if http.statusCode == 404 && contentType.contains("text/html") {
                            // 单张图返回 HTML 404 时不换节点硬试；记一次主机失败，
                            // 连续 3 张都这样才整体冷却（见 noteFailure）。
                            lastError = "CDN 返回 404 HTML"
                            break outer
                        }
                        continue
                    }
                    if Task.isCancelled { return nil }
                    let target = Self.thumbnailPixelSize
                    let decoded = await Task.detached(priority: .utility) {
                        ImageDownsampler.downsample(data, maxPixel: target)
                    }.value
                    guard let image = decoded else {
                        lastError = "invalid image data"
                        continue
                    }
                    failedAt[urlString] = nil
                    hostFailures[host] = 0
                    hostCooldownUntil[host] = nil
                    let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
                    memory.setObject(image, forKey: urlString as NSString, cost: cost)
                    return image
                } catch is CancellationError {
                    return nil
                } catch {
                    let nsError = error as NSError
                    if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
                        return nil
                    }
                    lastError = "\(nsError.domain) \(nsError.code)：\(nsError.localizedDescription)"
                    continue
                }
            }
        }
        self.noteFailure(urlString: urlString, host: host, status: lastStatus, error: lastError)
        return nil
    }

    private static let thumbnailPixelSize: CGFloat = 384

    private func noteFailure(urlString: String, host: String, status: Int, error: String) {
        failedAt[urlString] = Date()
        let count = (hostFailures[host] ?? 0) + 1
        hostFailures[host] = count
        if count >= 3 {
            hostCooldownUntil[host] = Date().addingTimeInterval(45)
            hostFailures[host] = 0
            AppLog.shared.warning("封面", "\(host) 连续失败 3 次，暂停 45 秒并折叠后续封面错误")
            return
        }
        // 同一个 URL 只记一次，避免 100 行封面把日志刷满。
        guard failedAt.count <= 80 else { return }
        var detail = "封面加载失败：\(host) HTTP \(status)"
        if !error.isEmpty { detail += " \(error)" }
        AppLog.shared.warning("封面", detail)
    }

    private static func url(from value: String) -> URL? {
        var normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized.hasPrefix("//") { normalized = "https:" + normalized }
        // 网易云旧榜单常给 http://p1.music.126.net，iOS ATS 会直接拒绝；
        // QQ/酷狗/酷我的封面也经常是 http://，能走 https 的图片 CDN 统一升级。
        if normalized.hasPrefix("http://"), let host = URL(string: normalized)?.host?.lowercased() {
            let secureSuffixes = ["music.126.net", "163.com", "gtimg.cn", "kugou.com",
                                  "kuwo.cn", "migu.cn", "douyinpic.com", "doubanio.com",
                                  "hdslb.com", "joox.com", "scdn.co"]
            if secureSuffixes.contains(where: { host == $0 || host.hasSuffix("." + $0) }) {
                normalized = "https://" + normalized.dropFirst("http://".count)
            }
        }
        if let url = URL(string: normalized) { return url }
        guard let encoded = normalized.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else { return nil }
        return URL(string: encoded)
    }

    /// 同一张封面的可选地址：优先小尺寸，其次换 CDN 节点。
    private static func candidates(for url: URL) -> [URL] {
        var values: [URL] = []
        func add(_ value: URL?) {
            guard let value, !values.contains(value) else { return }
            values.append(value)
        }
        let host = (url.host ?? "").lowercased()
        if host.hasSuffix("music.126.net"), var sized = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            // 先要 300×300：文件小一个数量级，CDN 命中率也高。
            var items = sized.queryItems ?? []
            items.removeAll { $0.name == "param" }
            items.append(URLQueryItem(name: "param", value: "300y300"))
            sized.queryItems = items
            add(sized.url)
            add(url)
            if let prefix = host.split(separator: ".").first, prefix.first == "p", prefix.count == 2 {
                sized.host = prefix == "p1" ? "p2.music.126.net" : "p1.music.126.net"
                add(sized.url)
            }
            return Array(values.prefix(3))
        }
        add(url)
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return values }
        if components.scheme == "http" {
            components.scheme = "https"
            add(components.url)
        }
        return Array(values.prefix(2))
    }

    private static func referers(for url: URL) -> [String?] {
        var values: [String?] = []
        func add(_ value: String?) {
            if !values.contains(where: { $0 == value }) { values.append(value) }
        }
        let host = (url.host ?? "").lowercased()
        if host.contains("qq.com") || host.contains("gtimg.cn") { add("https://y.qq.com/") }
        if host.contains("kugou.com") { add("https://www.kugou.com/") }
        if host.contains("kuwo.cn") { add("https://www.kuwo.cn/") }
        if host.contains("migu.cn") { add("https://music.migu.cn/") }
        if host.contains("douyinpic.com") || host.contains("doubanio.com") {
            add("https://www.qishui.com/")
            add("https://music.douyin.com/")
        }
        if host.contains("hdslb.com") || host.contains("bilibili.com") { add("https://www.bilibili.com/") }
        if host.contains("joox.com") { add("https://www.joox.com/") }
        if host.contains("163.com") || host.contains("126.net") { add("https://music.163.com/") }
        if host.contains("spotify.com") || host.contains("scdn.co") { add("https://open.spotify.com/") }
        add(nil)
        return values
    }

    private static let browserUA =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

    /// 系统内存警告时只清解码后的图片，保留磁盘 URLCache，避免下次滑动又全部重下。
    func handleMemoryWarning() {
        memory.removeAllObjects()
    }

    func clear() {
        memory.removeAllObjects()
        session.configuration.urlCache?.removeAllCachedResponses()
    }
}

/// 封面视图：加载失败/加载中显示与主题同色的占位。
struct RemoteImage: View {
    let url: String?
    var contentMode: ContentMode = .fill
    @Environment(\.appTheme) private var theme
    @State private var image: UIImage?

    var body: some View {
        Rectangle()
            .fill(theme.palette.surfaceContainerHigh)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: contentMode)
                } else {
                    Image(systemName: "music.note")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(theme.palette.onSurfaceVariant.opacity(0.45))
                }
            }
            .clipped()
            .task(id: url) {
                if let hit = ImageStore.shared.cached(url) { image = hit; return }
                image = await ImageStore.shared.image(for: url)
                guard image == nil, let url, !Task.isCancelled else { return }
                let wait = ImageStore.shared.retryAfter(for: url)
                guard wait > 0 else { return }
                // 冷却结束后错开几秒再补，避免 100 行封面同时醒来又触发一次限流。
                let jitter = Double(abs(url.hashValue % 4))
                try? await Task.sleep(nanoseconds: UInt64((wait + jitter) * 1_000_000_000))
                guard !Task.isCancelled else { return }
                image = await ImageStore.shared.image(for: url)
            }
    }
}

/// 应用内运行日志：环形缓冲 + 按天落盘，供用户在「设置 › 运行日志」里查看、复制和导出。
/// 只记录事件、接口状态码与本地错误描述，不写 Cookie、Token、密码或完整查询参数。
final class AppLog: @unchecked Sendable {
    static let shared = AppLog()

    enum Level: String, Codable, CaseIterable {
        case info = "信息"
        case warning = "警告"
        case error = "错误"
    }

    struct Entry: Identifiable, Codable, Hashable {
        var id: UUID
        var date: Date
        var level: Level
        var category: String
        var message: String

        init(id: UUID = UUID(), date: Date = Date(), level: Level = .info,
             category: String = "App", message: String = "") {
            self.id = id
            self.date = date
            self.level = level
            self.category = category
            self.message = message
        }
    }

    private let queue = DispatchQueue(label: "com.github.mytv.music.ios.applog")
    private let maxEntries = 2500
    private let maxFileBytes: UInt64 = 1_024 * 1_024
    private var entries: [Entry] = []
    private let directory: URL
    private let fileURL: URL
    /// CarPlay 现场日志单独落到 Documents，App 开了文件共享，
    /// 车机白屏时不用进 App 也能用「文件」App 直接取。
    private let carPlayFileURL: URL
    private let formatter: ISO8601DateFormatter

    private init() {
        let root = (try? FileManager.default.url(for: .applicationSupportDirectory,
                                                in: .userDomainMask,
                                                appropriateFor: nil,
                                                create: true))
            ?? FileManager.default.temporaryDirectory
        directory = root.appendingPathComponent("MyMusic/Logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        fileURL = directory.appendingPathComponent("app.log")
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first ?? root
        carPlayFileURL = documents.appendingPathComponent("CarPlay.log")
        formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        load()
        log(.info, "App", "日志系统启动")
    }

    // MARK: - 写入

    func info(_ category: String, _ message: String) {
        log(.info, category, message)
    }

    func warning(_ category: String, _ message: String) {
        log(.warning, category, message)
    }

    func error(_ category: String, _ message: String) {
        log(.error, category, message)
    }

    func error(_ category: String, _ context: String, _ error: Error) {
        log(.error, category, "\(context)：\(Self.describe(error))")
    }

    func log(_ level: Level, _ category: String, _ message: String) {
        let entry = Entry(level: level, category: category, message: Self.sanitize(message))
        os_log("%{public}@", log: OSLog(subsystem: "com.github.mytv.music.ios", category: category),
               type: level == .error ? .error : (level == .warning ? .default : .info),
               entry.message)
        queue.async { [weak self] in
            guard let self else { return }
            self.entries.append(entry)
            if self.entries.count > self.maxEntries {
                self.entries.removeFirst(self.entries.count - self.maxEntries)
            }
            self.appendToDisk(entry)
            if category == "CarPlay" { self.appendCarPlayToDisk(entry) }
        }
    }

    // MARK: - 读取与导出

    func recent(limit: Int = 500) -> [Entry] {
        queue.sync { Array(entries.suffix(max(1, limit))) }
    }

    func count() -> Int {
        queue.sync { entries.count }
    }

    func exportText(limit: Int = 2000) -> String {
        let all = recent(limit: limit)
        let head = "myMusic iOS 运行日志\n导出时间：\(Self.displayFormatter.string(from: Date()))\n共 \(all.count) 条\n\n"
        return head + all.map { entry in
            "[\(Self.displayFormatter.string(from: entry.date))] [\(entry.level.rawValue)] [\(entry.category)] \(entry.message)"
        }.joined(separator: "\n")
    }

    func exportURL() -> URL? {
        let text = exportText()
        let url = directory.appendingPathComponent("myMusic-log-\(Self.fileStamp.string(from: Date())).txt")
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            log(.error, "日志", "导出失败：\(error.localizedDescription)")
            return nil
        }
    }

    func clear() {
        queue.sync {
            entries.removeAll()
            try? FileManager.default.removeItem(at: fileURL)
        }
        log(.info, "日志", "已清空运行日志")
    }

    var directoryURL: URL { directory }

    // MARK: - 持久化

    private func load() {
        guard let data = try? Data(contentsOf: fileURL), !data.isEmpty else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        let lines = data.split(separator: 0x0A)
        var loaded: [Entry] = []
        for line in lines.suffix(maxEntries) {
            guard let item = try? decoder.decode(Entry.self, from: Data(line)) else { continue }
            loaded.append(item)
        }
        entries = loaded
    }

    private func appendToDisk(_ entry: Entry) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        guard var data = try? encoder.encode(entry) else { return }
        data.append(0x0A)
        do {
            if let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
               let size = (attributes[.size] as? NSNumber)?.uint64Value,
               size > maxFileBytes {
                rotate()
            }
            if FileManager.default.fileExists(atPath: fileURL.path) {
                let handle = try FileHandle(forWritingTo: fileURL)
                try handle.seekToEnd()
                try handle.write(contentsOf: data)
                try handle.close()
            } else {
                try data.write(to: fileURL, options: .atomic)
            }
        } catch {
            os_log("日志写入失败: %{public}@", log: OSLog(subsystem: "com.github.mytv.music.ios", category: "日志"),
                   error.localizedDescription)
        }
    }

    private func rotate() {
        let backup = directory.appendingPathComponent("app-1.log")
        try? FileManager.default.removeItem(at: backup)
        try? FileManager.default.moveItem(at: fileURL, to: backup)
    }

    /// 只镜像 CarPlay 分类，写到 Documents/CarPlay.log；超过 512KB 直接重开，
    /// 保证车机反复重连也不会把手机空间写满。
    private func appendCarPlayToDisk(_ entry: Entry) {
        let line = "[\(Self.displayFormatter.string(from: entry.date))] [\(entry.level.rawValue)] \(entry.message)\n"
        guard let data = line.data(using: .utf8) else { return }
        do {
            if let attributes = try? FileManager.default.attributesOfItem(atPath: carPlayFileURL.path),
               let size = (attributes[.size] as? NSNumber)?.uint64Value,
               size > 512 * 1024 {
                try? FileManager.default.removeItem(at: carPlayFileURL)
            }
            if FileManager.default.fileExists(atPath: carPlayFileURL.path) {
                let handle = try FileHandle(forWritingTo: carPlayFileURL)
                try handle.seekToEnd()
                try handle.write(contentsOf: data)
                try handle.close()
            } else {
                let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
                let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
                var content = "myMusic CarPlay 诊断日志\n版本：\(version) (\(build))\n\n"
                content += line
                try content.data(using: .utf8)?.write(to: carPlayFileURL, options: .atomic)
            }
        } catch {
            os_log("CarPlay 日志写入失败: %{public}@", log: OSLog(subsystem: "com.github.mytv.music.ios", category: "CarPlay"),
                   error.localizedDescription)
        }
    }

    // MARK: - 工具

    static func describe(_ error: Error) -> String {
        if let provider = error as? ProviderError {
            switch provider {
            case .unsupported(let name): return "未实现：\(name)"
            case .unavailable: return "服务不可用"
            case .empty: return "接口返回空数据"
            case .badURL: return "链接或 ID 无效"
            case .loginRequired, .notLoggedIn: return "需要登录"
            case .http(let code, let message): return "HTTP \(code) \(message)"
            case .api(let message): return "接口错误：\(message)"
            }
        }
        let ns = error as NSError
        return "\(ns.domain) \(ns.code)：\(ns.localizedDescription)"
    }

    private static func sanitize(_ message: String) -> String {
        var value = message
        let patterns = [
            "(?i)(cookie|token|authorization|password|passwd|secret)=([^;&\\s]+)",
            "(?i)(bearer\\s+)[A-Za-z0-9._\\-]+"
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let range = NSRange(value.startIndex..<value.endIndex, in: value)
                value = regex.stringByReplacingMatches(in: value, range: range,
                                                       withTemplate: "$1=***")
            }
        }
        if value.count > 600 { value = String(value.prefix(600)) + "…" }
        return value
    }

    private static let displayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return formatter
    }()

    private static let fileStamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }()
}
