// UberMap - send upscale jobs to the Map Upscale Grok Bot through its own MCP
// server (stdio), native 2048 only, and log each submit and result.
//
//   node tools/upscale/bot_drive.mjs QUEUE.json LOG.jsonl [--window 6] [--min-native 2048]
//
// QUEUE.json: native_queue.py's queue, or rejects.py's redo_jobs.json; each
// entry needs a key, and may give a source (default G:/test/<key>.png) and a note.
//
// The bot's rules: one map per request; several in flight, then wait on each;
// a job that times out is never resent (it is logged as timed_out).  Resumable:
// a key already in LOG.jsonl is not sent again, and jobs still in flight from an
// earlier run are waited on.
//
// Native 2048 only.  Each note starts by asking for a native 2048 picture and
// for an error, not an enlargement, when the bot's image tool can't make one.
// That's a request; the check is here:
//   - Canary: one job goes first, alone.  More are sent only once its result
//     is native 2048: the bot's native_size, and native.py's test of the pixels.
//   - Any later result that isn't native stops new sends (jobs in flight are
//     still waited on and logged).
// On 2026-12-18 the bot's image tool made 1024 px and the bot enlarged it to
// 2048, for a whole batch, while asked for 2048: this is what the canary is for.
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { execFileSync } from "node:child_process";
import { fileURLToPath, pathToFileURL } from "node:url";

const HERE = path.dirname(fileURLToPath(import.meta.url));
const MAPUP = process.env.MAPUPSCALE_DIR || path.join(os.homedir(), "MapUpscale");
const SERVER = path.join(MAPUP, "mcp-server", "server.mjs");
const SDK = pathToFileURL(path.join(MAPUP, "mcp-server", "node_modules", "@modelcontextprotocol", "sdk", "dist", "esm", "client")).href + "/";
const PY = path.join(HERE, ".venv", "Scripts", "python.exe");
const NATIVE_PY = path.join(HERE, "native.py");
const NATIVE_ASK =
  "Generate this map natively at 2048 by 2048 pixels or larger. If your image tool cannot produce " +
  "2048 natively, do not enlarge a smaller image: return status error with the reason native_too_small.";

const args = process.argv.slice(2);
const opt = (name, dflt) => { const i = args.indexOf(name); if (i < 0) return dflt; const v = args[i + 1]; args.splice(i, 2); return v; };
const WINDOW = +opt("--window", 6);
const MIN_NATIVE = +opt("--min-native", 2048);
const [queueFile, logFile] = args;
if (!queueFile || !logFile) { console.error("usage: node bot_drive.mjs QUEUE.json LOG.jsonl [--window 6] [--min-native 2048]"); process.exit(2); }
if (!fs.existsSync(SERVER)) { console.error(`no Map Upscale server at ${SERVER}: check \`claude mcp list\` and tell the user (don't rebuild it)`); process.exit(2); }

const POLL_MS = 20000, TIMEOUT_MS = 40 * 60000, GAP_MS = 4000;
const jobs = JSON.parse(fs.readFileSync(queueFile, "utf8")).map((j) => ({
  key: j.key, source: j.source || `G:\\test\\${j.key}.png`, note: [NATIVE_ASK, j.note || ""].join(" ").trim(),
}));
const seen = new Map();          // key -> last log record
if (fs.existsSync(logFile))
  for (const l of fs.readFileSync(logFile, "utf8").split(/\r?\n/).filter(Boolean)) { const r = JSON.parse(l); seen.set(r.key, r); }
const log = (r) => { r.at = new Date().toISOString(); fs.appendFileSync(logFile, JSON.stringify(r) + "\n"); seen.set(r.key, r); };
const say = (...a) => console.log(new Date().toTimeString().slice(0, 8), ...a);
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

// Native 2048?  The bot's own report first, then the pixels (native.py).
function nativeCheck(r) {
  const m = /^(\d+)x(\d+)$/.exec(String(r.native_size || ""));
  if (r.status === "error" && /native_too_small/i.test(JSON.stringify(r.notes || r.error || ""))) return { ok: false, why: "the bot says native_too_small" };
  if (m && (+m[1] < MIN_NATIVE || +m[2] < MIN_NATIVE)) return { ok: false, why: `the bot made ${m[0]}` };
  const png = r.result_png_path;
  if (!png || !fs.existsSync(png)) return { ok: r.status === "error" ? null : false, why: "no picture to test" };
  try {
    const out = execFileSync(PY, ["-I", NATIVE_PY, "--json", png], { encoding: "utf8" });
    const t = JSON.parse(out.trim().split(/\r?\n/).pop());
    return { ok: t.native, why: `${t.native ? "native" : "enlarged"}: fine detail ${t.high_band_db} dB`, db: t.high_band_db };
  } catch (e) {
    const out = String(e.stdout || "");     // native.py exits 1 for an enlarged picture
    try { const t = JSON.parse(out.trim().split(/\r?\n/).pop()); return { ok: t.native, why: `enlarged: fine detail ${t.high_band_db} dB`, db: t.high_band_db }; }
    catch { return { ok: false, why: `native.py failed: ${String(e.message).slice(0, 120)}` }; }
  }
}

const { Client } = await import(SDK + "index.js");
const { StdioClientTransport } = await import(SDK + "stdio.js");
const client = new Client({ name: "ubermap-bot-drive", version: "2.0.0" });
await client.connect(new StdioClientTransport({ command: "node", args: [SERVER], stderr: "ignore" }));
const call = async (name, a) => {
  const r = await client.callTool({ name, arguments: a });
  const t = (r.content || []).map((c) => c.text || "").join("");
  let j; try { j = JSON.parse(t); } catch { j = { raw: t }; }
  return { err: !!r.isError, j };
};

const flight = new Map();        // job_id -> {key, t0}: in flight, maybe from an earlier run
for (const [key, r] of seen) if (r.ev === "submitted") flight.set(r.job_id, { key, t0: Date.parse(r.at) });
let proven = [...seen.values()].some((r) => r.ev === "result" && r.native_ok === true);   // the canary passed before
const todo = jobs.filter((j) => !seen.has(j.key));
say(`${jobs.length} jobs, ${todo.length} to send, ${flight.size} in flight, window ${WINDOW}, ` +
    (proven ? "native output already shown" : "canary first: one job until a native 2048 result"));

let errs = 0, stop = "";
while ((todo.length && !stop) || flight.size) {
  const room = proven ? WINDOW : 1;
  while (!stop && todo.length && flight.size < room) {
    const j = todo.shift();
    const { err, j: res } = await call("request_map_upscale", { source_path: j.source, note: j.note });
    if (err || !res.job_id || res.error) {
      errs++; log({ key: j.key, ev: "send_error", error: res.error || res.raw, job_id: res.job_id });
      say("send error", j.key, res.error || res.raw);
      if (errs >= 3) stop = "3 send errors in a row";
    } else {
      errs = 0; flight.set(res.job_id, { key: j.key, t0: Date.now() });
      log({ key: j.key, ev: "submitted", job_id: res.job_id });
      say("sent", j.key, res.job_id);
    }
    await sleep(GAP_MS);
  }
  await sleep(POLL_MS);
  for (const [id, f] of [...flight]) {
    const { j: r } = await call("get_map_upscale_result", { job_id: id });
    if (r.status && r.status !== "pending") {
      flight.delete(id);
      const nc = nativeCheck(r);
      log({ key: f.key, ev: "result", job_id: id, status: r.status, attempts: r.attempts, native_size: r.native_size,
            final_size: r.final_size, png: r.result_png_path, png_exists: r.png_exists, notes: r.notes,
            native_ok: nc.ok, native_why: nc.why, high_band_db: nc.db });
      say("result", f.key, r.status, nc.why, `${Math.round((Date.now() - f.t0) / 60000)} min`, `${flight.size} in flight, ${todo.length} to send`);
      if (nc.ok === true) proven = true;
      else if (nc.ok === false && !stop) { stop = `${f.key} is not native 2048 (${nc.why})`; say(`STOP: ${stop}; no more jobs sent`); }
    } else if (Date.now() - f.t0 > TIMEOUT_MS) {
      flight.delete(id);
      log({ key: f.key, ev: "timed_out", job_id: id, png_exists: !!r.png_exists });
      say("TIMED OUT (not resent: tell the user)", f.key, id);
    }
  }
}
const recs = [...seen.values()];
const n = (ev, s) => recs.filter((r) => r.ev === ev && (!s || r.status === s)).length;
say(`done: ${n("result", "pass")} pass, ${n("result", "fail")} fail, ${n("result", "error")} error, ` +
    `${recs.filter((r) => r.native_ok === false).length} not native, ${n("timed_out")} timed out, ${n("send_error")} not sent` +
    (stop ? `; stopped: ${stop}` : ""));
await client.close();
process.exit(stop ? 1 : 0);
