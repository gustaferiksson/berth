import SwiftUI

struct ComposerFileMenu: View {
    let paths: [String]
    let selected: String
    let pick: (String) -> Void

    @ScaledMetric(relativeTo: .subheadline) private var rowHeight = 46.0

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ComposerLayout.cornerRadius)

        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(paths, id: \.self) { path in
                        Button { pick(path) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: (path as NSString).lastPathComponent)
                                    .font(.subheadline.monospaced().weight(.medium))
                                    .foregroundStyle(.primary)
                                Text(verbatim: (path as NSString).deletingLastPathComponent)
                                    .font(.footnote)
                            }
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 12)
                            .frame(maxWidth: .infinity, minHeight: rowHeight, alignment: .leading)
                            .background(Color.accentColor.opacity(selected == path ? 0.12 : 0), in: .rect(cornerRadius: 12))
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(verbatim: path))
                        .accessibilityHint(Text("Mentions the file"))
                        .accessibilityAddTraits(selected == path ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 5)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: rowHeight * Double(min(paths.count, 5)))
            .onChange(of: selected) { scroll.scrollTo(selected) }
        }
        .padding(.vertical, 5)
        .background {
            shape.fill(.background)
                .overlay { shape.fill(Color.accentColor.opacity(0.05)) }
        }
        .overlay { shape.strokeBorder(.primary.opacity(0.08), lineWidth: 0.5).allowsHitTesting(false) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Files")
    }
}
