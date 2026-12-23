#!/usr/bin/env bash
# Writes .github/workflows/<name>.yml for every workflow in ci/*.cue with the cue that mise.toml pins.
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
out="$repo/.github/workflows"
header="# Generated from ci/*.cue by scripts/gen-ci.sh. Do not edit."
cd "$repo"
names="$(mise exec -- cue export ./ci -e names --out text)"
[ -n "$names" ] || { echo "gen-ci: no workflows in ci/" >&2; exit 1; }
mkdir -p "$out"
# A workflow that left the CUE files must not keep running from its old YAML.
grep -l -x -F -e "$header" "$out"/*.yml 2>/dev/null | while read -r old; do rm "$old"; done || true
for name in $names; do
  yaml="$(mise exec -- cue export ./ci -e "workflows.$name" --out yaml)"
  printf '%s\n%s\n' "$header" "$yaml" > "$out/$name.yml"
done
