---
status: todo
priority: P2
complexity: 3
readiness: 0%
agent:
---

# T7. Story macros and SwiftPM plugin commands

Mirror `uilens-annotations`, `uilens-ksp` and `uilens-gradle-plugin`: `UILensAnnotations` declares `@UILensStories`, `@UILensIgnore` and `@StoryTest`; `UILensMacros` (swift-syntax, approved) generates the same registry code an author would write by hand; `UILensPlugin` adds `swift package uilens-index`, `uilens-run` and `uilens-test-setup` on top of the `uilens` CLI.

## Done when

A sample stories type marked with `@UILensStories` registers without hand-written registry code, macro expansion tests cover valid and invalid declarations, and the three plugin commands run on the sample.
