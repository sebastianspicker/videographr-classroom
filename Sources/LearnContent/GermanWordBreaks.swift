import Foundation

/// Optional line breaks for the long compound words of the interface. The hyphenation of the system
/// gets many of them wrong ("Tafe-lunterricht"), so words break only behind the parts listed here.
public enum GermanWordBreaks {
    /// Shorter words fit a phone at every text size.
    private static let minimumLength = 13
    /// What must follow a part is at least four letters, and no ending that belongs to its last syllable.
    private static let parts = """
        abge abschluss aktivierungs alternativ analyse anreiche ansteck arbeits audio audit aufbewahrungs aufmerk
        aufnahme aussagen automati beab begleit begriffs beobachtungs berechti bestäti bewegungs bild daten
        datenschutz diskurs dokumen dokumenten eigen eingangs einstel einwilli einwilligungs einzel empfehlens
        erforder erhebungs erziehungs evidenz experimen experimentier export fehl fehler fenster forschungs freigabe
        ganz gegen gekenn geltungs genauigkeits geräte gleich grafik grenz flächen gruppen handlungs hintergrund
        institutio instruk interaktions interpre interpretie kamera klassen kodier kodierer kodierungs konfidenz
        kontext kontinuier konzeptio laufzeit lehrkräfte lektions lern lese management medien mehrfach mess meta
        mikrofon multi organisations original paket partizipations perspektiv physik planungs präsentations
        präsentie präsenz professio projekt protokoll prozess psycho qualitäts raum rechts reflexions regel rekon
        reliabilitäts schreib seiten sekundär sicherheits sitzungs speicher spitzen sprach standard start strom struktur
        studien synchroni system tafel tiefen über unge unterbro unterrichts unterstüt unterstützungs unvoll unwider
        verant vergleich vergleichs versions verständ video voll wahrschein weiter widerrufs wieder wiedergabe
        wiederher winkel wirksamkeits wissen wissens zeitstempel ziel zweck
        """.split(whereSeparator: \.isWhitespace).map(String.init).sorted { $0.count > $1.count }

    /// The text with soft hyphens (U+00AD) inside long words. Links stay as they are.
    public static func applied(to text: String) -> String {
        text.split(separator: " ", omittingEmptySubsequences: false)
            .map { $0.contains("://") ? String($0) : broken(in: $0) }
            .joined(separator: " ")
    }

    private static func broken(in text: Substring) -> String {
        var result = ""
        var word = ""
        for character in text {
            if character.isLetter {
                word.append(character)
            } else {
                result += broken(word)
                word = ""
                result.append(character)
            }
        }
        return result + broken(word)
    }

    private static func broken(_ word: String) -> String {
        guard word.count >= minimumLength else { return word }
        var pieces: [Substring] = []
        var rest = word[...]
        while let part = parts.first(where: { fits($0, rest) }) {
            pieces.append(rest.prefix(part.count))
            rest = rest.dropFirst(part.count)
        }
        return (pieces + [rest]).joined(separator: "\u{00AD}")
    }

    private static func fits(_ part: String, _ word: Substring) -> Bool {
        guard word.count >= part.count + 4, word.lowercased().hasPrefix(part) else { return false }
        let following = word.dropFirst(part.count)
        return !["ung", "ier", "isch", "chaft"].contains { following.hasPrefix($0) }
    }
}
