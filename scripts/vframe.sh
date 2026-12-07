#!/usr/bin/env bash
# vframe.sh — 按时间点抽全分辨率关键帧（用于看清宫格里糊掉的代码/界面小字）。
# 用法: vframe.sh -i in.mp4 -o outdir -t 12.5 [-t 33] [-w 1600]
set -euo pipefail
die() { printf 'vframe: %s\n' "$*" >&2; exit 1; }

IN=""; OUTDIR="."; W=0; TIMES=()
while [ $# -gt 0 ]; do
  case "$1" in
    -i) IN=$2; shift 2 ;;
    -o) OUTDIR=$2; shift 2 ;;
    -w) W=$2; shift 2 ;;
    -t) TIMES+=("$2"); shift 2 ;;
    -h) sed -n '2,3p' "$0"; exit 0 ;;
    *) die "未知参数: $1" ;;
  esac
done
[ -n "$IN" ] || die "用法: vframe.sh -i in.mp4 -o outdir -t 12.5 [-t 33]"
[ -f "$IN" ] || die "文件不存在: $IN"
[ "${#TIMES[@]}" -gt 0 ] || die "至少给一个 -t <秒>"
FFMPEG=${FFMPEG:-ffmpeg}
command -v "$FFMPEG" >/dev/null 2>&1 || die "找不到 ffmpeg（设 FFMPEG=/path/to/ffmpeg）"
mkdir -p "$OUTDIR"

for t in "${TIMES[@]}"; do
  name=$(printf '%s' "$t" | sed 's/[^0-9]/_/g')
  out="$OUTDIR/t_${name}.jpg"
  if [ "$W" -gt 0 ] 2>/dev/null; then SCALE=(-vf "scale=$W:-2"); else SCALE=(); fi
  "$FFMPEG" -hide_banner -loglevel error -nostdin -ss "$t" -i "$IN" -frames:v 1 "${SCALE[@]}" -q:v 2 -y "$out" \
    || die "抽帧失败 t=$t"
  printf 'frame %ss -> %s\n' "$t" "$out"
done
