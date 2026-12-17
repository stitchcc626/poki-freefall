import SwiftUI

/// The floating glass capsule at the bottom of the main shell: the three rooms in equal slots, each
/// only a symbol. The selected room carries an ink capsule behind its filled symbol, and that capsule
/// travels between slots with a matched geometry effect; with Reduce Motion the switch is immediate.
struct ShellTabBar: View {
    @Binding var selected: ChatShellTab
    @Namespace private var indicator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The height of each slot's button area, and the size of the ink capsule behind the selected symbol.
    private let slotHeight: CGFloat = 44
    private let capsule = CGSize(width: 64, height: 40)

    var body: some View {
        HStack(spacing: 0) {
            ForEach(ChatShellTab.allCases) { tab in
                slot(tab)
            }
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .glassSurface(in: Capsule())
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: selected)
    }

    private func slot(_ tab: ChatShellTab) -> some View {
        let isSelected = selected == tab
        return Button {
            selected = tab
        } label: {
            ZStack {
                if isSelected {
                    Capsule()
                        .fill(Color(.label))
                        .frame(width: capsule.width, height: capsule.height)
                        .matchedGeometryEffect(id: "shell.tab.indicator", in: indicator)
                        .shadow(color: .black.opacity(0.22), radius: 7, y: 3)
                }
                Image(systemName: isSelected ? tab.filledSymbol : tab.symbol)
                    .font(.allo(.title3, .semibold))
                    .foregroundStyle(isSelected ? Color(.systemBackground) : Color(.label).opacity(0.55))
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, minHeight: slotHeight)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: tab.title))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityIdentifier("shell.tab.\(tab.rawValue)")
    }
}
