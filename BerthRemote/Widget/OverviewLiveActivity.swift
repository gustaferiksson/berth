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
                DynamicIslandExpandedRegion(.center) {
                    OverviewSummary(state: context.state, isStale: context.isStale)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    OverviewRows(state: context.state, isStale: context.isStale)
                }
            } compactLeading: {
                Image(systemName: "terminal.fill")
                    .foregroundStyle(context.isStale ? Color.secondary : context.state.attention > 0 ? .orange : .green)
                    .accessibilityHidden(true)
            } compactTrailing: {
                OverviewCompactTrailing(state: context.state)
            } minimal: {
                if context.state.attention > 0 {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(.orange)
                        .accessibilityLabel(context.state.summary)
                } else {
                    Text(String(context.state.active))
                        .foregroundStyle(.green)
                }
            }
            .widgetURL(context.state.firstLink)
        }
    }
}
