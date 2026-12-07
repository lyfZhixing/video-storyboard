#!/usr/bin/env bash
# vsheet.sh — 把若干采样帧拼成一张带时间码的宫格图，并打印「格号 -> 时间」清单。
# 用法: vsheet.sh -i in.mp4 -o sheet.png [-s 0] [-d 300] [-n 9] [-c 3] [-w 640] [--times file] [--no-label]
#   -s 窗口起点秒  -d 窗口时长秒  -n 帧数  -c 列数  -w 每格宽(px)  --times: 每行 "秒" 或 "秒<TAB>备注"
set -euo pipefail
die() { printf 'vsheet: %s\n' "$*" >&2; exit 1; }

IN=""; OUT=""; START=0; DUR=300; N=9; COLS=3; CW=640; TIMES=""; LABEL=1
while [ $# -gt 0 ]; do
  case "$1" in
    -i) IN=$2; shift 2 ;;
    -o) OUT=$2; shift 2 ;;
    -s) START=$2; shift 2 ;;
    -d) DUR=$2; shift 2 ;;
    -n) N=$2; shift 2 ;;
    -c) COLS=$2; shift 2 ;;
    -w) CW=$2; shift 2 ;;
    --times) TIMES=$2; shift 2 ;;
    --no-label) LABEL=0; shift ;;
    -h) sed -n '2,4p' "$0"; exit 0 ;;
    *) die "未知参数: $1" ;;
  esac
done
[ -n "$IN" ] && [ -n "$OUT" ] || die "用法: vsheet.sh -i in.mp4 -o sheet.png [-s 0 -d 300 -n 9 -c 3 -w 640]"
[ -f "$IN" ] || die "文件不存在: $IN"

FFMPEG=${FFMPEG:-ffmpeg}; FFPROBE=${FFPROBE:-ffprobe}
command -v "$FFMPEG" >/dev/null 2>&1 || die "找不到 ffmpeg（设 FFMPEG=/path/to/ffmpeg）"

dims=$("$FFPROBE" -v error -select_streams v:0 -show_entries stream=width,height -of csv=p=0:s=x "$IN" 2>/dev/null | head -n1)
SW=${dims%x*}; SH=${dims#*x}
case "${SW:-}" in ''|*[!0-9]*) SW=16; SH=9 ;; esac
CH=$(awk -v cw="$CW" -v sw="$SW" -v sh="$SH" 'BEGIN{h=cw*sh/sw; if(h<16) h=16; printf "%d", (h%2==1)?h+1:h}')
FS=$(awk -v cw="$CW" 'BEGIN{f=int(cw/18); if(f<12) f=12; print f}')

TMPD=$(mktemp -d); trap 'rm -rf "$TMPD"' EXIT
TIMES_ARR=(); LABELS=()
if [ -n "$TIMES" ]; then
  [ -f "$TIMES" ] || die "找不到 --times 文件: $TIMES"
  while IFS= read -r line; do
    [ -z "${line// }" ] && continue
    t=$(printf '%s' "$line" | awk -F'\t| +' '{print $1}')
    lab=$(printf '%s' "$line" | awk -F'\t' 'NF>1{print $2}')
    TIMES_ARR+=("$t"); LABELS+=("${lab:-}")
  done < "$TIMES"
else
  TEL=$(awk -v s="$START" -v d="$DUR" -v n="$N" 'BEGIN{for(i=0;i<n;i++) printf "%.3f\n", s+(i+0.5)*d/n}')
  while IFS= read -r t; do TIMES_ARR+=("$t"); LABELS+=(""); done <<< "$TEL"
fi
N=${#TIMES_ARR[@]}
[ "$N" -gt 0 ] || die "采样点为空"

# 字体（drawtext 需要 libfreetype；找不到字体就退化为无标签，靠清单里的顺序定位）
FONT=""
if [ "$LABEL" = 1 ]; then
  for f in "${FONT_FILE:-}" "C:/Windows/Fonts/arial.ttf" "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf" "/usr/share/fonts/TTF/DejaVuSans.ttf" "/System/Library/Fonts/Supplemental/Arial.ttf"; do
    [ -n "$f" ] || continue
    msys=$(printf '%s' "$f" | sed 's#^C:/#/c/#')
    if [ -f "$f" ] || [ -f "$msys" ]; then FONT="$f"; break; fi
  done
fi
mmss() { awk -v t="$1" 'BEGIN{h=int(t/3600);m=int((t%3600)/60);s=int(t%60); if(h>0) printf "%d:%02d:%02d",h,m,s; else printf "%d:%02d",m,s}'; }

i=0
while [ "$i" -lt "$N" ]; do
  t="${TIMES_ARR[$i]}"
  idx=$(printf '%03d' $((i+1)))
  CEL=$(mmss "$t")
  VF="scale=$CW:$CH"
  if [ -n "$FONT" ]; then
    fp=${FONT//:/\\:}; lb=${CEL//:/\\:}
    VF="$VF,drawtext=fontfile='$fp':text='$lb':x=8:y=h-th-8:fontsize=$FS:fontcolor=white:box=1:boxcolor=black@0.55:boxborderw=6"
  fi
  "$FFMPEG" -hide_banner -loglevel error -nostdin -ss "$t" -i "$IN" -frames:v 1 -vf "$VF" -y "$TMPD/$idx.png" \
    || die "取帧失败: t=$t"
  i=$((i+1))
done

ROWS=$(( (N + COLS - 1) / COLS ))
if [ "$N" -eq 1 ]; then
  cp "$TMPD/001.png" "$OUT"
else
  "$FFMPEG" -hide_banner -loglevel error -nostdin -framerate 1 -i "$TMPD/%03d.png" \
    -vf "tile=${COLS}x${ROWS}:padding=4:margin=8:color=black" -frames:v 1 -y "$OUT" \
    || die "拼图失败"
fi

# 清单：格号 -> 起始时间（中点采样，误差 = 半格时长）
i=0
while [ "$i" -lt "$N" ]; do
  idx=$((i+1)); t="${TIMES_ARR[$i]}"; lab="${LABELS[$i]}"
  printf 'cell %d\t%s\t%s\n' "$idx" "$(mmss "$t")" "${lab}"
  i=$((i+1))
done
printf 'vsheet: %s -> %s (%dx%d cells, cell %dx%d)\n' "$IN" "$OUT" "$COLS" "$ROWS" "$CW" "$CH" >&2
