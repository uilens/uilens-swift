#!/usr/bin/env bash
# Writes .github/workflows/ci.yml from ci/workflow.cue with the cue that mise.toml pins.
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
out="$repo/.github/workflows/ci.yml"
mkdir -p "$(dirname "$out")"
{
  echo "# Generated from ci/workflow.cue by scripts/gen-ci.sh. Do not edit."
  (cd "$repo" && mise exec -- cue export ./ci -e workflow --out yaml)
} > "$out"
