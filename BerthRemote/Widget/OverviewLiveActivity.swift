import ActivityKit
import SwiftUI
import WidgetKit

struct OverviewLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: OverviewActivityAttributes.self) { context in
            OverviewLockScreenView(state: context.state, isStale: context.isStale)
                .activityBackgroundTint(.clear)
                .activitySystemActionForegroundColor(.primary)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    OverviewExpandedLeading(state: context.state, isStale: context.isStale)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    OverviewExpandedTrailing(state: context.state, isStale: context.isStale)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    OverviewRows(state: context.state, isStale: context.isStale)
                }
            } compactLeading: {
                OverviewCompactLeading(state: context.state, isStale: context.isStale)
            } compactTrailing: {
                OverviewCompactTrailing(state: context.state, isStale: context.isStale)
            } minimal: {
                OverviewMinimal(state: context.state, isStale: context.isStale)
            }
            .widgetURL(context.state.firstLink)
        }
    }
}
