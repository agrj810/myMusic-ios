import Foundation
import ActivityKit

@available(iOS 16.1, *)
struct MyMusicActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        var title: String
        var artist: String
        var lyric: String
        var isPlaying: Bool
        var position: Double
        var duration: Double
    }

    var songID: String
}
