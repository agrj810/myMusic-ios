import Foundation

/// 中置人声提取：短时傅里叶变换（sqrt-sine 窗、50% 重叠），逐频点估左右声道里
/// 「相位一致、响度相当」的中置成分，只在 120Hz–8kHz 里取。
///
/// 与上游 `playback/karaoke/CenterExtractor.kt` 对齐：同一实例只给一个线程用，
/// 打包左右声道成一个复数 FFT，用相位相似度做掩码，重叠相加还原。
final class CenterExtractor {
    let n: Int
    let hop: Int
    /// sqrt-sine：分析、合成各乘一次，50% 重叠相加正好还原。
    let window: [Float]

    private let fft: KaraokeFFT
    private var specRe: [Float]
    private var specIm: [Float]
    private var centerRe: [Float]
    private var centerIm: [Float]
    private var maskSmooth: [Float]
    private let binLo: Int
    private let binHi: Int

    /// 上一帧取样范围里的中、侧能量：判断单声道用。
    private(set) var mid = 0.0
    private(set) var side = 0.0

    init(n: Int, rate: Int) {
        self.n = n
        hop = n / 2
        var weights = [Float](repeating: 0, count: n)
        for i in 0..<n {
            weights[i] = Float(sin(Double.pi * (Double(i) + 0.5) / Double(n)))
        }
        window = weights
        fft = KaraokeFFT(n: n)
        specRe = [Float](repeating: 0, count: n)
        specIm = [Float](repeating: 0, count: n)
        centerRe = [Float](repeating: 0, count: n)
        centerIm = [Float](repeating: 0, count: n)
        maskSmooth = [Float](repeating: 0, count: n / 2 + 1)
        binLo = max(1, Int(ceil(CenterExtractor.lowHz * Double(n) / Double(rate))))
        binHi = min(n / 2 - 1, Int(floor(CenterExtractor.highHz * Double(n) / Double(rate))))
    }

    func reset() {
        for i in maskSmooth.indices { maskSmooth[i] = 0 }
    }

    /// 一帧（[n] 个未加窗的样本）估中置成分，合成后叠进 `ola`（已乘合成窗）。
    func analyze(frameL: [Float], frameR: [Float], ola: inout [Float]) {
        for m in 0..<n {
            let w = window[m]
            specRe[m] = frameL[m] * w
            specIm[m] = frameR[m] * w
        }
        fft.transform(&specRe, &specIm)
        for i in centerRe.indices { centerRe[i] = 0 }
        for i in centerIm.indices { centerIm[i] = 0 }
        var midSum = 0.0
        var sideSum = 0.0
        let half = n / 2
        for k in 0...half {
            let nk = (n - k) % n
            let zr = specRe[k]
            let zi = specIm[k]
            let cr = specRe[nk]
            let ci = -specIm[nk]
            // 左右两路实信号打包成一次复数 FFT 后拆开
            let lr = (zr + cr) * 0.5
            let li = (zi + ci) * 0.5
            let rr = (zi - ci) * 0.5
            let ri = -(zr - cr) * 0.5
            if k < binLo || k > binHi { continue }
            let sr = lr + rr
            let si = li + ri
            let dr = lr - rr
            let di = li - ri
            midSum += Double(sr * sr + si * si)
            sideSum += Double(dr * dr + di * di)
            let cross = lr * rr + li * ri
            let power = lr * lr + li * li + rr * rr + ri * ri
            let similarity = power > 1e-12 ? 2 * cross / power : 0
            // 只要明显居中的：相似度 0.5 以下不取，往上平方增长
            let delta = similarity <= 0.5 ? 0 : (similarity - 0.5) * 2
            let raw: Float = delta * delta
            let mask = maskSmooth[k] * CenterExtractor.maskMemory + raw * (1 - CenterExtractor.maskMemory)
            maskSmooth[k] = mask
            let edge = edgeTaper(k)
            let cRe = mask * edge * sr * 0.5
            let cIm = mask * edge * si * 0.5
            centerRe[k] = cRe
            centerIm[k] = cIm
            if k >= 1 && k < half {
                centerRe[n - k] = cRe
                centerIm[n - k] = -cIm
            }
        }
        fft.transform(&centerRe, &centerIm, inverse: true)
        let scale = 1 / Float(n)
        for m in 0..<n {
            ola[m] += centerRe[m] * scale * window[m]
        }
        mid = midSum
        side = sideSum
    }

    /// 离线：整段立体声估出单声道人声，长度和输入一样（前后各补半帧零，对齐不偏移）。
    func extract(frames: Int,
                 read: (_ start: Int, _ count: Int, _ left: inout [Float], _ right: inout [Float]) -> Void,
                 write: (_ samples: [Float], _ count: Int) -> Void,
                 cancelled: () -> Bool = { false }) -> Bool {
        var frameL = [Float](repeating: 0, count: n)
        var frameR = [Float](repeating: 0, count: n)
        var ola = [Float](repeating: 0, count: n)
        var inL = [Float](repeating: 0, count: hop)
        var inR = [Float](repeating: 0, count: hop)
        // 第一帧从 -hop 开始：输出第 k 个跳步对应输入同一位置
        var start = -hop
        var emitted = 0
        reset()
        while emitted < frames {
            if cancelled() { return false }
            for i in 0..<(n - hop) {
                frameL[i] = frameL[hop + i]
                frameR[i] = frameR[hop + i]
            }
            read(start + n - hop, hop, &inL, &inR)
            for i in 0..<hop {
                frameL[n - hop + i] = inL[i]
                frameR[n - hop + i] = inR[i]
            }
            analyze(frameL: frameL, frameR: frameR, ola: &ola)
            if start >= 0 {
                let count = min(hop, frames - emitted)
                write(ola, count)
                emitted += count
            }
            for i in 0..<(n - hop) { ola[i] = ola[hop + i] }
            for i in (n - hop)..<n { ola[i] = 0 }
            start += hop
        }
        return true
    }

    private func edgeTaper(_ k: Int) -> Float {
        let edge = min(k - binLo, binHi - k)
        return edge >= CenterExtractor.edgeBins ? 1 : Float(edge + 1) / Float(CenterExtractor.edgeBins + 1)
    }

    static let lowHz = 120.0
    static let highHz = 8_000.0
    static let edgeBins = 4
    static let maskMemory: Float = 0.5

    static func frameSize(rate: Int) -> Int { rate > 64_000 ? 4096 : 2048 }
}
