# Picking the upscale work back up: native 2048 only

Written Friday 2026-12-18, when the Grok Bot and the Grok API credit both ran
out until Saturday 2026-12-19. From here on, only **native 2048** upscales
count. A picture made smaller and enlarged to 2048 is a stopgap, even if it
was approved.

Run everything from the addon's folder (`UberMap/`) with the upscale venv:
`tools/upscale/.venv/Scripts/python -I tools/upscale/<script>.py`.
`G:\test` is read only: nothing may write, rename or delete anything there.
The one exception is `G:\test\not_warp_upscales`, the archive the user asked
for on 2026-12-19.

## Scope: warp sheets only (2026-12-19)

The tools now cover only the sheets in `lib/zonemaps.lua`, the ones a warp
lands on (`warps.py` reads it): 153 sheets, 155 game maps, 149 pictures.
`triage.py`, `native_queue.py`, `build_review.py` and `install.py` all take
`--every-map` to bring the rest back. A key outside the scope is refused by
`triage.py` without it.

The upscales of maps no warp lands on were archived to
`G:\test\not_warp_upscales`.

Three sheets carry Remapster's name, not the game's, so `G:\test` has no
original of that name:

- `191_0` (Dangruf Wadi) is the game's `191_1`; its upscale installs as `191_0`.
- `29_0` and `30_0` (the Riverne sites) are each drawn from two game maps
  (`29_1`, `29_2` and `30_1`, `30_2`) on one grid. Which of the two replaces
  the sheet is the user's call; `install.py` skips both until then.

## Where it stands (Saturday 2026-12-19)

Every one of the 149 warp pictures now has a native 2048 upscale. `redo.py`
redid 129 of them in four runs: 4_1 first, then batches of 40, 40 and 48. All
129 passed `check.py`. 126 passed on the first request and 3 on the second
(240_0, 26_2, 79_2). They all measure -13.1 to -8.7 dB on `native.py`. They
are in `~/MapUpscale/native_2k/`, and the queue is empty.

The review page sends all 129 back for review: the 46 turned down and the 83
approved at 2x. The old verdict and notes stay in each picture's history. The
20 that were native 2048 and approved before stay approved. Nothing is
installed yet.

Review, later the same day: of the 46 redos, 42 were approved and 4 turned
down. 115_0, 118_0 and 119_0 each have a marked spot that should be a square.
208_1's colour, weathering, texture and shading are too strong. Step 5 has
been run on that review. The verdicts are in
`build/review_progress_2026-12-19.json`, taken from Brave's storage, not from
the page's backup button. `rejected.json` records the 4.
`redo.py 115_0 118_0 119_0 208_1 --input lanczos` redid them: native 2048,
check.py PASS on the first request, -10.6 to -9.1 dB. Named keys are needed,
since `--all` skips a published key. The queue is empty again. The 83 approved
at 2x have no verdict on their native redo yet.

Second look at those 4 (verdicts in `build/review_progress_2026-12-19b.json`,
also from Brave): 119_0 approved. 115_0 and 118_0 still drew the red square
as a round dot. 208_1 drew each cave wall as two thin lines; the game draws
one. The review's own notes were too terse for Grok, so `redo.py --queue
build/native_queue_explained_2026-12-19*.json` added a sentence saying what
the game map shows. 208_1's walls came out single on the first try. The
squares came out 45 px and dark red. Claude turned those down in
`rejected.json` (the note says so) and asked for the measured size: 3-4 px on
the 512 map, coral red about (240, 80, 72). 115_0 then matched (17 px at
2048). 118_0 is still 34 px, about twice the game's; that's for the user to
judge.

Third look (verdicts in `build/review_progress_2026-12-19c.json`): of the 83,
81 were approved and 79_4 turned down ("lines are not crisp"). Its mountains
were broken hairlines; it was redone with a note saying so, and the strokes
came out clean. 115_0 and 118_0 went back to their first native redo with the
round marker, `143919-238` and `143940-894`, which the user approved in chat.
`picked.json` holds that choice. Triage shows a picked file even if it was
turned down, and the page takes the pick's verdict as given (once, so a later
change on the page stands). 117_0 lost its approval in that session (perhaps
a click on Approve, which clears an approval); it's to judge again.

Fourth look (`build/review_progress_2026-12-19d.json`): 79_4, 208_1 and 117_0
approved. **All 149 warp pictures are approved**, each on the upscale the page
shows. `build/approved_2026-12-19.txt` lists them in the page's feedback
format. `install.py --feedback build/approved_2026-12-19.txt --dry-run` would
install 145 pictures to 151 files and skip the Riverne maps 29_1, 29_2, 30_1
and 30_2, since each site's sheet is drawn from two of them.

**Installed (2026-12-19):** the user picked 29_1 for Riverne Site B01 (`29_0`)
and 30_1 for Site A01 (`30_0`); `warps.PICKED` records it. `install.py
--feedback build/approved_2026-12-19.txt` wrote all 153 warp sheets from 147
upscales (6 pictures fill two sheets each): 106 replaced Remapster's art, 47
the game's 512 px maps. `installed.json` and `assets/zones/NOTICE.md` list
them. The game's Riverne maps share Remapster's layout, so each site's Home
Point needed no move. They lack Remapster's route lines and exit labels.

**Torn edge (2026-12-19):** that install shipped every sheet opaque. The game
paints its parchment's torn edge (and its city maps' one-pixel frame) black
where the texture is see-through, and the upscales kept the black. Remapster's
art had it as alpha. `install.edge_alpha` now makes black that joins the
sheet's border see-through, with a 3 px soft rim. Dark ink inside the paper
is left alone. The 153 sheets were reinstalled with `--force` from the same
sources. Transparency is 0 to 2.7% of a sheet, median 1.9%; Nashmau (53_0)
has no torn edge and stays fully opaque.

The numbers below are from before the pivot and count every map.

## Where it stopped on 2026-12-18

- **Review:** every picture was reviewed once. 433 were approved and 154 were
  turned down. `rejected.json` lists the turned-down pictures with the
  reviewer's notes and marks. Verdicts live in the browser (Brave's
  localStorage for the `file://` page). A copy from today is
  `build/review_progress_2026-12-18.json`.
- **Native 2048 so far:** 69 of the 433 upscaled pictures. The other 364 were
  enlarged from smaller images. That includes every first Grok upscale and
  every Grok Bot result.
- **Grok Bot round 4 (the 154 turned-down pictures):** stopped after 52 sends.
  46 came back, 4 passing and 42 failing the bot's own checks. All 46 were
  made at 1024 and enlarged, so triage holds them back and the page doesn't
  show them. 6 never came back (72_3, 72_6, 72_8, 72_9, 72_10, 72_11). If
  they turn up later they'll be held back too. Don't resend them. The other
  102 were never sent. The log is in `build/bot_round4/`.
- **Look at 133_13, 138_4 and 175_3 first.** They were approved on an
  enlarged upscale. Triage now picks a native 2048 one of the same picture,
  from a copy, which passes the checks. An approval given before the page
  recorded which upscale it was for can't tell the difference, so the page
  may still show these as approved.

## Why it happened, and what now stops it

The bot was asked for 2048. Its request only carries a final size
(`target_size: 2048`). Its image tool makes 1024 px JPEGs, so it enlarged
them to 2048 with Lanczos. It reported `native_size: 1024x1024` in every
result, but nothing acted on that. `redo.py` had the same hole: anything
smaller than 2048 that the API returned was quietly enlarged, and its probe
would fall back to 1.5k and then 1k.

A prompt is only a request, so the checks are now in code, on the pixels:

| Where | What it does |
|---|---|
| `native.py` | Measures fine detail: power at 0.30-0.45 cycles/px against 0.15-0.22, in dB. Native 2048 measured -8.8 to -11.6; enlarged measured -21 to -26. The threshold is -16. It doesn't rely on any report. |
| `redo.py` | Refuses any image under 2048; never enlarges; refuses an image the API enlarged itself. The first refusal stops the run. HTTP 402 (no credit) stops it. No fallback resolution. Writes only to `~/MapUpscale/native_2k`. `--no-grid` (with keys, not `--all`) is for the gridless sea charts: its prompt says not to draw a grid, and `check.py --no-grid` fails a drawn one as `lines`. It redid 46_0, 58_0 and 59_0 on 2026-12-22. |
| `bot_drive.mjs` | Sends one job first. Sends more only once that result is native 2048, by both the bot's `native_size` and `native.py`. Any later enlarged result stops new sends. Every note asks for native 2048, or an error, never an enlargement. |
| `triage.py` | Measures every upscale. An enlarged redo of a turned-down picture is held back. Among upscales that pass, a native one wins. |
| Review page | Badge "native 2K"; filters "Native 2K" and "Enlarged: needs a native 2K redo"; a Resolution row with the dB figure. |
| `native_queue.py` | Lists every picture without a native 2048 upscale, in the order to redo them. |

## Saturday, step by step

1. **Rebuild the queue.** `build/` is not in git, so do this on any machine:

       tools/upscale/.venv/Scripts/python -I tools/upscale/triage.py
       tools/upscale/.venv/Scripts/python -I tools/upscale/native_queue.py

   On 2026-12-19, scoped to the warp sheets, the queue had 129 pictures:
   first the 46 turned down, with the review's notes, then the 83 enlarged
   ones. Within each group, pictures failing the checks come first. (Across
   every map it was 518 on 2026-12-18.)

2. **Try one map** to confirm the credit is back and the output is native:

       tools/upscale/.venv/Scripts/python -I tools/upscale/redo.py --all --input lanczos --limit 1

   You want a `published 4_1 ...` line and `native=2048x2048 db=` around -10.
   `STOPPED: out of Grok API credit (HTTP 402)` means the credit isn't back
   yet. `STOPPED: API returned ..., not native 2048` means the API stopped
   giving 2K: don't continue. `STOPPED: auth 403 ... bad-credentials` means
   the Grok CLI's saved login (`~/.grok/auth.json`, which redo.py borrows)
   has gone stale. Running the CLI renews it, for example
   `~/.claude/bin/grok-bridge check`. Then try again; a 403 spends no credit.

   Done on 2026-12-19: 4_1 came back native on the first request (-10.11 dB,
   check.py PASS, texture 0.91), after one 403 that the CLI's renewal fixed.

3. **Run batches.** Each run picks up where the last stopped (from
   `~/MapUpscale/native_2k/redo_log.jsonl`) and stops itself when the credit
   runs out:

       tools/upscale/.venv/Scripts/python -I tools/upscale/redo.py --all --input lanczos --limit 40

   Each map makes up to `--max-requests` requests (default 3), stopping at the
   first that passes check.py. `--max-requests 1` covers more maps per credit.
   A map that got no image is not logged, so the next run tries it again. A
   published map is not retried by `--all`; to retry one, name its key.

4. **Review.** After a batch, run `triage.py`, then `build_review.py`, then
   open `build/review/index.html`.
   - "Redone after you turned it down" lists the native redos of the 154.
   - "Native 2K" lists every native picture.
   - An approved picture whose native redo passes the checks comes back to
     review, with the old verdict kept in its history.

5. **After a review session.** Click "Back up progress", then:

       tools/upscale/.venv/Scripts/python -I tools/upscale/rejects.py <backup.json>
       tools/upscale/.venv/Scripts/python -I tools/upscale/triage.py
       tools/upscale/.venv/Scripts/python -I tools/upscale/native_queue.py

   and go back to step 3.

6. **Install** approved pictures when you want them in the addon. Save the
   page's feedback to a file and run `install.py --feedback FILE`, or name
   the keys; its docstring has the details. It installs what triage picks
   now, so review the reopened pictures first. It still installs approved
   enlarged stopgaps; the page's "Enlarged" filter shows which those are.

## Using the Grok Bot again

Only once it can make native 2048. So far its image tool has made 1024 for
every job. Change the bot's Cursor automation first. Have it generate with
`grok-imagine-image-2.0` at `resolution: "2k"` (or anything that is natively
2048 or larger). Have it return `status: "error"` with `native_too_small`
instead of enlarging. Then:

    node tools/upscale/bot_drive.mjs tools/upscale/build/native_queue.json tools/upscale/build/bot_native/log.jsonl

It sends one job and waits for it before sending more. The bot's rules still
apply: one map per request, several in flight, never resend a job that timed
out (tell the user instead), and don't rebuild its MCP server (if it's
missing, check `claude mcp list`).

Use one route at a time. `redo.py` and the bot each skip only the keys in
their own log, so running both at once would redo the same pictures. Run
`triage.py` and `native_queue.py` before you switch, so the queue drops what
is native now.

## Where things are

| What | Where |
|---|---|
| Game maps, read only | `G:\test\<key>.png` |
| First upscales and the earlier native 2K redos, read only | `G:\test\ai_2048\` |
| redo.py's native 2K results, candidates and log | `~/MapUpscale/native_2k/` |
| Grok Bot results | `~/MapUpscale/results/` |
| Turned-down upscales (tracked) | `tools/upscale/rejected.json` |
| Triage, queue, review page, round logs (not tracked) | `tools/upscale/build/` |
