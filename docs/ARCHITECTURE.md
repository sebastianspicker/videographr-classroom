# Architecture

Videographr is a local-first iOS and iPadOS classroom-video alpha. It takes
session and consent metadata, camera, microphone, motion, and local MP4 inputs,
and produces local recordings, durable session metadata, observations, human
reflection notes, and consent-scoped metadata exports. There is no backend,
account system, synchronization, or media upload path.

This document is the source of truth for component ownership, dependency
direction, and the runtime flows that maintainers must preserve.

## System context

```mermaid
flowchart LR
    Operator["Local operator"] --> App["Videographr iOS app"]
    Sensors["Camera, microphone, motion"] --> App
    Import["Operator-selected local MP4"] --> App
    App --> Store["Protected app-container storage"]
    App --> Share["iOS share sheet"]
    Share --> Destination["Operator-selected external destination"]
    Demo["Independent static synthetic demo"]
```

The native app is the only product runtime. The static demo is an independent
walkthrough with synthetic in-memory state. The system share sheet is the only
implemented path that can move app-created data outside the app container, and the
app does not control what the selected provider does next.

## SwiftPM boundaries

| Target | Responsibility | Dependencies |
| --- | --- | --- |
| `GuidanceEngine` | Pure direct observability: frame, CV, orientation, motion, audio level metering, availability, filming-tip prioritisation, and evidence-safe wording | None |
| `SessionCore` | Durable session model and persisted formats. `Domain`: value types, consent, transitions, codecs (`SessionCoding`), runtime facts copied into take manifests. `Application`: readiness, recording admission, the recording state machine. `Persistence`: `SessionStore`, journals, reconciliation, study-package writing, leases and directory checks (`StudyPackageWriter`, `StudyPackageDirectory`) | `GuidanceEngine` |
| `ExperimentalResearch` | Explicitly unvalidated scene, coding, and rule-hypothesis algorithms, the live `ExperimentalAnalysisSession`, research-report adapters, and Gaussian geometry | `GuidanceEngine`, `SessionCore` |
| `LearnContent` | Independent German method, technology, and external-device catalogue | None |

```mermaid
flowchart BT
    App["iOS app target"] --> Guidance["GuidanceEngine"]
    App --> Session["SessionCore"]
    App --> Research["ExperimentalResearch"]
    App --> Learn["LearnContent"]
    Session --> Guidance
    Research --> Guidance
    Research --> Session
```

Dependencies point from durable and experimental consumers toward the direct
observability boundary, never back into them. `GuidanceEngine` may describe only
what is directly observed or unavailable. `ExperimentalResearch` may derive
research hypotheses, but that output is not a validated measure and must not
control readiness, consent, or export authority. Its optional reflection aids stay
labeled and separate from human-authored notes.

`SessionCore` depends on `GuidanceEngine` only because readiness combines direct
signals with session authorization. Research DTOs such as `ResearchCodingSnapshot`
and `TeachingSituationID` live in `SessionCore` because they are part of the
persisted `session.json` and `coding-snapshots.jsonl` formats; the algorithms that
produce them stay in `ExperimentalResearch`. The `Domain`, `Application`, and
`Persistence` folders share one module; `scripts/verify_architecture.py` keeps
filesystem access out of `Domain`.

Two deliberate residuals remain. `CodingSegmentTimeline.observe` is replayed
whenever `SessionStore` merges the coding journal, so changing that segmentation
changes derived data in `session.json`. The capture Vision bridge also runs
`ClassroomLayoutAnalyzer` in every mode. Only `ExperimentalResearch` reads the
resulting layout geometry, so it never reaches readiness, consent, or export.

## iOS app boundaries

`UnterrichtsvideographieApp` is the composition root. It creates one durable
`AppStore`, one transient `LiveStore(appStore:)` and one `InterfaceState`, then
injects them into the SwiftUI shell. All three outlive the access gate, so locking the
app loses neither the open area nor typed text. `AppStore` begins in an explicit loading state while its
persistence actor reconciles artifacts and loads the saved session. The shell
shows recovery progress or a retryable error before exposing session workflows, so
placeholder state cannot be saved while recovery is incomplete.

| Area | Responsibility |
| --- | --- |
| `Application/AppStore*` | Active session, reconciliation, autosave, local persistence, recording preparation and attachment, import, deletion, and export workflow. The only writer of the active session |
| `Application/InterfaceState` | What the operator has open or has typed but not saved: area, forms, note drafts, playback position |
| `Application/OperatorAccess`, `PrivacyShield` | Device-owner authentication, and the window that covers content and open sheets while the app is inactive |
| `Application/MediaInspector`, `BuildProvenanceFactory` | Media inspection and the single composition of persisted algorithm versions |
| `Capture/LiveStore*` | Main-actor transient preview, authorization, runtime status, published guidance and experimental output, and typed capture-event reduction |
| `Capture/CaptureSessionController*`, `FrameSampler`, `MotionService`, `Vision*` | AVFoundation session, device queues, callbacks, recording artifact lifecycle, Vision bridge, and motion integration |
| `Capture/SpokenAudioCheck/` | The spoken audio playback check: recorder, player, and protected temporary file |
| `Live/`, `Setup/`, `Learn/`, `Info/`, `Design/` | Feature-specific SwiftUI and presentation only |
| `Reflect/` | Reflection and export views, playback, and the optional perspective view with frame extraction, Core ML and Metal |

`AppStore.session` is read-only outside `AppStore`. Views and tests change it
through `edit(_:)` (which marks the draft dirty), `binding(_:)`, or intent methods;
loads and persisted results use `replaceSession(_:)`. Domain rules for those edits,
such as consent replacement and the experimental-mode transition, are `CaptureSession`
methods in `SessionCore`, and recording admission is `RecordingAdmission`. While a take
is open, consent and mode cannot be edited, but a withdrawal is always possible. App code
outside `Application/` reaches persistence only through `AppStore`; the capture
controller receives a `RecordingArtifactSecuring` handle for securing or discarding
staged media.

`CaptureSessionController` never mutates view state. It emits two value-event
lanes to `LiveStore`:

- Runtime events are generation-scoped and may be coalesced: lifecycle,
  negotiated format, capacity, frame analysis, and audio samples. A generation
  check rejects samples from an inactive capture run.
- Transaction events are ordered and carry a `RecordingTransaction`: begin,
  finalizing, unexpected end, finish, rollback, stop request, and failure. Identity checks and
  durable attachment keep late callbacks from changing a later recording.

The lanes differ because preview data is replaceable, while a recording lifecycle
fact changes durable artifact ownership and must be processed in order.

## Principal runtime flows

How does live sensor data reach the screen and the session store?

```mermaid
flowchart LR
    subgraph frameworks [Apple frameworks]
        av["AVCaptureSession"]
        motion["MotionService"]
    end
    controller["CaptureSessionController"]
    live["LiveStore"]
    guidance["GuidanceEngine"]
    research["ExperimentalResearch"]
    ui["LiveGuidanceView"]
    app["AppStore"]
    av -->|"video and audio buffers"| controller
    controller -.->|"runtime events"| live
    controller -.->|"transaction events"| live
    motion -.->|"device motion"| live
    live -->|"evaluate"| guidance
    live -->|"only when authorized"| research
    live -->|"@Published state"| ui
    live -->|"observations, finished takes"| app
    classDef focus fill:#fde68a,stroke:#b45309,color:#1f2937
    class live focus
```

`CaptureSessionController` owns the AVFoundation queues and never touches view
state; it only emits the two event lanes described above. `LiveStore` is the
main-actor hub: it runs `GuidanceEngine` (and `ExperimentalResearch` only when the
session authorizes it), publishes the result to `LiveGuidanceView`, and hands
anything durable to `AppStore`. `AppStore` is the only writer of the session.

Where in the code:
[CaptureSessionController.swift](../App/Unterrichtsvideographie/Capture/CaptureSessionController.swift),
[LiveStore.swift](../App/Unterrichtsvideographie/Capture/LiveStore.swift),
[LiveStore+RecordingEvents.swift](../App/Unterrichtsvideographie/Capture/LiveStore+RecordingEvents.swift),
[LiveStore+Guidance.swift](../App/Unterrichtsvideographie/Capture/LiveStore+Guidance.swift),
[MotionService.swift](../App/Unterrichtsvideographie/Capture/MotionService.swift).

### Journey: record a take

What happens between tapping "Aufnahme starten" and the take appearing in
Reflexion?

```mermaid
sequenceDiagram
    autonumber
    actor op as Operator
    participant ui as LiveGuidanceView
    participant live as LiveStore
    participant app as AppStore
    participant store as SessionStore
    participant cap as CaptureSessionController
    op->>ui: Tap record
    ui->>live: beginRecording(readiness, override)
    live->>app: prepareSessionForRecording
    app->>app: RecordingAdmission.evaluate
    app->>store: mutateSession (RecordingStateMachine.prepare)
    store-->>app: prepared take manifest
    app-->>live: PreparedRecording (url, stagedURL)
    live->>cap: startRecording(request)
    cap->>cap: movieOutput.startRecording(to: stagedURL)
    op->>ui: Tap stop
    ui->>live: stopRecording()
    cap->>cap: secure and promote staged movie
    cap--)live: recordingFinished(transaction, url)
    live->>app: attachRecording(transaction, url)
    app->>app: MediaInspector.inspect (duration, SHA-256)
    app->>store: mutateSession (RecordingStateMachine.finalized)
    app-->>live: .attached / .refused / .kept
```

Steps 3–6 freeze consent, transaction, destination and provenance in
`session.json` before AVFoundation starts, so a crash at any later point leaves
a known, recoverable take. Step 13 is the transaction lane: it is matched by
`RecordingTransaction` identity, so a late callback cannot attach to a newer take.
In step 16 the frozen authorization is checked again; in step 17 `.refused` rolls
the promoted file back, `.kept` leaves it unverified for Reflexion to resolve. If the
device is locked at that moment, the attachment waits and is tried once per unlock. In
Simulator, step 2 stops at `rejectSimulatorRecordingAttempt()`.

Where in the code:
[LiveGuidanceView+Chrome.swift](../App/Unterrichtsvideographie/Live/LiveGuidanceView+Chrome.swift) (`recordBlock`),
[LiveStore+LiveControl.swift](../App/Unterrichtsvideographie/Capture/LiveStore+LiveControl.swift) (`beginRecording`, `stopRecording`),
[AppStore+Recording.swift](../App/Unterrichtsvideographie/Application/AppStore+Recording.swift) (`prepareSessionForRecording`),
[CaptureSessionController+Recording.swift](../App/Unterrichtsvideographie/Capture/CaptureSessionController+Recording.swift) (`finalizeSuccessfulRecording`),
[AppStore+RecordingAttachment.swift](../App/Unterrichtsvideographie/Application/AppStore+RecordingAttachment.swift) (`attachRecording`),
[RecordingAdmission.swift](../Sources/SessionCore/Application/RecordingAdmission.swift),
[RecordingStateMachine.swift](../Sources/SessionCore/Application/RecordingStateMachine.swift).

### Journey: export a study package

What happens when the operator taps "Metadatenpaket weitergeben"?

```mermaid
sequenceDiagram
    autonumber
    actor op as Operator
    participant ui as ReflectView
    participant app as AppStore
    participant store as SessionStore
    participant writer as StudyPackageWriter
    participant share as iOS share sheet
    op->>ui: Tap export
    ui->>app: prepareExportForSharing()
    app->>store: load(session)
    app->>app: check required consent scopes
    app->>writer: build(session, exportID)
    writer-->>app: .videographrstudy URL
    app->>writer: validatedManifest(at:)
    app->>store: mutateSession (append attempted ExportEvent)
    app-->>ui: PreparedExport
    ui->>share: UIActivityViewController
    share-->>ui: completed / cancelled
    ui->>app: recordExportOutcome
```

The package is written to a temporary `VideographrExports` folder and checked
against its own manifest (step 7) before anything is recorded. Step 8 re-checks
that consent and the export projection did not change meanwhile, and writes the
attempt before the share sheet opens (step 10), so an attempted disclosure is
always on record. Step 12 records the outcome, but a "completed" share is not
proof of delivery.

Where in the code:
[ReflectView+Export.swift](../App/Unterrichtsvideographie/Reflect/ReflectView+Export.swift),
[AppStore+Export.swift](../App/Unterrichtsvideographie/Application/AppStore+Export.swift) (`prepareExportForSharing`, `recordExportOutcome`),
[StudyPackageWriter.swift](../Sources/SessionCore/Persistence/StudyPackageWriter.swift) (`build`, `validatedManifest`).

### Recording details

For a recording, `AppStore` freezes the applicable authorization, transaction,
asset, destination, and provenance before AVFoundation starts. Finalized media is
inspected and attached only to the matching transaction and session. Stale or
already-terminal transitions are no-ops. Startup reconciliation keeps explicit
incomplete or unknown outcomes instead of silently reporting success.

No capture is in
flight at startup, so a staged take of an unresolved transaction is treated as
interrupted and stays in place as `completionUnknown`. Reflexion offers to attach it,
after a consent recheck and media inspection, through the ordinary finalization
path, or to discard it. Consent is judged by the end of the take, which follows from its
start and the media length (`CaptureSession.verdict`): if only the end date passed since,
the take is kept and the operator decides; if consent was withdrawn, a take still being
saved is refused and deleted, and withdrawing deletes an interrupted one. A failed attachment returns the media to staging. Staging
whose session is gone, or whose take is finalized or failed, is removed; staging
with unreadable session metadata is left in place and reported. A file under the session's
recording name is removed if the session has no media and all its takes failed.

A damaged session file, and a video whose session is gone, stay until the operator deletes
them in the session list. `SessionStoreUnreadableItems` judges all files in one pass. A file
that only cannot be read right now, or that a newer app version wrote, is never offered,
and no video counts as ownerless while such a file exists.

Committed
imported assets are recognized from their owning session metadata, so recording
reconciliation does not mistake them for session-named capture files.

The recorded image and the analysed frames share one rotation angle, taken from
gravity. It is frozen from the start request to the end of a take. The first cause that
ends a take is kept, shown, and written into its observations.

Direct guidance and experimental windows update on separate paths. Motion updates
refresh technical guidance at a maximum routine rate of 5 Hz, with an immediate
refresh when critical orientation or motion boundaries change. `GuidanceStabilizer`
holds displayed hints for a short time; the decision to start a take and the stored
observations use the raw result. Only a newly
accepted Vision analysis advances the scene and coding windows. Experimental
evaluation can consume the already computed direct result instead of evaluating it
a second time. The `frame-windows-v3` provenance suffix identifies the changed
temporal sampling: Vision rests for a fixed interval after each run, and longer
during a take in the standard mode.

Vision requests are reused on the video queue, and fallback results include only
requests in the successful set. Cached CV never advances research windows and
becomes unavailable once it ages out. Luminance scratch buffers are reused.

Audio
is metered for every buffer, and peak, maximum per-buffer clipping fraction, and
dropout evidence are published at up to 10 Hz. Route state updates on route
changes, and audio-buffer storage grows only as needed.

Readiness consumes direct `GuidanceEngine` output, audio readiness, and durable
session authorization. Experimental processing is gated separately and is not a
readiness input. During an authorized experimental recording, labeled snapshots
may be appended to the bounded research journal.

## Storage, authorization, and export

`SessionStore` defaults to the app container's Application Support location at
`Unterrichtsvideographie/Sessions`. It persists session JSON, media references,
and bounded observation and coding journals locally. `AppStore` reconciles known
artifacts at startup and performs persistence away from the main actor.

What is stored where on the device?

| Location | Contents | Written by |
| --- | --- | --- |
| `Sessions/<session-id>.json` | Session context, consent grants, media assets, take manifests, annotations, export events | `SessionStore` via `AppStore` |
| `Sessions/Observations/<session-id>.jsonl` | Append-only capture-observation journal | `SessionStore` (journals) |
| `Sessions/CodingSnapshots/<session-id>.jsonl` | Append-only experimental coding journal | `SessionStore` (journals) |
| `Sessions/Recordings/` | Recorded and imported video, staging files, import markers. Recordings carry the suffix `.mp4` but are QuickTime files, the only format `AVCaptureMovieFileOutput` writes | `SessionStore`, `CaptureSessionController` |
| `tmp/VideographrExports/` | Leased `.videographrstudy` packages awaiting a share result | `StudyPackageWriter` |

Where in the code:
[SessionStore.swift](../Sources/SessionCore/Persistence/SessionStore.swift),
[SessionStoreCoreOperations.swift](../Sources/SessionCore/Persistence/SessionStoreCoreOperations.swift) (file names),
[SessionStoreJournals.swift](../Sources/SessionCore/Persistence/SessionStoreJournals.swift),
[SessionStoreImportAndRecovery.swift](../Sources/SessionCore/Persistence/SessionStoreImportAndRecovery.swift),
[StudyPackageWriter.swift](../Sources/SessionCore/Persistence/StudyPackageWriter.swift).

Session files have a format version (`SessionSchema`, now 3). Older files are brought up to
date when they are read and stored in the current form with the next save; newer ones are
refused and left unchanged. Since version 3, `startedAt` and `endedAt` of a take are the
times of the recording, whenever it was finalized. Takes finalized earlier keep their
stored times. Coding segments are stored without their snapshots, which the journal holds,
and a segment too short to count leaves no gap.

Ordinary autosaves upsert the affected session summary and retain media-lookup
results, including missing files, until the media signature changes. Session and
save identities prevent late completions from replacing a newer draft, and a
superseded autosave schedules a fresh save when the active draft still needs
persistence. Repeated export-package invalidations are coalesced while active
share leases are retained.

Imports pin a non-symlink regular-file descriptor and reserve transaction-owned
staging under the store queue. Bulk copying runs outside the shared persistence
lane, while promotion and rollback stay serialized. Active reservations are
excluded from recovery cleanup, and a cancelled or failed inspection rolls back
the uncommitted copy without deleting the import source.

Observation writes revalidate collection consent from session metadata inside the
same serialized operation as the journal append. They do not hydrate prior
observation or coding history just to authorize a new row.

Evidence-safe mode is the default. Experimental mode requires usable, persisted
protocol metadata and adds research-processing consent to the relevant durable
authorization checks. Experimental output stays explicitly labeled and cannot
authorize capture or sharing.

The exported UTI is `de.videographr.study` with extension `.videographrstudy`.
Every package is metadata-only and contains `manifest.json`, `session.json`,
`annotations.jsonl`, `observations.jsonl`, and `coding-snapshots.jsonl`. The
manifest requires exactly the four non-manifest content files, their SHA-256
digests, session identity, scopes, mode, and provenance. Its own version is 4. A package of
the evidence-safe mode names no research protocol; that a take was made in the experimental
mode stays visible in its record. Recorded and imported video
files remain outside the package. Temporary packages are leased while a share
result is pending, and the durable export outcome stays in local session state.

The package is metadata-only, not anonymous. Depending on the session and the
authorized scopes, its metadata can include context, pseudonyms, consent and media
metadata, free text, annotations, observations, experimental snapshots, and
provenance. The app records an attempted share before presenting the system share
sheet, but a share result is not proof of delivery and cannot revoke a copy an
external provider retains.

An expiry is chosen as a day and lasts until 23:59:59 of that day. Consent documented
earlier keeps its stored time until it is documented again.

Retention values are durable policy metadata. No scheduled job deletes an expired
session. Session deletion removes the validated copy the app owns; it does not
remove an operator's import source or an already shared copy.

The app target bundle identifier is `de.videographie.Unterrichtsvideographie`. The
public display name is Videographr, while `Unterrichtsvideographie` remains the
package, target, and scheme identifier.

## Interface

The timeline is the common idea of the interface: a lesson is a stretch of time with
marked moments. In and out points, the rail and the V marker appear in the logo, in the
planned and elapsed time of a take, and in the notes under the video. Color names the
origin of information: blue for what a person did, neutral for measurements, amber with
hatching for unvalidated hypotheses. Red marks a running recording and nothing else.
Colors, type, spacing and shared parts live in `Design/`; views define none of their own.

Sitzung, Aufnahme and Reflexion are the three steps. Referenz and Info are secondary and
stay reachable from every step. Regular width shows the areas at the top, compact width at
the bottom, and accessibility text sizes turn the bar into a menu. Aufnahme is always
dark and uses the whole window. While a take starts or runs, the other areas are locked,
because leaving would end it. On a phone the area bar makes room for the keyboard.

Decisions the views show are pure functions in `SessionCore/Application` with tests:
`SetupChecklist` and the forms (what is missing), `CaptureStartGate` (why a take cannot
start and what helps), `CaptureScreenLayout` (time and stop button stay in view on every
window), `CaptureSignals`, `CaptureEnding` and `CaptureResourceWarning`,
`AnnotationSelection` and `DraftSelections` (the range each note will get),
`ReflectionTimeline` (where notes sit and which one a tap means) and `StudySharingReview`
(what a package contains).

Reflexion validates media availability whenever the session or asset list changes. A newly
attached first asset configures playback while the view remains open. Player time
observation updates only the playback controls, the playhead and the displayed position.
Notes appear in one lane per question. Every action on the timeline also exists as a
button or field, for VoiceOver and the keyboard.

A note has text, an author pseudonym, and a bounded interval. Saving checks the current
local-reflection authority and the known media duration, and reports a result only after
persistence succeeds for the same selected session and asset. Text that is being typed is
stored with the session, so it survives the end of the app. Editing keeps a note's
identifier; deleting can be undone. The export page is a separate destination. It lists
what leaves the device, names missing scopes, and shows the recorded outcome of earlier
attempts; a completed share does not imply delivery.

`ScreenRenderingTests` hosts every area with an isolated persisted lesson and a synthetic
test-pattern video, on tablet and phone, in light and dark, and at an accessibility text
size. A screen that stays empty or looks like another one fails; the attached images are
for review. The tests do not bypass authentication in production and are not a
physical-device capture test.

## Perspective exploration

Paused-frame perspective exploration is an optional experimental reflection aid.
Its pure Gaussian geometry and permission policy live in `ExperimentalResearch`;
frame extraction, local Core ML inference, Metal rendering and transient view
state live in `Reflect/`. A single native generation slot bounds concurrent model
allocations, and publication revalidates session, asset, paused time and consent.
Up to two models are optionally prepared by a developer and bundled offline; the app
prefers SHARP where system and memory allow it and otherwise uses the depth model. It has
no model download or upload path. The renderer hatches what the recording camera could not
see, judged by estimated depth. Scenes remain in memory and do not
enter annotations, readiness, persistence or study exports. See
[Gaussian perspective](GAUSSIAN_SPLATS.md) for setup, assumptions and limits.

## Maintainer invariants

- Keep `GuidanceEngine` free of experimental imports and pedagogical inference.
- Keep `ExperimentalResearch` opt-in, protocol-gated, and non-authoritative.
- Preserve frozen scoped-consent checks, transaction identity, and recovery of
  interrupted recording, deletion, import, and export operations.
- Keep capture objects and their queues at the `Capture` boundary, and keep
  views free of persistence callbacks.
- Keep `AppStore` the only writer of the active session, and put pure decision
  logic in a package target where hardware-free package tests can reach it.
- Treat persisted strings (enum raw values, blocker ids, measurement keys,
  algorithm versions, file and directory names) as formats. Persisted consent-scope
  sets encode in canonical order so identical sessions produce identical bytes.
- Keep local media out of exports, and keep all sensitive artifacts out of the
  repository.

## Build and deployment boundaries

SwiftPM builds the four libraries independently of the Xcode app. Their unit and
persisted-format contract suites are maintained outside this public repository,
so the public automated tests are the app-unit target described below. The
Xcode target links those local package products and owns all Apple-framework
integration. The shared scheme contains one host-bound app-unit target and no UI
test target.

Dependabot pull requests and manual CI runs execute the repository release gate on
macOS. A separate, manually dispatched Pages workflow verifies
and uploads `docs/demo/` as a static artifact. This repository contains no binary
deployment, signing, TestFlight, App Store, backend, migration, or
service-operations path. See [the source release procedure](../RELEASING.md).

What does the release gate run, and what leaves the repository?

```mermaid
flowchart LR
    trigger["Dependabot PR or<br/>manual dispatch"] --> gate["verify_release.sh"]
    gate --> py["Python checks and tests:<br/>architecture, hygiene, demo"]
    py --> swiftpm["swift build -c release<br/>and contract tests"]
    swiftpm --> tests["App unit tests<br/>(iPhone Simulator)"]
    tests --> analyze["Xcode Release analysis<br/>and app build"]
    pages["Pages: manual dispatch"] --> demo["verify_demo.py"]
    demo -->|"upload docs/demo"| site["GitHub Pages demo"]
```

Every step in the top chain is one block of `verify_release.sh`; any failure stops
the gate. No step produces a signed app: the only published artifact is the
static demo on the lower chain. Source prereleases are created by hand per
`RELEASING.md`.

Where in the code:
[verify_release.sh](../scripts/verify_release.sh),
[ci.yml](../.github/workflows/ci.yml),
[pages.yml](../.github/workflows/pages.yml),
[verify_architecture.py](../scripts/verify_architecture.py),
[verify_public_hygiene.py](../scripts/verify_public_hygiene.py).

## Extension points and non-goals

- Add direct observable capture transformations to `GuidanceEngine`.
- Add durable types and pure session rules to `SessionCore/Domain`, decision
  workflows to `SessionCore/Application`, and storage behavior to
  `SessionCore/Persistence`.
- Add unvalidated rule hypotheses only to `ExperimentalResearch`.
- Add catalogue entries to `LearnContent` and keep that target independent.
- Add Apple capture objects and callback queues under `Capture/`, durable app
  orchestration under `Application/`, and presentation under the feature folder.

The implemented system is not a video editor, multi-camera coordinator, account or
role system, cloud store, remote administration service, portal uploader, or
validated pedagogical measurement system.

## Verification limits

Hardware-free Xcode app-unit tests cover
fresh-frame readiness, stale-generation filtering, FIFO recording transactions,
idempotent stop emission, autosave ordering, import rollback, and coalesced package
invalidation. `scripts/verify_public_hygiene.py` checks candidate structure, file
types, text policy, and local links; it cannot prove that allowed source, free
text, or images contain no secret or personal data. [RELEASING.md](../RELEASING.md)
lists every gate step.

There is no dedicated UI-test target or screenshot-baseline harness. App-unit tests
also cover consent loss, interruption, backgrounding, locking and recovery of a take,
and host the reflection view to check first-attachment playback routing. Their
diagnostic images contain synthetic data only. Simulator builds apply the requested
file-protection class but skip its unsupported attribute read-back; physical iOS
builds require an exact protection-class match. Backup exclusion is verified in
both environments. No local check establishes physical-device capture, microphone
routes, interruptions, file protection, thermal or storage behavior, long takes,
human-rater validity, or educational effectiveness.

## Code map

Read in this order to follow a take from app launch to export.

| Path | Responsibility |
| --- | --- |
| [UnterrichtsvideographieApp.swift](../App/Unterrichtsvideographie/UnterrichtsvideographieApp.swift) | Composition root, device-owner authentication, creates `AppStore` and `LiveStore` |
| [RootTabView.swift](../App/Unterrichtsvideographie/RootTabView.swift) | Shell with the areas Sitzung, Aufnahme, Reflexion, Referenz and Info |
| [Application/AppStore.swift](../App/Unterrichtsvideographie/Application/AppStore.swift) | Active session, bootstrap and reconciliation; extensions cover recording, media, export |
| [Capture/LiveStore.swift](../App/Unterrichtsvideographie/Capture/LiveStore.swift) | Transient live state, capture event reduction, guidance publishing |
| [Capture/CaptureSessionController.swift](../App/Unterrichtsvideographie/Capture/CaptureSessionController.swift) | AVFoundation session, recording file lifecycle |
| [Sources/GuidanceEngine/](../Sources/GuidanceEngine/) | Pure direct-observation logic (framing, light, motion, audio) |
| [Sources/SessionCore/Domain/](../Sources/SessionCore/Domain/) | Persisted value types, consent, codecs |
| [Sources/SessionCore/Application/](../Sources/SessionCore/Application/) | Readiness, `RecordingAdmission`, `RecordingStateMachine` |
| [Sources/SessionCore/Persistence/](../Sources/SessionCore/Persistence/) | `SessionStore`, journals, recovery, `StudyPackageWriter` |
| [Sources/ExperimentalResearch/](../Sources/ExperimentalResearch/) | Opt-in, unvalidated scene and coding hypotheses, Gaussian geometry |
| [Sources/LearnContent/](../Sources/LearnContent/) | German reference catalogue |
| [Live/](../App/Unterrichtsvideographie/Live/), [Setup/](../App/Unterrichtsvideographie/Setup/), [Reflect/](../App/Unterrichtsvideographie/Reflect/) | SwiftUI feature views |
| [scripts/verify_release.sh](../scripts/verify_release.sh) | Local and CI release gate |
