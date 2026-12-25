import Foundation

/// Educational content for Videographr - method, technology, external devices.
/// Domain: Unterrichtsvideographie. Background sources are catalogued in
/// docs/references/unterrichtsvideographie.md.
public struct LearnTopic: Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var subtitle: String
    public var sections: [LearnSection]

    public init(id: String, title: String, subtitle: String, sections: [LearnSection]) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.sections = sections
    }
}

public struct LearnSection: Identifiable, Equatable, Sendable {
    public var id: String
    public var heading: String
    public var body: String
    public var researchNote: String?

    public init(id: String, heading: String, body: String, researchNote: String? = nil) {
        self.id = id
        self.heading = heading
        self.body = body
        self.researchNote = researchNote
    }
}

public enum LearnCatalog {
    /// All top-level educational topics shown in the Learn tab.
    public static var allTopics: [LearnTopic] {
        [method, technology, externalDevices, captureChecklist, pedagogicalCoding, sources]
    }

    public static var topicIDs: [String] {
        allTopics.map(\.id)
    }

    public static func topic(id: String) -> LearnTopic? {
        allTopics.first { $0.id == id }
    }

    // MARK: - Method

    public static let method = LearnTopic(
        id: "method",
        title: "Methode: Unterrichtsvideographie",
        subtitle: "Was, warum und wie in der Lehrkräftebildung",
        sections: [
            LearnSection(
                id: "m-def",
                heading: "Begriffsklärung",
                body: """
                Unterrichtsvideographie meint die systematische audiovisuelle Aufzeichnung von Lehr-Lern-Situationen, oft mit mehreren Mikrofonen, Kontextmaterial (Transkript, Tafelbild, Arbeitsblätter) und einer didaktisch begründeten Kameraposition.

                Davon zu unterscheiden ist die qualitative \u{201E}Videographie\u{201C} im Sinne der dokumentarischen Methode (z. B. Bohnsack 2009/2011): dort steht die rekonstruktive Interpretation sozialer Praktiken im Vordergrund, nicht primär das Training professioneller Wahrnehmung.
                """,
                researchNote: "Krammer & Reusser 2005; Asbrand & Martens 2018."
            ),
            LearnSection(
                id: "m-why",
                heading: "Warum Video in der Lehrkräftebildung?",
                body: """
                Videos machen die Komplexität von Unterricht wiederholbar und multiperspektivisch beobachtbar, ohne unmittelbaren Handlungsdruck. Sie unterstützen fallbasiertes Lernen, Theorie-Praxis-Verknüpfung und den Aufbau professioneller Wahrnehmung (Noticing: selektive Aufmerksamkeit + wissensbasierte Interpretation).

                Video ist jedoch kein Selbstläufer: Wirkung hängt von Zielen, Aufgaben, Begleitung und Auswertung ab (Brophy 2004; Blomberg et al. 2013).
                """,
                researchNote: "Krammer & Reusser 2005; Sherin & van Es 2009; Seidel & Stürmer 2014; Blomberg et al. 2013."
            ),
            LearnSection(
                id: "m-design",
                heading: "Gestaltung guter Aufnahmen für Analyse",
                body: """
                Für die spätere Analyse (eigenes oder fremdes Video) zählen:
                • Stabiler Standpunkt (Stativ) und gerade Horizontebene
                • Tafel und Interaktionsraum im Bild
                • Wenig \u{201E}leere\u{201C} Decke, kein starkes Gegenlicht
                • Für die spätere menschliche Anhörung ausreichend verständlicher Ton (Lehrperson und möglichst Beiträge von Lernenden)
                • Kontext: Stunde, Fach, Ziel, Einwilligungen

                Typische Settings: festes Stativ seitlich-frontal; optional zweite Kamera auf Gruppen von Lernenden; externes Mikrofon an der Lehrperson.
                """,
                researchNote: "Derry 2007 beschreibt zweckgeleitete, kontinuierliche Videoerhebung und die Bedeutung von Audio; diese Hinweise validieren keine automatische Unterrichtsbewertung durch die App."
            ),
            LearnSection(
                id: "m-own-other",
                heading: "Eigenes vs. fremdes Video",
                body: """
                Eigenes Video: höhere Authentizität und Motivation, aber emotionale Nähe erschwert Kritik.
                Fremdes Video: mehr kritische Distanz und Theoriebezug, gut zum Einstieg und zum Einüben von Diskursnormen.

                Viele Ausbildungen kombinieren beides: zuerst fremde Clips, später eigene Sequenzen (Seidel et al. 2011; Krammer 2014).
                """,
                researchNote: "Seidel et al. 2011; Krammer 2014."
            )
        ]
    )

    // MARK: - Technology

    public static let technology = LearnTopic(
        id: "technology",
        title: "Technik der Aufnahme",
        subtitle: "Kamera, Bild, Licht, Stabilität",
        sections: [
            LearnSection(
                id: "t-camera",
                heading: "Kamera & Bildausschnitt",
                body: """
                iPad/iPhone können sich für mobile Unterrichtsvideographie eignen. Eignung und verfügbare Speicherdauer hängen vom konkreten Gerät, der gewählten Auflösung und dem freien Speicher ab.

                Empfehlungen:
                • Querformat (Landscape) für Klassenzimmer
                • Auflösung und Bildrate vorab am Studienprotokoll prüfen; 4K benötigt mehr Speicher als 1080p
                • Stativ oder fester Standort: Eine Handkamera erzeugt schwer auswertbare Bewegungen
                • Fokus auf Lehr-Lern-Geschehen, nicht auf \u{201E}Filmlook\u{201C}

                Diese App gibt Echtzeit-Hinweise zur Lage des Geräts (Gyroskop), zu sehr hellen oder dunklen Bildrändern, zur Tafelposition und zu Gegenlicht.
                """
            ),
            LearnSection(
                id: "t-light",
                heading: "Licht & Gegenlicht",
                body: """
                Gegenlicht entsteht, wenn helle Fenster hinter dem Unterrichtsgeschehen liegen: Gesichter und Tafel werden dunkel, der Himmel/Fensterbereich brennt aus.

                Typische Gegenmaßnahmen:
                • Standort so wählen, dass Fenster seitlich oder im Rücken der Kamera liegen
                • Vorhänge teilweise schließen
                • Zusätzliches Raumlicht bei Bedarf

                Die App weist auf überstrahlte Flächen neben dunklen Bildteilen in der Mitte hin. Sie kann ein Fenster nicht von einem hellen Bildschirm unterscheiden und sperrt die Aufnahme deshalb nicht.
                """
            ),
            LearnSection(
                id: "t-frame",
                heading: "Was gehört ins Bild?",
                body: """
                Für die meisten Analyseziele:
                • Tafel und Lehrperson
                • Teile der Lerngruppe (nicht nur Rückenreihen)
                • Wenig Decke, wenig leerer Rand
                • Gerade Bildkanten (kein \u{201E}schiefer\u{201C} Raum)

                Zwei-Kamera-Settings (Derry 2007): oft eine weite Übersicht + optional eine nähere Perspektive. Audio hat Vorrang vor \u{201E}schönen\u{201C} Schwenks.
                """,
                researchNote: "Derry 2007: durchgehend aufzeichnen, dem Ton Vorrang geben, mehrere Kameras einsetzen."
            ),
            LearnSection(
                id: "t-ethics",
                heading: "Einwilligung & Datenschutz (Kurz)",
                body: """
                Vor der Aufnahme: informierte Einwilligung von Lehrpersonen und, je nach Alter und Institution, von Erziehungsberechtigten und Lernenden. Klären, wofür das Video genutzt wird (nur Seminar? Forschung? Portal?).

                Die App fordert iOS-Geräteauthentifizierung an und konfiguriert iOS-Dateischutz für lokale Daten. Das Verhalten im gesperrten Gerätezustand ist für diese Alpha noch nicht auf physischen Geräten verifiziert. Diese App ersetzt keine institutionelle DSGVO-Prüfung.
                """,
                researchNote: "Derry 2007; Kramer et al. 2023; Junker et al. 2022."
            )
        ]
    )

    // MARK: - External devices

    public static let externalDevices = LearnTopic(
        id: "devices",
        title: "Externe Geräte",
        subtitle: "Mikrofone und Anreicherungen der Videographie",
        sections: [
            LearnSection(
                id: "d-why-mic",
                heading: "Warum externes Audio?",
                body: """
                Das interne Gerätemikrofon kann Raumhall, Lüftung und weiter entfernte Beiträge ungleichmäßig erfassen. Für menschliche Videoanalyse oder Transkription ist ein vorab abgehörter Ton wichtig, besonders bei Beiträgen von Lernenden.

                Ein externes Mikrofon kann die Aufnahme der Lehrperson verbessern, muss aber im jeweiligen Raum mit einer kurzen Testaufnahme geprüft werden. Pegelwerte allein belegen keine inhaltliche Verständlichkeit.
                """
            ),
            LearnSection(
                id: "d-mic-types",
                heading: "Mikrofon-Typen im Klassenzimmer",
                body: """
                • Ansteckmikrofon (Lavalier) an der Lehrperson: kann die Lehrperson näher aufnehmen; vor Ort abhören
                • Richtmikrofon (Shotgun) am Stativ / über dem Gerät: gut für frontal-sprachliche Phasen
                • Grenzflächenmikrofon auf einem Tisch in der Raummitte: diskret
                • Zweites Aufnahmegerät (Audio-Recorder) als Backup, später im Schnitt synchronisieren
                • Funkstrecke (Sender an der Lehrperson, Empfänger am iPad): Bewegungsfreiheit

                Tipp: Pegelprobe vor Stundenbeginn; Wind- oder Poppschutz bei Lavalier-Mikrofonen nahe am Mund.
                """
            ),
            LearnSection(
                id: "d-multi",
                heading: "Weitere Anreicherungen",
                body: """
                • Zweites Gerät (iPhone) für Seitenperspektive oder Gruppentische der Lernenden
                • Dokumentenkamera oder Export der digitalen Tafel für Tafelbilder parallel zum Video
                • Timecode-Notizen (Tablet) für relevante Ereignisse während der Stunde
                • Transkript & Materialien im Anschluss (erleichtert Analyse und Seminararbeit)

                Forschung und Portale (z. B. ViU, ProVision, unterrichtsvideos.ch) kombinieren oft Video + Begleitmaterial. Planen Sie das schon bei der Aufnahme mit.
                """,
                researchNote: "Krammer & Reusser 2005; Junker et al. 2022; Derry 2007."
            ),
            LearnSection(
                id: "d-connect",
                heading: "Anschluss am iPad/iPhone",
                body: """
                • USB-C / Lightning Audio-Interfaces und digitale Lavaliers
                • Bluetooth-Mikrofone: praktisch, aber Latenz und Stabilität prüfen
                • Adapter nur mit Stromversorgung bei längeren Aufnahmen
                • In den Systemeinstellungen Mikrofonzugriff für diese App erlauben

                Vor dem Unterricht: 4-Sekunden-Sprechprobe in der App aufnehmen und abhören. Längere Testclips mit Sprechen aus verschiedenen Raumpositionen nur in einer eigenen Test-Sitzung oder mit der Kamera-App aufnehmen.
                """
            )
        ]
    )

    // MARK: - Human-observation frameworks (IPN / TIMSS / GTI)

    public static let pedagogicalCoding = LearnTopic(
        id: "coding",
        title: "Kodierrahmen: IPN, TIMSS, GTI",
        subtitle: "Konzeptioneller Hintergrund für menschliche Beobachtung und Grenzen der App",
        sections: [
            LearnSection(
                id: "c-overview",
                heading: "Was diese Kodierrahmen bedeuten und was die App nicht ableitet",
                body: """
                IPN, TIMSS und OECD Global Teaching InSights (GTI/TALIS Video) sind Kodier- und Beobachtungsrahmen für geschulte menschliche Beobachtung mit definierten Instrumenten, Codebüchern und Qualitätssicherung. Sie können helfen, Fragen für Reflexion oder eine spätere, dokumentierte menschliche Auswertung zu formulieren.

                Im Standardmodus leitet Videographr daraus keine pädagogischen Codes, Qualitätsurteile, Konfidenzen oder Vergleichswerte ab. Die App zeigt dort nur direkte technische Beobachtungen wie Bildstabilität, sichtbare Bereiche, Licht- und Audiosignale.

                Der experimentelle Modus kann separat als **nicht validierte Hypothese** gekennzeichnete Regelhinweise speichern. Diese sind weder Human-Codes noch Ersatz für Codebook-Schulung oder Rater-Reliabilität.
                """,
                researchNote: "Seidel et al. 2006 (IPN), Stigler et al. 1999 und Hiebert et al. 2003 (TIMSS) sowie OECD 2021 (GTI) beschreiben menschliche Beobachtung von Unterrichtsvideos. Sie sind konzeptioneller Kontext und keine Validierung von Videographr-Ausgaben."
            ),
            LearnSection(
                id: "c-presets",
                heading: "Unterrichtssituationen (Presets) dokumentieren die Absicht",
                body: """
                Die Presets (z. B. frontal, Dialog, Gruppe oder Experiment) dokumentieren den beabsichtigten Aufnahmekontext. Sie ändern nur die Regeln des experimentellen Modus, nicht die technischen Hinweise während der Aufnahme.

                Ein Preset ist keine Messung von Unterrichtsqualität. Dieselben Bildsignale werden im Standardmodus unabhängig vom Preset gleich als technische Beobachtung ausgewiesen.
                """
            ),
            LearnSection(
                id: "c-gti",
                heading: "GTI / TALIS Video als konzeptioneller Kontext",
                body: """
                OECD Global Teaching InSights (TALIS Video Study) nutzt Beobachtungsrubriken für geschulte menschliche Ratings, unter anderem zu:

                • Klassenführung (Classroom management): Organisation, Überblick, Stabilität
                • Sozial-emotionale Unterstützung (Social-emotional support): Klima, Partizipationsstruktur
                • Unterrichten (Instruction): Klarheit, Aktivierung, Diskurs, Feedback

                Diese Domänen erklären, warum Videoaufnahmen Kontext und sorgfältige menschliche Analyse brauchen. Videographr misst oder bewertet diese Domänen nicht automatisch und macht keine Aussagen zur Vergleichbarkeit mit OECD-Erhebungen.
                """,
                researchNote: "OECD 2021: Global Teaching InSights ist eine Quelle für menschliche Beobachtungsrubriken; die Studie validiert keine automatische Zuordnung der App zu diesen Konstrukten."
            ),
            LearnSection(
                id: "c-export",
                heading: "Metadatenpaket und Grenzen",
                body: """
                Ein autorisiertes Metadatenpaket kann Sitzungsmetadaten, direkte technische Beobachtungen, zeitlich referenzierte Anmerkungen und Versionsangaben enthalten. Welche Daten geteilt werden dürfen, richtet sich nach der zweckgebundenen Einwilligung. Das Video ist nicht Teil des Pakets.

                Experimentelle Hypothesen werden getrennt und sichtbar als nicht validiert gekennzeichnet. Für menschliche Kodierungen müssen Codebuch, Rater-Schulung, Blindung und Reliabilität im jeweiligen Forschungsprotokoll dokumentiert werden.
                """
            )
        ]
    )

    // MARK: - Checklist (linked to live guidance)

    public static let captureChecklist = LearnTopic(
        id: "checklist",
        title: "Prüfliste vor der Stunde",
        subtitle: "Freigaben, Standort, Bild und Ton",
        sections: [
            LearnSection(
                id: "c-first",
                heading: "Vor der ersten Aufnahme",
                body: """
                Klären Sie diese Fragen mit der Schule, bevor Sie zum ersten Mal aufnehmen:

                • Einwilligung: Haben alle Betroffenen eingewilligt (Lehrpersonen, Lernende und, je nach Alter, Erziehungsberechtigte)?
                • Ohne Einwilligung: Wie gehen Sie mit Personen um, die nicht eingewilligt haben (z. B. Platz außerhalb von Bild und Ton, Alternativaufgabe)?
                • Genehmigung: Muss die Schulleitung oder eine Behörde die Aufnahme genehmigen, und liegt die Genehmigung vor?
                • Widerruf: An wen richtet sich ein Widerruf, und was geschieht dann mit den Aufnahmen?
                • Speicherort: Wo liegen Video und Daten, und wer hat Zugriff?
                • Löschfrist: Bis wann wird gelöscht, und wer ist dafür verantwortlich?

                Die App ersetzt keine Rechtsberatung.
                """
            ),
            LearnSection(
                id: "c-before",
                heading: "Vor dem Läuten",
                body: """
                1. Einwilligungen geklärt, Speichermedium frei
                2. Stativ positioniert (seitlich-frontal, nicht im Fluchtweg)
                3. Bereich Aufnahme: Gerät weder seitlich schief noch stark geneigt, wenig Decke, Tafel sichtbar, kein kritisches Gegenlicht
                4. Externes Mikrofon eingepegelt, Funkstrecke geladen
                5. 4-Sekunden-Sprechprobe in der App aufnehmen und abhören, Bildausschnitt in der Vorschau prüfen. Längere Testclips nur in einer eigenen Test-Sitzung oder mit der Kamera-App, denn eine Sitzung erlaubt nur eine eigene Aufnahme.
                6. Geräte im Flugmodus / Nicht stören (außer für benötigtes Funk-Audio)
                """
            ),
            LearnSection(
                id: "c-live",
                heading: "Was die Hinweise der Aufnahme prüfen",
                body: """
                • Lage (Gyroskop): schiefer Horizont, Neigung nach oben oder unten
                • Live-Bild: Helligkeit und Kontrast
                • Tafel: Lage einer erkannten Schreibfläche im Bild
                • Oberes und unteres Bildfünftel: sehr helle bzw. dunkle Flächen (z. B. Decke, Fenster, Boden oder Tische)
                • Helligkeit: überstrahlte Flächen neben dunklen Bildteilen in der Mitte, etwa bei Gegenlicht
                • Bilderkennung: Tafel und Personen, auch gemeinsam im Bild
                • Verfügbarkeit technischer Signale und fehlende Messwerte

                Die Hinweise sind technische Heuristiken. Sie bewerten weder Unterrichtsqualität noch Diskurs, Feedback, Lernfortschritt oder die inhaltliche Verständlichkeit gesprochener Beiträge.
                """
            )
        ]
    )

    // MARK: - Sources

    /// Every author-year mention above has an entry here, copied from the bibliography.
    public static let sources = LearnTopic(
        id: "sources",
        title: "Quellen",
        subtitle: "Die im Katalog genannten Arbeiten",
        sections: [
            LearnSection(
                id: "s-teaching",
                heading: "Video in der Lehrkräftebildung",
                body: """
                **Blomberg, G., Renkl, A., Sherin, M. G., Borko, H., & Seidel, T. (2013).** Five research-based heuristics for using video in pre-service teacher education. *Journal for Educational Research Online, 5*(1), 90–114.
                https://doi.org/10.25656/01:8021

                **Brophy, J. (Ed.). (2004).** *Using video in teacher education* (Advances in Research on Teaching, Vol. 10). Elsevier.

                **Krammer, K. (2014).** Fallbasiertes Lernen mit Unterrichtsvideos in der Lehrerinnen- und Lehrerbildung. *Beiträge zur Lehrerinnen- und Lehrerbildung, 32*(2), 164–175.
                https://doi.org/10.25656/01:13863

                **Krammer, K., & Reusser, K. (2005).** Unterrichtsvideos als Medium der Aus- und Weiterbildung von Lehrpersonen. *Beiträge zur Lehrerbildung, 23*(1), 35–50.
                https://doi.org/10.25656/01:13561

                **Seidel, T., & Stürmer, K. (2014).** Modeling and measuring the structure of professional vision in preservice teachers. *American Educational Research Journal, 51*(4), 739–771.
                https://doi.org/10.3102/0002831214531321

                **Seidel, T., Stürmer, K., Blomberg, G., Kobarg, M., & Schwindt, K. (2011).** Teacher learning from analysis of videotaped classroom situations: Does it make a difference whether teachers observe their own teaching or that of others? *Teaching and Teacher Education, 27*(2), 259–267.
                https://doi.org/10.1016/j.tate.2010.08.009

                **Sherin, M. G., & van Es, E. A. (2009).** Effects of video club participation on teachers’ professional vision. *Journal of Teacher Education, 60*(1), 20–37.
                https://doi.org/10.1177/0022487108328155
                """
            ),
            LearnSection(
                id: "s-recording",
                heading: "Aufnahme und Material",
                body: """
                **Derry, S. J. (Ed.). (2007).** *Guidelines for video research in education: Recommendations from an expert panel.* Data Research and Development Center (NORC / University of Chicago) / NSF-IERI.

                **Junker, R., Zucker, V., Oellers, M., Rauterberg, T., Konjer, S., Meschede, N., & Holodynski, M. (Eds.). (2022).** *Lehren und Forschen mit Videos in der Lehrkräftebildung.* Waxmann.
                https://doi.org/10.31244/9783830995111

                **Kramer, C., Spicker, S., & Kaspar, K. (2023).** *Manual zur Erstellung von Unterrichtsvideographien.* Universität zu Köln / ZuS (Qualitätsoffensive Lehrerbildung).
                """
            ),
            LearnSection(
                id: "s-research",
                heading: "Unterrichtsforschung und Kodierrahmen",
                body: """
                **Asbrand, B., & Martens, M. (2018).** *Dokumentarische Unterrichtsforschung.* Springer VS.

                **Bohnsack, R. (2009/2011).** *Qualitative Bild- und Videointerpretation. Die dokumentarische Methode.* Opladen: Budrich / utb.

                **Hiebert, J., et al. (2003).** *Teaching Mathematics in Seven Countries* (TIMSS 1999 Video).

                **OECD. (2021).** *Global Teaching InSights: A video study of teaching.* Paris: OECD Publishing.
                https://doi.org/10.1787/20d6f36b-en

                **Seidel, T., Prenzel, M., Rimmele, R., Dalehefte, I. M., Herweg, C., Kobarg, M., & Schwindt, K. (2006).** Blicke auf den Physikunterricht. Ergebnisse der IPN Videostudie. *Zeitschrift für Pädagogik, 52*(6), 799–821.
                https://doi.org/10.25656/01:4489

                **Stigler, J. W., et al. (1999).** *The TIMSS Videotape Classroom Study* (NCES).
                """
            )
        ]
    )
}
