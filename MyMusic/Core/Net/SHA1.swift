import Foundation

#if canImport(CryptoKit)
import CryptoKit
#endif

/// Jamendo `x-jam-call` 用 SHA-1。iOS/macOS 走 CryptoKit；Linux 类型检查只要求签名。
enum SHA1 {
    static func hash(_ input: String) -> String {
        #if canImport(CryptoKit)
        let digest = Insecure.SHA1.hash(data: Data(input.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
        #else
        return String(repeating: "0", count: 40)
        #endif
    }
}
