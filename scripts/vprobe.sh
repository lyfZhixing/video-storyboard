#!/usr/bin/env bash
# vprobe.sh — 只读容器头：时长/分辨率/帧率/音轨/字幕轨。不花任何图片 token。
# 用法: vprobe.sh -i <video>
set -euo pipefail
die() { printf 'vprobe: %s\n' "$*" >&2; exit 1; }

IN=""
while getopts ":i:h" opt; do
  case "$opt" in
    i) IN=$OPTARG ;;
    h) sed -n '2,3p' "$0"; exit 0 ;;
    *) die "unknown option -$OPTARG" ;;
  esac
done
[ -n "$IN" ] || die "用法: vprobe.sh -i <video>"
[ -f "$IN" ] || die "文件不存在: $IN"

FFPROBE=${FFPROBE:-ffprobe}
command -v "$FFPROBE" >/dev/null 2>&1 || die "找不到 ffprobe（设 FFPROBE=/path/to/ffprobe）"

meta=$("$FFPROBE" -v error -select_streams v:0 \
  -show_entries stream=codec_name,width,height,r_frame_rate,avg_frame_rate \
  -of default=noprint_wrappers=1 "$IN" 2>/dev/null || true)
fmt=$("$FFPROBE" -v error -show_entries format=duration,size -of default=noprint_wrappers=1 "$IN" 2>/dev/null || true)
aud=$("$FFPROBE" -v error -select_streams a -show_entries stream=codec_name,channels -of csv=p=0 "$IN" 2>/dev/null | head -n1 || true)
sub=$("$FFPROBE" -v error -select_streams s -show_entries stream=codec_name -of csv=p=0 "$IN" 2>/dev/null | head -n1 || true)

get() { printf '%s\n' "$1" | awk -F= -v k="$2" '$1==k{print $2; exit}'; }
W=$(get "$meta" width); H=$(get "$meta" height)
FPS=$(get "$meta" r_frame_rate); case "$FPS" in 0/0|"") FPS=$(get "$meta" avg_frame_rate) ;; esac
DUR=$(get "$fmt" duration); SIZE=$(get "$fmt" size)
CODE=$(get "$meta" codec_name)

mmss() { awk -v t="$1" 'BEGIN{h=int(t/3600);m=int((t%3600)/60);s=int(t%60); if(h>0) printf "%d:%02d:%02d",h,m,s; else printf "%d:%02d",m,s}'; }
DUR_S=$(awk -v d="${DUR:-0}" 'BEGIN{printf "%.2f", d+0}')
FPS_N=$(awk -v f="${FPS:-0/1}" 'BEGIN{split(f,a,"/"); if(a[2]+0>0) printf "%.2f", a[1]/a[2]; else print "0"}')
MB=$(awk -v s="${SIZE:-0}" 'BEGIN{printf "%.1f", s/1048576}')
WIN=$(awk -v d="$DUR_S" 'BEGIN{printf "%d", (d+299)/300}')

echo "file      : $IN"
echo "duration  : $(mmss "$DUR_S") (${DUR_S}s)"
echo "video     : ${W:-?}x${H:-?} ${CODE:-?} ${FPS_N}fps"
echo "size      : ${MB} MiB"
if [ -n "$aud" ]; then echo "audio     : $aud"; else echo "audio     : (none)  <- 无音轨：只能读画面，别臆造台词"; fi
if [ -n "$sub" ]; then echo "subtitles : $sub"; else echo "subtitles : (none)"; fi
echo "windows   : 每窗 <=300s，共 ${WIN} 窗"
