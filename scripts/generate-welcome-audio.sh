#!/usr/bin/env bash
set -euo pipefail

VOICE_DIR="$HOME/piper-voices"
VOICE_MODEL="$VOICE_DIR/en_US-lessac-medium.onnx"
OUT_DIR="$HOME/guest-listening"
TEXT="Welcome to Paulys Hotel and Streaming Service"

mkdir -p "$VOICE_DIR" "$OUT_DIR"

if [ ! -f "$VOICE_MODEL" ]; then
  curl -fsSL -o "$VOICE_MODEL" \
    "https://huggingface.co/rhasspy/piper-voices/resolve/main/en/en_US/lessac/medium/en_US-lessac-medium.onnx"
  curl -fsSL -o "$VOICE_MODEL.json" \
    "https://huggingface.co/rhasspy/piper-voices/resolve/main/en/en_US/lessac/medium/en_US-lessac-medium.onnx.json"
fi

echo "$TEXT" | piper --model "$VOICE_MODEL" --output_file "$OUT_DIR/welcome.wav"

ffmpeg -y -i "$OUT_DIR/welcome.wav" \
  -f lavfi -t 2 -i anullsrc=r=22050:cl=mono \
  -filter_complex "[0:a][1:a]concat=n=2:v=0:a=1[out]" -map "[out]" \
  "$OUT_DIR/loop_unit.wav"

echo "Generated $OUT_DIR/loop_unit.wav"
