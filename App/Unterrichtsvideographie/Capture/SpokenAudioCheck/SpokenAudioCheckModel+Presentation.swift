import SessionCore

extension SpokenAudioCheckModel {
    struct Presentation: Equatable {
        let titleDE: String
        let detailDE: String
        /// Nil while nothing has happened yet, so the title is an instruction and not a status.
        let kind: StatusMark.Kind?
    }

    var blocksCapture: Bool {
        switch phase {
        case .preparing, .recording, .ready, .playing: true
        case .idle, .completed, .failed: false
        }
    }

    var canPlay: Bool { phase == .ready }

    /// `isDone` comes from the store: a check stays valid after this model is gone, and loses its
    /// validity when the microphone changes.
    func presentation(isDone: Bool, microphoneChanged: Bool) -> Presentation {
        switch phase {
        case .preparing:
            return Presentation(titleDE: "Kamera wird angehalten", detailDE: "Danach sprechen Sie vier Sekunden lang.", kind: .open)
        case .recording:
            return Presentation(titleDE: "Jetzt sprechen", detailDE: "Sprechen Sie so, wie im Unterricht gesprochen wird.", kind: .open)
        case .ready:
            return Presentation(titleDE: "Aufgenommen", detailDE: "Hören Sie die Probe bis zum Ende an.", kind: .open)
        case .playing:
            return Presentation(titleDE: "Wird abgespielt", detailDE: "Ist die Sprache deutlich zu verstehen?", kind: .open)
        case let .failed(message):
            return Presentation(titleDE: "Sprechprobe nicht abgeschlossen", detailDE: message, kind: .fault)
        case .idle, .completed:
            if isDone {
                return Presentation(
                    titleDE: "Sprechprobe abgeschlossen",
                    detailDE: "Sie gilt, bis sich das Mikrofon ändert. War die Sprache undeutlich, ändern Sie den Standort und wiederholen Sie die Probe.",
                    kind: .secured
                )
            }
            return Presentation(
                titleDE: microphoneChanged ? "Mikrofon gewechselt" : "Vier Sekunden sprechen, dann anhören",
                detailDE: (microphoneChanged ? "Die frühere Sprechprobe gilt nicht mehr. " : "")
                    + "Der Pegel allein sagt nicht, ob Sprache verständlich ist. Die Probe wird danach gelöscht.",
                kind: microphoneChanged ? .attention : nil
            )
        }
    }
}
