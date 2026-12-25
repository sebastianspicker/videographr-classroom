# Static demo

This directory contains the build-free GitHub Pages demo for Videographr. It simulates
the native app in the browser: the steps Sitzung, Aufnahme and Reflexion, and the
secondary areas Referenz and Info. It is a product walkthrough and does not establish
device, human-rater, scientific, accessibility, or effectiveness validation.

Two static pages ship here:

- `index.html` is the interactive simulation.
- `tour.html` shows screenshots of the native app from `shots/`. They are SwiftUI
  renders captured by the app-unit test target on Simulators with synthetic fixtures.
  They show an earlier design of the app, no physical device, and no people.

All content comes from `index.html` and `mock-data.js` and is synthetic. A line below
the header says so on every view, and each view or its confirmation message states what
is simulated. The demo does not access a camera or microphone, read files, persist data,
create exports, or send data over a network. `demo.js` keeps its state in memory until
the page is reloaded.

## Rules shown

`demo.js` starts with the rules as pure functions, followed by the code for the page.

- A recording starts only with the grants for Erhebung and Lokale Reflexion and after
  the simulated Sprechprobe has been recorded and played back. A session has one
  recording, and the other areas stay locked while it runs.
- Notes need the grant for Lokale Reflexion.
- Sharing needs Erhebung, Sekundärnutzung and Externe Weitergabe. It also needs Lokale
  Reflexion when notes exist, and Forschung in the experimental mode.

The recording and the playback run at one simulated minute per second. The reflection
always shows the same example video, because the simulated recording produces none.

The native study package `.videographrstudy` (`de.videographr.study`) contains metadata
and never a recorded or imported video. The demo lists its members but generates no
package or digest.

## Local preview and deployment

Serve the repository root locally and open `docs/demo/`:

```bash
python3 -m http.server 4173
```

The Pages workflow runs only when someone starts it manually on `main`. A push does not
deploy the demo. The workflow uploads this directory as the complete artifact, without a
build step. The site is therefore served from the configured Pages subpath, not from
`/docs/demo/`, and all links to local files are document-relative.

## Verification boundary

`scripts/verify_demo.py` keeps the artifact build-free and offline. It permits only
the required demo files, `tour.html`, and local `shots/*.webp` images. The
interactive page may not embed media, and the tour may reference only existing local
screenshots with non-empty alternative text. Inline scripts, inline CSS, inline
handlers, remote URLs other than the repository link, and storage, file, device, and
network APIs are rejected.
