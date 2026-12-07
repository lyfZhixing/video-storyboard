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
