"""Redo badly upscaled UberMap zone maps with grok-imagine-image-2.0, native 2048 only.

Each map's game original (G:\\test\\<key>.png, 512 px, read only) is sent to xAI's
image-edit API at resolution "2k".  Every returned picture must be natively 2048
by 2048 or larger: a smaller one is refused (never enlarged), and so is one whose
pixels show it was enlarged inside the API (native.high_band_db).  The first
refusal in a run is a canary: the run stops before spending more credit.  HTTP
401/403/402 (login, credit) and a 400/422 answer to the "2k" request also stop
the run, as do three maps in a row with no image.  There is no lower-resolution
fallback.

NOTHING is written under G:\\test (assert_safe_write refuses it, and a --out
there is refused up front) or on R:\\.  Output goes to --out
(default ~/MapUpscale/native_2k):

    <out>/<key>-<YYYYMMDD>-<HHMMSS>-<mmm>.png   the best native candidate of a map
    <out>/<same stem>.json                      sidecar for the review page
    <out>/candidates/<key>-<stamp>_<variant>_<i>.png   every accepted candidate
    <out>/redo_log.jsonl                        one line per map

The stem pattern is the Grok Bot's, so triage.py picks the files up; which
upscale to use is decided later by triage.py and the human review.  redo.py
publishes its best candidate (pass or fail) for every map that got at least
one accepted candidate.

The work list is --queue (default tools/upscale/build/native_queue.json), a JSON
list in priority order of {"key": "4_2", "note": "...", "problems": [...]}.  A
non-empty note is appended to the base prompt; otherwise the prompt is built
from problems.  --all takes every queue entry with no published line in
<out>/redo_log.jsonl, so a rerun picks up where it stopped; keys on the command
line use their queue entry if there is one.

    tools/upscale/.venv/Scripts/python -I tools/upscale/redo.py --all --input lanczos --limit 20

--input both (the default) tries the 512 original and a 2048 LANCZOS enlarge.

--no-grid is for maps with no ruler grid, such as the sea route charts:

    tools/upscale/.venv/Scripts/python -I tools/upscale/redo.py 46_0 58_0 59_0 --no-grid --input lanczos

The prompt then says there is no grid to keep and none to draw, candidates are
checked with check.py --no-grid (a grid drawn anyway fails as 'lines'), and
nothing is regridded.  It takes keys, not --all.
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

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import native as NV  # noqa: E402

ROOT = Path(r"G:\test")                         # the game originals: read only
PROTECTED = Path(r"G:\test")                    # never written, whatever ROOT is
DEFAULT_OUT = Path.home() / "MapUpscale" / "native_2k"
DEFAULT_QUEUE = HERE / "build" / "native_queue.json"
OUT = DEFAULT_OUT                               # set from --out in main()
AUTH = Path.home() / ".grok" / "auth.json"     # the Grok CLI login; read when run, never stored
PY = HERE / ".venv" / "Scripts" / "python.exe"
CHECK = HERE / "check.py"
API = "https://api.x.ai/v1/images/edits"
MODEL = "grok-imagine-image-2.0"
RESOLUTION = "2k"
SIZE = 2048
WORKERS = 3
MAX_REQUESTS = 3

NO_GRID = False                                 # set from --no-grid in main()

PROMPT_HEAD = (
    "Upscale this exact map into a crisp, high-resolution version of the same picture. "
    "Render it natively at 2048 by 2048 pixels or larger; do not produce a smaller image. "
    "It is a hand-drawn fantasy parchment map and must stay identical in layout. "
    "Keep the exact framing and scale: do not zoom, crop, rotate or shift anything. "
)
PROMPT_GRID = (
    "The torn parchment edge and the ruler border (letters A to O along the top and bottom, "
    "numbers 1 to 15 down both sides) stay exactly where they are. "
    "Keep the thin brown square grid of 15 by 15 equal squares: every grid line runs edge to edge "
    "inside the border, straight, evenly spaced and clearly visible, including where it crosses the drawing. "
)
PROMPT_NO_GRID = (
    "This map has no grid and no ruler: do not draw any grid lines, and do not add letters or numbers "
    "along its edges. Keep its own border exactly as it is drawn and in the same place, and keep the edges "
    "of the image as they are: do not add a torn edge or a frame. "
)
PROMPT_TAIL = (
    "Keep the parchment's own warm colour, its mottled stains and its creases; "
    "do not clean, whiten or flatten the paper. "
    "Keep every coastline, wall, path, fill colour, icon, arrow and the compass rose exactly where and as they are. "
    "Copy every word exactly, letter for letter, in the same place, size and lettering style, including unusual spellings. "
    "Do not add or remove anything. "
    "Only make the existing lines, letters and textures sharp and clean, with no blur, pixelation or blockiness."
)
BASE_PROMPT = PROMPT_HEAD + PROMPT_GRID + PROMPT_TAIL
NO_GRID_PROMPT = PROMPT_HEAD + PROMPT_NO_GRID + PROMPT_TAIL
SENTENCE = {
    "grid": "The grid is the most important part: all 14 inner grid lines in each direction must be present.",
    "lines": "The most important part: draw no straight line across the map that the original does not have.",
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


class NotNativeError(RuntimeError):
    """A returned picture is not natively 2048 (too small, or enlarged inside the API)."""

    def __init__(self, reason, size=None, db=None):
        super().__init__(reason)
        self.reason = reason
        self.size = size
        self.db = db


def log(line: str):
    with print_lock:
        print(f"{datetime.now(timezone.utc).strftime('%H:%M:%S')} {line}", flush=True)


def set_stop(reason: str):
    if not stop_reason:
        stop_reason.append(reason[:300])
    stop.set()


def load_key():
    data = json.loads(AUTH.read_text(encoding="utf-8"))
    return next(iter(data.values()))["key"]


# ---------------------------------------------------------------- safety

def _under(path: Path, base: Path) -> bool:
    a = Path(str(path).lower())
    b = Path(str(base).lower())
    return a == b or a.is_relative_to(b)


def is_protected(path) -> bool:
    """Under G:\\test, or on R:\\ (checked both as given and fully resolved)."""
    path = Path(path)
    forms = [Path(os.path.abspath(path)), path.resolve()]
    bases = [PROTECTED, PROTECTED.resolve()]
    for form in forms:
        if form.anchor.upper().startswith("R:"):
            return True
        if any(_under(form, base) for base in bases):
            return True
    return False


def assert_safe_write(path: Path):
    path = Path(path)
    if is_protected(path):
        raise RuntimeError(f"refusing to write under G:\\test or R:\\ ({path})")


def ensure_dir(path: Path):
    assert_safe_write(path)
    path.mkdir(parents=True, exist_ok=True)


# ---------------------------------------------------------------- queue

def load_queue(path: Path, required: bool = False):
    path = Path(path)
    if not path.exists():
        if required:
            raise SystemExit(f"queue file missing: {path}")
        return []
    rows = json.loads(path.read_text(encoding="utf-8"))
    queue, seen = [], set()
    for row in rows if isinstance(rows, list) else []:
        if not isinstance(row, dict) or not row.get("key") or row["key"] in seen:
            continue
        seen.add(row["key"])
        queue.append({
            "key": str(row["key"]),
            "note": (row.get("note") or "").strip(),
            "problems": list(row.get("problems") or []),
        })
    return queue


def published_keys(out: Path):
    """Keys with a line in <out>/redo_log.jsonl that has a published file."""
    log_path = Path(out) / "redo_log.jsonl"
    if not log_path.exists():
        return set()
    found = set()
    for line in log_path.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if not line:
            continue
        try:
            row = json.loads(line)
            if row.get("published"):
                found.add(row["key"])
        except (json.JSONDecodeError, KeyError, AttributeError):
            continue
    return found


def select_keys(keys, use_all, queue, out, limit=0):
    """The maps to do, in order: [{"key", "note", "problems"}]."""
    by_key = {entry["key"]: entry for entry in queue}
    if use_all:
        done = published_keys(out)
        chosen = [entry for entry in queue if entry["key"] not in done]
    else:
        chosen, seen = [], set()
        for key in keys:
            if key in seen:
                continue
            seen.add(key)
            chosen.append(by_key.get(key) or {"key": key, "note": "", "problems": []})
    if limit and limit > 0:
        chosen = chosen[:limit]
    return chosen


# ---------------------------------------------------------------- prompt

def additions(problems):
    extra = []
    if "grid" in problems:
        extra.append(SENTENCE["grid"])
    if "lines" in problems:
        extra.append(SENTENCE["lines"])
    if "scaled" in problems or "border" in problems:
        extra.append(SENTENCE["frame"])
    if "drawing" in problems or "moved" in problems:
        extra.append(SENTENCE["place"])
    if "tone" in problems:
        extra.append(SENTENCE["tone"])
    if "texture" in problems:
        extra.append(SENTENCE["texture"])
    return extra


def build_prompt(problems, note="", grid=True):
    """grid=False: the map has no ruler grid, so the prompt says not to draw one,
    and a 'grid' problem (from a measure made with the grid) adds nothing."""
    base = BASE_PROMPT if grid else NO_GRID_PROMPT
    if not grid:
        problems = [p for p in problems if p != "grid"]
    note = (note or "").strip()
    if note:
        return base + " " + note, []
    extra = additions(problems)
    if not extra:
        return base, extra
    return base + " " + " ".join(extra), extra


# ---------------------------------------------------------------- API

def image_bytes(key: str, variant: str) -> bytes:
    src = ROOT / f"{key}.png"
    if variant == "orig":
        return src.read_bytes()
    im = Image.open(src).convert("RGB")
    im = im.resize((SIZE, SIZE), Image.Resampling.LANCZOS)
    buf = BytesIO()
    im.save(buf, format="PNG", compress_level=6)
    return buf.getvalue()


def post_edit(api_key: str, raw: bytes, prompt: str, resolution, n, label: str):
    """POST one edit. Retries 429/5xx and network errors. 401/402/403 stop the run.
    400/422 are returned to the caller, which stops the run."""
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
            if exc.code == 402:
                reason = "out of Grok API credit (HTTP 402)"
                set_stop(reason)
                raise AuthError(reason) from exc
            if exc.code in (401, 403):
                set_stop(f"auth {exc.code} {err}")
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


def save_native(blob: bytes, dest: Path):
    """Save a returned picture as a 2048 RGB PNG, only if it is natively 2048.
    Smaller than 2048 on either side: NotNativeError, nothing saved.  Larger:
    shrunk with LANCZOS.  Enlarged inside the API: NotNativeError, file removed.
    Returns ([w, h] as returned, high_band_db)."""
    dest = Path(dest)
    assert_safe_write(dest)
    im = Image.open(BytesIO(blob))
    native = [im.size[0], im.size[1]]
    if native[0] < SIZE or native[1] < SIZE:
        raise NotNativeError(f"{native[0]}x{native[1]}", size=native)
    im = im.convert("RGB")
    if im.size != (SIZE, SIZE):
        im = im.resize((SIZE, SIZE), Image.Resampling.LANCZOS)
    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp = dest.with_name(f".{dest.name}.{os.getpid()}.part")
    im.save(tmp, format="PNG", compress_level=6)
    with Image.open(tmp) as check:
        if check.size != (SIZE, SIZE) or check.mode != "RGB":
            bad = f"{check.size} {check.mode}"
            tmp.unlink(missing_ok=True)
            raise RuntimeError(f"bad output {bad}")
    os.replace(tmp, dest)
    db = NV.high_band_db(dest)
    if not NV.is_native(db):
        dest.unlink(missing_ok=True)
        raise NotNativeError(f"enlarged: high band {db} dB", size=native, db=db)
    return native, db


def run_checker(game: Path, candidate: Path, regrid_out: Path | None = None):
    if NO_GRID:
        if regrid_out is not None:
            raise RuntimeError("no regrid on a map with no grid")
        cmd = [str(PY), "-I", str(CHECK), str(game), str(candidate), "--json", "--no-grid"]
    else:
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


def candidate_record(path: Path, variant: str, index: int, native, db, measure: dict):
    return {
        "file": str(path),
        "variant": variant,
        "i": index,
        "pass": bool(measure.get("pass")),
        "problems": list(measure.get("problems") or []),
        "score": measure.get("score"),
        "native": native,
        "high_band_db": db,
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


def make_stamp():
    now = datetime.now()
    return now.strftime("%Y%m%d-%H%M%S-") + f"{now.microsecond // 1000:03d}"


def canary(exc: NotNativeError):
    set_stop(
        f"API returned {exc.reason}, not native {SIZE}: stopping before spending more credit"
    )


def generate_variant(api_key, key, variant, prompt, n, stamp):
    cands, errors, refusals = [], [], []
    requests_done = 0
    index = 0
    game = ROOT / f"{key}.png"
    while requests_done < MAX_REQUESTS and not any(c["pass"] for c in cands):
        if stop.is_set():
            break
        requests_done += 1
        label = f"{key} {variant} req {requests_done}"
        log(f"request {label} res={RESOLUTION} n={n}")
        try:
            status, text = post_edit(
                api_key, image_bytes(key, variant), prompt, RESOLUTION, n, label,
            )
            if status in (400, 422):
                errors.append(f"req {requests_done} http {status} {text[:240]}")
                log(f"FAIL {label} http {status} {text[:180]}")
                set_stop(f"API rejected resolution {RESOLUTION!r} (http {status}): {text[:200]}")
                break
            blobs = blobs_from_response(status, text)
        except AuthError as exc:
            errors.append(f"req {requests_done} stopped: {exc}")
            set_stop(str(exc)[:200])
            break
        except Exception as exc:
            errors.append(f"req {requests_done} {exc}")
            log(f"FAIL {label} {exc}")
            continue
        passed = False
        refused = False
        for blob in blobs:
            index += 1
            dest = OUT / "candidates" / f"{key}-{stamp}_{variant}_{index}.png"
            try:
                native, db = save_native(blob, dest)
                measure = run_checker(game, dest)
                rec = candidate_record(dest, variant, index, native, db, measure)
            except NotNativeError as exc:
                refusals.append(f"candidate {index} {exc.reason}")
                errors.append(f"candidate {index} refused: {exc.reason}")
                log(f"REFUSED {label} candidate {index}: {exc.reason}")
                canary(exc)
                refused = True
                break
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
                f"native={native[0]}x{native[1]} db={db} geo={rec['geo_err']}"
            )
            if rec["pass"]:
                passed = True
        if refused or passed:
            break
    return cands, errors, refusals, requests_done


def generate_map(api_key, key, problems, note, n, variants, stamp):
    prompt, extra = build_prompt(problems, note, grid=not NO_GRID)
    by_variant = {}
    for variant in variants:
        cands, errors, refusals, requests = generate_variant(
            api_key, key, variant, prompt, n, stamp,
        )
        by_variant[variant] = {
            "candidates": cands, "errors": errors,
            "refusals": refusals, "requests": requests,
        }
    return {"key": key, "additions": extra, "note": note, "stamp": stamp, "by_variant": by_variant}


def maybe_regrid(key: str, chosen: dict):
    if chosen is None or chosen["pass"] or NO_GRID:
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
        if im.size != (SIZE, SIZE) or im.mode != "RGB":
            log(f"regrid {key} bad file {im.size} {im.mode}")
            return chosen, False
    rec = candidate_record(dest, chosen["variant"], chosen["i"], chosen["native"],
                           chosen.get("high_band_db"), measure)
    log(
        f"regrid {key} pass={rec['pass']} score={rec['score']} "
        f"problems={','.join(rec['problems']) or '-'}"
    )
    if rec["pass"]:
        return rec, True
    return chosen, False


def write_atomic(path: Path, data: bytes):
    assert_safe_write(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(f".{path.name}.{os.getpid()}.part")
    tmp.write_bytes(data)
    os.replace(tmp, path)


def publish(key: str, stamp: str, chosen: dict, attempts: int, notes):
    """Copy the chosen candidate to <out>/<key>-<stamp>.png, then write its sidecar."""
    stem = f"{key}-{stamp}"
    png = OUT / f"{stem}.png"
    src = Path(chosen["file"])
    with Image.open(src) as im:
        if im.size != (SIZE, SIZE) or im.mode != "RGB":
            raise RuntimeError(f"refusing to publish {im.size} {im.mode}")
    write_atomic(png, src.read_bytes())
    side = {
        "job_id": stem,
        "key": key,
        "status": "pass" if chosen["pass"] else "fail",
        "attempts": attempts,
        "native_size": f"{chosen['native'][0]}x{chosen['native'][1]}",
        "final_size": f"{SIZE}x{SIZE}",
        "high_band_db": chosen.get("high_band_db"),
        "source": "redo.py",
        "model": MODEL,
        "resolution": RESOLUTION,
        "notes": [str(n)[:200] for n in notes],
    }
    write_atomic(OUT / f"{stem}.json",
                 (json.dumps(side, ensure_ascii=False, indent=2) + "\n").encode("utf-8"))
    return png


def append_log(obj: dict):
    log_path = OUT / "redo_log.jsonl"
    assert_safe_write(log_path)
    log_path.parent.mkdir(parents=True, exist_ok=True)
    line = json.dumps(obj, ensure_ascii=False, separators=(",", ":")) + "\n"
    with log_path.open("a", encoding="utf-8") as fh:
        fh.write(line)
        fh.flush()
        os.fsync(fh.fileno())


def decide_and_log(result):
    key = result["key"]
    flat, errors, refusals, attempts = [], [], [], 0
    for variant in ("orig", "lanczos"):
        block = result["by_variant"].get(variant)
        if block:
            flat.extend(block["candidates"])
            errors.extend(f"{variant}: {e}" for e in block["errors"])
            refusals.extend(f"{variant}: {r}" for r in block["refusals"])
            attempts += block["requests"]
    chosen = pick_best(flat)
    chosen, regridded = maybe_regrid(key, chosen)
    published = None
    if chosen is not None:
        notes = list(chosen["problems"]) + refusals + [e for e in errors if e not in refusals]
        published = publish(key, result["stamp"], chosen, attempts, notes)
        log(
            f"published {key} {published.name} variant={chosen['variant']} "
            f"score={chosen['score']} pass={chosen['pass']} regrid={regridded}"
        )
    row = {
        "key": key,
        "variant": None if chosen is None else chosen["variant"],
        "prompt_additions": result["additions"],
        "note": result["note"],
        "resolution": RESOLUTION,
        "n": result.get("n"),
        "attempts": attempts,
        "native_sizes": [c["native"] for c in flat],
        "native_dbs": [c.get("high_band_db") for c in flat],
        "candidates": [
            {
                "file": c["file"],
                "variant": c["variant"],
                "i": c["i"],
                "pass": c["pass"],
                "problems": c["problems"],
                "score": c["score"],
                "native": c["native"],
                "high_band_db": c.get("high_band_db"),
                "geo_err": c.get("geo_err"),
                "grid": c.get("grid"),
            }
            for c in flat
        ],
        "chosen": None if chosen is None else chosen["file"],
        "published": None if published is None else str(published),
        "pass": None if chosen is None else chosen["pass"],
        "regridded": regridded,
        "new_score": None if chosen is None else chosen["score"],
        "refusals": refusals,
    }
    if NO_GRID:
        row["no_grid"] = True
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


def preflight(keys, out):
    if is_protected(out):
        raise SystemExit(f"--out must not be under G:\\test or R:\\: {out}")
    if not PY.exists():
        raise SystemExit(f"checker python missing: {PY}")
    if not CHECK.exists():
        raise SystemExit(f"checker missing: {CHECK}")
    absent = [key for key in keys if not (ROOT / f"{key}.png").exists()]
    if absent:
        raise SystemExit("originals missing: " + ", ".join(absent))


def parse_args(argv):
    import argparse
    ap = argparse.ArgumentParser(description="Redo flagged AI upscales at native 2048 only.")
    ap.add_argument("keys", nargs="*")
    ap.add_argument("--all", action="store_true", help="every queue entry with no published line in <out>/redo_log.jsonl")
    ap.add_argument("--queue", type=Path, default=DEFAULT_QUEUE, help="JSON list of {key, note, problems}, in priority order")
    ap.add_argument("--out", type=Path, default=DEFAULT_OUT, help="where results go (never under G:\\test)")
    ap.add_argument("--limit", type=int, default=0, help="only the first N of the remaining keys")
    ap.add_argument("--input", default="both", choices=("orig", "lanczos", "both"))
    ap.add_argument("--n", type=int, default=1, help="images per request (default 1)")
    ap.add_argument("--max-requests", type=int, default=MAX_REQUESTS)
    ap.add_argument("--workers", type=int, default=WORKERS)
    ap.add_argument("--no-grid", action="store_true",
                    help="the maps have no ruler grid (the sea route charts): ask for none, check with check.py --no-grid, never regrid")
    a = ap.parse_args(argv)
    if a.all and a.keys:
        raise SystemExit("pass keys or --all, not both")
    if not a.all and not a.keys:
        raise SystemExit("pass map keys, or --all")
    if a.no_grid and a.all:
        raise SystemExit("--no-grid takes the gridless maps' keys, not --all (the queue's maps have grids)")
    return a


def work(api_key, entry, n, variants):
    """One map, start to finish: generate, check, publish, log.
    A map left with no accepted image (stopped first, refused, or every request
    failed) is not logged, so --all tries it again next time."""
    if stop.is_set():
        return None
    key = entry["key"]
    result = generate_map(api_key, key, entry["problems"], entry["note"], n, variants, make_stamp())
    result["n"] = n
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
        return decide_and_log(result)


def main(argv):
    global MAX_REQUESTS, OUT, NO_GRID
    a = parse_args(argv)
    MAX_REQUESTS = a.max_requests
    NO_GRID = a.no_grid
    OUT = Path(a.out)
    if is_protected(OUT):
        raise SystemExit(f"--out must not be under G:\\test or R:\\: {OUT}")
    queue = load_queue(a.queue, required=a.all)
    entries = select_keys(a.keys, a.all, queue, OUT, a.limit)
    if a.all:
        log(f"all remaining {len(entries)} of queue {len(queue)} published {len(published_keys(OUT))}")
    if not entries:
        log("DONE nothing to do")
        return
    variants = ["orig", "lanczos"] if a.input == "both" else [a.input]
    preflight([e["key"] for e in entries], OUT)
    ensure_dir(OUT / "candidates")
    api_key = load_key()
    log(f"native 2048 only: resolution={RESOLUTION} n={a.n} max_requests={MAX_REQUESTS} out={OUT}")

    rows = []
    with ThreadPoolExecutor(max_workers=a.workers) as pool:
        futures = {}
        for i, entry in enumerate(entries):
            futures[pool.submit(work, api_key, entry, a.n, variants)] = entry["key"]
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
    passed = sum(1 for row in rows if row["pass"])
    left = len(entries) - len(rows)
    why = f" STOPPED: {stop_reason[0]}" if stop_reason else ""
    log(f"DONE maps={len(rows)} pass={passed} not_done={left}{why}")


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except AuthError as exc:
        log(f"FAILED auth {exc}")
        raise SystemExit(1)
    except Exception:
        traceback.print_exc()
        raise
