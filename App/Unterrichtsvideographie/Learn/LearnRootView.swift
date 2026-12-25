import LearnContent
import SwiftUI

/// The reference pages: method, technology, external devices and sources from `LearnCatalog`.
struct LearnRootView: View {
    private let topics = LearnCatalog.allTopics
    @Environment(InterfaceState.self) private var interface
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        NavigationStack(path: openTopic) {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xl) {
                    PageHeader(
                        title: "Referenz",
                        summary: "Methode, Technik, externe Geräte und Kodierrahmen der Unterrichtsvideographie, mit Quellen. Lokal verfügbar, ohne Netz."
                    )
                    VStack(spacing: 0) {
                        Rule()
                        ForEach(topics) { topic in
                            topicRow(topic)
                            Rule()
                        }
                    }
                }
                .readingColumn(sizeClass)
            }
            .navigationTitle("Referenz")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .pageSurface()
            .navigationDestination(for: String.self) { id in
                if let topic = LearnCatalog.topic(id: id) {
                    LearnTopicView(topic: topic)
                } else {
                    ContentUnavailableView {
                        Label {
                            Text("Thema nicht gefunden").font(Typeface.heading)
                        } icon: {
                            Image(systemName: "book.closed")
                        }
                    }
                    .pageSurface()
                }
            }
        }
    }

    /// The open page is kept outside the view, which goes away with every change of area.
    private var openTopic: Binding<[String]> {
        Binding(
            get: { interface.openTopicID.map { [$0] } ?? [] },
            set: { interface.openTopicID = $0.last }
        )
    }

    private func topicRow(_ topic: LearnTopic) -> some View {
        NavigationLink(value: topic.id) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    HyphenatedText(topic.title)
                        .font(Typeface.heading)
                        .foregroundStyle(Ink.primary)
                    HyphenatedText(topic.subtitle)
                        .font(Typeface.callout)
                        .foregroundStyle(Ink.secondary)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: Space.s)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Ink.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, Space.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("learn.topic.\(topic.id)")
    }
}

/// One topic of the catalogue. Research notes stand apart from the text and are set smaller.
struct LearnTopicView: View {
    let topic: LearnTopic
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                PageHeader(title: topic.title, summary: topic.subtitle)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(topic.sections) { section in
                        PageSection(section.heading) {
                            sectionBody(section.body)
                            if let note = section.researchNote { researchNote(note) }
                        }
                    }
                }
            }
            .readingColumn(sizeClass)
        }
        .navigationTitle(topic.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        // The page shows the title itself; the bar would repeat it, cut short.
        .toolbar { ToolbarItem(placement: .principal) { Text(verbatim: "").accessibilityHidden(true) } }
        .pageSurface()
    }

    private func sectionBody(_ source: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(LearnBlock.blocks(in: source).enumerated()), id: \.offset) { index, block in
                blockView(block.kind)
                    .padding(.top, index == 0 ? 0 : (block.startsParagraph ? Space.l : Space.s))
            }
        }
        .font(Typeface.body)
        .foregroundStyle(Ink.primary)
        .lineSpacing(3)
    }

    @ViewBuilder
    private func blockView(_ kind: LearnBlock.Kind) -> some View {
        switch kind {
        case let .text(text):
            markdownText(text).fixedSize(horizontal: false, vertical: true)
        case let .bullet(text):
            ListEntry { markdownText(text) }
        case let .step(number, text):
            ListEntry(marker: "\(number).") { markdownText(text) }
        case let .link(url):
            Link(destination: url) {
                Text(verbatim: (url.host() ?? "") + url.path())
                    .font(Typeface.callout)
                    .foregroundStyle(Ink.human)
                    .underline()
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: Space.target, alignment: .topLeading)
                    .contentShape(Rectangle())
            }
            .accessibilityHint("Öffnet den Browser")
        }
    }

    private func researchNote(_ note: String) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            FieldLabel("Forschungsnotiz", small: true)
            HyphenatedText(note)
                .font(Typeface.caption)
                .foregroundStyle(Ink.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, Space.m)
        .overlay(alignment: .leading) {
            Rectangle().fill(Ink.line).frame(width: 2).accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }

    private func markdownText(_ source: String) -> some View {
        let plain = markdown(source)
        let shown = typeSize.isAccessibilitySize ? markdown(GermanWordBreaks.applied(to: source)) : plain
        return Text(shown).accessibilityLabel(Text(plain))
    }

    private func markdown(_ source: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: source, options: options)) ?? AttributedString(source)
    }
}

#Preview {
    LearnRootView().environment(InterfaceState(destination: .learn))
}

#Preview("Referenz, große Schrift") {
    LearnRootView()
        .environment(InterfaceState(destination: .learn))
        .environment(\.dynamicTypeSize, .accessibility3)
}
