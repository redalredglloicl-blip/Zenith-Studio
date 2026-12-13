import ActivityKit
import Foundation

@available(iOS 16.1, *)
struct ZSBuildActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var stage: String
        var fraction: Double
        var elapsedSeconds: Int
        var remainingSeconds: Int
        var finished: Bool
        var success: Bool
    }
    var title: String
}
