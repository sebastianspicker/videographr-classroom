# Experimental paused-frame perspective

For the educational rationale, evidence and a proposed seminar activity, see
[Gaussian splats and perspective taking in teacher education](GAUSSIAN_SPLATS_TEACHER_EDUCATION.md).

In Reflection, **Perspektive erkunden** pauses the selected recording and creates
a temporary Gaussian-splat scene from that frame. Each
direction has a slider and two step buttons; the angle disclosure adds a small
horizontal/vertical orbit. Values are shown in words, for example "2,5 Grad nach
rechts". Enable **Perspektive durch Ziehen ändern** to drag the image; dragging is off by
default so the page remains scrollable. Reset returns to the original camera.
The comparison control shows the original recorded frame.

The perspective view keeps three layers visibly apart. A diagonal hatch
marks screen area without image information: area the camera did not record,
because something stood in front of it or because it lies outside the frame. A model
may fill such area with plausible content; the app covers it with the hatch instead.
The test uses estimated depth, so the hatch can be shifted or incomplete, see
[Measured quality](#measured-quality).

**Dehnung und Tiefenkanten markieren** tints splats amber where the displayed
footprint covers more than 1.5 times its recorded area, that is, where the
view spreads one recorded sample over more screen area, or where a splat sits
on a depth/occlusion edge. This is a display measure, not a validated error
estimate. Unmarked areas also rest on estimated depth; they are not shown to be
accurate.

A top-down position map shows the virtual camera against the
recording camera and the display depth range, without exaggeration;
height is given in words, and the scale is estimated, not measured.

The perspective sits in the app's marked block for unvalidated hypotheses, and
the sheet states that depth is estimated from one image and not measured. It names the
model that produced the view. SHARP also redraws visible surfaces, so only "Original"
shows the recording.

A collapsed list of discussion prompts supports reflection; it is not an evaluation,
and answers are not saved.

Loading reports extraction, model preparation, depth inference and scene assembly.
Recoverable processing failures offer retry for the same frozen moment. Missing
or incompatible models require a corrected build rather than an in-app download.

This is an inferred single-view depth surface (2.5D). It supports small nearby
perspective changes, but cannot recover hidden people or surfaces, provide a full
room reconstruction, or establish metric distances. Distortion, holes and depth
errors are expected. It is not evidence of what an unrecorded viewpoint saw.

## Enable the experiment

The session must use experimental research mode with a current acknowledged
research protocol and active research-processing and local-reflection consent.
Launch first flushes pending session changes; a failed save prevents generation.
It then rechecks the selected recording and settled paused clock. The request
freezes the saved protocol and grants; replacing them requires a fresh launch.
These conditions are checked after queue admission, before extraction/inference,
before publishing a result, on session changes and periodically while viewing. Changing the selected recording or paused
clock invalidates the result.

Closing the sheet, leaving Reflection or making the app inactive clears the
displayed scene and releases the loaded model. A memory warning also clears both,
but the sheet stays open, says that memory ran out and offers a retry, which then uses
the small depth model if it is bundled. Returning
to the recording leaves playback paused. Canceled native work may finish before releasing
its temporary buffers; its result is never published.

## Prepare the optional models

The app can use two models. Both are optional and neither is part of this repository.

| | SHARP (compact version) | Depth Anything V2 Small |
|---|---|---|
| Result | about 1.18 million splats with their own color and extent | relative depth, from which the app builds 203,056 splats |
| Used | when bundled, on iOS 18 or newer, with enough free memory | otherwise, and when SHARP fails |
| Download | 376 MB | 50 MB |
| License | non-commercial research only | Apache-2.0 |

Before building the iOS app, run from the repository root:

```bash
python3 scripts/prepare_gaussian_model.py
python3 scripts/prepare_gaussian_model.py --model sharp
```

Add `--verify` to check an installed model without network access. The script pins
the revision, membership, size and SHA-256 digest of each file and ignores Finder's
`.DS_Store`. Files live in the ignored `Models/` directory; do not commit weights or
compiled models.

The Xcode resource phase verifies the installed models, compiles them with
`coremlcompiler` and bundles the compiled `.mlmodelc` with the license texts, without
downloading anything. A build without models remains usable, but perspective
generation reports that it is unavailable. Every build replaces what an earlier or
interrupted build left in the bundle, and removes it when the local model is absent.
A package with missing files counts as absent and prints a warning; a wrong checksum
or a missing SHARP license fails the build. The app never compiles a model at run time.

### SHARP

The package is the third-party compression
[sharp-mobile](https://huggingface.co/LiYanan2004/sharp-mobile), revision
`7afd31c9f328428bda221b68ae9702c894f20e72`, of Apple's
[SHARP](https://github.com/apple/ml-sharp). Its weights are under the Apple Machine
Learning Research Model License Agreement: non-commercial scientific research and
academic development only, no product development or commercial use. The MIT license of
this repository does not cover them; do not commit them. A build with SHARP may be passed
on for such research only, under the conditions in
[Builds with SHARP](../RELEASING.md#builds-with-sharp). The build prints a warning.

According to its author, the compression changes Apple's model as follows: smaller global
and local image encoders, low-rank layers in the local encoder, and weights stored with 8
or 16 bits. Projection, decoder and splat assembly are retained. This app compiles the
package to Core ML's run-time format and changes nothing else.

The app uses SHARP only when 1.8 GB of memory are free. This limit is provisional:
the model peaked at 1.6 GB on a Mac processor and has not been measured on a phone.

### Depth Anything V2 Small

The package is [Apple's Core ML conversion](https://huggingface.co/apple/coreml-depth-anything-v2-small),
revision `cfef6f6f2a70783dedc0bfae40cecbc2052285d3`. The Small model uses
[Apache-2.0](https://github.com/DepthAnything/Depth-Anything-V2#license);
the bundle includes the license and attribution. The build compiles the package to
Core ML's run-time format and changes neither weights nor network.

Simulator builds always use this model on the processor: the tested iOS 27 Simulator
accelerator backend returned an all-zero depth image without an inference error.
Physical-device builds keep automatic hardware selection. Neither path relaxes the
checks for invalid or uninformative depth.

## Architecture and data boundaries

- `ExperimentalResearch/GaussianDepthSurface.swift` owns permission policy,
  relative-depth normalization, the surface splats and their reference projection, and
  `GaussianEvidence`, which decides what counts as recorded and what is marked amber.
- `GaussianCloud.swift` turns the SHARP output into splats in display units;
  `GaussianLens.swift` holds the field of view, `GaussianScene.swift` either kind of
  scene and `GaussianDrawOrder.swift` the far-to-near sort.
- `Reflect/GaussianFrameGenerator.swift` extracts an oriented frame of up to 1920 pixels
  at the paused time, reads the lens and picks the model. A shared gate permits one native
  generation job at a time, including jobs completing after cancellation. A canceled or
  stale result is never published. `GaussianInference.swift` runs Core ML off the main
  actor. SHARP leaves memory directly after inference; the small depth model stays cached.
- `GaussianRenderer.swift` draws a scene with Metal and has no UIKit code, so the macOS
  checks run the same renderer. Splats are uploaded once. A new camera changes a small
  uniform block; a turn also sorts again, beside the drawing. `GaussianShaders.swift`
  takes its thresholds from the package. `GaussianMetalView.swift` connects the renderer
  to an on-demand `MTKView`.
- `ExperimentalResearch/GaussianCameraDescription.swift` names the camera axes,
  values and steps; `GaussianModelCache.swift` keeps one loaded model and ignores
  a load that began before the model was released.
- `GaussianExplorationSheet.swift` owns the temporary result, comparison,
  bounded camera controls, position map, legend and discussion prompts. Frame, scene,
  GPU buffers and the frame texture are discarded on exit.

Camera orbit is bounded to 5 degrees horizontally and 4 degrees vertically
around a display focus in the middle of the depth range (1.05 display units). The
translation limits are 0.10 laterally and 0.08 in depth. Reset restores the original
camera exactly.

**Field of view.** It comes from the 35 mm equivalent focal length in the video's
metadata, which iPhone videos contain and the app writes into its own recordings. It
names no device, place or person. Without it the app assumes 30 mm.

**Depth splats.** Each value of the depth map becomes a small disc in the locally
estimated surface and samples the full frame, so image detail is not limited to the depth
grid. Its axes follow one grid step along the source columns and rows, including the depth
change towards neighbors on the same surface; a neighbor across a disparity jump counts
as another object and is never bridged. Tilted floors, walls and desks therefore keep
covering their neighbors after the view changes. Slopes steeper than about 80 degrees
from fronto-parallel are clamped. The model's relative inverse depth maps affinely to the
range 0.7 to 2.1. That the farthest point is three times as far as the nearest is an
assumption.

**SHARP splats.** The model predicts position, extent, rotation, linear color and
opacity. The app unprojects them with the lens and scales the scene, so that the middle of
its depth range lies at the display focus.

**Recorded or not.** Each view is drawn in linear light, with the depth of what it shows.
For every pixel the renderer then asks whether the recording camera saw that point: a
point more than about 5% behind the first surface in its direction was hidden, and a point
outside the frame was never recorded. Both are hatched.

The depth range and scale are display assumptions. The recording contains no measured
depth or calibrated camera trajectory. This is not a trained multi-view 3DGS
reconstruction.

No footage or generated scene is uploaded. No generated scene or image is saved
to session storage, human annotations, coding snapshots or study exports.
The existing metadata-only `.videographrstudy` contract is unchanged. Generated
views remain potentially identifying while displayed.

## Measured quality

`python3 scripts/verify_gaussian_splats.py --quality` compares moved views with ray-traced
truth for three synthetic rooms: 35 cm to each side, 30 cm up, 30 cm closer, and a turn of
5 and 4 degrees. Means of the moved views:

| | PSNR | SSIM | Unrecorded area without hatch | … only behind objects | … and no hatch within 8 pixels | Recorded area hatched |
|---|---|---|---|---|---|---|
| Before (20,000 depth splats) | 20.2 dB | 0.747 | 46% | not measured | 23% | 0.8% |
| Depth Anything V2 Small | 23.4 dB | 0.831 | 26% | 44% | 6% | 1.3% |
| SHARP | 25.1 dB | 0.865 | 11% | 16% | 2% | 0.7% |

- **The hatch is incomplete.** Outside the recorded frame it is nearly always right. Of the
  area hidden behind objects, a sixth still shows a picture with SHARP and more than two
  fifths with the depth model. Most of it lies beside outlines.
- SHARP is not better everywhere: in the seminar room the depth model has a slightly
  higher PSNR and SSIM (24.0 to 23.8 dB, 0.871 to 0.865).
- Tried and left out, because the measured views did not improve: an image-guided median
  filter for the depth map, adding fine detail of the frame to SHARP splats, and the
  uncompressed SHARP model (tested in one room).

The conditions are favorable. The rooms are synthetic, contain no people and were used to
choose the settings. Both models get the exact lens, and the scale of each scene is fitted
to the true depth, which the app cannot do. Some measured views go slightly beyond the
camera limits of the app. The numbers say nothing about real classrooms, people or phones.

## Verification scope

Run the reproducible synthetic macOS checks from the repository root:

```bash
python3 scripts/verify_gaussian_splats.py --require-model --require-metal
python3 scripts/verify_gaussian_splats.py --quality
```

This runner is manual: the release gate (`scripts/verify_release.sh`) does not run
it, so run it whenever the Gaussian sources, shader or model preparation change.

The runner builds real package sources, compiles the production generator and renderer,
extracts the production playback core, and generates synthetic media in a temporary
directory. It exercises geometry/orbit, authorization, launch ordering, seek lifecycle,
native inference/cancellation and rendered source alignment. It never downloads a model.
Without the required flags, unavailable optional model/GPU checks are explicitly skipped.
`--skip-model` exercises the model-free paths; `--processor-only` runs the models without
accelerators; `--quality` needs no GPU and fails below fixed quality floors;
`--keep-artifacts` retains only synthetic media, images and build artifacts at the printed
temporary path. The runner does not execute the UIKit wrapper.

Package tests, maintained outside this public repository, cover geometry,
surface-aligned footprints and texture mapping, unprojection of SHARP splats, lens, draw
order, occlusion edges, invalid inputs, camera bounds and authorization, plus
`GaussianEvidence`. The offscreen render check draws a synthetic room in landscape and
portrait and compares the GPU pictures with a CPU reference. It fails if the source view
does not show the recorded frame, or if hatch or amber marking are missing.
Whether the hatch, marking, position map or prompts help learners calibrate their claims
is untested; see the hypotheses in the teacher-education document.

The runner exercises the production generator on macOS with synthetic
rotated portrait, unrotated 4:3 and unrotated 16:9 MP4s and the pinned model:
frame timing, orientation, aspect preservation, finite geometry and source-color
alignment. The portrait fixture also exercises non-frame-aligned pause times, inference,
cancellation and queued cancellation. `scripts/test_*.py` covers download limits,
installation with license, package verification and bundling with present, leftover,
incomplete, altered and missing models.

The Xcode app-unit target also includes a real-model iOS generation test using
temporary synthetic video. It checks frame timing, aspect, finite geometry and
unchanged session media/annotations/export metadata. A missing optional model
explicitly skips this test; set `GAUSSIAN_REQUIRE_MODEL=1` in the test runner
environment to make missing weights a failure.

Two additional hosted-sheet tests require `GAUSSIAN_PRESENTATION_TESTS=1`.
They need a foreground-active Simulator scene and may require a person to
dismiss or complete the native device-authentication prompt. They do not disable
production authentication. They check generated-sheet presentation and dismissal
after consent replacement and paused-clock changes, and that the sheet stays open
with a message after a memory warning.
`GAUSSIAN_SNAPSHOT_HOLD_SECONDS=120` holds the generated view for up to two
minutes for external interaction checks and Simulator screenshots. Allow for
your test tool's total timeout, including Simulator startup and authentication.

UIKit attachments alone do not prove visible Metal pixels; inspect a compositor
screenshot too. The synthetic host supplies an active scene phase, so real background-transition behavior needs a separate check.

The checks use synthetic data in the Simulator or on macOS. They are neither
physical-device performance nor educational-effectiveness evidence. The hosted
tests fix their scene-phase input and do not validate actual background
transitions. Slider, drag and angle interaction has no automated UI test.
