# Profiling

Filled in by T10. The report schema is `Sources/UILensProtocol/Profiling.swift`.

## Panel

The Profiling tab measures the selected story, with its current args and environment, in the connected preview host.

- **Setup**: scenario (mount, arg change, interaction, observe), warm-up and measured iterations, timeout, label. For an arg change, type the values to alternate, separated by commas.
- **Start** (⌘↩) and **Stop** (⌘.). A stopped run keeps what was measured and is marked cancelled.
- **Metrics**: p50, p95, minimum, maximum and interquartile range (IQR, p75 − p25) of the measured warm iterations. Warm-up and cold samples are left out of these numbers but drawn in the chart: measured samples as dots, warm-up as rings, cold as diamonds. Open a metric for its chart, definition, mean and standard deviation.
- A metric that could not be measured says "Unknown" and why. It is never shown as 0.
- **Stalls**: the 50 longest; the export has all of them.
- **Export**: the JSON report as it is, or CSV.
- **Open Instruments** only starts Instruments. There is no public API to attach it to a process, so do that there: choose the Time Profiler template, attach to the preview host, record, then press Start in the panel. The intervals of the run show in the Points of Interest track of that template (subsystem `UILens`); there is no instrument to add.

When a run fails or the host stops, the report before it stays on screen, marked "Earlier run".

## Comparison

Keep a run as the baseline, or open a saved JSON report. For every metric UILens shows both medians, the difference and the difference in percent (none when the baseline is 0).

A change is **beyond the spread** when |median₂ − median₁| is larger than the IQR of the first run *and* larger than that of the second. Otherwise it is within the spread. Below 5 measured samples in either run there is no verdict. This is a rule of thumb for noise, not a significance test: repeat both runs before you act on it.

Two series are compared only when metric, unit and definition are the same. UILens warns when the runs differ in story, args, environment, scenario, warm-up, target, platform, OS version, device, configuration, UILens version, protocol or toolchain, when a toolchain was not recorded, and when a run did not complete. A different commit is not a warning: that is what a comparison is for.

## Budgets

A budget file limits one statistic of one metric for a story or for a title group. It is separate from the render budget of `uilens test`. There are no default budgets.

```json
{
  "schemaVersion": 1,
  "budgets": [
    { "story": "design-system/card--default", "metric": "mount.commit", "statistic": "p95", "limit": 16 },
    { "title": "Design System", "metric": "process.footprint", "statistic": "max", "limit": 104857600 }
  ]
}
```

- `story` is a story id; `title` is a title path and covers everything below it. A budget has exactly one of them.
- `statistic` is `p50`, `p95`, `mean`, `min` or `max` of the measured warm samples.
- `limit` is in the unit of the metric: milliseconds, bytes, count, percent or frames per second. It is a ceiling, and a floor for frames per second.
- A budget whose metric was not measured is not met.

Wall-clock limits depend on the machine. Use them on one machine that you know, not as a general CI gate.

## Command line

```
uilens profile --story design-system/card--default --output report.json \
  --scenario arg-change:selected=false,true --warmup 3 --repeat 20 --timeout 60000 \
  --csv samples.csv --compare before.json --budget budgets.json --release
```

It reads `uilens.json`, builds and starts the preview host, profiles one story and stops the host. `uilens profile --help` lists every option.

| Exit code | Meaning |
| --- | --- |
| 0 | Done |
| 1 | The build or the run failed, or, with `--budget`, a budget is exceeded or could not be checked |
| 64 | Wrong usage, such as an unknown story, arg or scenario, or a file that cannot be read |
| 130 | Cancelled |

Only `--budget` can fail a completed run. When the file has no budget for the story, the command says so on standard error and exits with 0. Ctrl-C asks the host to stop, waits up to 5 seconds for what it measured and writes that report, marked cancelled. A second Ctrl-C quits at once.

## Files

- **JSON** is the `ProfileReport` with every raw sample. A file with another `schemaVersion`, larger than 128 MB or with the same metric twice is refused; unknown keys are ignored and unknown metrics are shown like any other.
- **CSV** has one row per raw sample (RFC 4180, CRLF). A metric without samples has no rows. Text that a spreadsheet would run as a formula gets a leading apostrophe.
