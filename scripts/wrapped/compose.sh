#!/usr/bin/env bash
# Appends an optional bonus clip (with its own sound) to the silent animation.
#
#   compose.sh <main.mp4> <out.mp4> [clip] [rotate: cw|ccw|none]
#
# The clip is rotated if asked (phone videos recorded sideways), then cover-cropped
# to 1080x1920 and faded in. Without a clip the animation is copied as-is.
set -euo pipefail

main="${1:?usage: compose.sh <main.mp4> <out.mp4> [clip] [rotate]}"
out="${2:?}"
clip="${3:-}"
rotate="${4:-none}"

if [ -z "$clip" ]; then
  cp "$main" "$out"; echo "wrote $out"; exit 0
fi
[ -f "$clip" ] || { echo "clip not found: $clip" >&2; exit 1; }

case "$rotate" in
  cw) rot="transpose=1," ;;
  ccw) rot="transpose=2," ;;
  none) rot="" ;;
  *) echo "rotate must be cw, ccw or none" >&2; exit 1 ;;
esac

# Phone clips are often full-range (yuvj*); the range has to be said explicitly.
pix="$(ffprobe -v error -select_streams v:0 -show_entries stream=pix_fmt -of csv=p=0 "$clip")"
case "$pix" in yuvj*) in_range=pc ;; *) in_range=tv ;; esac
dur="$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$main")"

ffmpeg -y -loglevel error -i "$main" -i "$clip" -f lavfi -t "$dur" -i anullsrc=r=48000:cl=stereo \
  -filter_complex "[1:v]${rot}scale=1080:1920:force_original_aspect_ratio=increase:in_range=${in_range}:out_range=tv,crop=1080:1920,setsar=1,fps=30,format=yuv420p,fade=t=in:st=0:d=0.3[cv];[0:v]format=yuv420p,setsar=1[mv];[1:a]aresample=48000,aformat=channel_layouts=stereo[ca];[2:a]aformat=channel_layouts=stereo[sa];[mv][sa][cv][ca]concat=n=2:v=1:a=1[v][a]" \
  -map "[v]" -map "[a]" -c:v libx264 -preset slow -crf 18 -pix_fmt yuv420p -c:a aac -b:a 160k -movflags +faststart "$out"
echo "wrote $out"
