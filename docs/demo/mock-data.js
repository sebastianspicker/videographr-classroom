/* Synthetic fixture data for the static Pages demo. No value is read from a device or service. */
window.VIDEOGRAPHR_DEMO_DATA = Object.freeze({
  scopes: [
    { id: "collection", label: "Erhebung", detail: "Nötig für Aufnahme und Weitergabe.", granted: true },
    { id: "reflection", label: "Lokale Reflexion", detail: "Nötig für Aufnahme und Notizen.", granted: false },
    { id: "research", label: "Forschung", detail: "Nötig für den experimentellen Modus.", granted: false },
    { id: "secondary", label: "Sekundärnutzung", detail: "Nötig für die Weitergabe eines Metadatenpakets.", granted: false },
    { id: "sharing", label: "Externe Weitergabe", detail: "Nötig für die Weitergabe eines Metadatenpakets.", granted: false },
  ],
  readings: [
    { id: "level", kind: "attention", title: "Kamera ist gekippt", detail: "Etwa 6° nach rechts. Stativ ausrichten." },
    { id: "image", kind: "ok", title: "Bild ist ruhig", detail: "Bewegung unter 1° pro Sekunde." },
    { id: "light", kind: "ok", title: "Belichtung ist unauffällig", detail: "Kein Hinweis auf Gegenlicht." },
  ],
  audioReading: {
    open: { id: "audio", kind: "open", title: "Ton noch nicht gemessen", detail: "Der Wert folgt mit der Sprechprobe." },
    done: { id: "audio", kind: "ok", title: "Ton ist unauffällig", detail: "Mittlerer Pegel −24 dB. Ob Sprache verständlich ist, wird nicht gemessen." },
  },
  video: {
    duration: 2648,
    position: 1062,
    questions: [
      { id: "goals", lane: "Ziele", title: "Lektions- und Lernziele", prompt: "Worin bestand das zentrale Lernziel dieser Sequenz? Welche Teilziele waren erkennbar?" },
      { id: "learning", lane: "Lernen", title: "Evidenz für Schülerlernen", prompt: "Welche konkreten Beobachtungen (Äußerungen, Handlungen, Produkte) zeigen Fortschritt oder fehlenden Fortschritt der Lernenden?" },
      { id: "strategies", lane: "Strategien", title: "Unterrichtsstrategien", prompt: "Welche Strategien der Lehrperson haben das Lernen unterstützt, welche eher nicht? Belegen Sie das am Video." },
      { id: "alternatives", lane: "Alternativen", title: "Handlungsalternativen", prompt: "Welche alternativen Schritte wären möglich? Welche Wirkung auf das Lernen erwarten Sie?" },
    ],
    notes: [
      { id: "n1", question: "goals", start: 159, end: 159, text: "Ziel steht an der Tafel und wird vorgelesen" },
      { id: "n2", question: "learning", start: 580, end: 815, text: "Partnerarbeit mit Bruchstreifen" },
      { id: "n3", question: "learning", start: 980, end: 1125, text: "Begründung an der Tafel, warum 3/4 größer als 2/3 ist" },
      { id: "n4", question: "learning", start: 1880, end: 1880, text: "Fehlvorstellung bei 5/8" },
      { id: "n5", question: "strategies", start: 1271, end: 1642, text: "Lehrperson lässt zwei Lösungswege vergleichen" },
    ],
  },
  packageFiles: [
    ["manifest.json", "Prüfsummen und Herkunft"],
    ["session.json", "Sitzungskontext und Freigaben"],
    ["annotations.jsonl", "Notizen und Zeitbereiche"],
    ["observations.jsonl", "Technische Beobachtungen"],
    ["coding-snapshots.jsonl", "Kodierungsstände und Herkunft"],
  ],
  // Titles follow Sources/LearnContent/LearnCatalog.swift.
  topics: [
    {
      title: "Methode: Unterrichtsvideographie",
      summary: "Wozu Unterricht aufgezeichnet wird und wovon der Nutzen abhängt",
      paragraphs: [
        "Unterrichtsvideographie ist die systematische Aufzeichnung von Lehr-Lern-Situationen, oft ergänzt um Tafelbilder, Arbeitsblätter oder ein Transkript.",
        "Am Video lässt sich Unterricht wiederholt und ohne Handlungsdruck betrachten. Der Nutzen hängt von Zielen, Aufgaben, Begleitung und Auswertung ab.",
      ],
    },
    {
      title: "Technik der Aufnahme",
      summary: "Standort, Bildausschnitt und Licht",
      paragraphs: [
        "Ein Stativ und das Querformat erleichtern die spätere Analyse. Tafel, Lehrperson und Teile der Lerngruppe gehören ins Bild.",
        "Fenster liegen am besten seitlich oder im Rücken der Kamera. Eine höhere Auflösung braucht mehr Speicher.",
      ],
    },
    {
      title: "Externe Geräte",
      summary: "Mikrofone und weitere Ergänzungen",
      paragraphs: [
        "Ein Mikrofon nahe an der Lehrperson kann den Ton verbessern. Ob er im Raum verständlich ist, zeigt nur eine angehörte Probeaufnahme.",
        "Zeitnotizen, Tafelbilder und Arbeitsblätter ergänzen das Video. Planen Sie dieses Material schon vor der Aufnahme ein.",
      ],
    },
    {
      title: "Kodierrahmen: IPN, TIMSS, GTI",
      summary: "Hintergrund für die Beobachtung durch geschulte Menschen",
      paragraphs: [
        "Diese Rahmen beschreiben Beobachtung mit Codebuch, Schulung und Qualitätssicherung. Sie können helfen, Fragen für die Reflexion zu formulieren.",
        "Die App leitet im Standardmodus keine pädagogischen Codes oder Urteile ab. Hypothesen im experimentellen Modus sind nicht validiert.",
      ],
    },
    {
      title: "Prüfliste vor der Stunde",
      summary: "Was vor dem Beginn geklärt sein soll",
      paragraphs: [
        "Klären Sie Einwilligungen und freien Speicher. Stellen Sie das Stativ so auf, dass es keinen Fluchtweg versperrt.",
        "Prüfen Sie Lage, Bildausschnitt und Licht, nehmen Sie eine kurze Probe auf und hören Sie sie an.",
      ],
    },
    {
      title: "Quellen",
      summary: "Die im Katalog genannten Arbeiten",
      paragraphs: [
        "In der App steht hier das vollständige Verzeichnis, geordnet nach Lehrkräftebildung, Aufnahme und Unterrichtsforschung.",
      ],
    },
  ],
});
