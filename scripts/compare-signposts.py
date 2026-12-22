#!/usr/bin/env python3
"""Compares a ProfileReport with the signpost intervals Instruments recorded for the same run.

  xcrun xctrace record --instrument 'Points of Interest' --output run.trace --target-stdout run.json \\
      --launch -- .build/release/UILensProfilerHarness profile fixtures/swift-ui--fast mount 20 3
  scripts/compare-signposts.py run.trace run.json

Prints one CSV row per interval to stdout and a summary per metric to stderr."""
import collections
import json
import subprocess
import sys
import xml.etree.ElementTree as ElementTree

trace, output = sys.argv[1], open(sys.argv[2]).read()
# xctrace mirrors the system log of the process into its output, ahead of the report.
report = json.loads(output[("\n" + output).index("\n{\n"):])
# Two instruments that record the same signposts give two equal tables.
query = '(/trace-toc/run[@number="1"]/data/table[@schema="os-signpost" and @category="PointsOfInterest"])[1]'
xml = subprocess.run(["xcrun", "xctrace", "export", "--input", trace, "--xpath", query], check=True, capture_output=True).stdout
root = ElementTree.fromstring(xml)
# xctrace writes a value once, at any depth, and refers to it afterwards.
known = {e.get("id"): e for e in root.iter() if e.get("id")}
begun = {}
intervals = collections.defaultdict(list)
for row in root.iter("row"):
    fields = {}
    for cell in row:
        cell = known[cell.get("ref")] if cell.get("ref") else cell
        fields.setdefault(cell.tag, cell.text or cell.get("fmt"))
    if fields.get("subsystem") != "UILens":
        continue
    key = (fields["signpost-name"], fields["os-signpost-identifier"])
    time = int(fields["event-time"])
    if fields["event-type"] == "Begin":
        begun[key] = time
    elif fields["event-type"] == "End":
        intervals[key[0]].append((time - begun.pop(key)) / 1e6)

print("metric,iteration,report_ms,signpost_ms")
failed = False
for series in report["series"]:
    name, samples = series["metric"], series["samples"]
    if name not in intervals:
        continue
    if not samples:
        print(f"{name:16} {series['availability']['state']}: {series['availability'].get('reason')}", file=sys.stderr)
        continue
    if len(samples) != len(intervals[name]):
        failed = True
        print(f"{name}: {len(samples)} samples, {len(intervals[name])} signposts", file=sys.stderr)
        continue
    for sample, traced in zip(samples, intervals[name]):
        print(f"{name},{sample['iteration']},{sample['value']:.4f},{traced:.4f}")
    gaps = [t - s["value"] for s, t in zip(samples, intervals[name])]
    print(f"{name:16} n={len(gaps):3} signpost minus report, ms: min {min(gaps):.4f} max {max(gaps):.4f}", file=sys.stderr)
sys.exit(failed)
