#!/usr/bin/env bash
# Writes .github/workflows/<name>.yml for every workflow in ci/*.cue with the cue that mise.toml pins.
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
out="$repo/.github/workflows"
header="# Generated from ci/*.cue by scripts/gen-ci.sh. Do not edit."
cd "$repo"
names="$(mise exec -- cue export ./ci -e names --out text)"
[ -n "$names" ] || { echo "gen-ci: no workflows in ci/" >&2; exit 1; }
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
# A failed export must not leave the checked-in workflow set half-generated.
for name in $names; do
  [[ "$name" =~ ^[A-Za-z0-9_-]+$ ]] || { echo "gen-ci: invalid workflow name $name" >&2; exit 1; }
  [ ! -e "$stage/$name.yml" ] || { echo "gen-ci: duplicate workflow $name" >&2; exit 1; }
  if [ -e "$out/$name.yml" ] && ! grep -qxF "$header" "$out/$name.yml"; then
    echo "gen-ci: refusing to replace a non-generated workflow: $name" >&2
    exit 1
  fi
  yaml="$(mise exec -- cue export ./ci -e "workflows.$name" --out yaml)"
  printf '%s\n%s\n' "$header" "$yaml" > "$stage/$name.yml"
done
mkdir -p "$out"
for generated in "$stage"/*.yml; do
  cp "$generated" "$out/$(basename "$generated")"
done
# A workflow that left the CUE files must not keep running from its old YAML.
for old in "$out"/*.yml; do
  if grep -qxF "$header" "$old" && [ ! -e "$stage/$(basename "$old")" ]; then rm "$old"; fi
done
