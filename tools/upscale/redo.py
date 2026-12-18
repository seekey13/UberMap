"""Redo badly upscaled UberMap zone maps with grok-imagine-image-2.0.

Written by Grok for the pilot (as map_redo.py), then changed to run until the
Grok usage runs out: each map is checked, installed and logged as soon as its
candidates are in, a stop (401/403, or three maps in a row with no image) ends
new work without losing what is done, and --resolution/--n skip the probe.

    tools/upscale/.venv/Scripts/python.exe -I tools/upscale/redo.py \
        --all --input lanczos --resolution 2k --n 1 --max-requests 3

Keys come from G:\test\redo_list.json, worst first; --all skips any key that
already has a line in redo_log.jsonl, so it picks up where it stopped.

Reads G:\\test\\<key>.png (never modified) and may replace G:\\test\\ai_2048\\<key>.png
when a checked candidate passes, or when it scores lower than the file already there.
The previous ai_2048 file is copied to G:\\test\\ai_2048_v1\\<key>.png first, and an
existing backup is never overwritten.

    <venv>\\python.exe -I map_redo.py 102_0 238_2
    <venv>\\python.exe -I map_redo.py --all
    <venv>\\python.exe -I map_redo.py --input lanczos --all

--input both (the default) tries the 512 original and a 2048 LANCZOS enlarge.
A later full run should pass the variant the pilot found better.
"""

import base64
import json
import os
import shutil
import subprocess
import sys
import threading
import time
import traceback
import urllib.error
import urllib.request
from concurrent.futures import ThreadPoolExecutor, as_completed
from datetime import datetime, timezone
from io import BytesIO
from pathlib import Path

from PIL import Image

ROOT = Path(r"G:\test")
OUT = ROOT / "ai_2048"
BACKUP = ROOT / "ai_2048_v1"
CAND = ROOT / "redo_candidates"
REDO = ROOT / "redo_list.json"
LOG = OUT / "redo_log.jsonl"
AUTH = Path.home() / ".grok" / "auth.json"     # the Grok CLI login; read when run, never stored
HERE = Path(__file__).resolve().parent
PY = HERE / ".venv" / "Scripts" / "python.exe"
CHECK = HERE / "check.py"
API = "https://api.x.ai/v1/images/edits"
MODEL = "grok-imagine-image-2.0"
WORKERS = 3
MAX_REQUESTS = 3
PROBE_KEY = "102_0"

BASE_PROMPT = (
    "Upscale this exact map into a crisp, high-resolution version of the same picture. "
    "It is a hand-drawn fantasy parchment map and must stay identical in layout. "
    "Keep the exact framing and scale: do not zoom, crop, rotate or shift anything. "
    "The torn parchment edge and the ruler border (letters A to O along the top and bottom, "
    "numbers 1 to 15 down both sides) stay exactly where they are. "
    "Keep the thin brown square grid of 15 by 15 equal squares: every grid line runs edge to edge "
    "inside the border, straight, evenly spaced and clearly visible, including where it crosses the drawing. "
    "Keep the parchment's own warm colour, its mottled stains and its creases; "
    "do not clean, whiten or flatten the paper. "
    "Keep every coastline, wall, path, fill colour, icon, arrow and the compass rose exactly where and as they are. "
    "Copy every word exactly, letter for letter, in the same place, size and lettering style, including unusual spellings. "
    "Do not add or remove anything. "
    "Only make the existing lines, letters and textures sharp and clean, with no blur, pixelation or blockiness."
)
SENTENCE = {
    "grid": "The grid is the most important part: all 14 inner grid lines in each direction must be present.",
    "frame": "The outer border must touch the same edges of the image as in the original; the drawing must not grow or shrink.",
    "place": "Every shape and word must stay in its exact position; compare closely with the original.",
    "tone": "Match the original's colours exactly; the paper must not become paler or yellower.",
    "texture": "Keep the parchment's own texture: every stain, crease and patch of mottling exactly where the original has it; do not smooth the paper or paint a new grain over it.",
}

print_lock = threading.Lock()
decide_lock = threading.Lock()
stop = threading.Event()
stop_reason = []
empty_run = [0]          # maps in a row that ended with no image at all


class AuthError(RuntimeError):
    pass


def log(line: str):
    with print_lock:
        print(f"{datetime.now(timezone.utc).strftime('%H:%M:%S')} {line}", flush=True)


def load_key():
    data = json.loads(AUTH.read_text(encoding="utf-8"))
    return next(iter(data.values()))["key"]


def load_redo():
    rows = json.loads(REDO.read_text(encoding="utf-8"))
    return {row["key"]: row for row in rows}


def logged_keys():
    if not LOG.exists():
        return set()
    found = set()
    for line in LOG.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if not line:
            continue
        try:
            found.add(json.loads(line)["key"])
        except (json.JSONDecodeError, KeyError):
            continue
    return found


def additions(problems):
    extra = []
    if "grid" in problems:
        extra.append(SENTENCE["grid"])
    if "scaled" in problems or "border" in problems:
        extra.append(SENTENCE["frame"])
    if "drawing" in problems or "moved" in problems:
        extra.append(SENTENCE["place"])
    if "tone" in problems:
        extra.append(SENTENCE["tone"])
    if "texture" in problems:
        extra.append(SENTENCE["texture"])
    return extra


def build_prompt(problems):
    extra = additions(problems)
    if not extra:
        return BASE_PROMPT, extra
    return BASE_PROMPT + " " + " ".join(extra), extra


def assert_safe_write(path: Path):
    resolved = path.resolve()
    anchor = resolved.anchor.upper()
    if anchor.startswith("R:"):
        raise RuntimeError(f"refusing to write under R:\\ ({resolved})")
    if resolved.parent == ROOT.resolve():
        raise RuntimeError(f"refusing to write an original map ({resolved})")


def image_bytes(key: str, variant: str) -> bytes:
    src = ROOT / f"{key}.png"
    if variant == "orig":
        return src.read_bytes()
    im = Image.open(src).convert("RGB")
    im = im.resize((2048, 2048), Image.Resampling.LANCZOS)
    buf = BytesIO()
    im.save(buf, format="PNG", compress_level=6)
    return buf.getvalue()


def post_edit(api_key: str, raw: bytes, prompt: str, resolution, n, label: str):
    """POST one edit. Retries 429/5xx and network errors. 401/403 stop the run.
    400/422 are returned to the caller so the probe can adjust parameters."""
    body = {
        "model": MODEL,
        "prompt": prompt,
        "aspect_ratio": "1:1",
        "response_format": "b64_json",
        "image": {
            "url": "data:image/png;base64," + base64.b64encode(raw).decode(),
            "type": "image_url",
        },
    }
    if resolution:
        body["resolution"] = resolution
    if n and n > 1:
        body["n"] = n
    payload = json.dumps(body).encode()
    delay = 2.0
    for attempt in range(6):
        if stop.is_set():
            raise AuthError("stopped")
        req = urllib.request.Request(
            API,
            data=payload,
            headers={
                "Content-Type": "application/json",
                "Authorization": f"Bearer {api_key}",
            },
            method="POST",
        )
        try:
            with urllib.request.urlopen(req, timeout=360) as resp:
                return resp.status, resp.read().decode("utf-8", "replace")
        except urllib.error.HTTPError as exc:
            err = exc.read().decode("utf-8", "replace")[:400]
            if exc.code in (401, 403):
                stop.set()
                raise AuthError(f"auth {exc.code} {err}") from exc
            if exc.code in (400, 422):
                return exc.code, err
            if exc.code in (429, 500, 502, 503, 504) and attempt < 5:
                log(f"retry {label} http {exc.code} sleep {delay:.0f}s")
                time.sleep(delay)
                delay = min(delay * 2, 60)
                continue
            raise RuntimeError(f"http {exc.code} {err}") from exc
        except AuthError:
            raise
        except Exception as exc:
            if attempt < 5:
                log(f"retry {label} {type(exc).__name__} sleep {delay:.0f}s")
                time.sleep(delay)
                delay = min(delay * 2, 60)
                continue
            raise
    raise RuntimeError("retries exhausted")


def blobs_from_response(status: int, text: str):
    if status != 200:
        raise RuntimeError(f"http {status} {text[:300]}")
    payload = json.loads(text)
    blobs = []
    for item in payload.get("data") or []:
        raw = item.get("b64_json")
        if raw:
            blobs.append(base64.b64decode(raw))
            continue
        url = item.get("url")
        if url:
            log("response had url instead of b64_json; fetching")
            with urllib.request.urlopen(url, timeout=180) as resp:
                blobs.append(resp.read())
    if not blobs:
        raise RuntimeError("response had no image")
    return blobs


def save_2048(blob: bytes, dest: Path):
    assert_safe_write(dest)
    dest.parent.mkdir(parents=True, exist_ok=True)
    im = Image.open(BytesIO(blob)).convert("RGB")
    native = [im.size[0], im.size[1]]
    if im.size != (2048, 2048):
        im = im.resize((2048, 2048), Image.Resampling.LANCZOS)
    tmp = dest.with_name(f".{dest.name}.{os.getpid()}.part")
    im.save(tmp, format="PNG", compress_level=6)
    with Image.open(tmp) as check:
        if check.size != (2048, 2048) or check.mode != "RGB":
            tmp.unlink(missing_ok=True)
            raise RuntimeError(f"bad output {check.size} {check.mode}")
    os.replace(tmp, dest)
    return native


def run_checker(game: Path, candidate: Path, regrid_out: Path | None = None):
    cmd = [str(PY), "-I", str(CHECK), str(game), str(candidate), "--json"]
    if regrid_out is not None:
        assert_safe_write(regrid_out)
        cmd = [
            str(PY), "-I", str(CHECK), str(game), str(candidate),
            "--regrid", str(regrid_out), "--json",
        ]
    proc = subprocess.run(cmd, capture_output=True, text=True, timeout=180)
    text = (proc.stdout or "").strip()
    if regrid_out is not None and "NOT REGRIDDED" in text:
        return {
            "regrid_applied": False,
            "reason": text.splitlines()[0][:300],
            "exit": proc.returncode,
        }
    payload = None
    for line in text.splitlines():
        line = line.strip()
        if line.startswith("{"):
            payload = json.loads(line)
            break
    if payload is None:
        err = (proc.stderr or text or "no checker output")[:300]
        raise RuntimeError(f"checker exit {proc.returncode}: {err}")
    payload["exit"] = proc.returncode
    payload["regrid_applied"] = regrid_out is not None
    return payload


def candidate_record(path: Path, variant: str, index: int, native, measure: dict):
    return {
        "file": str(path),
        "variant": variant,
        "i": index,
        "pass": bool(measure.get("pass")),
        "problems": list(measure.get("problems") or []),
        "score": measure.get("score"),
        "native": native,
        "geo_err": measure.get("geo_err"),
        "grid": measure.get("grid"),
    }


def rank_key(cand: dict):
    # A pass beats any fail. Then lower score, then the tighter frame.
    geo = cand.get("geo_err")
    score = cand.get("score")
    return (
        0 if cand.get("pass") else 1,
        score if score is not None else 1e9,
        geo if geo is not None else 1e9,
        0 if cand.get("variant") == "orig" else 1,
        cand.get("i") or 0,
    )


def pick_best(cands):
    if not cands:
        return None
    return min(cands, key=rank_key)


def mentions_n(body: str) -> bool:
    low = body.lower()
    return any(token in low for token in ('"n"', "'n'", "parameter n", "field n", "property n"))


def mentions_resolution(body: str) -> bool:
    low = body.lower()
    return "resolution" in low or "2k" in low or "1.5k" in low


def probe(api_key: str, prompt: str):
    """Confirm resolution 2k and n=2 on 102_0. Fall back only on a clear rejection."""
    resolution = "2k"
    n = 2
    raw = image_bytes(PROBE_KEY, "orig")
    notes = []
    for _ in range(6):
        label = f"probe {PROBE_KEY} res={resolution or 'omit'} n={n}"
        log(label)
        status, text = post_edit(api_key, raw, prompt, resolution, n, label)
        if status == 200:
            blobs = blobs_from_response(status, text)
            n_works = n > 1 and len(blobs) >= 2
            if n > 1 and not n_works:
                notes.append(f"n={n} accepted but returned {len(blobs)} image(s); later requests use n=1")
                n = 1
            return {
                "resolution": resolution,
                "n": n if n_works or n == 1 else 1,
                "n_works": n_works,
                "notes": notes,
                "blobs": blobs,
            }
        if status in (400, 422):
            changed = False
            if n > 1 and mentions_n(text):
                notes.append(f"n={n} rejected; falling back to n=1")
                log(notes[-1])
                n = 1
                changed = True
            if resolution and mentions_resolution(text):
                nxt = {"2k": "1.5k", "1.5k": "1k", "1k": None}[resolution]
                notes.append(f"resolution {resolution!r} rejected; trying {nxt!r}")
                log(notes[-1] + f" ({text[:180]})")
                resolution = nxt
                changed = True
            if changed:
                continue
        raise RuntimeError(f"probe failed http {status} {text[:300]}")
    raise RuntimeError("probe exhausted parameter fallbacks")


def generate_variant(api_key, key, variant, prompt, cfg, prior, requests_done):
    cands = list(prior)
    errors = []
    index = max((c["i"] for c in cands), default=0)
    game = ROOT / f"{key}.png"
    while requests_done < MAX_REQUESTS and not any(c["pass"] for c in cands):
        if stop.is_set():
            break
        requests_done += 1
        label = f"{key} {variant} req {requests_done}"
        log(f"request {label} res={cfg['resolution'] or 'omit'} n={cfg['n']}")
        try:
            status, text = post_edit(
                api_key, image_bytes(key, variant), prompt,
                cfg["resolution"], cfg["n"], label,
            )
            if status in (400, 422):
                errors.append(f"req {requests_done} http {status} {text[:240]}")
                log(f"FAIL {label} http {status} {text[:180]}")
                break
            blobs = blobs_from_response(status, text)
        except AuthError as exc:
            errors.append(f"req {requests_done} stopped: {exc}")
            if not stop_reason:
                stop_reason.append(str(exc)[:200])
            stop.set()
            break
        except Exception as exc:
            errors.append(f"req {requests_done} {exc}")
            log(f"FAIL {label} {exc}")
            continue
        if cfg["n"] > 1 and len(blobs) < 2:
            log(f"note {label} asked n={cfg['n']} got {len(blobs)}")
        passed = False
        for blob in blobs:
            index += 1
            dest = CAND / f"{key}_{variant}_{index}.png"
            try:
                native = save_2048(blob, dest)
                measure = run_checker(game, dest)
                rec = candidate_record(dest, variant, index, native, measure)
            except AuthError:
                raise
            except Exception as exc:
                errors.append(f"candidate {index} {exc}")
                log(f"FAIL {label} candidate {index} {exc}")
                continue
            cands.append(rec)
            log(
                f"candidate {key} {variant} {index} pass={rec['pass']} "
                f"score={rec['score']} problems={','.join(rec['problems']) or '-'} "
                f"native={native[0]}x{native[1]} geo={rec['geo_err']}"
            )
            if rec["pass"]:
                passed = True
        if passed:
            break
    return cands, errors


def generate_map(api_key, key, problems, cfg, variants, prior_orig):
    prompt, extra = build_prompt(problems)
    by_variant = {}
    for variant in variants:
        prior = prior_orig if variant == "orig" else []
        done = 1 if prior else 0
        cands, errors = generate_variant(
            api_key, key, variant, prompt, cfg, prior, done,
        )
        by_variant[variant] = {"candidates": cands, "errors": errors}
    return {"key": key, "additions": extra, "by_variant": by_variant}


def check_current(key: str):
    game = ROOT / f"{key}.png"
    current = OUT / f"{key}.png"
    if not current.exists():
        return None
    measure = run_checker(game, current)
    return {
        "pass": bool(measure.get("pass")),
        "score": measure.get("score"),
        "problems": list(measure.get("problems") or []),
    }


def maybe_regrid(key: str, chosen: dict):
    if chosen is None or chosen["pass"]:
        return chosen, False
    if chosen["problems"] != ["grid"]:
        return chosen, False
    src = Path(chosen["file"])
    dest = src.with_name(f"{src.stem}_regrid.png")
    log(f"regrid {key} {src.name}")
    try:
        measure = run_checker(ROOT / f"{key}.png", src, dest)
    except Exception as exc:
        log(f"regrid {key} failed {exc}")
        return chosen, False
    if not measure.get("regrid_applied"):
        log(f"regrid {key} skipped {measure.get('reason')}")
        return chosen, False
    if not dest.exists():
        return chosen, False
    with Image.open(dest) as im:
        if im.size != (2048, 2048) or im.mode != "RGB":
            log(f"regrid {key} bad file {im.size} {im.mode}")
            return chosen, False
    rec = candidate_record(dest, chosen["variant"], chosen["i"], chosen["native"], measure)
    log(
        f"regrid {key} pass={rec['pass']} score={rec['score']} "
        f"problems={','.join(rec['problems']) or '-'}"
    )
    if rec["pass"]:
        return rec, True
    return chosen, False


def install(key: str, chosen: dict):
    dest = OUT / f"{key}.png"
    assert_safe_write(dest)
    current = dest if dest.exists() else None
    if current is not None:
        backup = BACKUP / f"{key}.png"
        assert_safe_write(backup)
        BACKUP.mkdir(parents=True, exist_ok=True)
        if not backup.exists():
            shutil.copy2(current, backup)
            log(f"backup {key} -> {backup}")
        else:
            log(f"backup {key} already exists; left it")
    data = Path(chosen["file"]).read_bytes()
    tmp = dest.with_name(f".{dest.name}.{os.getpid()}.part")
    tmp.write_bytes(data)
    with Image.open(tmp) as im:
        if im.size != (2048, 2048) or im.mode != "RGB":
            tmp.unlink(missing_ok=True)
            raise RuntimeError(f"refusing to install {im.size} {im.mode}")
    os.replace(tmp, dest)


def append_log(obj: dict):
    LOG.parent.mkdir(parents=True, exist_ok=True)
    line = json.dumps(obj, ensure_ascii=False, separators=(",", ":")) + "\n"
    with LOG.open("a", encoding="utf-8") as fh:
        fh.write(line)
        fh.flush()
        os.fsync(fh.fileno())


def decide_and_log(result, cfg):
    key = result["key"]
    flat = []
    for variant in ("orig", "lanczos"):
        block = result["by_variant"].get(variant)
        if block:
            flat.extend(block["candidates"])
    chosen = pick_best(flat)
    chosen, regridded = maybe_regrid(key, chosen)
    old = check_current(key)
    old_score = None if old is None else old["score"]
    old_pass = False if old is None else old["pass"]
    replaced = False
    if chosen is not None:
        better = chosen["pass"] or old_score is None or (
            chosen["score"] is not None and chosen["score"] < old_score
        )
        if better:
            install(key, chosen)
            replaced = True
            log(
                f"replaced {key} variant={chosen['variant']} "
                f"old={old_score} new={chosen['score']} pass={chosen['pass']} "
                f"regrid={regridded}"
            )
        else:
            log(
                f"kept {key} candidate {chosen['score']} "
                f"not better than current {old_score}"
            )
    else:
        log(f"kept {key} no candidate")
    errors = []
    for variant, block in result["by_variant"].items():
        for err in block["errors"]:
            errors.append(f"{variant}: {err}")
    row = {
        "key": key,
        "variant": None if chosen is None else chosen["variant"],
        "prompt_additions": result["additions"],
        "resolution": cfg["resolution"],
        "n": cfg["n"],
        "native_sizes": [c["native"] for c in flat],
        "candidates": [
            {
                "file": c["file"],
                "variant": c["variant"],
                "i": c["i"],
                "pass": c["pass"],
                "problems": c["problems"],
                "score": c["score"],
                "native": c["native"],
                "geo_err": c.get("geo_err"),
                "grid": c.get("grid"),
            }
            for c in flat
        ],
        "chosen": None if chosen is None else chosen["file"],
        "regridded": regridded,
        "replaced": replaced,
        "old_score": old_score,
        "new_score": None if chosen is None else chosen["score"],
        "final_pass": chosen["pass"] if replaced and chosen is not None else old_pass,
    }
    if errors:
        row["errors"] = errors
    append_log(row)
    return row


def variant_summary(rows):
    summary = {}
    for variant in ("orig", "lanczos"):
        passes = 0
        scores = []
        maps = 0
        for row in rows:
            group = [c for c in row["candidates"] if c["variant"] == variant]
            best = pick_best(group)
            if best is None:
                continue
            maps += 1
            if best.get("score") is not None:
                scores.append(best["score"])
            if best["pass"]:
                passes += 1
        mean = None if not scores else round(sum(scores) / len(scores), 3)
        summary[variant] = {"passes": passes, "maps": maps, "mean_best": mean}
    return summary


def winning_variant(summary):
    def key(name):
        item = summary[name]
        mean = item["mean_best"] if item["mean_best"] is not None else 1e9
        # More passes, then a lower mean. orig wins a complete tie.
        return (-item["passes"], mean, 0 if name == "orig" else 1)

    present = [name for name, item in summary.items() if item["maps"]]
    if not present:
        return None
    return min(present, key=key)


def preflight(keys, redo):
    if not PY.exists():
        raise SystemExit(f"checker python missing: {PY}")
    if not CHECK.exists():
        raise SystemExit(f"checker missing: {CHECK}")
    missing = [key for key in keys if key not in redo]
    if missing:
        raise SystemExit("keys not in redo_list.json: " + ", ".join(missing))
    absent = [key for key in keys if not (ROOT / f"{key}.png").exists()]
    if absent:
        raise SystemExit("originals missing: " + ", ".join(absent))
    measure = run_checker(ROOT / f"{keys[0]}.png", OUT / f"{keys[0]}.png")
    log(
        f"preflight checker {keys[0]} pass={measure.get('pass')} "
        f"score={measure.get('score')} problems={measure.get('problems')}"
    )


def parse_args(argv):
    import argparse
    ap = argparse.ArgumentParser(description="Redo flagged AI upscales, worst first.")
    ap.add_argument("keys", nargs="*")
    ap.add_argument("--all", action="store_true", help="every key in redo_list.json not yet in redo_log.jsonl")
    ap.add_argument("--input", default="both", choices=("orig", "lanczos", "both"))
    ap.add_argument("--resolution", help="skip the probe and use this (e.g. 2k)")
    ap.add_argument("--n", type=int, default=0, help="images per request, with --resolution (default 1)")
    ap.add_argument("--max-requests", type=int, default=MAX_REQUESTS)
    ap.add_argument("--workers", type=int, default=WORKERS)
    a = ap.parse_args(argv)
    if a.all and a.keys:
        raise SystemExit("pass keys or --all, not both")
    if not a.all and not a.keys:
        raise SystemExit("pass map keys, or --all")
    return a


def work(api_key, key, problems, cfg, variants, prior_orig):
    """One map, start to finish: generate, check, install if better, log.
    A map left with no image at all (stopped first, or every request failed)
    is not logged, so --all tries it again next time."""
    if stop.is_set():
        return None
    result = generate_map(api_key, key, problems, cfg, variants, prior_orig)
    made = sum(len(b["candidates"]) for b in result["by_variant"].values())
    with decide_lock:
        if made == 0:
            if not stop.is_set():
                empty_run[0] += 1
                log(f"FAIL {key} no image ({empty_run[0]} in a row)")
                if empty_run[0] >= 3:
                    stop_reason.append("three maps in a row with no image")
                    stop.set()
            return None
        empty_run[0] = 0
        return decide_and_log(result, cfg)


def main(argv):
    global MAX_REQUESTS
    a = parse_args(argv)
    MAX_REQUESTS = a.max_requests
    redo = load_redo()
    keys = a.keys
    if a.all:
        done = logged_keys()
        keys = [key for key in redo if key not in done]
        log(f"all remaining {len(keys)} already_logged {len(done)}")
    if not keys:
        log("DONE nothing to do")
        return
    variants = ["orig", "lanczos"] if a.input == "both" else [a.input]
    preflight(keys, redo)
    CAND.mkdir(parents=True, exist_ok=True)
    api_key = load_key()
    prior = []
    if a.resolution:
        cfg = {"resolution": a.resolution, "n": a.n or 1, "n_works": (a.n or 1) > 1}
        log(f"no probe: resolution={cfg['resolution']} n={cfg['n']} max_requests={MAX_REQUESTS}")
    else:
        probe_prompt, _ = build_prompt(redo[PROBE_KEY]["problems"])
        found = probe(api_key, probe_prompt)
        cfg = {"resolution": found["resolution"], "n": 2 if found["n_works"] else 1, "n_works": found["n_works"]}
        for i, blob in enumerate(found["blobs"], start=1):
            dest = CAND / (f"{PROBE_KEY}_orig_{i}.png" if PROBE_KEY in keys else f"_probe_{PROBE_KEY}_{i}.png")
            native = save_2048(blob, dest)
            if PROBE_KEY in keys and "orig" in variants:
                rec = candidate_record(dest, "orig", i, native, run_checker(ROOT / f"{PROBE_KEY}.png", dest))
                prior.append(rec)
        log(f"PROBE resolution={cfg['resolution']!r} n={cfg['n']}")

    rows = []
    with ThreadPoolExecutor(max_workers=a.workers) as pool:
        futures = {}
        for i, key in enumerate(keys):
            futures[pool.submit(
                work, api_key, key, redo[key]["problems"], cfg, variants,
                prior if key == PROBE_KEY else [],
            )] = key
            if i < a.workers:
                time.sleep(0.4)
        for fut in as_completed(futures):
            key = futures[fut]
            try:
                row = fut.result()
            except Exception as exc:
                log(f"FAIL {key} {exc}")
                traceback.print_exc()
                continue
            if row is not None:
                rows.append(row)
    replaced = sum(1 for row in rows if row["replaced"])
    passed = sum(1 for row in rows if row["final_pass"])
    left = len(keys) - len(rows)
    why = f" STOPPED: {stop_reason[0]}" if stop_reason else ""
    log(f"DONE maps={len(rows)} replaced={replaced} final_pass={passed} not_done={left}{why}")


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except AuthError as exc:
        log(f"FAILED auth {exc}")
        raise SystemExit(1)
    except Exception:
        traceback.print_exc()
        raise
