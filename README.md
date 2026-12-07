# video-storyboard

> 把视频 / 录屏 / 教程变成「可引用的分镜图 + 带秒数清单」的 agent 技能（skill）。
> 不需要任何插件：`SKILL.md` + 6 个脚本（bash + ffmpeg，工程模式加 python3）。

一个 10 分钟的视频，逐帧看是 600 张图；本技能把它压成几张带编号的宫格图 + 一张
`plan.json`（每格精确起止秒、切点数、档位、token），先看清单定位，再按格抽全分辨率帧看小字。

## 安装（任意 agent）

- **DSH**：把目录放到 `$DSH_HOME/skills/video-storyboard/`（本仓库根目录整体复制即可）。
- **Claude Code**：复制到 `~/.claude/skills/video-storyboard/`。
- **Codex**：复制到 `~/.codex/skills/video-storyboard/`。
- **其他**：把 `SKILL.md` 当说明书，脚本直接调用即可。

## 依赖

| 依赖 | 用途 | 必需 |
|---|---|---|
| `ffmpeg` + `ffprobe`（含 libfreetype 最好） | 扫描 / 取帧 / 拼图 / 字幕带 | 是 |
| `python3`（仅标准库） | `vplan.py` 规划、`vzoom.sh` 解析 plan、`vasr.sh` 写 SRT | 工程模式 |
| 任一 ASR 后端 | 台词/字幕：faster-whisper / openai-whisper / whisper.cpp / OpenAI 兼容 API | 要台词时 |

## 脚本

| 脚本 | 作用 |
|---|---|
| `scripts/vprobe.sh` | 元数据（时长/分辨率/音轨/字幕轨），零图片 token |
| `scripts/vscan.sh` | 切点秒数列表（ffmpeg scene 分数） |
| `scripts/vplan.py` | 规划：切点 → 一帧=一镜头 → 档位=切点密度 → 行装箱 → token 预算 → `plan.json` |
| `scripts/vsheet.sh` | 采样帧 → 带时间码宫格图 + 格号清单（`--times` 可接 `vplan` 的采样点） |
| `scripts/vzoom.sh` | 按 `plan.json` 的 cell 号抽全分辨率帧（看小字/核对引用） |
| `scripts/vframe.sh` | 任意时间点抽全分辨率帧 |
| `scripts/vsubs.sh` | 硬字幕条带堆叠成一张竖长图 |
| `scripts/vasr.sh` | 台词链路：抽音轨 → ASR → SRT → 按 cell 对齐成 `cells.md` |

## 快速开始

```bash
scripts/vprobe.sh -i in.mp4
python3 scripts/vplan.py -i in.mp4 -o plan.json --times times.txt
scripts/vsheet.sh -i in.mp4 -o sheet-001.png --times times.txt -c 4 -w 560
python3 scripts/vzoom.sh -i in.mp4 -p plan.json --cell 12 -w 1920
scripts/vasr.sh -i in.mp4 -o asr --plan plan.json --lang zh
```

## 和 dsh-video-storyboard 插件的关系

本仓库是从插件（[SAOS-3624/dsh-video-storyboard](https://github.com/SAOS-3624/dsh-video-storyboard)）
的工程实践蒸馏出的**跨 agent 方法论 + 独立脚本实现**：插件是带缓存、DP 装箱、ASR/OCR、
宿主附件直出的引擎；本 skill 是任何 agent 都能跑的最小工程版。装了插件时优先用插件。

## 发布

打 tag（如 `v0.1.0`）会触发 `.github/workflows/release.yml`，自动构建并上传到 GitHub Releases：

- `video-storyboard-<版本>.zip`
- `video-storyboard-<版本>.tgz`
- `video-storyboard-<版本>.tar.gz`
- `SHA256SUMS.txt`

解压后把 `video-storyboard-<版本>/` 整个目录放进对应 agent 的 skills 目录即可。

## License

Apache-2.0。脚本与文档为本仓库原创；方法论参考上游项目（同为 Apache-2.0）。
