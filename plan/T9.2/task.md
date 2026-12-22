---
status: in progress
priority: P0
complexity: 5
readiness: 0%
agent: Claude Code / claude-opus-5-6
---

# T9.2. Project onboarding and host builds

`uilens init`, `open`, `build`, `test`, `doctor` and the same flow in the desktop: detect the project, show what would change, write a development-only preview target, build only that.

Done when a clean package and an Xcode project are onboarded twice with the second run changing nothing; no unrelated file is touched; undo is documented; the cache key covers target, configuration, platform, toolchain, sources, dependencies and protocol; failures show file and line.

Check: `swift test --filter UILensProjectTests`, and onboarding a copy of the clean samples.
