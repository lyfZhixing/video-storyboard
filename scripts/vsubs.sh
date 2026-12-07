#!/usr/bin/env bash
# vsubs.sh — 把硬字幕（画面里烧死的字幕）按时间裁成条带，堆成一张竖长图。
# 用法: vsubs.sh -i in.mp4 -o subs.png [-s 0] [-d 300] [-n 20] [-b 0.86,0.995] [-w 1280]
#   -b 字幕带在画面高度的比例范围（y0,y1），常见 0.82,0.99
set -euo pipefail
die() { printf 'vsubs: %s\n' "$*" >&2; exit 1; }

IN=""; OUT=""; START=0; DUR=300; N=20; BAND="0.86,0.995"; W=1280
while getopts ":i:o:s:d:n:b:w:h" opt; do
  case "$opt" in
    i) IN=$OPTARG ;; o) OUT=$OPTARG ;; s) START=$OPTARG ;; d) DUR=$OPTARG ;;
    n) N=$OPTARG ;; b) BAND=$OPTARG ;; w) W=$OPTARG ;;
    h) sed -n '2,4p' "$0"; exit 0 ;;
    *) die "unknown option -$OPTARG" ;;
  esac
done
[ -n "$IN" ] && [ -n "$OUT" ] || die "用法: vsubs.sh -i in.mp4 -o subs.png [-s 0 -d 300 -n 20 -b 0.86,0.995]"
[ -f "$IN" ] || die "文件不存在: $IN"
FFMPEG=${FFMPEG:-ffmpeg}
command -v "$FFMPEG" >/dev/null 2>&1 || die "找不到 ffmpeg（设 FFMPEG=/path/to/ffmpeg）"

Y0=${BAND%,*}; Y1=${BAND#*,}
HF=$(awk -v a="$Y0" -v b="$Y1" 'BEGIN{printf "%.4f", b-a}')
[ "$(awk -v h="$HF" 'BEGIN{print (h>0)?1:0}')" = "1" ] || die "-b 要像 0.86,0.995（y0<y1）"
TMPD=$(mktemp -d); trap 'rm -rf "$TMPD"' EXIT
TEL=$(awk -v s="$START" -v d="$DUR" -v n="$N" 'BEGIN{for(i=0;i<n;i++) printf "%.3f\n", s+(i+0.5)*d/n}')
i=0
while IFS= read -r t; do
  [ -z "$t" ] && continue
  i=$((i+1)); idx=$(printf '%03d' "$i")
  "$FFMPEG" -hide_banner -loglevel error -nostdin -ss "$t" -i "$IN" -frames:v 1 \
    -vf "crop=w=iw:h=trunc(ih*$HF):x=0:y=trunc(ih*$Y0),scale=$W:-2" -y "$TMPD/$idx.png" || die "取条带失败 t=$t"
  printf 'strip %d\t%s\n' "$i" "$(awk -v t="$t" 'BEGIN{m=int(t/60);s=int(t%60); printf "%d:%02d",m,s}')" >&2
done <<< "$TEL"
"$FFMPEG" -hide_banner -loglevel error -nostdin -framerate 1 -i "$TMPD/%03d.png" \
  -vf "tile=1x$i:padding=0:margin=0" -frames:v 1 -y "$OUT" || die "堆叠失败"
printf 'vsubs: %s -> %s (%d strips, band=%s)\n' "$IN" "$OUT" "$i" "$BAND" >&2
