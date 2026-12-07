# video-storyboard · 单文件版（Gemini 纯文本）

---
name: video-storyboard
description: "（纯文本版 / 无脚本可执行文件）把视频、录屏、教程压成「带秒数的分镜清单 + 宫格图」再按需放大关键帧：切点检测、一帧=一镜头、格子大小=切点密度、42px 网格 token 预算、字幕/台词处理。本版本不含 .py/.sh：命令全部内联，脚本以 .txt 收在 references/。Use when the user asks to watch, understand, summarize, or extract information, timestamps or on-screen text from a video, screencast, tutorial, meeting recording, or long recording."
---

# 视频分镜速读 · 纯文本版（Gemini / Spark / 无代码执行环境）

## 这个版本是什么

- **不含任何 .py / .sh 可执行文件**：所有命令以文本内联在本文件里，完整脚本收在 `references/*.txt`（纯文本，可读可复制）。
- 面向：加载 skill 时拒绝可执行附件的环境（Gemini Gem / Spark / 纯聊天），以及**没有 shell、只能由用户手动跑命令**的场景。
- 能力与工程版一致，只是"执行"这一层交给人或宿主：模型负责规划、给命令、解读结果。

## 两种使用方式（先判断你的环境）

**A. 环境能执行命令**（有 shell，或用户愿意复制命令去跑）
按下面「命令链」逐步执行；需要自动规划时先 `cp references/vplan.py.txt /tmp/vplan.py` 再跑（去后缀即可）。
读图/读清单后再决定放大哪一段。

**B. 环境完全不能执行**（纯聊天，比如普通 Gemini 对话）
1. 若用户上传了视频，先用模型自身的视频理解能力做概览（它能看到画面与声音）。
2. 需要**精确秒数、界面小字、逐句台词**时，不要猜：把下面对应的命令块**原样输出**给用户，请他在本地跑完，把输出（图片/清单/SRT）贴回来。
3. 拿到结果后再引用。**绝不编造时间码、绝不假装自己跑过命令、没音轨时不要编台词。**

## 三条核心思想

1. **一帧 = 一个镜头**，不是每秒一张。切点之间的画面几乎不变，重复采样是浪费。
2. **格子大小 = 切点密度**：长镜头占满一格，快切只占 1/8。看格子大小就知道节奏，不用读字。
3. **先地图后放大**：宫格图回答"在哪"，全分辨率帧回答"写的是什么"。

## 命令链（复制即用；把 in.mp4 换成实际路径）

> 需要 `ffmpeg` + `ffprobe`；Windows 用 Git Bash 或 WSL。下面的示例都假设 bash。

**0. 预处理（DASH 的 .m4s 常只有视频轨）**

```bash
ffmpeg -y -i in.m4s -c copy in.mp4            # 分片/m4s 先无损转封装
ffprobe -v error -select_streams a -show_entries stream=codec_name -of csv=p=0 in.mp4   # 有音轨会打印编码名，空 = 没音轨
```

**1. 探测（零图片成本，必做）**

```bash
ffprobe -v error -show_entries format=duration,size -select_streams v:0 \
  -show_entries stream=width,height,r_frame_rate,codec_name -of default=nw=1 in.mp4
```

**2. 扫切点**（0.30 保守 / 0.15 常用 / 0.08 敏感）

```bash
ffmpeg -hide_banner -nostdin -loglevel info -i in.mp4 -an -sn \
  -vf "select='gt(scene,0.15)',showinfo" -f null - 2>&1 \
  | grep -o 'pts_time:[0-9.]*' | sed 's/pts_time://'
```

**3. 出宫格 + 时间清单**（先给 9 个时间点，再拼 3×3）

```bash
# 时间点 = 切点或等距抽样（秒）；自己按需改
T=(33 94 200 300 400 500 530 600 640)
i=0; for t in "${T[@]}"; do
  i=$((i+1))
  ffmpeg -hide_banner -loglevel error -y -ss "$t" -i in.mp4 -frames:v 1 -vf "scale=640:-2" "f_$(printf %03d $i).jpg"
done
ffmpeg -hide_banner -loglevel error -y -framerate 1 -i "f_%03d.jpg" \
  -vf "tile=3x3:padding=4:margin=8" -frames:v 1 sheet.png
```

清单（自己写下来，之后引用要用）：

```
sheet.png · 3x3
cell 1  0:33   cell 2  1:34   cell 3  3:20
cell 4  5:00   cell 5  6:40   cell 6  8:20
cell 7  8:50   cell 8  10:00  cell 9  10:40
```

**4. 看小字 / 精确回看**（宫格一定糊，代码/参数/URL 必须用这一步）

```bash
ffmpeg -hide_banner -loglevel error -y -ss 640 -i in.mp4 -frames:v 1 -vf "scale=1920:-2" zoom_640.jpg
```

**5. 硬字幕带**（画面里烧死的字幕，没有字幕轨）

```bash
i=0; for t in $(seq 5 15 300); do
  i=$((i+1))
  ffmpeg -hide_banner -loglevel error -y -ss "$t" -i in.mp4 -frames:v 1 \
    -vf "crop=w=iw:h=trunc(ih*0.13):x=0:y=trunc(ih*0.86),scale=1280:-2" "s_$(printf %03d $i).png"
done
ffmpeg -hide_banner -loglevel error -y -framerate 1 -i "s_%03d.png" \
  -vf "tile=1x$i:padding=0:margin=0" -frames:v 1 subs.png
```

**6. 台词**（有音轨才做；任选一种后端）

```bash
ffmpeg -y -i in.mp4 -vn -ac 1 -ar 16000 audio.wav
# A) OpenAI Whisper CLI
whisper audio.wav --model small --language zh --output_format srt
# B) whisper.cpp
whisper-cli -m ggml-small.bin -f audio.wav -l zh -osrt -of audio
# C) OpenAI 兼容 API
curl -s https://api.openai.com/v1/audio/transcriptions -H "Authorization: Bearer $KEY" \
  -F file=@audio.wav -F model=whisper-1 -F response_format=verbose_json
```

然后把 SRT 句子按时间落到对应格子里（清单里补上"字幕: …"）。

**7. 引用格式**

```
sheet.png cell 3 = 3:20 附近 → "在 3:20 左右，界面上把 Cloudflare 的自定义域名加上了"
```

## 规划（切点→档位；想自动化就跑到脚本）

手工规则（够用）：**一格 = 一个镜头**，按镜头长度定格子大小：

| 镜头长度 | 格子 | 一张大概几格 |
|---|---|---|
| ≥10s（长讲解/录屏） | 1/1 占满 | 1 |
| 4–10s | 1/2 | 4 |
| 1.5–4s | 1/4 | 16 |
| <1.5s（快剪） | 1/8 | 64 |

需要精确到"每格起止秒 + token 预算 + 装箱"时，把 `references/vplan.py.txt` 去掉 `.txt` 后跑：

```bash
cp references/vplan.py.txt /tmp/vplan.py
python3 /tmp/vplan.py -i in.mp4 -o plan.json --times times.txt
```

`plan.json` 里每个 cell 都有 `t_start / t_end / t_mid / tier / cuts`，引用直接用这些秒数。

## 成本模型（决定值不值得这么干）

- 图片按像素计费，约 **42px 网格**；一张 800×450 ≈ **233 token**，与里面几格无关；小于约 544² 会按放大后的面积收费。
- 同一张画布的格数：1 格（1/1）· 4 格（1/2）· 16 格（1/4）· 64 格（1/8）。
- 经验：访谈/讲解 6–12 格/张；教程/录屏 4–9 格 + 必须放大；MV/快剪 16–64 格只看节奏。
- 长视频分窗（每窗 ≤300s），别一次出整片。

## 坑

1. **无音轨 ≠ 没人说话**：DASH 的 m4s 常常音视频分离，别据此断言"没有内容"。
2. 宫格小字**一定糊**：代码、参数、URL 必须全分辨率帧核对，不许从宫格猜。
3. 采样取镜头**中点**，不是起点（标题卡常在段中）。
4. 切点漏检：暗场、叠化、PPT 会漏 → 降阈值或改固定步长。
5. 时间码统一（秒或 hh:mm:ss），清单与图上的编号要能对上。
6. **不能执行就明说**：把命令给用户，不要假装跑过；不要编时间码/台词。

## 自检

- [ ] 每个结论都能报出秒数/格号
- [ ] 图片数量与预算相符（≤6 张/窗，≤300 token/张）
- [ ] 关键界面/代码用全分辨率帧核对过
- [ ] 无音轨时只描述画面，不臆造台词
- [ ] 回答的是用户真正的问题，不是复述流程

## references/（脚本全文，纯文本 .txt）

去掉 `.txt` 后缀即可在允许执行的环境里直接跑：

| 文件 | 作用 |
|---|---|
| `vprobe.sh.txt` | 元数据（时长/分辨率/音轨/字幕轨） |
| `vscan.sh.txt` | 切点秒数列表 |
| `vsheet.sh.txt` | 宫格图 + 格号清单（`--times` 可指定采样点） |
| `vframe.sh.txt` | 任意时间点抽全分辨率帧 |
| `vsubs.sh.txt` | 硬字幕带堆叠成一张竖长图 |
| `vzoom.sh.txt` | 按 `plan.json` 的 cell 号抽全分辨率帧 |
| `vasr.sh.txt` | ASR 链路：faster-whisper / whisper CLI / whisper.cpp / OpenAI 兼容 API |
| `vplan.py.txt` | 规划器：切点→一帧=一镜头→档位→装箱→token 预算 → `plan.json` |

所有脚本原样来自工程版（main 分支），仅改后缀，未做任何功能删减。

---

## 附录：脚本全文（去 .txt 后缀即可执行）

### references/vprobe.sh.txt

```text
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
```

### references/vscan.sh.txt

```text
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
```

### references/vsheet.sh.txt

```text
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
```

### references/vframe.sh.txt

```text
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
```

### references/vsubs.sh.txt

```text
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
```

### references/vzoom.sh.txt

```text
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
```

### references/vasr.sh.txt

```text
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
```

### references/vplan.py.txt

```text

```
