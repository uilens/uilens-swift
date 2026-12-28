#!/usr/bin/env bash
# Prints the UILens version, or with --protocol the protocol version, as the sources declare them,
# so packaging never holds a second copy of either.
set -euo pipefail
source_file="$(cd "$(dirname "$0")/.." && pwd)/Sources/UILensProtocol/Handshake.swift"
case "${1:-}" in
  "") value="$(sed -n '/enum UILensVersion/,/^}/s/.*static let current = "\([^"]*\)".*/\1/p' "$source_file")" ;;
  --protocol) value="$(sed -n 's/.*static let current = ProtocolVersion(\([0-9]*\), \([0-9]*\)).*/\1.\2/p' "$source_file")" ;;
  *) echo "Usage: scripts/version.sh [--protocol]" >&2; exit 64 ;;
esac
[[ "$value" =~ ^[0-9]+\.[0-9]+(\.[0-9]+(-[a-z]+\.[0-9]+)?)?$ ]] || { echo "No version found in $source_file (got '$value')" >&2; exit 1; }
echo "$value"
