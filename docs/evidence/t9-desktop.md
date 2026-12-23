# T9: the packaged desktop

ZIP built from commit `371e0c6`, 23 December 2026. Apple M3 Max, macOS 27.0.1, Xcode 27.3 (Swift 6.4.4). Project: a copy of `Samples/CleanPackage`.

## Times

`scripts/measure-desktop.py`, wall clock from outside the application, polled every 20 ms. Raw samples: [`t9-desktop.csv`](t9-desktop.csv). **The machine was not quiet:** a virtual machine and other builds ran, with a load average of 43 at the start and 26 at the end, so expect lower values on an idle Mac. They are what happened here, not targets.

| Measure | From → to | Runs | Median, s | Min | Max |
| --- | --- | --- | --- | --- | --- |
| `launch` | `open` is called → first window, no project open. No compiler runs | 10 | 1.13 | 0.77 | 2.51 |
| `first-build` | `uilens build --clean`: the bundled SDK, the preview host and the component module, debug | 3 | 22.70 | 18.04 | 33.13 |
| `no-change` | `uilens build` again: nothing is compiled | 10 | 0.19 | 0.18 | 0.23 |
| `connect` | The desktop is started with a built project → its host is connected and the catalog accepted. Includes the launch | 10 | 1.54 | 1.17 | 1.96 |
| `edit` | A component is saved → the new host is connected, the desktop stays open. Includes 0.3 s of debounce | 10 | 3.31 | 3.16 | 5.83 |
| `restart` | The host is killed → a new one is connected | 10 | 0.60 | 0.49 | 0.81 |

Not in the table: the time until the new pixels are on the screen after an edit. The end is the moment the desktop accepts the new catalog; the still image follows it. From inside a host, `scripts/e2e-host.sh` measured on the same day a median of 1.00 ms to apply an arg (maximum 1.93, 20 changes) and 1.35 ms for the whole round trip (maximum 4.96).

## End to end

`scripts/e2e-desktop.sh --require-all` passed all 14 stages on this ZIP: unpack, launch without compiling, connect, build, open, edit, failed build, killed host, profile, tests, faulty hosts, release isolation, quit, removal. `scripts/check-sdk.sh` built the bundled SDK with the network blocked and empty caches.

## What an edit compiles

Object files written by `uilens build` after one component file changed, on the same ZIP:

| Project | First build | After the edit |
| --- | --- | --- |
| `Samples/CleanPackage` | 55 objects | `PriceTag.o` and the merged `CleanKit.o`, then the link of the host |
| `Samples/XcodeApp` | 54 objects of `StudioKit`, `StudioKitPreview` and the SDK; none of the application target `Studio` | `LevelView.o`, then the link of the host |

## By hand

In packaged applications of the same day, driven through their window; the ZIP above has a **Close** button in the connect window and quits while that window is open, which earlier ones did not:

- An unconnected package folder opened with `open -a UILens.app <folder>`: the connect window with the diff, **Add UILens**, **Build Preview Host**, **Open**, and the sample story was live.
- `Samples/DesignSystem`: 18 SwiftUI and AppKit stories, live args, a profile of 3 + 20 iterations in the host's own process, comparison with a baseline, a host killed in the middle of a run. The desktop stayed, said why the run ended and kept the args.
- `Samples/XcodeApp`: `uilens init` and `uilens test` from the packaged command.
- iOS Simulator (iPhone Duo, iOS 27.1): the framework previewed there, a live arg, a tap on the button in the Simulator that arrived under Actions, `uilens test`, a completed profile of mounting (23 of 23), and a profile of a declared interaction, watched while it ran and its calls arrived under Actions.

## Not checked

- macOS 14 to 26, a physical iPhone or iPad, an iPad simulator.
- The Gatekeeper message after a download with a browser: nothing was published to download.
- A screen reader session; the accessibility tree was only read by tools.
