#!/usr/bin/env bash
# Package Analogue Pocket openFPGA release zip from dist/.
# Output: finn2k1.SEGASYS1_<version>_<date>.zip (Analogue naming).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST="$ROOT/dist"
CORE_JSON="$DIST/Cores/finn2k1.SEGASYS1/core.json"
OUT_DIR="${1:-$ROOT/release}"

if [[ ! -f "$CORE_JSON" ]]; then
  echo "Missing $CORE_JSON" >&2
  exit 1
fi
if [[ ! -f "$DIST/Cores/finn2k1.SEGASYS1/bitstream.rbf_r" ]]; then
  echo "Missing bitstream.rbf_r — run ./scripts/build.sh first" >&2
  exit 1
fi

meta="$(python3 - <<'PY' "$CORE_JSON"
import json, sys
c = json.load(open(sys.argv[1]))["core"]["metadata"]
print(c["author"])
print(c["shortname"])
print(c["version"])
print(c.get("date_release", "unknown"))
PY
)"
author="$(echo "$meta" | sed -n '1p')"
shortname="$(echo "$meta" | sed -n '2p')"
version="$(echo "$meta" | sed -n '3p')"
date_release="$(echo "$meta" | sed -n '4p')"

zip_name="${author}.${shortname}_${version}_${date_release}.zip"
stage="$OUT_DIR/.stage_$$"
mkdir -p "$OUT_DIR" "$stage"

# Pocket SD snapshot — only Pocket root folders, no ROMs/sys (copyrighted).
rsync -a \
  --exclude='.DS_Store' \
  --exclude='._*' \
  --exclude='*.rom' \
  --exclude='*.sys' \
  --exclude='*.ops' \
  "$DIST/Cores" "$DIST/Platforms" "$DIST/Assets" "$DIST/Presets" \
  "$stage/"

(
  cd "$stage"
  # Zip entries must be Cores/ Platforms/ Assets/ Presets/ at archive root
  rm -f "$OUT_DIR/$zip_name"
  zip -r -q "$OUT_DIR/$zip_name" Cores Platforms Assets Presets
)

rm -rf "$stage"

echo "Wrote $OUT_DIR/$zip_name"
unzip -l "$OUT_DIR/$zip_name" | head -40
echo "..."
unzip -l "$OUT_DIR/$zip_name" | tail -5
ls -lh "$OUT_DIR/$zip_name"
