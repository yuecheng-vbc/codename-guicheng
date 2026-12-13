# -*- coding: utf-8 -*-
"""生成几段"长官"候选音色样音，供试听挑选（不改游戏资源）。

输出到 ../配音候选音色/ ，每段同一句台词，附基频(F0)测量：
F0 越低越沉。成年男声 85~130Hz，90~110Hz 属于"厚重"区间。

选好后改 make_voice.py 里的 DEFAULT_VOICE（或 --voice 参数），再重跑生成即可。

用法：python tools/voice/preview_voices.py
"""
import asyncio
import os
import sys

import numpy as np
import soundfile as sf

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
OUT = os.path.join(os.path.dirname(ROOT), "配音候选音色")
TXT = "归城行动。目标是把城市夺回来，听明白了吗？没有退路了。"

PRESETS = {
    "A_云健_标准": ("zh-CN-YunjianNeural", "-10%", "-8Hz"),
    "B_云健_更低更慢": ("zh-CN-YunjianNeural", "-16%", "-14Hz"),
    "C_云扬_播音腔": ("zh-CN-YunyangNeural", "-12%", "-6Hz"),
}


def f0_median(x: np.ndarray, sr: int) -> float:
    """自相关估基频中位数（Hz）"""
    vals, win, hop = [], int(sr * 0.04), int(sr * 0.02)
    for i in range(0, max(len(x) - win, 1), hop):
        seg = x[i:i + win]
        if np.sqrt(np.mean(seg ** 2)) < 0.02:
            continue
        seg = seg - seg.mean()
        ac = np.correlate(seg, seg, mode="full")[win - 1:]
        lo, hi = int(sr / 300), int(sr / 80)
        if hi >= len(ac):
            continue
        k = int(np.argmax(ac[lo:hi])) + lo
        if ac[k] > 0.3 * ac[0]:
            vals.append(sr / float(k))
    return float(np.median(vals)) if vals else 0.0


async def main() -> None:
    import edge_tts
    os.makedirs(OUT, exist_ok=True)
    print("样音输出：", OUT)
    for name, (voice, rate, pitch) in PRESETS.items():
        com = edge_tts.Communicate(TXT, voice, rate=rate, pitch=pitch)
        audio = bytearray()
        async for ch in com.stream():
            if ch["type"] == "audio":
                audio.extend(ch["data"])
        path = os.path.join(OUT, name + ".mp3")
        with open(path, "wb") as f:
            f.write(bytes(audio))
        x, sr = sf.read(path)
        print("%-18s %-24s rate=%-5s pitch=%-5s F0=%5.1fHz  %.1fs  %d KB" %
              (name, voice, rate, pitch, f0_median(x, sr), len(x) / sr, len(audio) // 1024))


if __name__ == "__main__":
    try:
        sys.stdout.reconfigure(encoding="utf-8")
    except Exception:  # noqa: BLE001
        pass
    asyncio.run(main())
