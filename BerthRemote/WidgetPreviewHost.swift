#if DEBUG
import SwiftUI
import WidgetKit

struct WidgetsSnapshot: ViewModifier {
    func body(content: Content) -> some View {
        if let kind = UserDefaults.standard.string(forKey: "snapshotWidgets") {
            WidgetPreviewHost(kind: kind)
        } else {
            content
        }
    }
}

private struct WidgetPreviewHost: View {
    let kind: String

    private let full = WidgetSnapshot(needsYou: [
        .init(id: "1", title: "Repair the import checks"),
        .init(id: "2", title: "Update the tide charts"),
        .init(id: "3", title: "Rebuild the search index"),
        .init(id: "4", title: "Trim the logs"),
    ])
    private let empty = WidgetSnapshot(needsYou: [])

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if kind == "activity" {
                    activity(.fixture("all").updated(at: .now.addingTimeInterval(-180)))
                    activity(.fixture("attention").updated(at: .now.addingTimeInterval(-180)))
                    activity(.fixture("working").updated(at: .now.addingTimeInterval(-180)))
                    activity(.fixture("shell").updated(at: .now.addingTimeInterval(-180)))
                    activity(.fixture("done").updated(at: .now.addingTimeInterval(-180)))
                    activity(.fixture("all").updated(at: .now.addingTimeInterval(-900)), isStale: true)
                } else if kind == "island" {
                    island(.fixture("all").updated(at: .now.addingTimeInterval(-180)))
                    island(.fixture("shell").updated(at: .now.addingTimeInterval(-180)))
                    island(.fixture("done").updated(at: .now.addingTimeInterval(-180)))
                } else {
                    HStack(alignment: .top, spacing: 16) {
                        tile(.systemSmall, full, size: CGSize(width: 158, height: 158))
                        tile(.systemSmall, empty, size: CGSize(width: 158, height: 158))
                    }
                    tile(.systemMedium, full, size: CGSize(width: 338, height: 158))
                    tile(.systemMedium, empty, size: CGSize(width: 338, height: 158))
                    HStack(spacing: 16) {
                        tile(.accessoryCircular, full, size: CGSize(width: 76, height: 76), isAccessory: true)
                        tile(.accessoryInline, full, size: CGSize(width: 180, height: 24), isAccessory: true)
                    }
                    tile(.accessoryRectangular, full, size: CGSize(width: 172, height: 76), isAccessory: true)
                }
            }
            .padding()
        }
    }

    private func activity(_ state: LiveActivityState, isStale: Bool = false) -> some View {
        OverviewLockScreenView(state: state, isStale: isStale)
            .background(Color.overviewBackground, in: RoundedRectangle(cornerRadius: 22))
    }

    private func island(_ state: LiveActivityState, isStale: Bool = false) -> some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                HStack {
                    OverviewCompactLeading(state: state)
                    Spacer(minLength: 48)
                    OverviewCompactTrailing(state: state)
                }
                .padding(.horizontal, 14)
                .frame(width: 190, height: 37)
                .background(.black, in: Capsule())
                OverviewMinimal(state: state)
                    .frame(width: 37, height: 37)
                    .background(.black, in: Circle())
            }
            VStack(spacing: 10) {
                HStack {
                    OverviewExpandedLeading(state: state)
                    Spacer(minLength: 96)
                    OverviewExpandedTrailing(state: state)
                }
                OverviewExpandedBottom(state: state, isStale: isStale)
            }
            .padding(20)
            .frame(width: 370, alignment: .leading)
            .background(.black, in: RoundedRectangle(cornerRadius: 44))
        }
        .frame(maxWidth: .infinity)
        .colorScheme(.dark)
    }

    private func tile(_ family: WidgetFamily, _ snapshot: WidgetSnapshot, size: CGSize, isAccessory: Bool = false) -> some View {
        NeedsYouWidgetView(snapshot: snapshot, family: family)
            .padding(isAccessory ? 4 : 16)
            .frame(width: size.width, height: size.height)
            .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: isAccessory ? 12 : 22))
    }
}
#endif
