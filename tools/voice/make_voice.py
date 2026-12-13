# -*- coding: utf-8 -*-
"""为剧情里"长官"的台词生成配音 + 逐字显示时间码。

引擎：edge-tts（微软 Edge 朗读通道，中文自然度远好于 Kokoro）
音色：zh-CN-YunjianNeural（云健，厚重中年男声），默认降调 -8Hz、降速 -10%

产出
----
audio/voice/<key>.mp3        台词音频（24kHz 单声道 48kbps）
audio/voice/timing.json      每行的时长 + 词边界 → 逐字显示时间码
docs/visual_upgrade/voice/manifest.json   生成清单（音色/参数/统计）

为什么要时间码
--------------
Godot 侧不是"按固定速度打字"，而是按"这句话念到第几个字"来显示文字，
于是停顿、语速、重音全都天然对齐；时间码来自 TTS 的 WordBoundary 事件，
比 progress*字数 的线性估算准得多（中文句读有 0.3~0.9s 停顿，线性估算会跑字）。

用法
----
    python make_voice.py                # 增量生成（已存在且文本未变的跳过）
    python make_voice.py --force        # 全部重生成
    python make_voice.py --voice yunyang
    python make_voice.py --no-export    # 不重新导出 lines.json
    python make_voice.py --only call_intro_00,call_ending_00
"""
from __future__ import annotations

import argparse
import asyncio
import io
import json
import os
import subprocess
import sys
import time

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SRC = os.path.join(ROOT, "docs/visual_upgrade/voice/lines.json")
OUT = os.path.join(ROOT, "audio/voice")
TIMING = os.path.join(OUT, "timing.json")
MANIFEST = os.path.join(ROOT, "docs/visual_upgrade/voice/manifest.json")
GODOT = os.environ.get("GODOT_EXE", r"G:\godot\Godot_v4.7-stable_win64.exe")

# alias -> (voice, rate, pitch)
VOICE_PRESETS = {
    "yunjian": ("zh-CN-YunjianNeural", "-10%", "-8Hz"),      # 默认：厚重、有力
    "yunjian_deep": ("zh-CN-YunjianNeural", "-16%", "-14Hz"),  # 更沉更慢
    "yunyang": ("zh-CN-YunyangNeural", "-12%", "-6Hz"),      # 播音腔、清晰
    "yunxi": ("zh-CN-YunxiNeural", "-8%", "-4Hz"),           # 偏年轻，仅备选
}
DEFAULT_VOICE = "yunjian"

# 标点：不朗读，显示时"贴"在前一个词尾部或后一个词头部
PUNCT = "，。、；：？！…—·（）《》【】“”‘’,.!?;:()[]\"'"

# 电话：只有长官本人说话的行才配音。
# intro 的 caller 是"未知号码"（剧透前不点名），但说话人就是长官本人；
# m11_done 是情报员，换人，不配音。
CALL_NO_VOICE = {"m11_done"}
# 电话里以"特工："开头的是玩家的台词，不能由长官的嗓子念
PLAYER_PREFIXES = ("特工：", "特工:")

# 面对面对话：只给长官本人说话的行配音。
# 数据里的 who 标注有两处坑：
#   commander_meet 的 who="男人" 才是长官（剧透前不点名）；
#   intel_meet 的 who="长官" 两行其实是玩家的台词。
# 所以用显式行号白名单，不依赖 who 字段。
DIALOGUE_VOICE_LINES = {
    "commander_meet": [0, 2, 4],
    "commander_wait": [0],
}


def fnv1a32(s: str) -> int:
    """与 GDScript 侧同一套 FNV-1a，用于校验"台词改了但配音没重生成"。"""
    h = 2166136261
    for ch in s:
        h = ((h ^ ord(ch)) * 16777619) & 0xFFFFFFFF
    return h


def rate_for(text: str, base: str) -> str:
    """按情绪微调语速：催促略快、沉稳陈述略慢（幅度很小，保持人物一致）。"""
    pct = int(base.replace("%", ""))
    urgent = ("快", "别停", "立刻", "现在", "马上", "来不及", "时间不多", "跑")
    calm = ("从来都不", "不会让", "记住", "结束", "回家", "听明白")
    if any(k in text for k in urgent):
        pct = min(pct + 8, 0)
    elif any(k in text for k in calm):
        pct = max(pct - 6, -22)
    return "%+d%%" % pct


def collect() -> list[tuple[str, str]]:
    data = json.load(io.open(SRC, encoding="utf-8"))
    jobs: list[tuple[str, str]] = []
    for cid, d in (data.get("calls") or {}).items():
        if cid in CALL_NO_VOICE:
            continue
        for i, line in enumerate(d.get("lines", [])):
            t = str(line).strip()
            if not t or t.startswith(PLAYER_PREFIXES):
                continue
            jobs.append(("call_%s_%02d" % (cid, i), t))
    for did, d in (data.get("dialogues") or {}).items():
        for i in DIALOGUE_VOICE_LINES.get(did, []):
            if i < len(d.get("lines", [])):
                t = str(d["lines"][i].get("text", "")).strip()
                if t:
                    jobs.append(("dlg_%s_%02d" % (did, i), t))
    return jobs


def build_cues(text: str, marks: list, dur: float) -> tuple[list[float], list[int]]:
    """词边界 → (时间, 可见字数) 折线，供 Godot 逐字显示。

    - 词内按字数线性推进（中文一个词 1~4 字，视觉上就是逐字出现）
    - 词间停顿处插"平台点"，文字停住等声音（这是线性 progress 做不到的）
    - 词尾标点并入该词，跟着最后一个字一起出现
    """
    n = len(text)
    pts: list[list[float]] = [[0.0, 0.0]]
    pos = 0
    for start, wdur, word in marks:
        idx = text.find(word, pos)
        if idx < 0:
            continue
        ce = idx + len(word)
        while ce < n and text[ce] in PUNCT:
            ce += 1
        s = max(float(start), pts[-1][0])
        e = max(s + 0.01, float(start) + float(wdur))
        pts.append([s, float(idx)])          # 词首：前面的标点一起出现
        pts.append([e, float(ce)])           # 词尾：本词 + 尾随标点全部出现
        pos = ce
    pts.append([max(float(dur), pts[-1][0]), float(n)])

    # 单调化 + 长停顿插平台点（避免标点被"匀速"摊到整段静音里）
    out: list[list[float]] = []
    for i, (t, c) in enumerate(pts):
        t = min(max(t, out[-1][0] if out else 0.0), max(float(dur), 0.0))
        c = min(max(c, out[-1][1] if out else 0.0), float(n))
        out.append([t, c])
    fixed: list[list[float]] = []
    for i, (t, c) in enumerate(out):
        if fixed and i + 1 < len(out):
            pt, pc = fixed[-1]
            nt, nc = out[i + 1]
            if nt - pt > 0.12 and nc > pc:
                fixed.append([nt - 0.02, pc])
        fixed.append([t, c])

    ts = [round(t, 3) for t, _ in fixed]
    cs = [int(round(c)) for _, c in fixed]
    # 去重（相同时间保留字数最大的；相同字数保留最早时间）
    ts2, cs2 = [], []
    for t, c in zip(ts, cs):
        if ts2 and t <= ts2[-1]:
            cs2[-1] = max(cs2[-1], c)
            continue
        if cs2 and c <= cs2[-1] and t - ts2[-1] < 0.001:
            continue
        ts2.append(t)
        cs2.append(c)
    return ts2, cs2


async def synth_one(sem: asyncio.Semaphore, voice: str, rate: str, pitch: str,
                    key: str, text: str) -> dict:
    import edge_tts

    async with sem:
        last = None
        for attempt in range(3):
            try:
                com = edge_tts.Communicate(text, voice, rate=rate, pitch=pitch,
                                          boundary="WordBoundary")
                audio = bytearray()
                marks = []
                async for ch in com.stream():
                    if ch["type"] == "audio":
                        audio.extend(ch["data"])
                    elif ch["type"] == "WordBoundary":
                        marks.append((ch["offset"] / 1e7, ch["duration"] / 1e7, ch["text"]))
                if len(audio) < 2048:
                    raise RuntimeError("audio too small: %d bytes" % len(audio))
                path = os.path.join(OUT, key + ".mp3")
                with open(path, "wb") as f:
                    f.write(bytes(audio))
                import soundfile as sf
                info = sf.info(path)
                dur = info.frames / float(info.samplerate)
                ts, cs = build_cues(text, marks, dur)
                return {"key": key, "text": text, "dur": round(dur, 3),
                        "n": len(text), "hash": fnv1a32(text),
                        "t": ts, "c": cs, "words": len(marks), "rate": rate}
            except Exception as e:  # noqa: BLE001
                last = "%s: %s" % (type(e).__name__, str(e)[:160])
                await asyncio.sleep(1.2 * (attempt + 1))
        raise RuntimeError(last or "unknown")


async def run(jobs, voice, rate_base, pitch, force, concurrency=4) -> tuple[list, list]:
    sem = asyncio.Semaphore(concurrency)
    tasks = []
    for key, text in jobs:
        tasks.append(synth_one(sem, voice, rate_for(text, rate_base), pitch, key, text))
    res = await asyncio.gather(*tasks, return_exceptions=True)
    ok, bad = [], []
    for (key, text), r in zip(jobs, res):
        if isinstance(r, Exception):
            bad.append({"key": key, "error": str(r)[:200]})
        else:
            ok.append(r)
    return ok, bad


def export_lines() -> None:
    if not os.path.exists(GODOT):
        print("[warn] 找不到 Godot，跳过 lines.json 导出：%s" % GODOT)
        return
    print("[export] 从 StoryBootstrap 重新导出 lines.json ...")
    r = subprocess.run([GODOT, "--headless", "--path", ROOT,
                        "-s", "res://scripts/_export_voice_lines.gd"],
                       capture_output=True, text=True, encoding="utf-8", errors="replace")
    for line in (r.stdout or "").splitlines():
        if "EXPORT" in line:
            print("   ", line.strip())
    if r.returncode != 0:
        print("[warn] 导出返回码", r.returncode, (r.stderr or "")[-400:])


def main() -> int:
    try:
        sys.stdout.reconfigure(encoding="utf-8")
    except Exception:  # noqa: BLE001
        pass
    ap = argparse.ArgumentParser()
    ap.add_argument("--voice", default=DEFAULT_VOICE, choices=sorted(VOICE_PRESETS))
    ap.add_argument("--force", action="store_true")
    ap.add_argument("--no-export", action="store_true")
    ap.add_argument("--only", default="")
    args = ap.parse_args()

    if not args.no_export:
        export_lines()

    voice, rate_base, pitch = VOICE_PRESETS[args.voice]
    jobs = collect()
    if args.only:
        want = {s.strip() for s in args.only.split(",") if s.strip()}
        jobs = [j for j in jobs if j[0] in want]

    os.makedirs(OUT, exist_ok=True)
    old = {}
    if os.path.exists(TIMING):
        try:
            old = json.load(io.open(TIMING, encoding="utf-8")).get("lines", {})
        except Exception:  # noqa: BLE001
            old = {}

    todo = []
    for key, text in jobs:
        mp3 = os.path.join(OUT, key + ".mp3")
        cur = old.get(key)
        fresh = (cur is not None and cur.get("hash") == fnv1a32(text)
                 and os.path.exists(mp3) and os.path.getsize(mp3) > 2048)
        if fresh and not args.force:
            continue
        todo.append((key, text))

    print("voice=%s rate=%s pitch=%s" % (voice, rate_base, pitch))
    print("台词 %d 行：已是最新 %d，待生成 %d" % (len(jobs), len(jobs) - len(todo), len(todo)))
    t0 = time.time()
    ok, bad = asyncio.run(run(todo, voice, rate_base, pitch, args.force)) if todo else ([], [])
    print("生成 %d 行，失败 %d 行，用时 %.1fs" % (len(ok), len(bad), time.time() - t0))
    for b in bad:
        print("  FAIL", b["key"], b["error"])

    # 合并 timing（保留未重生成行的旧数据）
    lines = {}
    for k, v in old.items():
        if isinstance(v, dict) and "t" in v:
            lines[k] = v
    for r in ok:
        lines[r["key"]] = {"dur": r["dur"], "n": r["n"], "hash": r["hash"],
                           "t": r["t"], "c": r["c"]}
    # 只保留当前台词表里存在的行，避免陈旧条目堆积
    keep = {k for k, _ in collect()}
    lines = {k: v for k, v in lines.items() if k in keep}

    payload = {"engine": "edge-tts", "voice": voice, "rate": rate_base,
               "pitch": pitch, "lines": dict(sorted(lines.items()))}
    io.open(TIMING, "w", encoding="utf-8").write(
        json.dumps(payload, ensure_ascii=False, separators=(",", ":")))

    total = 0
    for k in lines:
        p = os.path.join(OUT, k + ".mp3")
        if os.path.exists(p):
            total += os.path.getsize(p)
    secs = sum(v["dur"] for v in lines.values())
    io.open(MANIFEST, "w", encoding="utf-8").write(json.dumps({
        "engine": "edge-tts", "voice": voice, "rate": rate_base, "pitch": pitch,
        "lines": len(lines), "seconds": round(secs, 1),
        "mb": round(total / 1048576.0, 2),
        "generated": time.strftime("%Y-%m-%d %H:%M"),
        "failed": bad,
    }, ensure_ascii=False, indent=1))
    print("timing -> %s（%d 行 / %.1f 秒语音 / %.2f MB）" %
          (os.path.relpath(TIMING, ROOT), len(lines), secs, total / 1048576.0))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
