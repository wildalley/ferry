#!/usr/bin/env bash
# Build the same pinned core as the other desktop package, for Linux x86_64.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/core-build-env.sh"
OUT="${OUT:-$CORE_SCRIPT_ROOT/build/linux-core/sing-box}"
mkdir -p "$(dirname "$OUT")"
OUT="$(cd "$(dirname "$OUT")" && pwd)/$(basename "$OUT")"
SRC="$(mktemp -d "${TMPDIR:-/tmp}/ferry-linux-core.XXXXXX")"
trap 'rm -rf -- "$SRC"' EXIT
prepare_core "$SRC"
cd "$SRC"
GOOS=linux GOARCH=amd64 CGO_ENABLED=0 go build -mod=readonly -trimpath -buildvcs=false \
  -tags "$CORE_TAGS" -ldflags "$CORE_LDFLAGS" -o "$OUT" ./cmd/sing-box
go version -m -json "$OUT" > "$OUT.build-info.json"
record_core "$SRC" "$OUT" "$OUT.build-info.json" "$OUT.sources.json"
echo "Built $OUT"
