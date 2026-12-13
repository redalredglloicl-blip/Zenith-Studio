import ActivityKit
import SwiftUI
import WidgetKit

@available(iOS 16.1, *)
struct ZSBuildLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ZSBuildActivityAttributes.self) { context in
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: context.state.finished
                          ? (context.state.success ? "checkmark.circle.fill" : "xmark.circle.fill")
                          : "hammer.fill")
                    Text(context.attributes.title).font(.headline)
                    Spacer()
                    Text("\(Int(context.state.fraction * 100))%")
                        .font(.headline.monospacedDigit())
                }
                Text(context.state.stage).font(.subheadline).lineLimit(1)
                ProgressView(value: context.state.fraction)
                if context.state.remainingSeconds >= 0 && !context.state.finished {
                    Text("~\(context.state.remainingSeconds / 60):\(String(format: "%02d", context.state.remainingSeconds % 60))")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            .padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: "hammer.fill")
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text("\(Int(context.state.fraction * 100))%").monospacedDigit()
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(context.state.stage).lineLimit(1)
                        ProgressView(value: context.state.fraction)
                    }
                }
            } compactLeading: {
                Image(systemName: "hammer.fill")
            } compactTrailing: {
                Text("\(Int(context.state.fraction * 100))%").monospacedDigit()
            } minimal: {
                Text("\(Int(context.state.fraction * 100))%").monospacedDigit()
            }
        }
    }
}

@main
struct ZSBuildLiveActivityBundle: WidgetBundle {
    var body: some Widget {
        ZSBuildLiveActivityWidget()
    }
}
