import Foundation

#if canImport(CryptoKit)
import CryptoKit
#endif

/// 平台接口签名用 MD5。iOS/macOS 走 CryptoKit；Linux 核心层类型检查只要求签名，
/// 运行时的 Linux 测试不覆盖签名链路。
enum MD5 {
    static func hash(data: Data) -> String {
        #if canImport(CryptoKit)
        let digest = Insecure.MD5.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
        #else
        return String(repeating: "0", count: 32)
        #endif
    }

    static func hash(_ input: String) -> String {
        #if canImport(CryptoKit)
        let digest = Insecure.MD5.hash(data: Data(input.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
        #else
        return String(repeating: "0", count: 32)
        #endif
    }
}
