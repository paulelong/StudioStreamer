#!/usr/bin/env bash
set -euo pipefail
URL="${1:-http://192.168.50.54/listen.html}"
OUT="${2:-$HOME/guest-listening/fallback-qr.png}"
mkdir -p "$(dirname "$OUT")"
qrencode -o "$OUT" -s 10 "$URL"
echo "QR written to $OUT"
