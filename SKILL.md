---
name: video-storyboard
description: "把视频/录屏/教程压成「宫格分镜图 + 带秒数清单」再放大关键帧的通用方法：切点检测、一帧=一镜头、格子大小=切点密度、42px 网格 token 预算、ASR/硬字幕处理。任何有 ffmpeg 的 agent 可用自带 scripts 复刻；DSH 装 dsh-video-storyboard 时优先用 video_* 工具。Use when the user asks to watch, understand, summarize, or extract information/timestamps/on-screen text from a video, screencast, tutorial, meeting recording, or long recording."
---

# 视频分镜速读（Storyboard-first Video Reading）

把一段视频压成「几张带编号的宫格图 + 一份带秒数的文本清单」：**先看清单定位，再放大关键帧**。
目标：10 分钟视频 ≈ 3 张图 / 700 token，而不是 600 帧 / 几十万 token。
只依赖 ffmpeg/ffprobe（工程模式另需 python3），任何 agent、任何系统都能跑；如果本机装了 `dsh-video-storyboard` 插件，直接用它（见下表），原理相同。

## 何时用

- 用户说"看下这个视频/录屏/教程/会议录像/直播回放"，或问"第几分钟发生了什么 / 这句话在哪 / 界面上那个参数是多少"
- 信息同时分布在**画面**（代码、UI、图表、字幕）和**语音**（讲解、台词）里
- 长录屏里只有几个瞬间有信息量

**不要用**：视频 < 1 分钟（直接抽 3 帧）；纯音频（走 ASR）；只要一句摘要且没有画面信息（听写即可）。

## 三条核心思想

1. **一帧 = 一个镜头**，不是每秒一张。切点之间的画面几乎不变，重复采样是浪费 token。
2. **格子大小 = 切点密度**：长镜头占满一格，快切只占 1/8。看格子大小就知道节奏，不用读字。
3. **先地图后放大**：宫格图回答"在哪"，全分辨率帧回答"写的是什么"。一次性出一堆全分辨率图最贵且没必要。

## 三条路线（按环境选）

| 环境 | 用什么 |
|---|---|
| DSH 装了 `dsh-video-storyboard` | `video_probe` → `video_storyboard` → `video_zoom` / `video_locate` / `video_subtitles` |
| 任何有 ffmpeg 的 agent（Claude/Codex/Cursor/本地脚本） | 本 skill 的 `scripts/`：`vplan.py` 规划 + `vsheet` 出图 + `vzoom` 放大 + `vasr` 台词 |
| 没有 ffmpeg（手机等） | 让用户截 3–5 张关键画面 + 提供字幕/SRT |

## 流水线（7 步，缺一步就会靠猜）

**0. 预处理**
- `.m4s` / DASH 分片：`ffmpeg -i in.m4s -c copy out.mp4`（无音轨是常态，DASH 音视频分开）
- 网络链接：先下载（yt-dlp），再走本地流程
- **先确认有没有音轨/字幕轨**，它决定后面走"听"还是"看"

**1. 探测（零图片 token，必做）**
```bash
scripts/vprobe.sh in.mp4        # 时长/分辨率/帧率/音轨/字幕轨
```
DSH 插件对应：`video_probe({input})`

**2. 分窗**：每窗 ≤ 300 秒，只读需要的那一窗（12 分钟片 = 3 窗）。先看第 1 窗，别一次出全片。

**3. 扫切点**
```bash
scripts/vscan.sh -i in.mp4 -s 0 -d 300 -t 0.30        # 输出切点秒数，一行一个
```
切点太密（>1 刀/秒）→ 提高 `-t`；漏检（PPT/暗场/叠化）→ 降到 0.2 或改用固定步长。

**4. 定采样点**（脚本可自动做，也可手动给时间点）
- 每个镜头 1 帧（取镜头**中点**，不是起点：标题卡常在段中）
- 长镜头内每 ~6 秒补 1 帧
- 静止 PPT/代码录屏：每 10–15 秒 1 帧
- 预算：每张图 ≤ 12 格，全片先控制在 3–6 张

**5. 出宫格 + 文本索引**
```bash
scripts/vsheet.sh -i in.mp4 -o sheet-001.png -s 0 -d 300 -n 9 -c 3 -w 640
# 或指定时间点（每行 "秒" 或 "秒<TAB>备注"）：
scripts/vsheet.sh -i in.mp4 -o sheet-002.png --times cells.txt
```
输出：`sheet-*.png`（每格左上角烧了时间码）+ stdout 的"格号 → 时间"清单。

**6. 读清单，挑 3–8 个信息密度最高的格**（代码页、设置页、结论页、字幕密集段）。

**7. 放大到全分辨率**
```bash
scripts/vframe.sh -i in.mp4 -o zoom/ -t 33 -t 94 -w 1600     # 每帧一张全分辨率图
```
DSH 插件对应：`video_zoom({input, from, to})` 或 `video_zoom({input, cellId: 7})`

**硬字幕**（画面里烧死的字幕，没有字幕轨）：`scripts/vsubs.sh -i in.mp4 -s 0 -d 300 -n 20 -o subs.png` → 一张竖长图读完全部字幕带。

## 工程级模式（长视频 / 精确引用 / 看小字 / 要台词）

新手流程（单窗、手工）见上面的 7 步；**要质量就按下面这条链走**，它把"切点→分档→装箱→预算→引用→放大→台词"全串起来：

```bash
# 1) 规划：扫切点(带缓存) → 一帧=一镜头 → 档位=切点密度 → 行装箱
#    输出 plan.json（每格精确 t_start/t_end/t_mid、tier、tokens）和可选 times.txt
python3 scripts/vplan.py -i in.mp4 -o plan.json --times times.txt
#    --window 300（每窗秒数） --threshold 0.15（0.30 保守 / 0.08 敏感）
#    --budget-tokens 9000（默认） --max-images 0（0=只受预算约束） --canvas 800x450

# 2) 总览图：用 plan 的采样点出宫格（格子上带时间码），或直接读 plan.json 的清单
scripts/vsheet.sh -i in.mp4 -o sheet-001.png --times times.txt -c 4 -w 560

# 3) 精确回看：按 cell 号抽全分辨率帧（看清代码/界面小字），时间就是计划里的 t_mid
python3 scripts/vzoom.sh -i in.mp4 -p plan.json --cell 12 --cell 13 -w 1920

# 4) 台词：抽音轨 → ASR → SRT →（给了 plan 时）按 cell 对齐成 cells.md
scripts/vasr.sh -i in.mp4 -o asr --plan plan.json --lang zh --model small
```

`plan.json` 关键字段（agent 读它就够，不必再解析图）：

| 字段 | 含义 |
|---|---|
| `sheets[].tokens` | 这张图计费 token（42px 网格 + 544² 地板 + 1024 封顶，报数=计费） |
| `cells[].t_start/t_end/t_mid` | 该格覆盖的镜头起止与采样点（秒）——**引用就用它** |
| `cells[].tier` | 档位 1..8：1=占满一张（长镜头），8=1/8 格（快剪） |
| `cells[].cuts` | 这段里检测到的切点数（引用时可以说"这段切了 5 刀"） |
| `params.canvas_scale` / `merged_cells` | 为装进预算缩画布的比例 / 合并的镜头数；`merged_cells>0` 会警告引用精度下降 |

**超预算的行为**：先缩画布（同一张塞更多格）→ 缩到 45% 还超才合并相邻镜头并警告。要"一格一镜头、可精确引用"就别压预算：`--budget-tokens 0`，或按镜头数量给（1 张 ≈ 233 token，40 张 ≈ 9.3k）。

台词链路自动探测一个 ASR 后端：`faster-whisper`（推荐）/ `openai-whisper` CLI / `whisper.cpp`（`VASR_CPP_MODEL=/path/ggml-small.bin`）/ OpenAI 兼容 API（`OPENAI_API_KEY` 或 `DSH_ASR_KEY` + `VASR_API_URL`）。都没有时直接报错并给安装命令，别硬编字幕。

## 成本模型（选策略的唯一标准）

- 图片按**像素**计费，约 42px 网格；一张 800×450 ≈ **233 token**，**与里面几格无关**
- 小于约 544² 的图按放大后的面积收费 → 别出小图省钱，反而更贵
- 同一张画布的格数：1 格（1/1，最大）· 4 格（1/2）· 16 格（1/4）· 64 格（1/8，最小）
- 经验值：访谈/讲解 6–12 格/张；教程/录屏 4–9 格 + 必须 zoom；MV/快剪 16–64 格但只用于看节奏
- 预算：每张 ≤ 300 token；全片按镜头数量给（`vplan --budget-tokens 9000` ≈ 38 张，够 12 分钟录屏做精确引用）；超了先分窗，别一次出全片

## 输出契约（决定"可引用"）

每格必须能报到**秒**，清单模板：

```
window 0:00-5:00 · sheet-001.png · 9 cells
cell 1  00:00-00:23  cut=1  画面: 标题页
cell 2  00:23-00:41  cut=1  画面: 系统设置 · 字幕: "先配置 GitHub 令牌"
...
next: from=300
```

引用格式：`00:23` 或 `sheet-001 cell 2`。**没有秒数的结论不要写。**

## 音频 / 字幕（按条件加）

- 有音轨且需要台词 → `scripts/vasr.sh -i in.mp4 -o asr --plan plan.json`（自动选 faster-whisper / whisper CLI / whisper.cpp / OpenAI 兼容 API，并把 SRT 按格对齐成 `cells.md`）
- 有字幕轨 → `ffmpeg -i in.mp4 -map 0:s:0 out.srt`，直接读，别跑 ASR
- 只有硬字幕 → `vsubs.sh`（一次一张图，比抽帧便宜）
- 插件走 `video_storyboard({transcript:"auto"})`；无音轨时显式 `transcript:"off"` 省时间

## 坑（按踩坑频率排序）

1. **无音轨 ≠ 没人说话**：DASH 的 m4s 常常只有视频轨，别据此断言"视频没内容"
2. ffmpeg/ffprobe 必须能被找到（`FFMPEG=/path` 可覆盖）；Windows 改完 PATH 要重开终端
3. 切点漏检：暗场、叠化、纯 PPT 都会漏 → 降阈值/固定步长，别只信自动检测
4. 宫格里的小字**一定糊**：代码、参数、URL 必须全分辨率 zoom 后再读，不许从宫格猜
5. 采样取镜头**中点**而不是起点
6. 长视频别一次出整片；按 300s 窗口，只读需要的窗口
7. 时间码统一格式（秒或 hh:mm:ss），清单和图上的编号要能对上

## 自检清单（交付前过一遍）

- [ ] 每个结论都能报出秒数/格号
- [ ] 图片总量与预算相符（≤ 6 张/窗，≤ 300 token/张）
- [ ] 关键界面/代码已用全分辨率帧核对，不是从宫格猜的
- [ ] 视频无音轨时，摘要只写"画面信息"，不臆造台词
- [ ] 已经回答用户真正的问题，而不是复述流程

## 脚本速查

| 脚本 | 作用 | 关键参数 |
|---|---|---|
| `scripts/vprobe.sh -i f.mp4` | 元数据（时长/分辨率/音轨/字幕） | 免费，先跑 |
| `scripts/vscan.sh -i f.mp4 [-s 0 -d 300 -t 0.30]` | 切点秒数列表 | `-t` 越低越敏感 |
| `scripts/vsheet.sh -i f.mp4 -o out.png [-s 0 -d 300 -n 9 -c 3 -w 640]` | 宫格图 + 格号索引 | `--times file` 指定采样点 |
| `scripts/vframe.sh -i f.mp4 -o dir -t 12.5 [-w 1600]` | 全分辨率关键帧 | 一个 `-t` 一次 |
| `scripts/vsubs.sh -i f.mp4 -o subs.png [-s 0 -d 300 -n 20 -b 0.86,0.99]` | 硬字幕带堆叠图 | `-b` 字幕带范围（画面高度比例） |
| `scripts/vplan.py -i f.mp4 -o plan.json [--times t.txt]` | 规划：切点→档位→装箱→token 预算 → plan.json | `--threshold` / `--budget-tokens` / `--max-images` |
| `scripts/vzoom.sh -i f.mp4 -p plan.json --cell 12 [--cell 13]` | 按格抽全分辨率帧（看小字/核对引用） | `--sheet N`、`--at mid/start/end` |
| `scripts/vasr.sh -i f.mp4 -o asr [--plan plan.json]` | 台词：ASR→SRT→按格对齐 | `--lang` / `--model` / `--backend` |

需要 `ffmpeg`（含 libfreetype 才有时间码标签）、`ffprobe`；工程模式（vplan/vzoom/vasr）另需 `python3`（只用标准库）。Windows 用 Git Bash / WSL，macOS/Linux 自带 bash 即可。

## 和 dsh-video-storyboard 的对应关系（有插件时优先用插件）

| 本 skill | 插件工具 | 备注 |
|---|---|---|
| vprobe | `video_probe` | 都不花图片 token |
| vscan + vsheet | `video_storyboard({from, segment:300})` | 插件自动做切点/分档/装箱，输出更省 |
| vplan | 插件的 auto 策略 + `pack.js` | 插件是 DP 装箱 + 可读性优先；本 skill 是行装箱 + 缩画布 |
| vzoom | `video_zoom({cellId})` | plan.json 的 cell 号可直接当 cellId 用 |
| vasr | 插件的 transcript 链路 | 插件有硬字幕 OCR 校正，本 skill 没有 |
| vframe | `video_zoom({from,to})` / `video_zoom({cellId})` | 插件按"格"回看 |
| vsubs | `video_subtitles` | 字幕带堆叠 |
| 台词定位 | `video_locate({query})` | 纯文本，复用已生成的转录 |
