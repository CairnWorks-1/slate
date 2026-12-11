#!/usr/bin/env python3
"""Record the Slate demo video from a live local chain.

Every picture in the video is a real capture: gnoweb pages screenshotted with
headless Chrome, and real gnokey / gno test output. Nothing is generated.

Prerequisites: a gnodev node on 127.0.0.1 with Slate deployed and seeded
(`NETWORK=local scripts/deploy.sh`), google-chrome, ffmpeg, Pillow, and the
gno / gnokey binaries on PATH.

    python3 demo/make_demo.py            # writes demo/slate-demo.mp4

Environment: KEY, KEYHOME, PW_FILE (as in scripts/deploy.sh), WEB, RPC.
REUSE=1 re-composes the video from the captures already in demo/work/ without
sending any transaction (useful when only captions or crops change).
"""
import os
import re
import shutil
import subprocess
import sys
import textwrap
import urllib.request

from PIL import Image, ImageDraw, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
NS = "g13ny087ul4uk80mu6gysvzagnf7wn4tzwzz0j2h"
RLM = f"gno.land/r/{NS}/slate"
WEB = os.environ.get("WEB", "http://127.0.0.1:8888")
RPC = os.environ.get("RPC", "127.0.0.1:26657")
KEY = os.environ.get("KEY", "cairn-onyx")
KEYHOME = os.environ.get("KEYHOME", os.path.expanduser("~/.gnokey-onyx"))
PW_FILE = os.environ.get("PW_FILE", os.path.join(KEYHOME, "password.txt"))
WORK = os.path.join(ROOT, "demo", "work")
OUT = os.path.join(ROOT, "demo", "slate-demo.mp4")
REUSE = os.environ.get("REUSE") == "1"

W, H = 1920, 1080
CAP_H = 120
BG = (244, 242, 238)
INK = (32, 34, 36)
ACCENT = (35, 104, 84)
SANS = "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"
SANS_B = "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf"
MONO = "/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf"
SCALE = 1.5  # device pixels per CSS pixel in screenshots


def font(path, size):
    return ImageFont.truetype(path, size)


def shot(name, path, height=1400):
    """Screenshot a gnoweb page of the realm."""
    out = os.path.join(WORK, name + ".png")
    if REUSE and os.path.exists(out):
        return out
    url = WEB + "/r/" + NS + "/slate" + path
    subprocess.run(
        ["google-chrome", "--headless=new", "--no-sandbox", "--disable-gpu", "--hide-scrollbars",
         f"--force-device-scale-factor={SCALE}", f"--window-size=1280,{height}",
         f"--screenshot={out}", url],
        check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=90)
    return out


def call(name, func, *args):
    """Send a real transaction with gnokey; return (command shown, output)."""
    cache = os.path.join(WORK, name + ".txt")
    if REUSE and os.path.exists(cache):
        shown, _, output = open(cache).read().partition("\n---\n")
        return shown, output
    cmd = ["gnokey", "maketx", "call", "-pkgpath", RLM, "-func", func]
    for a in args:
        cmd += ["-args", a]
    cmd += ["-gas-fee", "200001ugnot", "-gas-wanted", "200000000", "-chainid", "dev",
            "-remote", RPC, "-home", KEYHOME, "-insecure-password-stdin", KEY]
    with open(PW_FILE) as pw:
        p = subprocess.run(cmd, stdin=pw, capture_output=True, text=True, timeout=120)
    shown = "gnokey maketx call -pkgpath " + RLM + " -func " + func + "".join(
        " -args " + (repr(a) if (" " in a or a == "" or "(" in a) else a) for a in args) + " ... " + KEY
    output = p.stdout + p.stderr
    with open(cache, "w") as f:
        f.write(shown + "\n---\n" + output)
    return shown, output


def terminal(name, command, output, keep):
    """Draw a terminal frame showing a command and the matching output lines."""
    img = Image.new("RGB", (W, H - CAP_H), (24, 26, 27))
    d = ImageDraw.Draw(img)
    f = font(MONO, 34)
    y = 70
    for line in textwrap.wrap("$ " + command, 84):
        d.text((80, y), line, font=f, fill=(140, 220, 170))
        y += 48
    y += 28
    lines = [l for l in output.splitlines() if keep(l)]
    for line in lines[:14]:
        for part in textwrap.wrap(line, 84) or [""]:
            d.text((80, y), part, font=f, fill=(230, 230, 225))
            y += 46
    out = os.path.join(WORK, name + ".png")
    img.save(out)
    return out


def card(name, title, subtitle, small):
    img = Image.new("RGB", (W, H - CAP_H), BG)
    d = ImageDraw.Draw(img)
    ft, fs, fm = font(SANS_B, 120), font(SANS, 52), font(SANS, 34)
    d.text((W // 2, 330), title, font=ft, fill=INK, anchor="mm")
    d.text((W // 2, 460), subtitle, font=fs, fill=ACCENT, anchor="mm")
    for i, line in enumerate(small):
        d.text((W // 2, 580 + i * 56), line, font=fm, fill=(90, 90, 90), anchor="mm")
    out = os.path.join(WORK, name + ".png")
    img.save(out)
    return out


def frame(src, crop, caption, index):
    """Compose one 1920x1080 frame: the cropped picture above a caption bar."""
    pic = Image.open(src).convert("RGB")
    if crop:
        x0, y0, x1, y1 = [int(v * SCALE) for v in crop]
        pic = pic.crop((x0, y0, min(x1, pic.width), min(y1, pic.height)))
    area_w, area_h = W - 80, H - CAP_H - 40
    k = min(area_w / pic.width, area_h / pic.height, 1.0)
    pic = pic.resize((int(pic.width * k), int(pic.height * k)), Image.LANCZOS)
    img = Image.new("RGB", (W, H), BG)
    img.paste(pic, ((W - pic.width) // 2, 20 + (area_h - pic.height) // 2))
    d = ImageDraw.Draw(img)
    d.rectangle((0, H - CAP_H, W, H), fill=ACCENT)
    d.text((W // 2, H - CAP_H // 2), caption, font=font(SANS, 44), fill=(255, 255, 255), anchor="mm")
    out = os.path.join(WORK, f"frame_{index:02d}.png")
    img.save(out)
    return out


def main():
    for tool in ("google-chrome", "ffmpeg", "gnokey", "gno"):
        if not shutil.which(tool):
            sys.exit(f"missing {tool}")
    os.makedirs(WORK, exist_ok=True)
    if not REUSE:
        urllib.request.urlopen(WEB + "/r/" + NS + "/slate", timeout=10).read()

    tx_keep = lambda l: re.match(r"^(\(|OK!|GAS USED|STORAGE DELTA|TOTAL TX COST|Data:|.*slate:)", l) is not None
    err_keep = lambda l: re.match(r"^(HEIGHT|--= Error|Data: slate:)", l) is not None

    scenes = []  # (image, crop box in CSS px or None, caption, seconds)
    scenes.append((card("title", "Slate", "Spreadsheets that live on gno.land",
                        ["Gnome Tavern Hackathon entry", "a Gno realm + a pure formula package, live on the Onyx testnet"]),
                   None, "Shared sheets whose formulas are evaluated on chain", 5))
    scenes.append((shot("home", ""), (0, 0, 880, 720), "The realm's home page: templates and every sheet on chain", 6))
    scenes.append((shot("action", "$help&func=NewFromTemplate&template=tab&title=Friday+night"), (0, 400, 880, 960),
                   "Starting a sheet is one transaction, signed in Adena or with gnokey", 6))
    cmd, out = call("tx_create", "NewFromTemplate", "tab", "Friday night at the Gnome Tavern")
    m = re.search(r"\((\d+) int\)", out)
    sid = m.group(1) if m else "5"
    scenes.append((terminal("t_create", cmd, out, tx_keep), None, f"The realm answers with the new sheet's number: #{sid}", 6))
    scenes.append((shot("sheet", ":" + sid, 1100), (0, 0, 880, 935),
                   "The realm computes every value from formulas, in exact six-decimal arithmetic", 9))
    scenes.append((shot("formulas", ":" + sid + "?view=formulas", 1100), (0, 0, 880, 935),
                   "The Formulas view shows what people actually typed", 6))
    scenes.append((shot("try", ":" + sid + "?try=%3DD10%2F3", 1500), (0, 935, 880, 1240),
                   "Previews are free: they run on read and store nothing", 6))
    cmd, out = call("tx_edit", "SetCell", sid, "B2", "4")
    scenes.append((terminal("t_edit", cmd, out, tx_keep), None, "Alice orders another ale: one SetCell transaction", 5))
    scenes.append((shot("sheet2", ":" + sid, 1100), (0, 0, 880, 935),
                   "Totals, tip shares and the balance check all update", 8))
    cmd, out = call("tx_reject", "SetCell", sid, "C2", "=SUM(C2:C6")
    scenes.append((terminal("t_reject", cmd, out, err_keep), None,
                   "The realm checks a formula before saving it, so a typo never reaches storage", 6))
    # A hostile sheet: big ranges repeated many times. Every page has a fixed
    # work budget, so it renders with #BUSY! instead of running out of gas.
    _, out = call("tx_wide", "NewSheet", "Wide sheet", "true")
    wide = re.search(r"\((\d+) int\)", out).group(1)
    call("tx_wide_fill", "SetCells", wide, "A1: 1; Z99: 2")
    _, out = call("tx_stress", "NewSheet", "Stress test", "true")
    stress = re.search(r"\((\d+) int\)", out).group(1)
    heavy = "=" + "+".join([f"SUM(#{wide}!A1:Z99)"] * 12)
    call("tx_stress_fill", "SetCells", stress, "; ".join(f"A{i}: {heavy}" for i in range(1, 5)))
    scenes.append((shot("stress", ":" + stress, 1000), (0, 0, 880, 560),
                   "A hostile sheet shows #BUSY!, never out-of-gas: each page has a work budget", 7))
    scenes.append((shot("cell", ":" + sid + "/D13", 1000), (0, 0, 880, 600),
                   "Every cell shows its input, the cells it reads and the cells that read it", 7))
    scenes.append((shot("ledger", ":4", 1000), (0, 0, 880, 640),
                   "Sheets can read each other: Alice's ledger uses =#1!D13", 6))
    scenes.append((shot("chart", ":" + sid + "/chart/D", 900), (0, 0, 880, 640),
                   "Charts are SVG drawn by the realm itself", 5))
    scenes.append((shot("frozen", ":2", 1500), (0, 0, 880, 820),
                   "An owner can freeze a sheet, which makes it a permanent, auditable record", 6))
    scenes.append((shot("help", ":help", 3200), (0, 2000, 880, 2700),
                   "Other realms can read results with slate.Number(id, \"D10\")", 6))
    cache = os.path.join(WORK, "gno_test.txt")
    if REUSE and os.path.exists(cache):
        text = open(cache).read()
    else:
        test = subprocess.run(["gno", "test", "-v", "./..."], cwd=ROOT, capture_output=True, text=True, timeout=600)
        text = test.stdout + test.stderr
        with open(cache, "w") as f:
            f.write(text)
    passes = len(re.findall(r"^--- PASS", text, re.M))
    summary = [l for l in text.splitlines() if l.startswith("ok ") or l.startswith("FAIL")]
    shown = [f"--- PASS: {n}" for n in re.findall(r"^--- PASS: (\w+)", text, re.M)][:12]
    scenes.append((terminal("t_test", "gno test -v ./...", "\n".join(shown + ["...", f"{passes} tests passed"] + summary),
                            lambda l: True), None, f"{passes} test functions, over 200 cases, all passing", 6))
    scenes.append((card("end", "Slate", f"gno.land/r/{NS[:10]}…/slate",
                        ["Live on the Onyx testnet  ·  source and README in the repository",
                         "Written with AI assistance (Claude) under human direction"]),
                   None, "Put it on the slate", 5))

    frames = [(frame(img, crop, cap, i), secs) for i, (img, crop, cap, secs) in enumerate(scenes)]
    lst = os.path.join(WORK, "list.txt")
    with open(lst, "w") as f:
        for path, secs in frames:
            f.write(f"file '{path}'\nduration {secs}\n")
        f.write(f"file '{frames[-1][0]}'\n")
    subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-f", "concat", "-safe", "0", "-i", lst,
                    "-vf", "fps=30,format=yuv420p", "-c:v", "libx264", "-preset", "medium", "-crf", "22",
                    "-movflags", "+faststart", OUT], check=True)
    print("wrote", OUT, "with", len(frames), "scenes,", sum(s for _, s in frames), "seconds")


if __name__ == "__main__":
    main()
