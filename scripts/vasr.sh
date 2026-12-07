#!/usr/bin/env bash
# vasr.sh -- 台词/字幕链路：抽音轨 -> ASR -> SRT ->（可选）按 plan.json 对齐到格。
# 用法: vasr.sh -i in.mp4 [-o outdir] [--plan plan.json] [--lang zh] [--model small]
#              [--backend auto|faster-whisper|whisper|whisper-cpp|api] [--print]
# 后端选择顺序（auto）：faster-whisper(python) -> openai-whisper CLI -> whisper.cpp -> OpenAI 兼容 API
set -euo pipefail
die() { printf 'vasr: %s\n' "$*" >&2; exit 1; }

IN=""; OUT="asr"; PLAN=""; LANG_="zh"; MODEL="small"; BACKEND="auto"; PRINT=0
while [ $# -gt 0 ]; do
  case "$1" in
    -i) IN=$2; shift 2 ;;
    -o) OUT=$2; shift 2 ;;
    --plan) PLAN=$2; shift 2 ;;
    --lang) LANG_=$2; shift 2 ;;
    --model) MODEL=$2; shift 2 ;;
    --backend) BACKEND=$2; shift 2 ;;
    --print) PRINT=1; shift ;;
    -h) sed -n '2,5p' "$0"; exit 0 ;;
    *) die "未知参数: $1" ;;
  esac
done
[ -n "$IN" ] || die "用法: vasr.sh -i in.mp4 [-o outdir] [--plan plan.json]"
[ -f "$IN" ] || die "文件不存在: $IN"
FFMPEG=${FFMPEG:-ffmpeg}; FFPROBE=${FFPROBE:-ffprobe}
command -v "$FFMPEG" >/dev/null 2>&1 || die "找不到 ffmpeg"
command -v "$FFPROBE" >/dev/null 2>&1 || die "找不到 ffprobe"
PY=""
for _c in "${PYTHON:-}" python3 python; do
  [ -n "$_c" ] && command -v "$_c" >/dev/null 2>&1 && { PY=$_c; break; }
done
[ -n "$PY" ] || die "需要 python3（写 SRT / 对齐格；可用 PYTHON=/path/to/python 指定）"
mkdir -p "$OUT"

if ! "$FFPROBE" -v error -select_streams a -show_entries stream=codec_name -of csv=p=0 "$IN" | grep -q .; then
  die "这个文件没有音轨（DASH 的 m4s 常常音视频分离）。硬字幕请用 vsubs.sh，或先补下音频轨"
fi
WAV="$OUT/audio-16k.wav"
"$FFMPEG" -hide_banner -loglevel error -nostdin -y -i "$IN" -vn -ac 1 -ar 16000 "$WAV" || die "抽音轨失败"

HAVE_FW=0; HAVE_WH=0; HAVE_CPP=0
"$PY" -c "import faster_whisper" >/dev/null 2>&1 && HAVE_FW=1
command -v whisper >/dev/null 2>&1 && HAVE_WH=1
if command -v whisper-cli >/dev/null 2>&1; then HAVE_CPP=1; CPP_BIN=whisper-cli
elif command -v whisper.cpp >/dev/null 2>&1; then HAVE_CPP=1; CPP_BIN=whisper.cpp
elif command -v main >/dev/null 2>&1; then HAVE_CPP=1; CPP_BIN=main
fi
WH=$(command -v whisper 2>/dev/null || true)

pick() {
  case "$BACKEND" in
    faster-whisper) [ "$HAVE_FW" = 1 ] || die "没装 faster-whisper（pip install faster-whisper）"; echo fw ;;
    whisper) [ "$HAVE_WH" = 1 ] || die "没装 openai-whisper（pip install -U openai-whisper）"; echo wh ;;
    whisper-cpp) [ "$HAVE_CPP" = 1 ] || die "找不到 whisper-cli/whisper.cpp/main"; echo cpp ;;
    api) echo api ;;
    auto)
      if [ "$HAVE_FW" = 1 ]; then echo fw
      elif [ "$HAVE_WH" = 1 ]; then echo wh
      elif [ "$HAVE_CPP" = 1 ]; then echo cpp
      else echo api; fi ;;
    *) die "未知 backend: $BACKEND（auto|faster-whisper|whisper|whisper-cpp|api）" ;;
  esac
}
BK=$(pick)
SRT="$OUT/audio.srt"
echo "vasr: backend=$BK model=$MODEL lang=$LANG_" >&2

case "$BK" in
  fw)
    "$PY" - "$WAV" "$SRT" "$MODEL" "$LANG_" <<'PY'
import os
import sys
from faster_whisper import WhisperModel

wav, srt, model, lang = sys.argv[1:5]
m = WhisperModel(model, device=os.environ.get("VASR_DEVICE", "cpu"),
                 compute_type=os.environ.get("VASR_COMPUTE", "int8"))
segs, info = m.transcribe(wav, language=None if lang in ("auto", "") else lang, vad_filter=True)


def ts(t):
    h = int(t // 3600)
    mi = int((t % 3600) // 60)
    s = t % 60
    return "%02d:%02d:%02d,%03d" % (h, mi, int(s), int(round((s - int(s)) * 1000)))


lines = []
for i, seg in enumerate(segs, 1):
    lines.append("%d\n%s --> %s\n%s\n" % (i, ts(seg.start), ts(seg.end), seg.text.strip()))
with open(srt, "w", encoding="utf-8") as fh:
    fh.write("\n".join(lines))
print(len(lines))
PY
    ;;
  wh)
    "$WH" "$WAV" --model "$MODEL" --language "$LANG_" --output_format srt \
      --output_dir "$OUT" --verbose False >/dev/null 2>&1 || die "openai-whisper 转写失败"
    base=$(basename "$WAV" .wav).srt
    [ -f "$OUT/$base" ] && mv -f "$OUT/$base" "$SRT"
    ;;
  cpp)
    [ -n "${VASR_CPP_MODEL:-}" ] || die "whisper.cpp 需要 VASR_CPP_MODEL=/path/ggml-small.bin"
    "$CPP_BIN" -m "${VASR_CPP_MODEL}" -f "$WAV" -l "$LANG_" -osrt -of "${SRT%.srt}" >/dev/null 2>&1 \
      || die "whisper.cpp 转写失败"
    ;;
  api)
    KEY="${OPENAI_API_KEY:-${DSH_ASR_KEY:-}}"
    [ -n "$KEY" ] || die "没有 ASR 后端：pip install faster-whisper，或设 OPENAI_API_KEY / DSH_ASR_KEY"
    URL="${VASR_API_URL:-https://api.openai.com/v1/audio/transcriptions}"
    J="$OUT/audio.json"
    curl -sS -X POST "$URL" -H "Authorization: Bearer $KEY" \
      -F "file=@$WAV" -F "model=${VASR_API_MODEL:-whisper-1}" \
      -F "response_format=verbose_json" -F "language=$LANG_" > "$J" || die "API 请求失败"
    "$PY" - "$J" "$SRT" <<'PY'
import json
import sys

data = json.load(open(sys.argv[1], encoding="utf-8"))
segs = data.get("segments") or []
if not segs and data.get("text"):
    segs = [{"start": 0, "end": 0, "text": data["text"]}]


def ts(t):
    h = int(t // 3600)
    mi = int((t % 3600) // 60)
    s = t % 60
    return "%02d:%02d:%02d,%03d" % (h, mi, int(s), int(round((s - int(s)) * 1000)))


lines = []
for i, seg in enumerate(segs, 1):
    lines.append("%d\n%s --> %s\n%s\n" % (i, ts(seg.get("start", 0)), ts(seg.get("end", 0)), str(seg.get("text", "")).strip()))
with open(sys.argv[2], "w", encoding="utf-8") as fh:
    fh.write("\n".join(lines))
print(len(lines))
PY
    ;;
esac
[ -s "$SRT" ] || die "没有生成 SRT（检查后端输出）"
echo "vasr: srt -> $SRT" >&2
if [ "$PRINT" = 1 ]; then sed -n '1,80p' "$SRT"; fi

if [ -n "$PLAN" ]; then
  [ -f "$PLAN" ] || die "找不到 plan.json: $PLAN"
  MD="$OUT/cells.md"
  "$PY" - "$PLAN" "$SRT" "$MD" <<'PY'
import json
import re
import sys

plan = json.load(open(sys.argv[1], encoding="utf-8"))
srt = open(sys.argv[2], encoding="utf-8").read()
out = sys.argv[3]

re_block = re.compile(r"\d+\n(\d{2}):(\d{2}):(\d{2}),(\d{3}) --> (\d{2}):(\d{2}):(\d{2}),(\d{3})\n(.*?)(?:\n\n|\Z)", re.S)


def sec(h, m, s, ms):
    return int(h) * 3600 + int(m) * 60 + int(s) + int(ms) / 1000.0


segs = []
for mm in re_block.finditer(srt):
    g = mm.groups()
    segs.append({"start": sec(*g[0:4]), "end": sec(*g[4:8]), "text": " ".join(g[8].split())})

lines = ["# cells x transcript", "", "plan: %s" % sys.argv[1], ""]
for s in plan["sheets"]:
    lines.append("## sheet %d  %dx%d  %d tok  (%.0f-%.0f)" % (
        s["index"], s["width"], s["height"], s["tokens"], s["from"], s["to"]))
    for c in s["cells"]:
        parts = [x["text"] for x in segs if x["end"] > c["t_start"] and x["start"] < c["t_end"]]
        text = " ".join(parts).strip()
        lines.append("- cell %d  [%s-%s]  %s" % (
            c["id"], c["t_start"], c["t_end"], text if text else "（无台词）"))
    lines.append("")
with open(out, "w", encoding="utf-8") as fh:
    fh.write("\n".join(lines))
print(out)
PY
  echo "vasr: aligned -> $MD" >&2
fi
