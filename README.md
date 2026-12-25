<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/brand/logo-dark.svg">
  <img src="docs/brand/logo-light.svg" alt="Videographr" height="56">
</picture>

# Videographr

> **Archived research project.** This repository is no longer maintained and is provided "as is", without warranty or support. It was part of a research project on recording and reflecting on classroom video in teacher education, with explicit consent scopes and evidence boundaries. Alternatives: [Swivl](https://www.swivl.com/), [ELAN](https://archive.mpi.nl/tla/elan), [Transana](https://www.transana.com/). See [Alternatives](#alternatives).

Videographr is a local-first iOS and iPadOS app for preparing, recording, and
reviewing classroom video. It records session context and scoped consent, captures
one continuous local take, stores time-linked reflection notes, and exports a
consent-scoped study package.

> _Claude was used to polish and proof-read the code and documentation of this repository._

<details>
<summary>Status and limitations</summary>

**Project status: archived research project.** It was part of a research project
on recording and reflecting on classroom video in teacher education, with explicit consent
scopes and evidence boundaries. It is no longer maintained and is provided "as is". Review
and test it before reuse; you are responsible for adapting it to your needs. Developed
independently alongside my main professional work. Physical-device capture and protection
behavior were not validated; no signed app exists.

**Disclaimer for recording and interpretation.** The software does not grant
recording consent or institutional approval, establish legal compliance, or validate teaching
quality and learning outcomes. You are responsible for participant
permissions, research protocols and sensitive recordings. Test with
appropriate material and review the documented limitations before use.

</details>

This repository contains the source for `v0.1.0-alpha.1`. It does not include a
signed application, TestFlight build, App Store package, backend, or cloud service.

Explore the [static interactive demo](https://sebastianspicker.github.io/videographr-classroom/)
with synthetic fixture data. It shows the steps Sitzung, Aufnahme and Reflexion but
does not access a camera or microphone, read files, persist data, or create exports.

The study package contains metadata and reflection notes. The recorded or imported
video remains separate:

```mermaid
flowchart LR
  Plan[Plan purpose and consent] --> Capture[Record a local take]
  Capture --> Reflect[Add time-linked reflection notes]
  Reflect --> Export[Export a metadata-only study package]
```

## Purpose and scope

The app supports a capture-to-review workflow for educational research and teacher
education. It reports direct technical observations about capture conditions. It
does not rate teaching, infer learning outcomes, or validate pedagogical constructs.

The source is intended for contributors and methods evaluators using synthetic
material or recordings of consenting adults under an applicable protocol. The
repository does not authorize the collection of classroom or minor data.

## Current capabilities

- Create and manage local sessions with purpose, context, planned duration,
  operating mode, retention information, and versioned consent grants.
- Record one continuous local take with camera, microphone, motion, and resource
  status supplied by Apple frameworks.
- Report direct observations for framing, stability, light, visual availability,
  and basic audio signals, including missing and unavailable states.
- Require device-owner authentication before showing local app content.
- Attach reflection notes to time points or time ranges in local media, and see
  them on a timeline under the video.
- Import local media through a bounded copy operation.
- Export a metadata-only `.videographrstudy` package with declared file
  membership, SHA-256 digests, and provenance.
- Browse a German-language reference catalogue for recording methods, technology,
  and external devices.

Evidence-safe mode is the default; the app calls it "Standardmodus". Experimental mode
stores separately labeled, rule-based hypotheses only when protocol metadata is present.
Those hypotheses do not determine recording readiness, consent, export authority, or
reflection content.

If a developer bundles a local model, experimental mode can also show one paused
frame of a video from slightly different angles. The depth is estimated from a
single image and not measured. Two models are supported; SHARP, which gave the better views in most tests, is
licensed for non-commercial research only; passing on a build with it has conditions.
See [Gaussian perspective](docs/GAUSSIAN_SPLATS.md#sharp).

## Limitations

- Simulator runs have no camera, mark missing signals as unavailable, and reject
  recording attempts.
- Camera and microphone capture, audio routes, interruptions, background behavior,
  file protection while locked, storage pressure, thermal behavior, and long takes
  still require physical-device validation.
- The app supports one local operator. It has no accounts, roles, remote
  administration, synchronization, portal upload, or multi-camera workflow.
- If the app is terminated during a take, the partial file is kept unverified. In
  Reflexion the operator can check and attach it, or discard it. Whether such files
  are playable has not been validated on devices.
- The app does not edit recorded media.
- Study-package export does not include the recorded or imported video. The app
  currently has no separate video-export operation.
- Experimental output has no human-rater or psychometric validation.
- No educational-effectiveness study has been completed.
- Stored schemas and interfaces are not stable.

## Requirements

- macOS 14 or newer for the Swift package
- Xcode with an iOS 17 or newer SDK for the app build
- Swift 5.9 or newer
- Python 3.10 or newer for repository hygiene checks
- ShellCheck for optional shell-script linting

The project has no third-party Swift package dependencies.

## Installation

Obtain a source checkout, change to its root directory, and open the Xcode
project:

```bash
cd videographr-classroom
open App/Unterrichtsvideographie.xcodeproj
```

Select the `Unterrichtsvideographie` scheme and an iOS 17 or newer Simulator,
then build and run. The installed app name is Videographr.

The app opens behind device-owner authentication. A new Simulator has no
passcode, so before launching choose Features > Face ID > Enrolled in the
Simulator menu (Touch ID on device types without Face ID). When the prompt
appears, choose Features > Face ID > Matching Face.

For a physical device, configure a development team and signing identity in Xcode.
Physical-device operation is outside the validated Simulator path documented here.

The Swift package libraries can be built without opening Xcode:

```bash
swift build --disable-sandbox
```

## Configuration

The app has no environment file, API key, service credential, or server endpoint.
User-entered configuration is stored with each local session.

| Area | Stored values |
|---|---|
| Session context | Title, purpose, subject, lesson goal, planned duration, and teaching situation |
| Operating mode | Evidence-safe ("Standardmodus") or protocol-gated experimental research |
| Consent | Grant identifier, version, participant-group pseudonym, scopes, effective time, optional expiry, withdrawal, and retention |
| Capture | Operator pseudonym, readiness decision, override reason when applicable, runtime status, and take lifecycle |
| Export | Authorized content scopes, package membership, digests, provenance, and share-attempt state |

## Usage

The interface is German. Its areas are named in quotes.

1. Open "Sitzung" and create or select a session.
2. Enter the session context and document the required consent scopes.
3. Open "Aufnahme" and review the reported capture conditions.
4. Complete the spoken-audio check ("Sprechprobe").
5. Record one take on a physical device. A session holds one own recording; the other
   areas stay locked while it runs. Or import a regular MP4 up to 20 GiB in "Reflexion".
6. Open "Reflexion" and add notes to moments or ranges on the timeline.
7. Export a metadata-only study package ("Metadatenpaket") when the required consent
   scopes are active. The package does not contain the video.

"Referenz" contains the German-language reference catalogue. "Info" describes the
implemented evidence boundary and platform behavior.

## Repository structure

| Path | Contents |
|---|---|
| `App/Unterrichtsvideographie/` | SwiftUI app, lifecycle, Apple-framework adapters, resources, and property list |
| `App/Unterrichtsvideographie.xcodeproj/` | iOS app project configuration |
| `App/UnterrichtsvideographieAppTests/` | App unit tests that need no capture hardware |
| `ContractTests/` | Public tests of stored format, consent and package content |
| `Sources/GuidanceEngine/` | Pure capture-observation and evidence-boundary logic |
| `Sources/SessionCore/` | Session, consent, persistence, recording, reflection, import, and export domain logic |
| `Sources/ExperimentalResearch/` | Opt-in, unvalidated hypotheses and perspective geometry |
| `Sources/LearnContent/` | German-language reference catalogue |
| `scripts/` | Release and repository-hygiene checks |
| `docs/` | Architecture, evaluation, research scope, references, and release notes |
| `docs/demo/` | Static web demo |
| `docs/brand/` | Logo files |
| `.github/workflows/ci.yml` | macOS CI job that runs the release gate |

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for component boundaries and
data flow.

## Development workflow

Keep deterministic domain logic under `Sources/`. Keep SwiftUI, AVFoundation,
Vision, Core Motion, LocalAuthentication, and other Apple-framework integration
under `App/`.

Build the package while developing:

```bash
swift build --disable-sandbox \
  -Xswiftc -strict-concurrency=complete \
  -Xswiftc -warnings-as-errors
```

The CI workflow runs automatically for Dependabot-authored pull requests targeting
`main`, and can also be started manually. A publication hygiene check runs on pull
requests, pushes to `main`, and a weekly schedule; it looks for files and text that do
not belong in a public repository and is no code security scan. Pages deployment requires a
manual dispatch from `main`.

## Testing

Run the complete local release gate from the repository root:

```bash
bash scripts/verify_release.sh
```

[RELEASING.md](RELEASING.md) describes every step of the gate. `ContractTests/` checks the
stored format, consent and package content with invented data; run it alone with
`swift test --disable-sandbox`. The larger package-level suites are maintained outside this
public repository.

## Deployment and operation

There is no automated binary deployment workflow. The documented release process
creates a source-only GitHub prerelease after local validation, review of an exact
commit, and a successful CI run. See [RELEASING.md](RELEASING.md).

Normal operation is local to one iOS or iPadOS device. Session metadata, journals,
recordings, imports, and temporary export packages are stored in the app container.
The application does not upload them.

## Troubleshooting

- If SwiftPM reports a sandbox denial, use the documented
  `--disable-sandbox` commands.
- If launch shows "Zugriff blockiert", the device has neither a passcode nor
  biometric enrollment. In Simulator, choose Features > Face ID > Enrolled, then
  tap "Geräteeigentümer authentifizieren".
- Simulator warnings about camera, microphone, or motion hardware are expected.
  Simulator recording is intentionally rejected.
- If a recording is offered with "Prüfen und übernehmen", the app was closed or could
  not check the file at the end of the take. The file is kept until you decide.
- Physical-device signing errors require a local Apple Developer team and signing
  configuration.

## Security considerations

Classroom video can identify students and staff. Do not place recordings, consent
documents, study packages, participant data, or identifiable screenshots in the
repository, issues, or pull requests.

The app uses device-owner authentication, iOS file-protection attributes, local
storage, scoped consent checks, and transaction-specific recording and export
state. These controls do not provide institutional identity management, legal
compliance, remote administration, or a complete retention program. Real-device
protection behavior remains an open validation requirement.

Read [SECURITY.md](SECURITY.md) before reporting a vulnerability or handling
sensitive test material.

## Contributing

The repository is archived and does not accept contributions. A fork that changes
behavior or evidence claims should keep the evidence boundary described in
[CONTRIBUTING.md](CONTRIBUTING.md) and pass `bash scripts/verify_release.sh`.

## Alternatives

These projects cover the same ground and are maintained.

| Project | What it is | Type | Link |
| --- | --- | --- | --- |
| Swivl | Classroom video capture and reflection platform | commercial | [swivl.com](https://www.swivl.com/) |
| ELAN | Annotation of video and audio recordings | open source | [archive.mpi.nl](https://archive.mpi.nl/tla/elan) |
| Transana | Qualitative analysis of video and audio data | commercial | [transana.com](https://www.transana.com/) |

## License

Videographr is available under the [MIT License](LICENSE).
