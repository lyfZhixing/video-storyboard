#!/usr/bin/env bash
# vzoom.sh -- 按 plan.json 里的 cell 精确抽全分辨率帧（看小字/核对引用）。
# 用法: vzoom.sh -i in.mp4 -p plan.json --cell 3 [--cell 7] [-o zoom] [-w 1920] [--at mid|start|end]
#        vzoom.sh -i in.mp4 -p plan.json --sheet 1 [-o zoom]
#        vzoom.sh -i in.mp4 --time 640 [-o zoom]        # 不依赖 plan
set -euo pipefail
die() { printf 'vzoom: %s\n' "$*" >&2; exit 1; }

IN=""; PLAN=""; OUT="zoom"; W=1920; AT="mid"; CELLS_CSV=""; SHEET=""; TIME=""
while [ $# -gt 0 ]; do
  case "$1" in
    -i) IN=$2; shift 2 ;;
    -p) PLAN=$2; shift 2 ;;
    -o) OUT=$2; shift 2 ;;
    -w) W=$2; shift 2 ;;
    --at) AT=$2; shift 2 ;;
    --cell) CELLS_CSV="${CELLS_CSV:+$CELLS_CSV,}$2"; shift 2 ;;
    --sheet) SHEET=$2; shift 2 ;;
    --time) TIME=$2; shift 2 ;;
    -h) sed -n '2,6p' "$0"; exit 0 ;;
    *) die "未知参数: $1" ;;
  esac
done
[ -n "$IN" ] || die "用法: vzoom.sh -i in.mp4 -p plan.json --cell 3 [--cell 7]"
[ -f "$IN" ] || die "文件不存在: $IN"
[ -n "$TIME" ] || { [ -n "$PLAN" ] && [ -f "$PLAN" ] || die "需要 -p plan.json 或 --time 秒"; }
PY=""
for _c in "${PYTHON:-}" python3 python; do
  [ -n "$_c" ] && command -v "$_c" >/dev/null 2>&1 && { PY=$_c; break; }
done
[ -n "$PY" ] || die "需要 python3（解析 plan.json；可用 PYTHON=/path/to/python 指定）"
FFMPEG=${FFMPEG:-ffmpeg}
command -v "$FFMPEG" >/dev/null 2>&1 || die "找不到 ffmpeg（设 FFMPEG=/path/to/ffmpeg）"
mkdir -p "$OUT"

if [ -n "$TIME" ]; then
  name=$(printf '%s' "$TIME" | sed 's/[^0-9]/_/g')
  "$FFMPEG" -hide_banner -loglevel error -nostdin -ss "$TIME" -i "$IN" -frames:v 1 \
    -vf "scale=$W:-2" -q:v 2 -y "$OUT/time_${name}.jpg" || die "抽帧失败 t=$TIME"
  printf 'time %ss -> %s\n' "$TIME" "$OUT/time_${name}.jpg"
  exit 0
fi

mapfile -t ROWS < <("$PY" - "$PLAN" "$CELLS_CSV" "$SHEET" "$AT" <<'PY'
import json
import sys

plan = json.load(open(sys.argv[1], encoding="utf-8"))
cells_csv, sheet, at = sys.argv[2], sys.argv[3], sys.argv[4]
want = set()
for part in cells_csv.split(","):
    part = part.strip()
    if part:
        want.add(int(part))
if sheet:
    want |= {c["id"] for s in plan["sheets"] if str(s["index"]) == str(sheet) for c in s["cells"]}
for s in plan["sheets"]:
    for c in s["cells"]:
        if c["id"] not in want:
            continue
        if at == "start":
            t = c["t_start"]
        elif at == "end":
            t = max(c["t_start"], c["t_end"] - 0.05)
        else:
            t = c["t_mid"]
        print("%d\t%.3f\t%.3f\t%.3f" % (c["id"], t, c["t_start"], c["t_end"]))
PY
)
[ "${#ROWS[@]}" -gt 0 ] || die "plan 里没有匹配的 cell"

mmss() { awk -v t="$1" 'BEGIN{h=int(t/3600);m=int((t%3600)/60);s=int(t%60); if(h>0) printf "%d:%02d:%02d",h,m,s; else printf "%d:%02d",m,s}'; }
for row in "${ROWS[@]}"; do
  IFS=$'\t' read -r id t a b <<< "$row"
  f="$OUT/cell_${id}_$(printf '%s' "$t" | sed 's/[^0-9]/_/g').jpg"
  "$FFMPEG" -hide_banner -loglevel error -nostdin -ss "$t" -i "$IN" -frames:v 1 \
    -vf "scale=$W:-2" -q:v 2 -y "$f" || die "抽帧失败 cell=$id t=$t"
  printf 'cell %-4s %s-%s  t=%ss -> %s\n' "$id" "$(mmss "$a")" "$(mmss "$b")" "$t" "$f"
done
