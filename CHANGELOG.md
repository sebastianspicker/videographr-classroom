# Changelog

All notable changes to Videographr are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and release identifiers
follow [Semantic Versioning](https://semver.org/).

## [Archived] - 2026-12-07

Archived. The repository is no longer maintained; see ARCHIVE.md.

## [Unreleased]

- No release candidate is designated.
- New design for app, web demo and documents: one timeline idea, system type, colors
  that name the origin of information, a new logo and icon. The steps are called
  Sitzung, Aufnahme and Reflexion; Referenz and Info are secondary. "Evidence-safe" is
  shown as "Standardmodus"; the stored value is unchanged.
- Session files have format version 3 and packages version 4. Start and end of a take are
  the times of the recording instead of preparation and saving, short coding segments leave
  no gap, session files no longer repeat the coding snapshots of the journal, and a package
  of the standard mode names no research protocol. Older sessions open as before; files of
  a newer version are refused instead of losing content.
- "Gültig bis" lasts until the end of the chosen day, not until the time the form was opened.
- A low battery no longer asks for a justification while the device is charging.
- Damaged sessions and videos without a session appear in the session list and can be
  deleted there.
- Notes appear on a timeline under the video. They can be read, opened, corrected and
  deleted with undo, and their range follows playback. Every question keeps the range of
  its own draft.
- The sharing page lists every typed text a package contains before it is built, and
  consent is checked again when it is ready.
- Leaving Aufnahme no longer ends a take: other areas are locked while it runs, and
  stopping asks once. The screen names every reason that blocks a start, shows planned
  against elapsed time, and keeps the outcome of a take visible.
- A take only starts when the free space suffices for the planned duration. Sitzung and
  Aufnahme say so before the attempt; until now it failed afterwards.
- Consent can be withdrawn in the app. Consent and mode are fixed while a take is open;
  documenting consent again could delete a video that was being saved. A withdrawal also
  deletes a take that is still being saved or was interrupted.
- A take whose consent expired only after it ended is no longer deleted. It is kept until
  the operator takes it over or discards it.
- A take that ends while the device is locked is checked after the unlock. The cause of
  an unrequested end is shown and stored.
- Recorded image, analysis and preview share one gravity-based rotation that is frozen
  during a take. Landscape takes were upside down before.
- A system overlay during a take no longer switches off its sound, and an interrupted
  camera is released when Aufnahme is left.
- Measurements state only what they measure: bright and dark areas instead of ceiling and
  floor, corrected directions for tilt and pan, held audio warnings, unavailable instead
  of assumed values. New provenance suffixes `capture-observability-v2` and
  `frame-windows-v3` mark the change; older values are not comparable.
- Bright areas beside dark ones warn but do not block a take, hints no longer flicker or
  contradict each other, and steep views down are allowed up to 40 degrees.
- Experimental layout rules recognize circles and lessons at the board with six or more
  people (`experimental-coding-rules-v2`). The report covers the whole take, not its last
  seconds, and uses the situation and focus of the recording.
- A damaged line in a measurement journal no longer locks its session. It is skipped and
  named, and blocks only the export.
- Imports are copied and hashed in parts instead of in memory, show progress and can be
  cancelled.
- Exports of experimental sessions work again. Coding segments have stable identifiers and
  end with the take.
- The operator pseudonym starts empty and is required for an override. It is no longer
  taken from the participant group.
- Optional experimental perspective view of one paused frame, only with a bundled model.
  It uses the SHARP model where it is installed and the device can run it, and otherwise a
  finer depth surface. Views follow the lens of the recording, colors blend in linear
  light, and area the recording camera could not see is hatched. SHARP is licensed for
  non-commercial research only; its license sets conditions for passing on a build.
- Recordings store the 35 mm equivalent focal length of the lens in the video file.
- Added a privacy manifest and clearer camera and microphone texts.
- A running take continues while the app is only briefly inactive (Control
  Center, Notification Center, system alerts, Siri). Backgrounding and capture
  interruptions still end it.
- A take whose file was written is no longer deleted when protecting, checking,
  or linking it fails. It is kept as an interrupted take for "Prüfen und
  übernehmen" or "Verwerfen" in Reflect. Media is removed only when the frozen
  consent is refused at finalization, consent is withdrawn, or the session was deleted
  meanwhile.
- Long takes no longer end with a false "Finalisierung nicht bestätigt"
  message; the metadata watchdog scales with the file size.
- Device tilt and horizon are measured from gravity relative to the mount
  orientation, so a level phone on a tripod no longer reads as tilted by 90°.
- Horizon, exposure, and stability readiness use the same limits as the
  guidance hints. Audio dropouts during a take are critical hints, and audio
  that stops arriving for more than 2 s counts as a dropout.
- Study packages no longer contain the original file name of imported videos.
- Startup cleanup keeps observation and coding journals of sessions whose file
  cannot be read, and an interrupted import no longer causes false recording
  warnings.
- Experimental coding windows average each code over all frames, and GTI rows
  have a stable order. Unused experimental scoring, tips, and catalogues were
  removed; stored hypotheses are unchanged.
- The planned duration no longer caps a take; it remains the input to the
  storage preflight check.
- Quick-link annotations in Reflect pass the same authority, author, note, and
  interval checks as the annotation editor.
- Live capture restarts after the app returns to the foreground during an
  interrupted spoken-audio check.
- A take interrupted by app termination is no longer deleted at the next launch.
  It stays unverified until the operator attaches or discards it in Reflect.
- Package unit suites and persisted-format contract tests are no longer part of
  the public repository. The public automated layer is the hardware-free
  app-unit target that the release gate runs on an iPhone Simulator.
- Bound routine motion guidance updates, advance experimental windows only for
  fresh Vision observations, and record the sampling change in new provenance.
- Reuse Vision requests and capture buffers while retaining audio clipping and
  dropout evidence in bounded UI updates.
- Load sessions asynchronously, avoid repeated journal hydration and full-list
  autosave reads, and copy imports outside the shared persistence lane.
- Fix first-attachment playback, isolate playback clock updates, and report
  checked media availability and pending device checks accurately.
- Encode persisted and exported consent-scope sets in canonical order, so the
  study-package manifest, exported `session.json`, and their digests no longer
  vary between runs for identical sessions. Earlier files still decode.
- Move recording admission, consent and mode transitions, observation
  measurements, and the live experimental analysis windows into SwiftPM
  targets with tests. `AppStore` is now the only writer of the active session.
  Persisted and exported formats are unchanged and pinned by contract tests.

## [0.1.0-alpha.1] - Unreleased

Proposed first public source alpha. The iOS bundle reports marketing version
`0.1.0`, build `1`; the proposed GitHub prerelease tag is `v0.1.0-alpha.1`.

### Added

- German SwiftUI workflow for setup, live capture guidance, reflection, learning
  content, and scientific-alpha information.
- Evidence-safe direct technical observations with explicit missingness.
- Versioned scoped consent, retention, capture decisions, take manifests, media
  provenance, time-linked annotations, and bounded observation and coding journals.
- Protocol-gated experimental hypotheses that stay separate from readiness,
  consent, and export authority, with optional labeled reflection aids kept
  separate from human-authored notes.
- Local device-owner authentication, protected file handling, descriptor-pinned
  imports, and recovery for interrupted persistence operations.
- Consent-scoped study packages with exact metadata membership, SHA-256 digests,
  durable export attempts, and per-attempt leases.
- Hardware-free app-unit capture-event tests, architecture checks, public-hygiene
  checks, and release Simulator analysis and build commands.

### Known limits

- No signed IPA, TestFlight, App Store, or production deployment is provided.
- Physical-device capture, interruption, audio-route, file-protection, storage,
  thermal, and long-take checks are not current release evidence.
- No dedicated UI-test target or screenshot-baseline harness is present.
- No classroom or minor data is authorized by this repository.
- No human-rater validation or effectiveness study supports pedagogical or
  educational claims.
