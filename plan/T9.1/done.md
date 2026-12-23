# T9.1. Done

Merged with [PR 7](https://github.com/uilens/uilens-swift/pull/7) and [PR 8](https://github.com/uilens/uilens-swift/pull/8); the protocol came with [PR 2](https://github.com/uilens/uilens-swift/pull/2).

## What was done

- `UILensTransport`: a Unix socket for each host, peer uid and one-time token, version negotiation, timeouts, cancellation, `HostLauncher`.
- `UILensPreview`: the host scene for macOS and iOS that a project links into its development-only target.
- `UILensApp`: several projects with one session each, stills in the canvas and the interactive window of the host, rebuild and relaunch with the story, args and environment kept, the last good host kept when a build fails, crashed hosts started again at most twice in a minute.
- A folder without `uilens.json` opens the connect window. UILens quits while that window is open.

## How it was checked

- `swift test` (transport, protocol and desktop tests run over real sockets and child processes).
- `scripts/e2e-host.sh`, `scripts/e2e-desktop.sh --require-all`, and by hand in the packaged application: [t9-desktop.md](../../docs/evidence/t9-desktop.md).

## Not covered

- The live view is not embedded in the canvas: macOS has no public API for it.
- Dropping a folder on the connect window and the *Download Packages* button were not tried by hand.
- iPad and physical devices.
