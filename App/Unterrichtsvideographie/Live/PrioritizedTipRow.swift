import SwiftUI
import GuidanceEngine

/// One hint in the details sheet, with its category.
struct PrioritizedTipRow: View {
    let item: PrioritizedTip

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                    severityMark
                    Spacer(minLength: 0)
                    categoryText
                }
                VStack(alignment: .leading, spacing: Space.xxs) {
                    severityMark
                    categoryText
                }
            }
            Text(item.tip.message)
                .font(Typeface.callout)
                .foregroundStyle(Ink.primary)
                .fixedSize(horizontal: false, vertical: true)
            Text(item.tip.actionHint)
                .font(Typeface.callout)
                .foregroundStyle(Ink.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { Rule() }
        .accessibilityElement(children: .combine)
    }

    private var severityMark: some View {
        StatusMark(severityLabel, kind: severityKind)
    }

    private var categoryText: some View {
        Text(categoryLabel)
            .font(Typeface.caption)
            .foregroundStyle(Ink.tertiary)
    }

    private var severityLabel: String {
        switch item.tip.severity {
        case .ok: "Unauffällig"
        case .info: "Information"
        case .warning: "Hinweis"
        case .critical: "Kritisch"
        }
    }

    private var severityKind: StatusMark.Kind {
        switch item.tip.severity {
        case .ok: .secured
        case .info: .neutral
        case .warning: .attention
        case .critical: .attention
        }
    }

    private var categoryLabel: String {
        switch item.tip.category {
        case .orientation: "Lage"
        case .composition: "Bildausschnitt"
        case .blackboard: "Tafel"
        case .ceiling: "Decke"
        case .backlight: "Gegenlicht"
        case .interaction: "Lehr-Lern-Zone"
        case .motion: "Stabilität"
        case .people: "Personen"
        case .general: "Allgemein"
        case .audio: "Ton"
        }
    }
}
