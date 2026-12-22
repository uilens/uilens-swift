# Desktop, preview host and project

UILens Desktop is prebuilt. It never links, loads or injects a project's code. A project's components and stories run in a second process, the **preview host**, built from a small development-only target of that project.

```mermaid
flowchart LR
  subgraph prebuilt["UILens.app (prebuilt)"]
    UI["Catalog, controls, tests, profiling"]
    Orchestration["Host builds, watch, tests"]
  end
  subgraph project["Project (built on this Mac)"]
    Host["Preview host process\nUILensPreview + stories + components"]
    Tests["swift test / xcodebuild test"]
  end
  UI <-->|"Unix socket, protocol 1.x"| Host
  Orchestration -->|"swift build / xcodebuild, host target only"| Host
  Orchestration -->|"on request only"| Tests
```

## Modules

| Module | Role | May depend on |
| --- | --- | --- |
| `UILensProtocol` | Messages, framing, negotiation, profile schema, `HostChannel`, `ProfilingClient` | Core |
| `UILensTransport` | Unix socket, `HostLauncher` | Core, Protocol |
| `UILensPreview` | `PreviewHostScene`, linked by a project's preview target | Core, Runtime, Protocol, Transport, Profiler |
| `UILensProfiler` | Measures a story inside the host process | Core, Runtime, Protocol |
| `UILensProfile` | Statistics, comparison, budgets, export of reports | Core, Protocol |
| `UILensProject` | `uilens.json`, detection, onboarding plan, host builds and cache | Core, Protocol, Watch |
| `UILensApp` | The desktop application | everything except Preview and Profiler |

A production component module depends on none of them; `scripts/check-release-isolation.sh` proves it.

## Transport

The desktop listens on a Unix domain socket and starts the host as its child.

| Requirement | XPC | Unix domain socket |
| --- | --- | --- |
| Host is a plain SwiftPM executable | A Mach service needs a launchd job or a bundle-embedded service | Works |
| Host in the iOS Simulator | A simulator process cannot reach a macOS Mach service through public API | A simulator process can open the Mac's socket path |
| Caller identity | Audit token, code signature (hosts are ad-hoc signed) | Peer uid from the kernel, one-time token |
| Independently testable | Needs launchd | A socket pair in a unit test |

Decision: Unix domain sockets. The socket lies in a directory only the user can enter (`0700`) and is removed when the host leaves. The desktop accepts a peer only if the kernel reports the same uid and the first message carries the one-time token the desktop put into that host's environment (`UILENS_SOCKET`, `UILENS_TOKEN`). The token is not an argument, because `ps` shows arguments. One socket serves one host of one project, so no project sees another. There is no network listener.

Limits of this protection: another process of the same user can already read that user's files and debug that user's processes; the token does not defend against it.

## Protocol 1.0

A frame is a 4-byte big-endian length (1 byte to 16 MiB) and UTF-8 JSON: `{"id": 7, "replyTo": 3, "message": {"type": "set-args", "payload": {…}}}`. `id` is unique per sender and connection. An answer names the request in `replyTo`; an event has none.

```mermaid
sequenceDiagram
  participant D as Desktop
  participant H as Preview host
  D->>H: launch with UILENS_SOCKET, UILENS_TOKEN
  H->>D: hello (version, token, process, capabilities)
  D->>H: welcome (agreed version and capabilities) or failure, then close
  H-->>D: catalog (index.json and apple-index.json bytes)
  D->>H: select (story, args, environment)
  H->>D: ok, then story-status
  D->>H: set-args (revision)
  H->>D: args-result (rejected, render ms)
  H-->>D: action
  D->>H: profile
  H->>D: profile-event progress … finished
  D->>H: shutdown
```

- **Versions.** Another major version is refused with the command that fixes it. For another minor version both sides use the lower one. An unknown message type is answered with `unsupported`; an unknown capability is ignored.
- **IDs.** Stories are named by `StoryId`, tests by `TestId`, as in `index.json` schema 1. The catalog message carries the exact file bytes, so one reader validates both.
- **Failures.** `failure {code, message}`. A frame that is empty, too large or unreadable closes the connection, since the next boundary is unknown.
- **Cancellation.** `cancel` names the request; the cancelled request still gets its own answer. Every request has a timeout on the desktop side.
- **Trust.** The host runs project code: everything it sends is untrusted. The desktop bounds sizes, validates the index, and never evaluates or opens what a host names without the user asking.

## Interactive preview

The interactive preview is a real window of the host process, which the desktop places and raises. The canvas of the desktop shows a still image of it, always labelled as one. macOS has no public API to embed another process's live view in a window, so the alpha does not pretend to.

## `uilens.json`

In the project root, safe to commit. Paths are relative and may not leave the project.

```json
{
  "schemaVersion": 1,
  "name": "My Kit",
  "host": { "kind": "swiftpm", "package": "UILensPreview", "product": "MyKitPreview" },
  "watch": ["Sources", "UILensPreview/Sources"]
}
```

An Xcode host is `{ "kind": "xcode", "container": "App.xcodeproj", "scheme": "AppPreview", "platform": "macOS", "bundleId": "…" }`.

## The bundled SDK

The desktop carries the UILens sources a preview target compiles against, so a project needs no network access and can never mismatch its desktop.

- Location: `UILens.app/Contents/Resources/SDK`; the CLI is `UILens.app/Contents/Helpers/uilens`. `UILENS_SDK` overrides the location; a CLI run from a source checkout uses that checkout.
- Layout: a SwiftPM package named `UILensSwift` with the products `UILensPreview` and `UILensTesting`, pixel-diff vendored under `Vendor/pixel-diff`, and `sdk.json`: `{"version": "0.1.0-alpha.1", "protocol": "1.0", "sha256": "<hash of the file list and contents>"}`.
- A project uses a copy in its ignored `.uilens/sdk/UILensSwift`, refreshed by `uilens init`, `open` and `build` when `sha256` differs. The hash is part of the build cache key.

## Profiling

Measured inside the host, never in the desktop. A report (`ProfileReport`, schema 1) keeps every raw sample; summaries are always recomputed. A metric that was not observed is `unsupported` or `unavailable` with a reason, never zero. Definitions of the metrics: [profiling.md](profiling.md).
