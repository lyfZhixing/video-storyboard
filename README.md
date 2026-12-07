# video-storyboard · `gemini` 分支（纯文本版）

`main` 分支是**工程版**：`scripts/` 下有 8 个 `.sh` / `.py` 可执行脚本。
本分支是给**不支持加载/运行可执行文件的 skill 环境**（Gemini Gem / Spark / 纯聊天）准备的**纯文本变体**：

| 文件 | 说明 |
|---|---|
| `SKILL.md` | 纯文本技能说明：七步命令全部内联，无需任何脚本即可照做 |
| `video-storyboard.gemini.md` | **单文件版**：SKILL 正文 + 全部脚本源码，贴一个文件就够 |
| `references/*.txt` | 工程版脚本原文（`.sh.txt` / `.py.txt`），去掉 `.txt` 即可执行 |

本分支**没有** `scripts/`、`.github/` 等可执行或 CI 文件，压缩包里不会出现 `.sh` / `.py`。

## 在 Gemini / Spark 里用

1. 打开 Gem / 技能的编辑页，把 `SKILL.md` 全文粘进"指令 / Instructions"。
2. 需要完整脚本时，把 `references/xxx.txt` 一起放进知识/附件（纯文本可读）。
3. 纯聊天模式**不能执行命令**：让模型把命令块输出给你，本地跑完把结果（图/清单/SRT）贴回去，再让模型解读。

## 若环境允许执行

```bash
cp references/vplan.py.txt /tmp/vplan.py
python3 /tmp/vplan.py -i in.mp4 -o plan.json --times times.txt
bash references/vsheet.sh.txt -i in.mp4 -o sheet.png --times times.txt -c 4 -w 560
```

## 与 main 分支的关系

同一套方法论与脚本；`gemini` 分支只是把可执行文件改成文本承载，方便"只收文本"的加载器。
需要自动化/缓存/大批量时用 `main`（或 Release 包）。
