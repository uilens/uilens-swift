---
status: todo
priority: P3
complexity: 5
readiness: 0%
agent:
---

# T8. Self catalog and expanded coverage

`Catalog/UILensCatalog` lists every UILens manager component and every sample screen as stories, in every relevant state, light and dark, side by side by toolkit, with the design tokens each one uses. It goes beyond the KMP Figma frames.

Extra pages, each with its own story group and a design note in `design/screens.md`:

- First run: an empty project, a guide to the first story, a missing or invalid index.
- Search: no results, many results, combined tag filters, a deep title tree.
- Inspector-heavy screens: a component with 20 or more args, grouped args, invalid input with error reasons.
- Mode A and Mode B in action: a live edit, the rebuilding overlay, a rebuild failure, a state restored after reload, a component removed after reload.
- Tests: all passing, mixed results, running, a crashed probe, a snapshot diff review.
- Settings, keyboard shortcuts, about and diagnostics.
- Platform layouts: macOS compact, regular and wide; iPhone portrait and landscape; iPad split view and Stage Manager; the largest Dynamic Type sizes.
- Edge pages: a XIB or storyboard that fails to load, a crashing component, very long text and right-to-left text.

States per component, where relevant: hover, pressed, focused, selected, dragging, disabled, read-only, error, warning, success, loading, empty, partial, overflow, increased contrast, reduced motion, reduced transparency, Dynamic Type, RTL and accent color. Contexts: sidebar, toolbar, popover, sheet, inspector, list row, grid cell, split view and full screen. Configurations: size classes, icon or text, badges and density. Each component also gets a state matrix page.

## Done when

`docs/coverage.md` lists component × states × contexts. Every listed component has named variants, a matrix entry, and goldens in light and dark.
