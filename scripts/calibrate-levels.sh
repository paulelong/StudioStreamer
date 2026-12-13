#!/usr/bin/env bash
# Level check for the studio feed. Run on studiostreamer (not Windows).
#
#   calibrate-levels.sh [tone|program] [seconds]
#
# tone    (default) steady 1 kHz sine at -18 dBFS from the DAW; expects
#         peak ~ -18 dBFS and the Icecast stream within 1 dB of the capture.
# program real mix material; expects peaks between -12 and -6 dBFS.
#
# Measures two points: the 2i2 capture node (what pw-record sees) and the
# live Icecast /studio.mp3 mount (what guests hear). See
# docs/architecture/audio-calibration.md.
set -euo pipefail

MODE="${1:-tone}"
SECS="${2:-10}"
NODE="alsa_input.hw_Gen_0"
STREAM_URL="http://localhost:8000/studio.mp3"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

case "$MODE" in
  tone)    TARGET_LO=-19.5; TARGET_HI=-16.5 ;;
  program) TARGET_LO=-12;   TARGET_HI=-6 ;;
  *) echo "usage: $0 [tone|program] [seconds]" >&2; exit 2 ;;
esac

FAIL=0
pass() { printf 'PASS  %s\n' "$*"; }
fail() { printf 'FAIL  %s\n' "$*"; FAIL=1; }

# max_volume / mean_volume (dB) for one ffmpeg input + filter.
measure() { # <field> <ffmpeg args...>
  local field="$1"; shift
  ffmpeg -hide_banner -nostats "$@" -f null - 2>&1 \
    | sed -n "s/.*${field}: \(-\?[0-9.]*\) dB.*/\1/p" | head -1
}

in_range() { awk -v v="$1" -v lo="$2" -v hi="$3" 'BEGIN{exit !(v>=lo && v<=hi)}'; }

# --- 1. 2i2 capture node ---------------------------------------------------
# Capture first: `pw-dump | grep -q` dies of SIGPIPE under pipefail.
PW_DUMP="$(pw-dump)"
grep -q "\"node.name\": \"$NODE\"" <<<"$PW_DUMP" \
  || { echo "2i2 node $NODE not found (unplugged, or MSD mode still on?)" >&2; exit 1; }

echo "Capturing ${SECS}s from $NODE ..."
timeout -s INT "$SECS" pw-record --raw --target "$NODE" \
  -P "{ node.dont-reconnect = true }" --channels 4 --format s32 --rate 48000 - \
  > "$TMP/capture.raw" || true
[ -s "$TMP/capture.raw" ] || { echo "no audio captured" >&2; exit 1; }

declare -A PEAK
for ch in 0 1 2 3; do
  PEAK[$ch]="$(measure max_volume -f s32le -ar 48000 -ac 4 -i "$TMP/capture.raw" \
    -af "pan=mono|c0=c${ch},volumedetect")"
done
echo "Capture peaks (dBFS): in1=${PEAK[0]:--inf} in2=${PEAK[1]:--inf} aux2=${PEAK[2]:--inf} aux3=${PEAK[3]:--inf}"

for ch in 0 1; do
  p="${PEAK[$ch]:-}"
  if [ -z "$p" ]; then
    fail "input $((ch+1)): silent (MSD mode on? tone not playing?)"
  elif in_range "$p" "$TARGET_LO" "$TARGET_HI"; then
    pass "input $((ch+1)) peak $p dBFS within [$TARGET_LO, $TARGET_HI]"
  else
    fail "input $((ch+1)) peak $p dBFS outside [$TARGET_LO, $TARGET_HI]"
  fi
done

if [ -n "${PEAK[0]:-}" ] && [ -n "${PEAK[1]:-}" ]; then
  if awk -v a="${PEAK[0]}" -v b="${PEAK[1]}" 'BEGIN{d=a-b; exit !(d<=0.5 && d>=-0.5)}'; then
    pass "L/R match within 0.5 dB"
  else
    fail "L/R differ by more than 0.5 dB (${PEAK[0]} vs ${PEAK[1]})"
  fi
fi

# --- 2. Icecast stream -----------------------------------------------------
echo "Recording ${SECS}s from $STREAM_URL ..."
if ffmpeg -hide_banner -loglevel error -y -t "$SECS" -i "$STREAM_URL" "$TMP/stream.wav"; then
  SP="$(measure max_volume -i "$TMP/stream.wav" -af volumedetect)"
  echo "Stream peak (dBFS): ${SP:--inf}"
  if [ -z "$SP" ]; then
    fail "stream: silent"
  elif [ "$MODE" = tone ]; then
    # Steady tone: capture and stream windows are comparable.
    if awk -v s="$SP" -v c="${PEAK[0]:--99}" 'BEGIN{d=s-c; exit !(d<=1.0 && d>=-1.0)}'; then
      pass "stream peak $SP within 1 dB of capture (${PEAK[0]:-n/a})"
    else
      fail "stream peak $SP differs >1 dB from capture (${PEAK[0]:-n/a}) - check gain/filters in the chain"
    fi
  elif in_range "$SP" "$TARGET_LO" "$TARGET_HI"; then
    pass "stream peak $SP dBFS within [$TARGET_LO, $TARGET_HI]"
  else
    fail "stream peak $SP dBFS outside [$TARGET_LO, $TARGET_HI]"
  fi
else
  fail "could not read $STREAM_URL (is icecast-source-studio running?)"
fi

[ "$FAIL" -eq 0 ] && echo "RESULT: PASS" || echo "RESULT: FAIL"
exit "$FAIL"
