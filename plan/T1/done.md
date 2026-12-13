# T1 done

## What was done

- Merged the two briefs into `AGENT-PROMPT.md`, with a table that resolves their conflicts. The original native brief is archived in `docs/briefs/`. Added T7 (macros and plugin) and T8 (self catalog and coverage) on the creator's word.
- Wrote the parity matrix with the KMP reference SHAs: `docs/parity.md`.
- `UILensCore`: KMP schema 1 types, test model, Apple index, arg values and validation, and `ManagerSnapshot`. It has no UI imports.
- `UILensRuntime`:
  - story DSL with typed args and actions;
  - `@Observable` args state with KMP rejection semantics;
  - dry-run registry that reports bad stories and is never fatal;
  - story instances, action log and render telemetry;
  - SwiftUI and AppKit hosts (`NSView`, `NSViewController`, `NSNib`, `NSStoryboard` with guarded loading);
  - UIKit host source, proved in T3.
- `UILensManager`: sidebar, tree, search, tag and platform filters, header, canvas, toolbar, controls, variants, actions, status line, tokens.
- `UILensDesktop`: `CatalogScene`, debounced state file, `--select`, `--write-index` and `--snapshot`.
- `Samples/DesignSystem/Kit`: existing SwiftUI components, an AppKit `NSControl`, an `NSViewController` and a XIB view. The kit does not depend on UILens.
- `Samples/DesignSystem/Stories`: the explicit registry and the `DesignSystemCatalog` app.

## Commit

Not committed. The creator has not yet authorized commits, a branch or a PR.

## How it was checked

Host: Xcode 27.2, Swift 6.4.2, macOS 27.0.1 arm64.

- `swift test` at the root: 37 tests pass (22 core, 15 runtime and manager). They cover:
  - slug and ID rules;
  - a round trip of KMP `sample-index.json` to an identical JSON value;
  - schema version errors;
  - arg validation;
  - snapshot compatibility;
  - dry run;
  - persistence across a relaunch;
  - undo and redo;
  - variants;
  - canvas scale rules.
- `swift test --package-path Samples/DesignSystem/Stories`: 8 tests pass. They cover:
  - stable IDs;
  - an AppKit arg change that updates the same live `NSView` instance;
  - a XIB loaded through `NSNib`;
  - a missing nib that shows an error instead of crashing;
  - controller callbacks reaching the action log;
  - sources unchanged after editing every text arg.
- `scripts/check-release-isolation.sh`: the release build of the kit contains no UILens or story code.
- Two screenshots from `swift run DesignSystemCatalog --snapshot …`:
  - `docs/evidence/t1-appkit-button.png`: the AppKit story with restored overrides, at 200 % on a checkerboard;
  - `docs/evidence/t1-contacts-screen.png`: a SwiftUI screen at its 390×640 viewport, Fit.

## Not covered

- The Pixels mode was not checked on a 1× display: only the Retina host was available. The scale rule is unit-tested.
- The Figma file was not opened. The tokens come from KMP `design/tokens.md`.
