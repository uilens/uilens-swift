# T10.2. Done

Merged with [PR 4](https://github.com/uilens/uilens-swift/pull/4) and [PR 8](https://github.com/uilens/uilens-swift/pull/8).

## What was done

- `UILensProfile`: summaries from raw samples, comparison with warnings when two reports are not comparable, budgets, JSON and CSV.
- The Profiling tab and `uilens profile`. A metric that was not measured is shown as unknown with its reason, never as zero.

## How it was checked

- `swift test --filter UILensProfileTests` and renders of every state of the panel in light and dark.
- By hand in the packaged desktop: a profile of a remote host, comparison with a baseline, a host killed in the middle of a run, a declared interaction on an iOS host. `uilens profile` is a stage of `scripts/e2e-desktop.sh`.

## Not covered

- Comparison is a rule of thumb for noise, not a significance test.
