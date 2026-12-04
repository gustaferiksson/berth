import ActivityKit
import SwiftUI
import WidgetKit

struct OverviewLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: OverviewActivityAttributes.self) { context in
            OverviewLockScreenView(state: context.state, isStale: context.isStale)
                .activityBackgroundTint(.overviewBackground)
                .activitySystemActionForegroundColor(Color(uiColor: .label))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    OverviewExpandedLeading(state: context.state)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    OverviewExpandedTrailing(state: context.state)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    OverviewExpandedBottom(state: context.state, isStale: context.isStale)
                }
            } compactLeading: {
                OverviewCompactLeading(state: context.state)
            } compactTrailing: {
                OverviewCompactTrailing(state: context.state)
            } minimal: {
                OverviewMinimal(state: context.state)
            }
            .widgetURL(context.state.firstLink)
        }
    }
}
