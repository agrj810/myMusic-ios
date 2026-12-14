import Foundation

/// 基 2 复数 FFT，原地变换，实部虚部分开存。
/// 与上游 `playback/karaoke/Fft.kt` 同款实现：同一实例只给一个线程用，变换本身不分配内存。
final class KaraokeFFT {
    let n: Int
    private var cosTable: [Float]
    private var sinTable: [Float]
    private var reversed: [Int]

    init(n: Int) {
        precondition(n >= 2 && (n & (n - 1)) == 0, "FFT 长度必须是 2 的幂：\(n)")
        self.n = n
        cosTable = [Float](repeating: 0, count: n / 2)
        sinTable = [Float](repeating: 0, count: n / 2)
        reversed = [Int](repeating: 0, count: n)
        for i in 0..<(n / 2) {
            let angle = -2.0 * Double.pi * Double(i) / Double(n)
            cosTable[i] = Float(cos(angle))
            sinTable[i] = Float(sin(angle))
        }
        let bits = Int(log2(Double(n)))
        for i in 0..<n {
            var value = i
            var result = 0
            for _ in 0..<bits {
                result = (result << 1) | (value & 1)
                value >>= 1
            }
            reversed[i] = result
        }
    }

    /// `inverse` 为 true 时做逆变换，结果没有除以 n，调用方自己缩放。
    func transform(_ re: inout [Float], _ im: inout [Float], inverse: Bool = false) {
        for i in 0..<n {
            let j = reversed[i]
            if j > i {
                let tr = re[i]; re[i] = re[j]; re[j] = tr
                let ti = im[i]; im[i] = im[j]; im[j] = ti
            }
        }
        var size = 2
        while size <= n {
            let half = size / 2
            let step = n / size
            var start = 0
            while start < n {
                var k = 0
                while k < half {
                    let index = k * step
                    let cosValue = cosTable[index]
                    let sinValue = inverse ? -sinTable[index] : sinTable[index]
                    let aRe = re[start + k + half]
                    let aIm = im[start + k + half]
                    let tRe = aRe * cosValue - aIm * sinValue
                    let tIm = aRe * sinValue + aIm * cosValue
                    let uRe = re[start + k]
                    let uIm = im[start + k]
                    re[start + k] = uRe + tRe
                    im[start + k] = uIm + tIm
                    re[start + k + half] = uRe - tRe
                    im[start + k + half] = uIm - tIm
                    k += 1
                }
                start += size
            }
            size <<= 1
        }
    }
}
