import LearnContent
import SwiftUI

// MARK: - Surfaces

extension View {
    /// Reports whether the on-screen keyboard covers part of the page. With a hardware keyboard only a
    /// short bar appears, and the page keeps its own bars.
    func onKeyboardCoverage(_ report: @escaping (Bool) -> Void) -> some View {
        onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { note in
            let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
            report((frame?.height ?? 0) > 160)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            report(false)
        }
    }

    /// Preparation, reflection, reference and info. Follows the system appearance.
    func pageSurface() -> some View {
        self.tint(Ink.human)
            .foregroundStyle(Ink.primary)
            .scrollContentBackground(.hidden)
            .background(Ink.canvas.ignoresSafeArea())
            .toolbarBackground(Ink.canvas, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
    }

    /// The capture screen is always dark: the preview dominates and a lit display at the
    /// back of a classroom distracts.
    func captureSurface() -> some View {
        self.tint(Ink.human)
            .foregroundStyle(Ink.primary)
            .scrollContentBackground(.hidden)
            .background(Ink.canvas.ignoresSafeArea())
            .environment(\.colorScheme, .dark)
    }

    /// The box of a form field. `mono` is for identifiers and timecodes.
    func fieldInput(mono: Bool = false) -> some View {
        self.font(mono ? Typeface.value : Typeface.body)
            .foregroundStyle(Ink.primary)
            .padding(.horizontal, Space.m)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: Space.target, alignment: .leading)
            .background(Ink.canvas, in: RoundedRectangle(cornerRadius: Radius.control))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Ink.outline, lineWidth: 1)
            }
    }
}

// MARK: - Structure

struct Rule: View {
    var body: some View {
        Rectangle()
            .fill(Ink.line)
            .frame(height: 1)
            .accessibilityHidden(true)
    }
}

/// Text whose long German words break at their joints at accessibility sizes, where they are wider
/// than a phone. VoiceOver reads the text without the breaks.
struct HyphenatedText: View {
    let text: String
    @Environment(\.dynamicTypeSize) private var typeSize

    init(_ text: String) { self.text = text }

    var body: some View {
        if typeSize.isAccessibilitySize {
            Text(GermanWordBreaks.applied(to: text)).accessibilityLabel(text)
        } else {
            Text(text)
        }
    }
}

struct FieldLabel: View {
    let text: String
    var small = false

    init(_ text: String, small: Bool = false) {
        self.text = text
        self.small = small
    }

    var body: some View {
        HyphenatedText(text)
            .font(small ? Typeface.labelSmall : Typeface.label)
            .foregroundStyle(Ink.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Title of a page with one optional action.
struct PageHeader<Accessory: View>: View {
    let title: String
    var summary: String?
    @ViewBuilder var accessory: () -> Accessory
    @Environment(\.horizontalSizeClass) private var sizeClass

    init(
        title: String,
        summary: String? = nil,
        @ViewBuilder accessory: @escaping () -> Accessory = { EmptyView() }
    ) {
        self.title = title
        self.summary = summary
        self.accessory = accessory
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: Space.l) {
                titleBlock
                Spacer(minLength: Space.l)
                accessory()
            }
            VStack(alignment: .leading, spacing: Space.m) {
                titleBlock
                accessory()
            }
        }
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HyphenatedText(title)
                .font(sizeClass == .regular ? Typeface.title : Typeface.titleCompact)
                .foregroundStyle(Ink.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let summary {
                HyphenatedText(summary)
                    .font(Typeface.callout)
                    .foregroundStyle(Ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: Space.measure, alignment: .leading)
            }
        }
    }
}

/// A headed part of a page, separated by space.
struct PageSection<Content: View>: View {
    let title: String
    var note: String?
    @ViewBuilder var content: () -> Content

    init(_ title: String, note: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.note = note
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            VStack(alignment: .leading, spacing: Space.xs) {
                HyphenatedText(title)
                    .font(Typeface.section)
                    .foregroundStyle(Ink.primary)
                    .accessibilityAddTraits(.isHeader)
                if let note {
                    HyphenatedText(note)
                        .font(Typeface.callout)
                        .foregroundStyle(Ink.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            content()
        }
        .padding(.bottom, Space.xxl)
        .frame(maxWidth: Space.measure, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension View {
    /// A page of text: one column of readable width, aligned with the left edge of the masthead.
    func readingColumn(_ sizeClass: UserInterfaceSizeClass?) -> some View {
        self.frame(maxWidth: Space.measure, alignment: .leading)
            .padding(.horizontal, sizeClass == .regular ? Space.gutterRegular : Space.gutterCompact)
            .padding(.top, Space.xl)
            .padding(.bottom, Space.xxxl)
            .frame(maxWidth: Space.pageMaximum, alignment: .leading)
            .frame(maxWidth: .infinity)
    }
}

/// A list entry with a hanging indent. The marker column grows with the text and never wraps.
struct ListEntry<Content: View>: View {
    var marker = "•"
    @ViewBuilder var content: () -> Content
    @ScaledMetric(relativeTo: .body) private var markerWidth: CGFloat = 20

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
            Text(marker)
                .monospacedDigit()
                .foregroundStyle(Ink.secondary)
                .fixedSize()
                .frame(minWidth: markerWidth, alignment: .leading)
                .accessibilityHidden(marker == "•")
            content()
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(Typeface.body)
        .accessibilityElement(children: .combine)
    }
}

/// A label above its control.
struct FormField<Content: View>: View {
    let label: String
    var hint: String?
    @ViewBuilder var content: () -> Content

    init(_ label: String, hint: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.label = label
        self.hint = hint
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // The control carries the same text as its own label.
            FieldLabel(label).accessibilityHidden(true)
            content()
            if let hint {
                Text(hint)
                    .font(Typeface.caption)
                    .foregroundStyle(Ink.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Two fields side by side when there is room, stacked otherwise.
struct FieldPair<Leading: View, Trailing: View>: View {
    @ViewBuilder var leading: () -> Leading
    @ViewBuilder var trailing: () -> Trailing
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if sizeClass == .regular && !typeSize.isAccessibilitySize {
            HStack(alignment: .top, spacing: Space.l) {
                leading().frame(maxWidth: .infinity, alignment: .leading)
                trailing().frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            VStack(alignment: .leading, spacing: Space.l) {
                leading()
                trailing()
            }
        }
    }
}

/// A menu picker that looks like the other fields.
struct MenuField<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(value: Value, label: String)]
    var accessibilityID: String?
    var mono = false

    var body: some View {
        Menu {
            Picker(title, selection: $selection) {
                ForEach(options, id: \.value) { option in
                    Text(option.label).tag(option.value)
                }
            }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                HyphenatedText(selectedLabel ?? "–")
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: Space.s)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Ink.human)
                    .accessibilityHidden(true)
            }
            .fieldInput(mono: mono)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(title)
        .accessibilityValue(selectedLabel ?? "Keine Auswahl")
        .modifier(OptionalIdentifier(accessibilityID))
    }

    private var selectedLabel: String? { options.first { $0.value == selection }?.label }
}

/// Key and value on one line, stacked when there is no room.
struct FactRow: View {
    let key: String
    let value: String
    var mono = false
    var identifier: String?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: Space.l) {
                FieldLabel(key).frame(width: 160, alignment: .leading)
                valueText
            }
            VStack(alignment: .leading, spacing: Space.xxs) {
                FieldLabel(key)
                valueText
            }
        }
        .padding(.vertical, Space.m)
        .overlay(alignment: .bottom) { Rule() }
        .accessibilityElement(children: .combine)
        .modifier(OptionalIdentifier(identifier))
    }

    private var valueText: some View {
        Text(value)
            .font(mono ? Typeface.value : Typeface.body)
            .foregroundStyle(mono ? Ink.instrument : Ink.primary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Status

/// Status as a symbol plus words; colour is never the only carrier.
struct StatusMark: View {
    enum Kind {
        case secured, open, attention, fault, hypothesis, neutral
    }

    let text: String
    var kind: Kind
    var prominent: Bool

    init(_ text: String, kind: Kind = .neutral, prominent: Bool = false) {
        self.text = text
        self.kind = kind
        self.prominent = prominent
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            Image(systemName: symbol)
                .imageScale(.small)
                .accessibilityHidden(true)
            HyphenatedText(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(prominent ? Typeface.heading : Typeface.callout.weight(.medium))
        .foregroundStyle(color)
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        switch kind {
        case .secured: "checkmark"
        case .open: "circle"
        case .attention: "exclamationmark.triangle.fill"
        case .fault: "xmark.octagon.fill"
        case .hypothesis: "questionmark.diamond"
        case .neutral: "info.circle"
        }
    }

    private var color: Color {
        switch kind {
        case .secured: Ink.secured
        case .open, .neutral: Ink.secondary
        case .attention: Ink.attention
        case .fault: Ink.fault
        case .hypothesis: Ink.hypothesis
        }
    }
}

/// Persistence state, shared by every editing surface.
struct SaveStateMark: View {
    let state: AppStore.SaveState

    var body: some View {
        switch state {
        case .saved: StatusMark("Lokal gesichert", kind: .secured)
        case .unsaved: StatusMark("Ungesicherte Änderungen", kind: .open)
        case .saving: StatusMark("Wird gesichert …", kind: .open)
        case let .failed(message): StatusMark("Speicherfehler: \(message)", kind: .fault)
        }
    }
}

// MARK: - Experimental content

/// Diagonal hatching: the visual signature of unvalidated output.
struct Hatching: Shape {
    var spacing: CGFloat = 5

    func path(in rect: CGRect) -> Path {
        var path = Path()
        var x = -rect.height
        while x < rect.width {
            path.move(to: CGPoint(x: x, y: rect.maxY))
            path.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
            x += spacing
        }
        return path
    }
}

/// Wraps experimental content: a hatched edge and a fixed label.
struct HypothesisBlock<Content: View>: View {
    var title = "Experimentell, nicht validiert"
    @ViewBuilder var content: () -> Content

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            Hatching()
                .stroke(Ink.hypothesis, lineWidth: 1.5)
                .frame(width: 8)
                .clipped()
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Space.s) {
                StatusMark(title, kind: .hypothesis)
                content()
            }
            .padding(Space.l)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Ink.surface)
        .clipShape(RoundedRectangle(cornerRadius: Radius.control))
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Controls

struct ActionButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, quiet, destructive }

    var kind: Kind = .secondary
    var fullWidth = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typeface.heading)
            .multilineTextAlignment(kind == .quiet ? .leading : .center)
            .padding(.horizontal, kind == .quiet ? 0 : Space.l)
            .padding(.vertical, 10)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: Space.target)
            .foregroundStyle(foreground)
            .background(background, in: RoundedRectangle(cornerRadius: Radius.control))
            .overlay {
                if kind == .secondary || kind == .destructive {
                    RoundedRectangle(cornerRadius: Radius.control)
                        .strokeBorder(isEnabled ? Ink.outline : Ink.line, lineWidth: 1)
                }
            }
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Rectangle())
    }

    private var foreground: Color {
        guard isEnabled else { return Ink.tertiary }
        switch kind {
        case .primary: return Ink.onHuman
        case .secondary, .quiet: return Ink.human
        case .destructive: return Ink.fault
        }
    }

    private var background: Color {
        guard kind == .primary else { return .clear }
        return isEnabled ? Ink.human : Ink.surface
    }
}

/// A checkbox with its label; the whole row toggles.
struct CheckboxStyle: ToggleStyle {
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 22

    func makeBody(configuration: Configuration) -> some View {
        let baselineShift = side * 0.27
        return Button {
            configuration.isOn.toggle()
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                RoundedRectangle(cornerRadius: 5)
                    .fill(configuration.isOn ? Ink.human : Ink.canvas)
                    .overlay {
                        RoundedRectangle(cornerRadius: 5)
                            .strokeBorder(configuration.isOn ? Ink.human : Ink.outline, lineWidth: 1.5)
                        if configuration.isOn {
                            Image(systemName: "checkmark")
                                .font(.footnote.weight(.bold))
                                .foregroundStyle(Ink.onHuman)
                        }
                    }
                    .frame(width: side, height: side)
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + baselineShift }
                configuration.label
                    .font(Typeface.body)
                    .foregroundStyle(Ink.primary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .frame(minHeight: Space.target, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

struct DisclosureStyle: DisclosureGroupStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                configuration.isExpanded.toggle()
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                    configuration.label
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: Space.s)
                    Image(systemName: configuration.isExpanded ? "chevron.up" : "chevron.down")
                        .imageScale(.small)
                        .accessibilityHidden(true)
                }
                .font(Typeface.heading)
                .foregroundStyle(Ink.human)
                .frame(minHeight: Space.target)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(configuration.isExpanded ? "Geöffnet" : "Geschlossen")
            if configuration.isExpanded {
                configuration.content.padding(.top, Space.s)
            }
        }
    }
}

// MARK: - Utilities

struct OptionalIdentifier: ViewModifier {
    let id: String?
    init(_ id: String?) { self.id = id }

    func body(content: Content) -> some View {
        if let id { content.accessibilityIdentifier(id) } else { content }
    }
}
