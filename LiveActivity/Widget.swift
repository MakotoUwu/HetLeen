import ActivityKit
import WidgetKit
import SwiftUI

@main struct LiveRide: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RideActivity.self) { context in
            RideBanner(state: context.state, stale: context.isStale)
                .activityBackgroundTint(.black).activitySystemActionForegroundColor(.mint)
        } dynamicIsland: { context in
            let state = context.state
            let icon = context.isStale ? "clock.badge.exclamationmark" : state.icon
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Image(systemName: icon).font(.title).foregroundStyle(.mint) }
                DynamicIslandExpandedRegion(.center) { Text(state.destination).font(.headline).lineLimit(1) }
                DynamicIslandExpandedRegion(.trailing) { Text(context.isStale ? "—" : state.distance).monospacedDigit().bold() }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(context.isStale ? "Het Leen" : state.mode + "   ·   " + state.detail).foregroundStyle(.mint)
                }
            } compactLeading: { Image(systemName: icon).foregroundStyle(.mint) }
              compactTrailing: { Text(context.isStale ? "—" : state.distance).font(.caption2.bold()).monospacedDigit() }
              minimal: { Image(systemName: icon).foregroundStyle(.mint) }
            .keylineTint(.mint)
        }
    }
}
