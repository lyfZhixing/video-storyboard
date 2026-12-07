#!/usr/bin/env bash
# vscan.sh — 扫镜头切点（ffmpeg scene 分数）。输出切点秒数到 stdout，一行一个。
# 用法: vscan.sh -i in.mp4 [-s 0] [-d 300] [-t 0.30] [-m 0.4] [-o cuts.txt]
#   -s 起点秒  -d 时长秒(默认到片尾)  -t 场景阈值(0.2 更敏感 / 0.4 更保守)  -m 合并间隔秒
set -euo pipefail
die() { printf 'vscan: %s\n' "$*" >&2; exit 1; }

IN=""; START=0; DUR=""; THR=0.30; GAP=0.4; OUT=""
while getopts ":i:s:d:t:m:o:h" opt; do
  case "$opt" in
    i) IN=$OPTARG ;; s) START=$OPTARG ;; d) DUR=$OPTARG ;;
    t) THR=$OPTARG ;; m) GAP=$OPTARG ;; o) OUT=$OPTARG ;;
    h) sed -n '2,5p' "$0"; exit 0 ;;
    *) die "unknown option -$OPTARG" ;;
  esac
done
[ -n "$IN" ] || die "用法: vscan.sh -i in.mp4 [-s 0] [-d 300] [-t 0.30]"
[ -f "$IN" ] || die "文件不存在: $IN"

FFMPEG=${FFMPEG:-ffmpeg}
command -v "$FFMPEG" >/dev/null 2>&1 || die "找不到 ffmpeg（设 FFMPEG=/path/to/ffmpeg）"

LOG=$(mktemp); TMP=$(mktemp)
trap 'rm -f "$LOG" "$TMP"' EXIT

ARGS=(-hide_banner -nostdin -loglevel info -ss "$START")
[ -n "$DUR" ] && ARGS+=(-t "$DUR")
ARGS+=(-i "$IN" -an -sn -vf "select='gt(scene,$THR)',showinfo" -f null -)
"$FFMPEG" "${ARGS[@]}" >/dev/null 2>"$LOG" || die "ffmpeg 执行失败（检查文件/参数）"

grep -o 'pts_time:[0-9.]*' "$LOG" 2>/dev/null | sed 's/pts_time://' | \
  awk -v o="$START" '{printf "%.3f\n", $1+o}' | \
  awk -v g="$GAP" 'BEGIN{prev=-1e9} {if($1-prev>=g){print; prev=$1}}' > "$TMP" || true

COUNT=$(wc -l < "$TMP" | tr -d ' ')
[ -n "$OUT" ] && cp "$TMP" "$OUT"
cat "$TMP"
SPAN=${DUR:-未知}
printf 'vscan: %s cuts over %ss (threshold=%s, merged<%.1fs)' "$COUNT" "$SPAN" "$THR" "$GAP" >&2
[ -n "$OUT" ] && printf ' -> %s' "$OUT" >&2
printf '\n' >&2
