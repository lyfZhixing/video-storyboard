#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""vplan.py -- 视频分镜规划器（工程级）。

把一段视频规划成「若干分镜图 + 一张可引用的 cells 清单」：
  probe -> 扫切点(vscan.sh，带缓存) -> 一帧=一镜头 -> 档位=切点密度
        -> 行装箱(一张装满再下一张) -> token 预估 -> plan.json

策略：先按原画布装；超预算/超张数先**缩画布**（同一张里塞更多格），
只有缩到底还装不下才合并时间跨度（此时引用精度下降，会打印警告）。

用法：
  python3 vplan.py -i in.mp4 -o plan.json [--window 300] [--threshold 0.15]
                   [--canvas 800x450] [--budget-tokens 3600] [--max-images 12]
                   [--times times.txt] [--cachedir DIR] [--min-shot 0.6]

输出：
  plan.json   windows / sheets / cells（id, t_start, t_end, t_mid, tier, x, y, w, h, cuts）
  times.txt   给 vsheet.sh --times 用：每行 "<秒>\tcell <id> <起>-<止>"

token 模型与 DeepSeek 宿主一致（42px 网格、544x544 地板、1024 封顶），报数=计费。
仅依赖 python3 标准库 + ffmpeg/ffprobe（切点默认调用同目录 vscan.sh）。
"""
import argparse
import hashlib
import json
import math
import os
import shutil
import subprocess
import sys

# ---- token 模型 ----------------------------------------------------------
PATCH = 14
DOWNSAMPLE = 3
CELL = PATCH * DOWNSAMPLE
CAP = 1024
FLOOR = 544 * 544


def _ceil(a, b):
    return (a + b - 1) // b


def _pad(px):
    return _ceil(px, PATCH) * PATCH


def _grid_cells(padded):
    return _ceil(padded // PATCH, DOWNSAMPLE)


def _project(w, h, cap):
    tokens = _grid_cells(_pad(h)) * (_grid_cells(_pad(w)) + 1) + 2
    if tokens <= cap:
        return w, h, tokens
    aspect = h / float(w)
    ideal = math.sqrt((cap - 2) / aspect + 0.25) - 0.5
    sw = int(ideal)
    sh = int(ideal * aspect)
    if sw < 1:
        sw, sh = 1, (cap - 2) // 2
    elif sh < 1:
        sh, sw = 1, (cap - 2) - 1
    scale = min((sw * CELL) / float(w), (sh * CELL) / float(h))
    bw = int((w * scale) / PATCH) * PATCH
    bh = int((h * scale) / PATCH) * PATCH
    return bw, bh, _grid_cells(_pad(bh)) * (_grid_cells(_pad(bw)) + 1) + 2


def image_tokens(w, h, cap=CAP):
    """像素 -> token（与宿主同算法）。"""
    w, h = int(round(w)), int(round(h))
    if w <= 0 or h <= 0:
        return 0
    if w * h < FLOOR:
        scale = math.sqrt(FLOOR / float(w * h))
        w, h = max(1, int(w * scale)), max(1, int(h * scale))
    cw, ch, t = _project(w, h, cap)
    for _ in range(10):
        nw, nh, nt = _project(cw, ch, cap)
        if (nw, nh, nt) == (cw, ch, t):
            return nt
        cw, ch, t = nw, nh, nt
    return t


# ---- 外部工具 ------------------------------------------------------------
def need(name):
    path = shutil.which(name)
    if not path:
        sys.exit("vplan: 找不到 %s（装好并放进 PATH，或用 FFMPEG/FFPROBE 环境变量）" % name)
    return path


def probe(path):
    ffprobe = os.environ.get("FFPROBE") or need("ffprobe")
    cmd = [ffprobe, "-v", "error", "-print_format", "json", "-show_format", "-show_streams", path]
    r = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    if r.returncode != 0:
        sys.exit("vplan: ffprobe 失败: " + r.stderr.strip()[:300])
    data = json.loads(r.stdout)
    video = next((s for s in data.get("streams", []) if s.get("codec_type") == "video"), None)
    if not video:
        sys.exit("vplan: 文件里没有视频轨")
    streams = data.get("streams", [])
    dur = float(data.get("format", {}).get("duration") or 0)
    if dur <= 0:
        dur = float(video.get("duration") or 0)
    return {
        "duration": dur,
        "width": int(video.get("width") or 0),
        "height": int(video.get("height") or 0),
        "codec": video.get("codec_name"),
        "fps": video.get("r_frame_rate"),
        "audio": any(s.get("codec_type") == "audio" for s in streams),
        "subtitle": any(s.get("codec_type") == "subtitle" for s in streams),
    }


def _inline_scan(video, thr, min_gap):
    ffmpeg = os.environ.get("FFMPEG") or need("ffmpeg")
    cmd = [ffmpeg, "-hide_banner", "-nostdin", "-loglevel", "info", "-i", video,
           "-an", "-sn", "-vf", "select='gt(scene,%s)',showinfo" % thr, "-f", "null", "-"]
    r = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    cuts = []
    for tok in r.stderr.split():
        if tok.startswith("pts_time:"):
            try:
                cuts.append(float(tok.split(":", 1)[1]))
            except ValueError:
                pass
    merged = []
    for t in cuts:
        if not merged or t - merged[-1] >= min_gap:
            merged.append(round(t, 3))
    return merged


def scan_cuts(video, duration, thr, min_gap, script_dir, cache_dir):
    """扫切点；结果按 文件+大小+mtime+参数 缓存（同一视频重复规划几乎零成本）。"""
    cache_dir = cache_dir or os.environ.get("DSH_VIDEO_CACHE_DIR") or os.path.join(
        os.path.expanduser("~"), ".cache", "video-storyboard")
    try:
        os.makedirs(cache_dir, exist_ok=True)
    except OSError:
        cache_dir = None
    key = None
    if cache_dir:
        st = os.stat(video)
        raw = "%s|%d|%.3f|scan|thr=%s|gap=%s|v1" % (
            os.path.abspath(video), st.st_size, st.st_mtime, thr, min_gap)
        key = hashlib.sha1(raw.encode("utf-8")).hexdigest()[:16]
        cache_path = os.path.join(cache_dir, "cuts-%s.json" % key)
        if os.path.exists(cache_path):
            try:
                with open(cache_path, "r", encoding="utf-8") as fh:
                    return json.load(fh), "cache"
            except (OSError, ValueError):
                pass
    vscan = os.path.join(script_dir, "vscan.sh")
    cuts = None
    if os.path.exists(vscan):
        r = subprocess.run(["bash", vscan, "-i", video, "-s", "0", "-d", str(duration),
                            "-t", str(thr), "-m", str(min_gap)],
                           stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        if r.returncode == 0:
            cuts = [float(x) for x in r.stdout.split() if x.strip()]
    if cuts is None:
        cuts = _inline_scan(video, thr, min_gap)
    if key:
        try:
            with open(cache_path, "w", encoding="utf-8") as fh:
                json.dump(cuts, fh)
        except OSError:
            pass
    return cuts, "scan"


# ---- 规划 ---------------------------------------------------------------
def tier_of(dur):
    """切点密度档位：长镜头 1/1（占满一张），快剪 1/8（最小格）。"""
    if dur >= 10.0:
        return 1
    if dur >= 6.0:
        return 2
    if dur >= 4.0:
        return 3
    if dur >= 2.5:
        return 4
    if dur >= 1.5:
        return 5
    if dur >= 1.0:
        return 6
    if dur >= 0.6:
        return 7
    return 8


def build_segments(duration, cuts, min_shot):
    pts = [0.0]
    for c in cuts:
        if 0.0 < c < duration and c - pts[-1] >= min_shot:
            pts.append(round(c, 3))
    if len(pts) > 1 and duration - pts[-1] < min_shot:
        pts.pop()
    pts.append(round(duration, 3))
    segs = []
    for i in range(len(pts) - 1):
        a, b = pts[i], pts[i + 1]
        if b - a <= 0:
            continue
        inside = sum(1 for c in cuts if a < c < b)
        segs.append({"start": round(a, 3), "end": round(b, 3),
                     "tier": tier_of(b - a), "cuts": inside})
    return segs


def build_windows(segs, window):
    wins, cur = [], []
    for s in segs:
        if cur and s["end"] - cur[0]["start"] > window:
            wins.append(cur)
            cur = []
        cur.append(s)
    if cur:
        wins.append(cur)
    return wins


def pack(segs, canvas_w, canvas_h, aspect):
    """行装箱：列宽 = 画布宽 / 档位；行高取行内最高；一张装满再开下一张。"""
    images, rows, used_h = [], [], 0

    def flush():
        nonlocal rows, used_h
        if rows:
            images.append({"rows": rows, "height": used_h})
        rows, used_h = [], 0

    for s in segs:
        k = s["tier"]
        cw = max(48, int(round(canvas_w / float(k))))
        ch = max(32, int(round(cw * aspect)))
        placed = False
        for row in rows:
            if not row["cells"]:
                continue
            if row["used"] + cw <= canvas_w and abs(row["h"] - ch) <= max(12, int(ch * 0.35)):
                row["cells"].append({"seg": s, "x": row["used"],
                                     "y": row["y"] + row["h"] - ch, "w": cw, "h": ch})
                row["used"] += cw
                placed = True
                break
        if not placed:
            if used_h + ch > canvas_h:
                flush()
            row = {"h": ch, "used": cw, "y": used_h,
                   "cells": [{"seg": s, "x": 0, "y": used_h, "w": cw, "h": ch}]}
            rows.append(row)
            used_h += ch
    flush()
    return images


def compose(windows, canvas_w, canvas_h, aspect, window_index=None):
    sheets = []
    cell_id = 0
    for wi, segs in enumerate(windows, 1):
        for img in pack(segs, canvas_w, canvas_h, aspect):
            cells = []
            for ri, row in enumerate(img["rows"]):
                for c in row["cells"]:
                    s = c["seg"]
                    cell_id += 1
                    cells.append({
                        "id": cell_id, "sheet": len(sheets) + 1, "row": ri,
                        "x": c["x"], "y": c["y"], "w": c["w"], "h": c["h"],
                        "t_start": s["start"], "t_end": s["end"],
                        "t_mid": round((s["start"] + s["end"]) / 2.0, 3),
                        "cuts": s.get("cuts", 0), "tier": s["tier"],
                    })
            sheets.append({
                "index": len(sheets) + 1, "window": wi,
                "from": cells[0]["t_start"] if cells else 0.0,
                "to": cells[-1]["t_end"] if cells else 0.0,
                "width": canvas_w, "height": img["height"],
                "tokens": image_tokens(canvas_w, img["height"]),
                "cells": cells,
            })
    return sheets


def plan_sheets(windows, canvas_w, canvas_h, aspect, budget, max_images):
    """先缩画布（保镜头），缩到底再合并时间跨度（会掉引用精度，返回 merged 计数）。"""
    scale = 1.0
    last = None
    while scale >= 0.45:
        cw = max(320, int(round(canvas_w * scale)))
        ch = max(160, int(round(cw * aspect)) // 2 * 2)
        sheets = compose(windows, cw, ch, aspect)
        last = sheets
        if len(sheets) <= max_images and sum(s["tokens"] for s in sheets) <= budget:
            return sheets, scale, 0
        scale *= 0.88

    cw = max(320, int(round(canvas_w * 0.45)))
    ch = max(160, int(round(cw * aspect)) // 2 * 2)
    merged = 0
    while True:
        sheets = compose(windows, cw, ch, aspect)
        if len(sheets) <= max_images:
            return sheets, 0.45, merged
        best = None
        for wi, segs in enumerate(windows):
            if len(segs) < 2:
                continue
            for i in range(len(segs) - 1):
                span = (segs[i]["end"] - segs[i]["start"]) + (segs[i + 1]["end"] - segs[i + 1]["start"])
                if best is None or span < best[0]:
                    best = (span, wi, i)
        if best is None:
            return sheets, 0.45, merged
        _, wi, i = best
        a, b = windows[wi][i], windows[wi][i + 1]
        merged += 1
        windows[wi] = windows[wi][:i] + [{
            "start": a["start"], "end": b["end"],
            "tier": tier_of(b["end"] - a["start"]),
            "cuts": a.get("cuts", 0) + b.get("cuts", 0)}] + windows[wi][i + 2:]


def mmss(t):
    t = max(0.0, float(t))
    h = int(t // 3600)
    m = int((t % 3600) // 60)
    s = int(t % 60)
    if h:
        return "%d:%02d:%02d" % (h, m, s)
    return "%d:%02d" % (m, s)


def parse_canvas(text, video):
    if text:
        w, h = text.lower().split("x")
        return int(w), int(h)
    aspect = (video["height"] / float(video["width"])) if video["width"] else 9.0 / 16.0
    w = 800
    return w, max(160, int(round(w * aspect)) // 2 * 2)


def main():
    ap = argparse.ArgumentParser(description="视频分镜规划器：切点->分档->装箱->plan.json")
    ap.add_argument("-i", "--input", required=True, help="视频文件")
    ap.add_argument("-o", "--output", default="plan.json", help="plan.json 输出路径")
    ap.add_argument("--window", type=float, default=300.0, help="每窗秒数（默认 300）")
    ap.add_argument("--threshold", type=float, default=0.15, help="ffmpeg scene 阈值（0.15 较稳，0.08 更敏感）")
    ap.add_argument("--min-gap", type=float, default=0.5, help="切点合并最小间隔秒")
    ap.add_argument("--min-shot", type=float, default=0.6, help="最短镜头秒（滤掉闪帧）")
    ap.add_argument("--canvas", default="", help="画布 WxH（默认 800x按比例）")
    ap.add_argument("--budget-tokens", type=int, default=9000, help="图片 token 总预算（默认 9000，约 38 张 800x434）")
    ap.add_argument("--max-images", type=int, default=0, help="图片张数上限（0 = 只受 token 预算约束）")
    ap.add_argument("--times", default="", help="输出 vsheet --times 文件")
    ap.add_argument("--cachedir", default="", help="切点缓存目录")
    args = ap.parse_args()

    if not os.path.exists(args.input):
        sys.exit("vplan: 文件不存在: " + args.input)
    video = probe(args.input)
    if video["duration"] <= 0:
        sys.exit("vplan: 读不到时长")
    script_dir = os.path.dirname(os.path.abspath(__file__))
    cuts, src = scan_cuts(args.input, video["duration"], args.threshold,
                          args.min_gap, script_dir, args.cachedir or "")
    segs = build_segments(video["duration"], cuts, args.min_shot)
    windows = build_windows(segs, max(30.0, args.window))

    canvas_w, canvas_h = parse_canvas(args.canvas, video)
    aspect = (video["height"] / float(video["width"])) if video["width"] else 9.0 / 16.0
    max_images = args.max_images if args.max_images > 0 else 10 ** 6
    budget = args.budget_tokens if args.budget_tokens > 0 else 10 ** 9
    sheets, scale, merged = plan_sheets(windows, canvas_w, canvas_h, aspect,
                                        max(1, budget), max_images)
    if sheets:
        canvas_w, canvas_h = sheets[0]["width"], sheets[0]["height"]
    if merged:
        print("vplan: WARNING 合并了 %d 处相邻镜头才能装进预算（引用精度下降）"
              "；提高 --budget-tokens/--max-images 或提高 --threshold 可避免" % merged,
              file=sys.stderr)
    if scale < 0.999:
        print("vplan: 提示 画布缩到 %.0f%%（格子变小，小字请用 vzoom.sh 看全分辨率）"
              % (scale * 100), file=sys.stderr)

    plan = {
        "video": {
            "path": os.path.abspath(args.input),
            "duration": round(video["duration"], 3),
            "width": video["width"], "height": video["height"],
            "codec": video["codec"], "fps": video["fps"],
            "audio": video["audio"], "subtitle": video["subtitle"],
        },
        "params": {
            "window": args.window, "threshold": args.threshold,
            "min_gap": args.min_gap, "min_shot": args.min_shot,
            "canvas": [canvas_w, canvas_h], "canvas_scale": round(scale, 3),
            "merged_cells": merged,
            "budget_tokens": args.budget_tokens, "max_images": args.max_images,
            "cuts_source": src,
        },
        "windows": [
            {"index": i + 1, "from": round(w[0]["start"], 3),
             "to": round(w[-1]["end"], 3), "cells": len(w)}
            for i, w in enumerate(windows)
        ],
        "sheets": sheets,
        "totals": {
            "cells": sum(len(s["cells"]) for s in sheets),
            "images": len(sheets),
            "tokens": sum(s["tokens"] for s in sheets),
        },
    }
    with open(args.output, "w", encoding="utf-8") as fh:
        json.dump(plan, fh, ensure_ascii=False, indent=2)

    if args.times:
        with open(args.times, "w", encoding="utf-8") as fh:
            for s in sheets:
                for c in s["cells"]:
                    fh.write("%.3f\tcell %d %s-%s\n" % (c["t_mid"], c["id"],
                                                        mmss(c["t_start"]), mmss(c["t_end"])))

    print("vplan: %s  %s  %dx%d  cuts=%d  windows=%d  (cuts via %s)" % (
        os.path.basename(args.input), mmss(video["duration"]),
        video["width"], video["height"], len(cuts), len(windows), src))
    print("       canvas=%dx%d scale=%.2f  budget=%d tok / %d img  merged=%d" % (
        canvas_w, canvas_h, scale, args.budget_tokens, args.max_images, merged))
    for s in sheets:
        print("  sheet %d  window %d  %dx%d  %d tok  %d cells  (%s-%s)" % (
            s["index"], s["window"], s["width"], s["height"], s["tokens"],
            len(s["cells"]), mmss(s["from"]), mmss(s["to"])))
    t = plan["totals"]
    print("       totals: %d images / %d cells / %d tokens" % (
        t["images"], t["cells"], t["tokens"]))
    print("       plan -> %s" % args.output)
    if args.times:
        print("       times -> %s" % args.times)


if __name__ == "__main__":
    main()
