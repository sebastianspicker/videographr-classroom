import ExperimentalResearch
import SessionCore
import SwiftUI
import UIKit
import simd

/// Observes publication/lifetime without exposing images or changing authorization.
enum GaussianPresentationState: Equatable {
    case generated, unavailable, discarded
}

enum GaussianExplorationPhase {
    case loading(GaussianGenerationStage)
    case unavailable(message: String, canRetry: Bool)
    case ready(GaussianFrameResult)
}

struct GaussianViewSettings: Equatable {
    var camera = GaussianCamera()
    var showsSource = false
    var allowsDragging = false
    var marksUncertainty = false
}

/// The frozen request is ephemeral. The sheet owns generation, controls and result lifetime.
@MainActor
struct GaussianExplorationSheet: View {
    @EnvironmentObject private var appStore: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    let request: GaussianFrameRequest
    let isCurrent: @MainActor () -> Bool
    var onPresentationState: @MainActor (GaussianPresentationState) -> Void = { _ in }

    @State private var phase = GaussianExplorationPhase.loading(.waiting)
    @State private var settings = GaussianViewSettings()
    @State private var generation = UUID()
    @State private var isClosing = false
    /// After a memory warning a retry must not start the large model again.
    @State private var savesMemory = false

    var body: some View {
        NavigationStack {
            GaussianExplorationContent(phase: phase, settings: $settings, onRetry: retry, onRenderFailure: renderingFailed)
                .pageSurface()
                .navigationTitle("Perspektive erkunden")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Schließen") { close() }
                            .accessibilityLabel("Schließen und zum Video zurückkehren")
                            .accessibilityIdentifier("reflect.gaussian.close")
                    }
                }
                .task(id: generation) { await generate() }
                .task {
                    // Expiry can occur without any observable session mutation.
                    while !Task.isCancelled {
                        if !isAuthorized { close(); return }
                        do { try await Task.sleep(for: .seconds(1)) } catch { return }
                    }
                }
                .onChange(of: appStore.session) { _, _ in
                    if !isAuthorized { close() }
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase != .active { close() }
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                    releaseMemory()
                }
                .onDisappear { discard() }
        }
    }

    private var isAuthorized: Bool {
        !isClosing && scenePhase == .active
            && request.sessionID == appStore.session.id
            && appStore.session.mediaAssets.contains(where: { $0.id == request.assetID })
            && request.authorization?.matches(appStore.session) == true
            && GaussianExplorationPolicy.permits(appStore.session)
            && isCurrent()
    }

    private func generate() async {
        // Stopping a generation changes its identity too; only a loading sheet starts a new one.
        guard case .loading = phase else { return }
        let token = generation
        guard isAuthorized else { close(); return }
        do {
            let generated = try await GaussianFrameGenerator.generate(
                request, models: savesMemory ? GaussianModels.bundled.savingMemory : .bundled,
                isAuthorized: { generation == token && isAuthorized },
                onProgress: { nextStage in
                    await MainActor.run {
                        guard generation == token, isAuthorized else { return }
                        phase = .loading(nextStage)
                    }
                }
            )
            guard !Task.isCancelled, generation == token, isAuthorized else { return }
            phase = .ready(generated)
            onPresentationState(.generated)
            AccessibilityNotification.Announcement("Die Perspektivansicht ist bereit.").post()
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, generation == token, isAuthorized else { return }
            let known = error as? GaussianFrameError
            fail(known?.errorDescription
                ?? "Dieses Standbild konnte nicht verarbeitet werden. Kehren Sie zum Video zurück und wählen Sie eine andere Position.",
                 canRetry: known?.canRetry ?? true)
        }
    }

    private func fail(_ message: String, canRetry: Bool) {
        phase = .unavailable(message: message, canRetry: canRetry)
        onPresentationState(.unavailable)
        AccessibilityNotification.Announcement(message).post()
    }

    private func renderingFailed(_ message: String) {
        guard !isClosing else { return }
        guard isAuthorized else { close(); return }
        fail(message, canRetry: true)
    }

    /// Loading the model can cause the warning itself, so the sheet stays and says what happened.
    private func releaseMemory() {
        GaussianFrameGenerator.discardCachedModel()
        if case .unavailable = phase { return }
        guard !isClosing else { return }
        savesMemory = true
        let error = GaussianFrameError.insufficientMemory
        fail(error.localizedDescription, canRetry: error.canRetry)
        generation = UUID()
    }

    private func retry() {
        guard isAuthorized else { close(); return }
        phase = .loading(.waiting)
        generation = UUID()
    }

    private func discard() {
        guard !isClosing else { return }
        isClosing = true
        generation = UUID()
        phase = .loading(.waiting)
        // A later recording needs the memory more than the next exploration needs the model.
        GaussianFrameGenerator.discardCachedModel()
        onPresentationState(.discarded)
    }

    private func close() {
        guard !isClosing else { return }
        discard()
        dismiss()
    }
}

/// Everything the sheet shows, without its lifetime.
struct GaussianExplorationContent: View {
    let phase: GaussianExplorationPhase
    @Binding var settings: GaussianViewSettings
    let onRetry: () -> Void
    let onRenderFailure: (String) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .footnote) private var swatchHeight: CGFloat = 12

    private static let discussionPrompts = [
        "Was ist im Original direkt sichtbar? Beschreiben Sie, ohne Absichten zuzuschreiben.",
        "Welcher Bereich fehlt oder ist verdeckt? Wo zeigt die Perspektive Schraffur?",
        "Was hat sich durch den Blickwechsel nur in der Darstellung verändert? Die aufgenommenen Ereignisse bleiben dieselben.",
        "Was bleibt unsicher? Welche zusätzliche Quelle (Kameraposition, Beobachtung, Gespräch) bräuchten Sie?",
        "Welche Position oder Beobachtungsroutine könnte in einer künftigen Stunde helfen?"
    ]

    var body: some View {
        GeometryReader { viewport in
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xl) {
                    Text("Die Tiefe ist aus einem einzigen Standbild geschätzt, nicht gemessen. Verdeckte Bereiche bleiben unbekannt.")
                        .font(Typeface.body)
                        .foregroundStyle(Ink.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: Space.measure, alignment: .leading)
                    switch phase {
                    case let .loading(stage): loading(stage)
                    case let .unavailable(message, canRetry): unavailable(message, canRetry: canRetry)
                    case let .ready(result): exploration(result, viewport: viewport.size)
                    }
                    background
                }
                .padding(.horizontal, Space.gutterCompact)
                .padding(.vertical, Space.xl)
                .frame(maxWidth: Space.pageMaximum, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
    }

    // MARK: States

    private func loading(_ stage: GaussianGenerationStage) -> some View {
        VStack(spacing: Space.m) {
            ProgressView(stage.title)
                .font(Typeface.callout)
                .multilineTextAlignment(.center)
            caption("Die erste Berechnung kann länger dauern. Sie können jederzeit zum Video zurückkehren.")
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 180)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("reflect.gaussian.loading")
    }

    private func unavailable(_ message: String, canRetry: Bool) -> some View {
        VStack(alignment: .leading, spacing: Space.m) {
            StatusMark("Perspektive nicht verfügbar", kind: .attention, prominent: true)
            Text(message)
                .font(Typeface.body)
                .foregroundStyle(Ink.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if canRetry {
                Button("Erneut versuchen", action: onRetry)
                    .buttonStyle(ActionButtonStyle(kind: .primary))
                    .accessibilityIdentifier("reflect.gaussian.retry")
            }
        }
        .frame(maxWidth: Space.measure, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("reflect.gaussian.unavailable")
    }

    @ViewBuilder
    private func exploration(_ result: GaussianFrameResult, viewport: CGSize) -> some View {
        let isWide = viewport.width >= 760 && !typeSize.isAccessibilitySize
        let heightLimit = max(180, viewport.height * (isWide ? 0.64 : 0.54))
        VStack(alignment: .leading, spacing: Space.l) {
            comparison
            if settings.showsSource {
                Image(result.sourceImage, scale: 1, label: Text("Originalstandbild aus der Aufnahme"))
                    .resizable()
                    .modifier(GaussianImageFrame(aspectRatio: result.aspectRatio, heightLimit: heightLimit))
                    .accessibilityIdentifier("reflect.gaussian.source")
            } else if isWide {
                HStack(alignment: .top, spacing: Space.xl) {
                    perspective(result, heightLimit: heightLimit)
                        .fixedSize(horizontal: false, vertical: true) // the hatched edge would fill the row
                    cameraControls(result.scene)
                        .frame(width: viewport.width * 0.34)
                }
            } else {
                perspective(result, heightLimit: heightLimit)
                cameraControls(result.scene)
                    .padding(.top, Space.s)
            }
            FactRow(
                key: "Zeitpunkt im Video",
                value: reflectionTimecode(Int64(result.actualTime.seconds * 1_000)),
                mono: true
            )
            FactRow(key: "Modell", value: result.model.title, identifier: "reflect.gaussian.model")
        }
    }

    @ViewBuilder private var comparison: some View {
        if typeSize.isAccessibilitySize {
            Toggle("Originalstandbild anzeigen", isOn: $settings.showsSource)
                .toggleStyle(CheckboxStyle())
                .accessibilityIdentifier("reflect.gaussian.comparison")
        } else {
            Picker("Ansicht", selection: $settings.showsSource) {
                Text("Perspektive").tag(false)
                Text("Original").tag(true)
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 360)
            .accessibilityIdentifier("reflect.gaussian.comparison")
        }
    }

    // MARK: Result

    private func perspective(_ result: GaussianFrameResult, heightLimit: CGFloat) -> some View {
        HypothesisBlock {
            GaussianExplorationCanvas(
                result: result, camera: $settings.camera,
                allowsDragging: settings.allowsDragging, marksUncertainty: settings.marksUncertainty,
                onFailure: onRenderFailure
            )
            .modifier(GaussianImageFrame(aspectRatio: result.aspectRatio, heightLimit: heightLimit))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Experimentelle Perspektivansicht aus geschätzter Tiefe")
            .accessibilityValue(settings.camera.positionDE)
            .accessibilityHint("Die folgenden Regler und Tasten ändern die Perspektive.")
            .accessibilityAddTraits(.isImage)
            .accessibilityIdentifier("reflect.gaussian.canvas")
            legend
        }
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            legendRow("Schraffiert: keine Bildinformation. Nicht aufgenommen oder Lücke an einer Tiefenkante.") {
                Hatching(spacing: 4).stroke(GaussianLegend.stripe, lineWidth: 1.5).background(GaussianLegend.base)
            }
            if settings.marksUncertainty {
                legendRow("Bernsteinfarben: Die Fläche ist gedehnt oder liegt an einer Tiefenkante. Die Darstellung ergänzt hier zwischen Bildpunkten.") {
                    GaussianLegend.stretched
                }
            }
            caption(settings.marksUncertainty
                ? "Ohne Markierung: ebenfalls geschätzte Tiefe, kein Beleg für Genauigkeit."
                : "Alle Flächen beruhen auf geschätzter Tiefe.")
            Toggle("Dehnung und Tiefenkanten markieren", isOn: $settings.marksUncertainty)
                .toggleStyle(CheckboxStyle())
                .accessibilityIdentifier("reflect.gaussian.uncertainty")
        }
    }

    private func legendRow(_ text: String, @ViewBuilder swatch: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            swatch()
                .frame(width: swatchHeight * 1.5, height: swatchHeight)
                .clipShape(RoundedRectangle(cornerRadius: 2))
                .accessibilityHidden(true)
            caption(text)
        }
    }

    // MARK: Controls

    private func cameraControls(_ scene: GaussianScene) -> some View {
        VStack(alignment: .leading, spacing: Space.l) {
            heading("Blickpunkt ändern")
            ForEach([GaussianCameraAxis.horizontal, .vertical, .dolly]) { axis in
                GaussianAxisControl(axis: axis, camera: $settings.camera)
            }
            DisclosureGroup("Blickwinkel ändern") {
                VStack(alignment: .leading, spacing: Space.l) {
                    ForEach([GaussianCameraAxis.yaw, .pitch]) { axis in
                        GaussianAxisControl(axis: axis, camera: $settings.camera)
                    }
                }
            }
            .disclosureGroupStyle(DisclosureStyle())
            .accessibilityIdentifier("reflect.gaussian.angles")
            Button("Perspektive zurücksetzen") { settings.camera = GaussianCamera() }
                .buttonStyle(ActionButtonStyle(kind: .secondary))
                .disabled(settings.camera == GaussianCamera())
                .accessibilityIdentifier("reflect.gaussian.reset")
            VStack(alignment: .leading, spacing: Space.xs) {
                Toggle("Perspektive durch Ziehen ändern", isOn: $settings.allowsDragging)
                    .toggleStyle(CheckboxStyle())
                    .accessibilityIdentifier("reflect.gaussian.dragEnabled")
                caption(settings.allowsDragging
                    ? "Ziehen Sie im Bild. Zum Scrollen wischen Sie außerhalb des Bildes."
                    : "Ziehen im Bild ist ausgeschaltet, damit Sie durch die Seite scrollen können.")
            }
            GaussianPositionMap(camera: settings.camera, lens: scene.lens, depthRange: scene.depthRange)
        }
    }

    // MARK: Background

    private var background: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            if case .ready = phase {
                DisclosureGroup("Impulse für die Besprechung") {
                    VStack(alignment: .leading, spacing: Space.s) {
                        ForEach(Array(Self.discussionPrompts.enumerated()), id: \.offset) { index, prompt in
                            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                                Text("\(index + 1).").fixedSize()
                                Text(prompt).fixedSize(horizontal: false, vertical: true)
                            }
                            .accessibilityElement(children: .combine)
                        }
                        caption("Impulse, keine Auswertung. Antworten werden hier nicht gespeichert; Notizen gehören in Ihre eigene Reflexion zur Originalaufnahme.")
                    }
                    .font(Typeface.callout)
                    .foregroundStyle(Ink.secondary)
                }
                .disclosureGroupStyle(DisclosureStyle())
                .accessibilityIdentifier("reflect.gaussian.prompts")
            }
            DisclosureGroup("Was diese Ansicht zeigen kann") {
                Text("Ein KI-Modell schätzt aus dem Standbild die räumliche Tiefe. Daraus entsteht eine unvollständige Darstellung für kleine Perspektivänderungen. SHARP zeichnet dabei auch die sichtbaren Flächen neu; die Aufnahme selbst zeigt nur „Original“. Schraffierte Flächen haben keine Bildinformation: Die Kamera hat dort nichts aufgenommen, oder an einer Tiefenkante öffnet sich eine Lücke. Die Schraffur ist unvollständig: Vor allem neben Umrissen können Flächen sichtbar bleiben, die nicht aufgenommen wurden und die ein Modell ergänzt hat. Auch unmarkierte Flächen beruhen auf geschätzter Tiefe. Geometrie und Größen sind nicht vermessen; die Ansicht zeigt keine zusätzlich aufgenommenen Ereignisse. Eine geometrische Ansicht von einem anderen Ort zeigt nicht, was eine Person dort gesehen oder erlebt hat.")
                    .font(Typeface.callout)
                    .foregroundStyle(Ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .disclosureGroupStyle(DisclosureStyle())
            .accessibilityIdentifier("reflect.gaussian.limitations")
            caption("Nur lokal und vorübergehend. Diese Ansicht wird weder als Medienbeleg gespeichert noch exportiert.")
        }
        .frame(maxWidth: Space.measure, alignment: .leading)
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(Typeface.heading)
            .foregroundStyle(Ink.primary)
            .accessibilityAddTraits(.isHeader)
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(Typeface.caption)
            .foregroundStyle(Ink.tertiary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The whole image at its own ratio, never higher than the limit.
private struct GaussianImageFrame: ViewModifier {
    let aspectRatio: Float
    let heightLimit: CGFloat

    func body(content: Content) -> some View {
        content
            .aspectRatio(CGFloat(aspectRatio), contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: Radius.control))
            .frame(maxWidth: heightLimit * CGFloat(aspectRatio))
    }
}

/// Name, value, slider and two step buttons, so that no change needs a drag or a swipe.
private struct GaussianAxisControl: View {
    let axis: GaussianCameraAxis
    @Binding var camera: GaussianCamera

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                    title.fixedSize()
                    Spacer(minLength: Space.m)
                    value.fixedSize()
                }
                VStack(alignment: .leading, spacing: Space.xxs) {
                    title
                    value
                }
            }
            .accessibilityHidden(true)
            HStack(spacing: Space.m) {
                stepButton("minus", by: -1, direction: axis.negativeDE, suffix: "decrease")
                Slider(value: position, in: -Double(axis.limit)...Double(axis.limit))
                    .frame(minHeight: Space.target)
                    .tint(Ink.human)
                    .accessibilityLabel(axis.titleDE)
                    .accessibilityValue(camera.positionDE(axis))
                    .accessibilityIdentifier("reflect.gaussian.\(axis.rawValue)")
                stepButton("plus", by: 1, direction: axis.positiveDE, suffix: "increase")
            }
        }
    }

    private var title: some View {
        FieldLabel(axis.titleDE)
    }

    private var value: some View {
        Text(camera.positionDE(axis))
            .font(Typeface.callout)
            .monospacedDigit()
            .foregroundStyle(Ink.secondary)
    }

    private var position: Binding<Double> {
        Binding(get: { Double(camera.value(axis)) }, set: { camera = camera.setting(axis, to: Float($0)) })
    }

    private func stepButton(_ symbol: String, by steps: Int, direction: String, suffix: String) -> some View {
        let next = camera.stepping(axis, by: steps)
        return Button { camera = next } label: {
            Image(systemName: symbol)
                .font(Typeface.heading)
                .frame(minWidth: Space.target, minHeight: Space.target)
                .foregroundStyle(next == camera ? Ink.tertiary : Ink.human)
                .overlay {
                    RoundedRectangle(cornerRadius: Radius.control)
                        .strokeBorder(next == camera ? Ink.line : Ink.outline, lineWidth: 1)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(next == camera)
        .accessibilityLabel("\(axis.titleDE): \(direction)")
        .accessibilityValue(camera.positionDE(axis))
        .accessibilityIdentifier("reflect.gaussian.\(axis.rawValue).\(suffix)")
    }
}

/// Must match the colours in GaussianShaders: background hatching and uncertainty tint.
private enum GaussianLegend {
    static let base = Color(red: 0.055, green: 0.065, blue: 0.08)
    static let stripe = Color(red: 0.36, green: 0.38, blue: 0.42)
    static let stretched = Color(red: 1, green: 0.62, blue: 0)
}

private struct GaussianExplorationCanvas: View {
    let result: GaussianFrameResult
    @Binding var camera: GaussianCamera
    let allowsDragging: Bool
    let marksUncertainty: Bool
    let onFailure: (String) -> Void
    @State private var dragStart: GaussianCamera?

    var body: some View {
        GeometryReader { proxy in
            GaussianMetalView(result: result, camera: camera, marksUncertainty: marksUncertainty, onFailure: onFailure)
                .gesture(DragGesture().onChanged { value in
                    if dragStart == nil { dragStart = camera }
                    guard let start = dragStart else { return }
                    camera = GaussianCamera(
                        horizontal: start.horizontal - Float(value.translation.width / max(1, proxy.size.width)) * 0.2,
                        vertical: start.vertical + Float(value.translation.height / max(1, proxy.size.height)) * 0.2,
                        dolly: start.dolly, yawDegrees: start.yawDegrees, pitchDegrees: start.pitchDegrees
                    )
                }.onEnded { _ in dragStart = nil }, including: allowsDragging ? .all : .none)
                .onChange(of: allowsDragging) { _, _ in dragStart = nil }
        }
    }
}

/// Top-down view (x right, z away) of the virtual camera relative to the recording camera, at unexaggerated scale of the assumed display units.
private struct GaussianPositionMap: View {
    let camera: GaussianCamera
    let lens: GaussianLens
    let depthRange: ClosedRange<Float>

    private var frame: GaussianViewFrame { GaussianViewFrame(camera: camera) }
    /// Deep rooms are cut off, because the camera's small moves would not show otherwise.
    private var farthest: Float { min(depthRange.upperBound, GaussianDepthSurface.farthestDepth) }
    private var isCutOff: Bool { farthest < depthRange.upperBound }
    private var zRange: ClosedRange<Float> { -0.15...farthest * 1.07 }

    private var heightText: String {
        let y = frame.position.y
        if abs(y) < 0.0001 { return "Auf der Höhe der Aufnahme." }
        return y > 0 ? "Höher als die Aufnahme." : "Tiefer als die Aufnahme."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text("Position gegenüber der Aufnahme").font(Typeface.heading)
            Canvas { context, size in draw(&context, size: size) }
                .frame(height: 120)
                .frame(maxWidth: .infinity)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Space.l) { key }
                VStack(alignment: .leading, spacing: Space.xs) { key }
            }
            Text("Blick von oben. \(heightText) \(isCutOff ? "Der Raum reicht weiter, als die Karte zeigt. " : "")Der Maßstab ist geschätzt, nicht vermessen.")
                .font(Typeface.caption)
                .foregroundStyle(Ink.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Position gegenüber der Aufnahme")
        .accessibilityValue("\(camera.positionDE). \(heightText) Der Maßstab ist geschätzt, nicht vermessen.")
        .accessibilityIdentifier("reflect.gaussian.positionMap")
    }

    @ViewBuilder private var key: some View {
        keyEntry("Aufnahme") { Circle().fill(Ink.human).frame(width: 8, height: 8) }
        keyEntry("Diese Ansicht") { Circle().strokeBorder(Ink.primary, lineWidth: 2).frame(width: 11, height: 11) }
    }

    private func keyEntry(_ name: String, @ViewBuilder mark: () -> some View) -> some View {
        HStack(spacing: Space.s) {
            mark()
            Text(name).font(Typeface.caption).foregroundStyle(Ink.secondary)
        }
    }

    private func draw(_ context: inout GraphicsContext, size: CGSize) {
        let tanH = lens.tangent.x, zRange = zRange
        let near = depthRange.lowerBound, far = farthest
        let halfWidth = max(far * tanH, 0.25) * 1.05
        let scale = CGFloat(min(Float(size.height) / (zRange.upperBound - zRange.lowerBound),
                                Float(size.width) / (2 * halfWidth)))
        func point(_ x: Float, _ z: Float) -> CGPoint {
            CGPoint(x: size.width / 2 + CGFloat(x) * scale,
                    y: size.height - CGFloat(z - zRange.lowerBound) * scale)
        }
        var area = Path()
        area.move(to: point(-far * tanH, far))
        area.addLine(to: point(-near * tanH, near))
        area.addLine(to: point(near * tanH, near))
        area.addLine(to: point(far * tanH, far))
        // The far side stays open where the room goes on.
        if !isCutOff { area.closeSubpath() }
        context.fill(area, with: .color(Ink.human.opacity(0.18)))
        context.stroke(area, with: .color(Ink.human.opacity(0.5)), lineWidth: 1)

        let origin = point(0, 0)
        context.fill(Path(ellipseIn: CGRect(x: origin.x - 4, y: origin.y - 4, width: 8, height: 8)),
                     with: .color(Ink.human))

        let view = frame
        let center = point(view.position.x, view.position.z)
        var tick = Path()
        tick.move(to: center)
        let length = SIMD2<Float>(view.forward.x, view.forward.z)
        let unit = length / max(simd_length(length), 0.0001)
        tick.addLine(to: CGPoint(x: center.x + CGFloat(unit.x) * 14, y: center.y - CGFloat(unit.y) * 14))
        context.stroke(tick, with: .color(Ink.primary), lineWidth: 2)
        context.stroke(Path(ellipseIn: CGRect(x: center.x - 5, y: center.y - 5, width: 10, height: 10)),
                       with: .color(Ink.primary), lineWidth: 2)
    }
}
