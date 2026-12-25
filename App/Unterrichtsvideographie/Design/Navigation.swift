import SwiftUI

/// Three steps in order, then two pages to look things up.
enum Destination: String, CaseIterable, Hashable {
    case setup, live, reflect, learn, info

    static let steps: [Destination] = [.setup, .live, .reflect]
    static let lookups: [Destination] = [.learn, .info]

    var title: String {
        switch self {
        case .setup: "Sitzung"
        case .live: "Aufnahme"
        case .reflect: "Reflexion"
        case .learn: "Referenz"
        case .info: "Info"
        }
    }

    var accessibilityID: String {
        switch self {
        case .setup: "tab.Setup"
        case .live: "tab.Live"
        case .reflect: "tab.Reflektieren"
        case .learn: "tab.Lernen"
        case .info: "tab.Info"
        }
    }

    var systemImage: String {
        switch self {
        case .setup: "list.clipboard"
        case .live: "video"
        case .reflect: "timeline.selection"
        case .learn: "book"
        case .info: "info.circle"
        }
    }
}

/// Top of every page except capture. On iPad it carries the destinations; on phones they sit
/// in the bottom bar.
struct Masthead: View {
    @Binding var selection: Destination
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if sizeClass != .regular {
                BrandLockup()
            } else if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: Space.s) {
                    BrandLockup()
                    DestinationMenu(selection: $selection)
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Space.xl) {
                        BrandLockup()
                        Spacer(minLength: Space.l)
                        StepTrack(selection: $selection)
                        Spacer(minLength: Space.l)
                        lookups
                    }
                    VStack(alignment: .leading, spacing: Space.s) {
                        HStack(spacing: Space.xl) {
                            BrandLockup()
                            Spacer(minLength: Space.l)
                            lookups
                        }
                        StepTrack(selection: $selection)
                    }
                }
            }
        }
        .padding(.horizontal, sizeClass == .regular ? Space.gutterRegular : Space.gutterCompact)
        .padding(.vertical, Space.s)
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .background(Ink.canvas)
        .overlay(alignment: .bottom) { Rule() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chrome.sessionHeader")
    }

    private var lookups: some View {
        HStack(spacing: Space.xl) {
            ForEach(Destination.lookups, id: \.self) { destination in
                Button { selection = destination } label: {
                    Text(destination.title)
                        .font(Typeface.heading)
                        .foregroundStyle(selection == destination ? Ink.human : Ink.secondary)
                        .fixedSize()
                        .frame(minWidth: Space.target, minHeight: Space.target)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .destinationSemantics(destination, selection: selection)
            }
        }
    }
}

/// The workflow as a stretch of time: each step runs from an in point to an out point.
private struct StepTrack: View {
    @Binding var selection: Destination

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Destination.steps, id: \.self) { step in
                let selected = selection == step
                Button { selection = step } label: {
                    Text(step.title)
                        .font(Typeface.heading)
                        .foregroundStyle(selected ? Ink.human : Ink.secondary)
                        .fixedSize()
                        .padding(.horizontal, Space.xl)
                        .frame(minWidth: 140, minHeight: Space.target)
                        .overlay(alignment: .bottom) {
                            RangeRail(thickness: 3, edge: 3)
                                .fill(selected ? Ink.human : Ink.line)
                                .frame(height: 11)
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .destinationSemantics(step, selection: selection)
            }
        }
    }
}

/// Bottom bar on phones: the three steps, then the pages to look things up.
struct DestinationBar: View {
    @Binding var selection: Destination
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                DestinationMenu(selection: $selection)
                    .frame(maxWidth: .infinity, minHeight: 52)
            } else {
                HStack(spacing: 0) {
                    ForEach(Destination.steps, id: \.self) { step in
                        Button { selection = step } label: {
                            item(step.title, systemImage: step.systemImage, selected: selection == step)
                        }
                        .buttonStyle(.plain)
                        .destinationSemantics(step, selection: selection)
                    }
                    lookupMenu
                }
            }
        }
        .padding(.horizontal, Space.xs)
        .background(Ink.surface.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Rule() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chrome.tabBar")
    }

    private var lookupMenu: some View {
        let selected = Destination.lookups.contains(selection)
        return Menu {
            ForEach(Destination.lookups, id: \.self) { destination in
                Button { selection = destination } label: {
                    Label(destination.title, systemImage: destination.systemImage)
                }
                .accessibilityIdentifier(destination.accessibilityID)
            }
        } label: {
            item(selected ? selection.title : "Mehr", systemImage: "ellipsis", selected: selected)
        }
        .accessibilityLabel(selected ? "Mehr, \(selection.title) ist geöffnet" : "Mehr: Referenz und Info")
        .accessibilityIdentifier("chrome.more")
    }

    private func item(_ title: String, systemImage: String, selected: Bool) -> some View {
        VStack(spacing: Space.xs) {
            Image(systemName: systemImage).font(.body.weight(.medium)).frame(height: 22)
            Text(title)
                .font(Typeface.captionSmall.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .foregroundStyle(selected ? Ink.human : Ink.secondary)
        .frame(maxWidth: .infinity, minHeight: 54)
        .overlay(alignment: .top) {
            if selected {
                RangeRail(thickness: 3, edge: 3)
                    .fill(Ink.human)
                    .scaleEffect(y: -1)
                    .frame(width: 48, height: 7)
            }
        }
        .contentShape(Rectangle())
    }
}

/// All destinations in one menu, for accessibility text sizes.
private struct DestinationMenu: View {
    @Binding var selection: Destination

    var body: some View {
        Menu {
            ForEach(Destination.allCases, id: \.self) { destination in
                Button { selection = destination } label: {
                    Label(destination.title, systemImage: destination.systemImage)
                }
                .accessibilityIdentifier(destination.accessibilityID)
            }
        } label: {
            Label(selection.title, systemImage: "chevron.up.chevron.down")
                .font(Typeface.heading)
                .foregroundStyle(Ink.human)
                .frame(minHeight: Space.target)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Bereich wechseln, \(selection.title)")
        .accessibilityIdentifier("chrome.sectionMenu")
    }
}

private extension View {
    func destinationSemantics(_ destination: Destination, selection: Destination) -> some View {
        self.accessibilityLabel(destination.title)
            .accessibilityAddTraits(selection == destination ? .isSelected : [])
            .accessibilityIdentifier(destination.accessibilityID)
    }
}
