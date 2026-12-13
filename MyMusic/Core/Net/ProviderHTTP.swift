import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct HTTPResult: Sendable {
    var status: Int
    var data: Data
    var headers: [String: String]
    var cookies: [String: String]
    var text: String { String(data: data, encoding: .utf8) ?? "" }
    var jsonObject: [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
    var jsonArray: [[String: Any]]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]]
    }
}

/// 各平台 Provider 共用的 HTTP 层。Cookie 由调用方显式传入，不依赖系统共享存储；
/// 需要随机 IP、代理或特殊 UA 的平台在 headers 里单独覆盖。
final class ProviderHTTP {
    static let shared = ProviderHTTP()

    private let session: URLSession
    private let lock = NSLock()

    private init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 45
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: config)
    }

    func get(_ url: String, headers: [String: String] = [:], cookie: String = "") async throws -> HTTPResult {
        try await request(url, method: "GET", headers: headers, cookie: cookie, body: nil)
    }

    func postJSON(_ url: String, body: String, headers: [String: String] = [:],
                  cookie: String = "") async throws -> HTTPResult {
        var merged = headers
        merged["Content-Type"] = "application/json"
        return try await request(url, method: "POST", headers: merged, cookie: cookie,
                                 body: body.data(using: .utf8))
    }

    func postForm(_ url: String, fields: [String: String], headers: [String: String] = [:],
                  cookie: String = "") async throws -> HTTPResult {
        var components = URLComponents()
        components.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value) }
        var merged = headers
        merged["Content-Type"] = "application/x-www-form-urlencoded"
        return try await request(url, method: "POST", headers: merged, cookie: cookie,
                                 body: components.percentEncodedQuery?.data(using: .utf8))
    }

    func request(_ url: String, method: String, headers: [String: String],
                 cookie: String, body: Data?) async throws -> HTTPResult {
        guard let target = URL(string: url) else { throw ProviderError.badURL }
        var request = URLRequest(url: target)
        request.httpMethod = method
        request.httpBody = body
        request.setValue(Self.defaultUserAgent, forHTTPHeaderField: "User-Agent")
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        if !cookie.isEmpty { request.setValue(cookie, forHTTPHeaderField: "Cookie") }

        let started = CFAbsoluteTimeGetCurrent()
        let context = "\(method) \(target.host ?? "") \(target.path)"
        let network: (Data, URLResponse)
        do {
            network = try await session.data(for: request)
        } catch {
            // 搜索换词、页面切走时 URLSession 会返回 -999 cancelled；这是正常取消，
            // 不应污染用户导出的运行日志。
            if (error as? URLError)?.code != .cancelled {
                AppLog.shared.error("网络", "\(context) 请求失败：\(AppLog.describe(error))")
            }
            throw error
        }
        let data = network.0
        let response = network.1
        guard let http = response as? HTTPURLResponse else {
            AppLog.shared.error("网络", "\(context) 没有收到 HTTP 响应")
            throw ProviderError.empty
        }
        let elapsed = Int((CFAbsoluteTimeGetCurrent() - started) * 1000)
        var headerMap: [String: String] = [:]
        for (key, value) in http.allHeaderFields {
            headerMap[String(describing: key).lowercased()] = String(describing: value)
        }
        var cookies: [String: String] = [:]
        if let setCookies = headerMap["set-cookie"] {
            cookies = Self.parseSetCookie(setCookies, for: target)
        }
        let result = HTTPResult(status: http.statusCode, data: data, headers: headerMap, cookies: cookies)
        if !(200..<300).contains(http.statusCode) {
            AppLog.shared.warning("网络", "\(context) → \(http.statusCode)，\(elapsed)ms")
            let message = result.jsonObject?["message"] as? String
                ?? result.jsonObject?["error"] as? String
                ?? String(result.text.prefix(180))
            if http.statusCode == 401 || http.statusCode == 403 {
                throw ProviderError.loginRequired
            }
            throw ProviderError.http(http.statusCode, message)
        }
        if elapsed > 8_000 {
            AppLog.shared.warning("网络", "\(context) 响应较慢：\(elapsed)ms")
        }
        return result
    }

    func json(_ url: String, headers: [String: String] = [:], cookie: String = "") async throws -> Any {
        let result = try await get(url, headers: headers, cookie: cookie)
        guard let value = try? JSONSerialization.jsonObject(with: result.data) else {
            throw ProviderError.api("返回不是 JSON：\(result.text.prefix(120))")
        }
        return value
    }

    func decode<T: Decodable>(_ type: T.Type, from result: HTTPResult,
                              decoder: JSONDecoder = JSONDecoder()) throws -> T {
        do { return try decoder.decode(type, from: result.data) }
        catch { throw ProviderError.api("JSON 解析失败：\(error.localizedDescription)") }
    }

    // MARK: - 工具

    static let defaultUserAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

    static func encode(_ value: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    static func parseSetCookie(_ value: String, for url: URL) -> [String: String] {
        // 登录接口一次会下发多条 Set-Cookie，且 Expires 里带逗号。
        // 手写 split(",") 会把过期时间截断，网易云 803 时甚至丢掉 MUSIC_U。
        let parsed = HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": value], for: url)
        var map: [String: String] = [:]
        for cookie in parsed where !cookie.name.isEmpty && !cookie.value.isEmpty {
            map[cookie.name] = cookie.value
        }
        guard map.isEmpty else { return map }

        // 个别服务端会返回不太规范的 Set-Cookie，保留原来的宽松解析兜底。
        for part in value.split(separator: ",") {
            let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let eq = trimmed.firstIndex(of: "=") else { continue }
            let key = String(trimmed[..<eq]).trimmingCharacters(in: .whitespaces)
            let rest = String(trimmed[trimmed.index(after: eq)...])
            let cookieValue = rest.split(separator: ";").first.map(String.init) ?? ""
            if !key.isEmpty { map[key] = cookieValue }
        }
        return map
    }

    static func absolute(_ base: String, _ path: String) -> String {
        guard !path.isEmpty else { return "" }
        if path.hasPrefix("http://") || path.hasPrefix("https://") { return path }
        if path.hasPrefix("/") { return base + path }
        return base + "/" + path
    }

    static func query(_ pairs: [(String, String)]) -> String {
        pairs.map { "\(encode($0.0))=\(encode($0.1))" }.joined(separator: "&")
    }
}
