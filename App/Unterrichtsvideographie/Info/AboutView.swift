import ExperimentalResearch
import GuidanceEngine
import SessionCore
import SwiftUI

/// What the app does, what it does not claim, where the data goes, and the versions in use.
struct AboutView: View {
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xl) {
                    PageHeader(
                        title: "Über Videographr",
                        summary: "Lokale Software für kontinuierliche Videoaufnahme und evidenzverknüpfte Reflexion in der Lehrkräftebildung."
                    ) {
                        StatusMark("Alpha", kind: .neutral)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        workflowSection
                        claimsSection
                        modesSection
                        dataSection
                        versionSection
                    }
                }
                .readingColumn(sizeClass)
            }
            .navigationTitle("Info")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .pageSurface()
        }
    }

    // MARK: Sections

    private var workflowSection: some View {
        PageSection("Was die App macht") {
            VStack(alignment: .leading, spacing: Space.s) {
                step(1, "Sitzung: Unterricht beschreiben und Freigaben je Zweck dokumentieren.")
                step(2, "Aufnahme: eine durchgehende Aufnahme je Sitzung, mit technischen Hinweisen zu Lage, Bild und Ton.")
                step(3, "Reflexion: eigene Notizen an Stellen im Video, auch zu importierten Videos.")
            }
            paragraph("Mit den nötigen Freigaben lässt sich ein Metadatenpaket weitergeben. Es enthält nie das Video.")
        }
    }

    private var claimsSection: some View {
        PageSection("Was sie nicht beansprucht") {
            paragraph("Videographr ist kein validiertes Kodierinstrument. Ein Wirksamkeitsnachweis liegt nicht vor.")
                .accessibilityIdentifier("info.content")
            VStack(alignment: .leading, spacing: Space.s) {
                ListEntry { HyphenatedText("Die Hinweise beschreiben nur, was Kamera und Mikrofon messen. Sie bewerten weder Unterricht noch Lernen, Aufmerksamkeit oder Beteiligung.") }
                ListEntry { HyphenatedText("Die App ersetzt keine institutionelle Datenschutzprüfung.") }
                ListEntry { HyphenatedText("Videoschnitt, mehrere Kameras und Upload gehören nicht zum Umfang.") }
            }
            note("Belegt sind Umsetzung und automatisierte Tests. Prüfungen auf Geräten, mit geschulten Kodierenden und zur Wirksamkeit stehen aus.")
        }
    }

    private var modesSection: some View {
        PageSection("Modi") {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Standardmodus").font(Typeface.heading)
                paragraph("Die App zeigt nur direkte Messwerte.")
            }
            HypothesisBlock(title: "Experimenteller Modus, nicht validiert") {
                HyphenatedText("Zeigt zusätzlich regelbasierte Hypothesen. Er braucht ein gültiges Forschungsprotokoll und die Freigabe „Forschung“. Die Hypothesen sind weder Wahrscheinlichkeiten noch menschliche Kodierungen noch pädagogische Bewertungen.")
                    .font(Typeface.callout)
                    .foregroundStyle(Ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var dataSection: some View {
        PageSection("Daten") {
            paragraph("Das Video bleibt im App-Speicher. Metadaten und Reflexionstexte verlassen die App nur, wenn Sie ein Paket weitergeben.")
            VStack(alignment: .leading, spacing: Space.s) {
                ListEntry { HyphenatedText("Öffnen kann die App, wer das Gerät entsperren darf.") }
                ListEntry { HyphenatedText("Ein Pseudonym ist keine bestätigte Identität.") }
                ListEntry { HyphenatedText("Metadaten sind nicht anonym und können Personenbezug haben.") }
            }
        }
    }

    private var versionSection: some View {
        PageSection("Version und Lizenz") {
            VStack(spacing: 0) {
                Rule()
                FactRow(key: "Version", value: BuildIdentity.current.displayVersion, mono: true)
                FactRow(key: "Geräte", value: "iPhone und iPad ab iOS 17", identifier: "info.platform")
                FactRow(key: "Messverfahren", value: CaptureAlgorithmVersion.directObservability, mono: true)
                FactRow(key: "Experimentelle Regeln", value: ExperimentalAlgorithmVersion.suffix, mono: true)
                FactRow(key: "Metadatenpaket", value: CaptureAlgorithmVersion.studyPackage, mono: true)
                FactRow(key: "Aussagenregister", value: "v\(EvidenceClaimRegistry.version)", mono: true)
                FactRow(key: "Lizenz", value: "MIT-Lizenz")
                FactRow(key: "Tiefenmodell", value: "Depth Anything V2 Small, falls enthalten, unter Apache-Lizenz 2.0")
                FactRow(key: "SHARP", value: "Falls enthalten, nur für nicht kommerzielle Forschung. Von Dritten veränderte Fassung (sharp-mobile) des Modells von Apple: kleinere Bild-Encoder, vereinfachte Schichten, Gewichte mit 8 und 16 Bit. Apple unterstützt diese App nicht. Apple Machine Learning Research Model is licensed under the Apple Machine Learning Research Model License Agreement.")
            }
        }
    }

    // MARK: Building blocks

    private func step(_ number: Int, _ text: String) -> some View {
        ListEntry(marker: "\(number).") { HyphenatedText(text) }
    }

    private func paragraph(_ text: String) -> some View {
        HyphenatedText(text)
            .font(Typeface.body)
            .foregroundStyle(Ink.primary)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func note(_ text: String) -> some View {
        HyphenatedText(text)
            .font(Typeface.caption)
            .foregroundStyle(Ink.tertiary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

#Preview {
    AboutView()
}

#Preview("Info, große Schrift") {
    AboutView()
        .environment(\.dynamicTypeSize, .accessibility3)
}
