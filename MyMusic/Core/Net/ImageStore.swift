import SwiftUI
import UIKit

/// 网络封面 + 本地文件封面统一入口。内存 NSCache + 200MB 磁盘 URLCache。
@MainActor
final class ImageStore {
    static let shared = ImageStore()

    private let memory = NSCache<NSString, UIImage>()
    private let session: URLSession
    private var inflight: [String: Task<UIImage?, Never>] = [:]

    private init() {
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(memoryCapacity: 64 * 1024 * 1024,
                                   diskCapacity: 256 * 1024 * 1024,
                                   diskPath: "myMusic-images")
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.timeoutIntervalForRequest = 20
        session = URLSession(configuration: config)
    }

    func cached(_ key: String?) -> UIImage? {
        guard let key else { return nil }
        return memory.object(forKey: key as NSString)
    }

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
        if let task = inflight[urlString] { return await task.value }
        guard let url = URL(string: urlString) else { return nil }
        var request = URLRequest(url: url)
        request.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
        let task = Task<UIImage?, Never> { [weak self] in
            guard let self else { return nil }
            defer { self.inflight[urlString] = nil }
            do {
                let (data, _) = try await self.session.data(for: request)
                guard let image = UIImage(data: data) else { return nil }
                self.memory.setObject(image, forKey: urlString as NSString)
                return image
            } catch {
                return nil
            }
        }
        inflight[urlString] = task
        return await task.value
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
            }
    }
}
