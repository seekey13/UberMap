#!/usr/bin/env node
// Places UberMap's Survival Guide markers where each guide's warp sets you down, by taking every one of the warps in a
// live game through VanaCore's MCP server. Node 18 or later, nothing to install.
//
//   node tools/guides.mjs [--port 47800] [--dry] [--only "Norg,Kazham"] [--from Kazham]
//
// Stand at a Survival Guide first, on a GM character (level 1 or more) that has registered them all and carries the
// fees (1,000 gil a warp). The game needs VanaCore's MCP on ([mcp] enabled=1 in vanacore.ini, or /vana > Client > AI
// MCP) and Uberwarp loaded. Each warp lands beside that zone's guide, so the run hops guide to guide and ends in the
// zone it began in. At each landing tools/guides.lua reads where the server put the player, carries it onto the game's
// own map, and writes it to the guide's rows in lib/warps.lua as xy (and map, where a zone map has several sheets for
// the zone).
//
// A warp the server doesn't allow sends the player to Lower Jeuno instead, where there is no guide to go on from. That
// destination is reported as refused, and !pos puts the player back where the warp started, beside the last guide.
//
//   --dry           measure every landing, write nothing
//   --only a,b      only these destinations, by their /uw alias
//   --from name     start at this destination, after a run that stopped
//   --skip a,b      leave these destinations out: one whose zone never loads stops the run
//   --vanacore dir  VanaCore's folder, if this checkout isn't inside it (default: three folders up)
//
// Exits 1 if any destination failed (a refusal isn't a failure). The results also go to tools/guides.report.json,
// where a later run replaces only the destinations it took.

import { existsSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const fwd = (p) => p.replace(/\\/g, '/');

const opt = { port: 47800, dry: false, only: null, from: null, skip: null, vanacore: resolve(ROOT, '../../..') };
const argv = process.argv.slice(2);
for (let i = 0; i < argv.length; i++) {
  const a = argv[i];
  if (a === '--dry') opt.dry = true;
  else if (a === '--port') opt.port = Number(argv[++i]);
  else if (a === '--only') opt.only = argv[++i].split(',').map((s) => s.trim()).filter(Boolean);
  else if (a === '--from') opt.from = argv[++i];
  else if (a === '--skip') opt.skip = argv[++i].split(',').map((s) => s.trim()).filter(Boolean);
  else if (a === '--vanacore') opt.vanacore = resolve(argv[++i]);
  else {
    console.error(`unknown argument: ${a}`);
    process.exit(2);
  }
}
if (!Number.isInteger(opt.port) || opt.port < 1 || opt.port > 65535) {
  console.error(`not a port: ${opt.port}`);
  process.exit(2);
}

const FEE = 1000;         // gil a warp: survival_guide.lua's teleportCostGil
const WARP_WAIT = 120;    // seconds for a warp to land. A talk the server is still holding open from before is closed by
                          // Uberwarp after about a minute of re-asking, so a minute isn't enough.
const SETTLE_WAIT = 30;   // seconds for the zone to finish loading and the guide to spawn
const PAUSE = 2;          // seconds between a landing and the next warp, for Uberwarp to finish its task list
const MAX_FAILS = 3;      // failures in a row that end the run
const REFUSED_ZONE = 245; // Lower Jeuno: where the server sends a warp it doesn't allow

// --- The MCP ---------------------------------------------------------------------------------------------------------

const url = `http://127.0.0.1:${opt.port}/mcp`;
let session = null;
let nextId = 1;

async function post(body) {
  const headers = { 'Content-Type': 'application/json', Accept: 'application/json, text/event-stream', Connection: 'close' };
  if (session) headers['Mcp-Session-Id'] = session;
  const res = await fetch(url, { method: 'POST', headers, body: JSON.stringify(body) });
  session = res.headers.get('mcp-session-id') || session;
  const text = await res.text();
  if (!res.ok) throw new Error(`the MCP answered HTTP ${res.status}: ${text.slice(0, 200)}`);
  if (!text) return null;
  if ((res.headers.get('content-type') || '').includes('text/event-stream')) {
    let last = null;
    for (const line of text.split('\n')) if (line.startsWith('data:')) last = JSON.parse(line.slice(5));
    return last;
  }
  return JSON.parse(text);
}

async function tool(name, args) {
  const out = await post({ jsonrpc: '2.0', id: nextId++, method: 'tools/call', params: { name, arguments: args } });
  if (out?.error) throw new Error(`${name}: ${out.error.message}`);
  const text = (out?.result?.content || []).map((c) => c.text || '').join('\n');
  if (out?.result?.isError) throw new Error(`${name}: ${text}`);
  return text;
}

async function connect() {
  try {
    await post({ jsonrpc: '2.0', id: nextId++, method: 'initialize', params: {
      protocolVersion: '2025-03-26', capabilities: {}, clientInfo: { name: 'ubermap-guides', version: '1.0' } } });
  } catch (e) {
    throw new Error(`no VanaCore MCP at ${url} (${e.cause?.code || e.message}): is the game up with the MCP on?`);
  }
  await post({ jsonrpc: '2.0', method: 'notifications/initialized' });
  await tool('hello', { name: 'UberMap guide placement' });
}

// Lua in the MCP's own state, where tools/guides.lua is kept as UberMapGuides; what it prints between @@ marks comes
// back as JSON. An empty Lua table comes back as {} rather than [].
async function lua(code) {
  const text = await tool('lua', { code: `local G = UberMapGuides ${code}` });
  const m = text.match(/@@([\s\S]*)@@/);
  if (!m) throw new Error(`the game answered:\n${text}`);
  return JSON.parse(m[1]);
}
const ret = (expr) => `print('@@' .. vana.json.encode(${expr}, true) .. '@@') return true`;
const list = (v) => (Array.isArray(v) ? v : Object.values(v || {}));
const sleep = (s) => new Promise((r) => setTimeout(r, s * 1000));
const now = () => Date.now() / 1000;

// --- The run ---------------------------------------------------------------------------------------------------------

const pad = (s, n) => String(s).padEnd(n);
const f4 = (n) => (n == null || n < 0 ? '  -   ' : n.toFixed(4));

// Polls until 'done' says yes, or 'seconds' run out: the last state either way, with ok.
async function until(seconds, done) {
  const end = now() + seconds;
  let st;
  for (;;) {
    st = await lua(ret('G.state()'));
    if (done(st)) return { ok: true, st };
    if (now() > end) return { ok: false, st };
    await sleep(1);
  }
}

// Puts the player back where a warp started, beside a guide, with the GM's !pos. The server's order is x, the height,
// then the map plane's other axis, where the client's is x, y on the plane and z the height.
async function back(from) {
  await tool('run_command', {
    command: `!pos ${from.x.toFixed(3)} ${from.z.toFixed(3)} ${from.y.toFixed(3)} ${from.zone}`, wait_ms: 300 });
  const home = await until(SETTLE_WAIT + WARP_WAIT,
    (st) => st.zone === from.zone && !st.loading && st.guide >= 0 && st.guide <= 6);
  if (!home.ok) throw new Error(`!pos didn't put the player back beside the guide in zone ${from.zone}: ` +
    'is the character a GM?');
}

// One warp: send it, wait for the landing, let the zone settle, measure, write.
async function warp(d) {
  const t0 = now();
  const from = await lua(ret('G.state()'));
  await tool('run_command', { command: `/uw sg ${d.alias}`, wait_ms: 300 });
  // Any zone but the one left: the warp's own, or wherever the server sent the player instead.
  const landed = await until(WARP_WAIT, (st) => st.zone >= 0 && st.zone !== from.zone && !st.loading);
  if (!landed.ok) {
    // Uberwarp would go on re-asking the guide, and its next task would queue behind this one.
    await tool('run_command', { command: '/uw stop', wait_ms: 300 });
    // In no zone at all, the client is stuck mid-load, and nothing after this can go anywhere.
    if (landed.st.zone < 0) return { alias: d.alias, stuck: true, fail: `the zone never loaded in ${WARP_WAIT} s` };
    return { alias: d.alias, fail: `no landing in ${WARP_WAIT} s (still in zone ${landed.st.zone})` };
  }
  if (landed.st.zone !== d.zid) {
    const zone = landed.st.zone;
    await back(from);
    if (zone === REFUSED_ZONE) {
      return { alias: d.alias, refused: true, note: 'the server sent the player to Lower Jeuno: it does not allow this warp' };
    }
    return { alias: d.alias, fail: `landed in zone ${zone}, not ${d.zid}` };
  }
  // The guide spawns a moment after the zone, and the position holds still once the client has placed the player.
  let last = landed.st;
  const settled = await until(SETTLE_WAIT, (st) => {
    const still = st.zone === d.zid && !st.loading && st.guide >= 0 && st.x === last.x && st.y === last.y;
    last = st;
    return still;
  });
  const r = await lua(ret(`G.measure(${d.i})`));
  r.seconds = Math.round((now() - t0) * 10) / 10;
  if (!settled.ok && !r.fail) r.fail = `the zone didn't settle in ${SETTLE_WAIT} s`;
  if (!r.fail && !opt.dry) r.written = await lua(ret(`G.save(${d.i})`));
  return r;
}

function line(n, total, d, r) {
  const head = `${String(n).padStart(3)}/${total}  ${pad(d.alias, 28)}`;
  if (r.fail) return `${head}FAIL  ${r.fail}`;
  if (r.refused) return `${head}refused: ${r.note}`;
  const rows = list(r.rows);
  const moved = Math.max(...rows.map((w) => w.moved));
  let s = `${head}${pad(r.grid, 8)} u ${f4(r.u)} v ${f4(r.v)}  map ${pad(r.floor, 3)} moved ${f4(moved)}` +
    `  guide ${r.guide.toFixed(1)}y  ${r.seconds}s`;
  for (const w of rows) {
    if (!w.pos_ok) s += `\n${' '.repeat(39)}! ${w.key}: the data says ${w.pos}, the game ${r.grid}`;
    if (!w.write) s += `\n${' '.repeat(39)}! ${w.key}: not written: ${w.note}`;
  }
  return s;
}

async function main() {
  await connect();
  const paths = {
    root: fwd(ROOT),
    mapdata: fwd(resolve(opt.vanacore, 'addons/vanacore/vanamaps/mapdata.lua')),
    xml: fwd(resolve(opt.vanacore, 'resources/ashitahelper/uberwarp/survivalguide.xml')),
  };
  const lit = (s) => JSON.stringify(s); // ASCII paths: a JSON string is a Lua one
  const init = await lua(`UberMapGuides = dofile(${lit(paths.root + '/tools/guides.lua')}) G = UberMapGuides ` +
    ret(`G.init({ root = ${lit(paths.root)}, mapdata = ${lit(paths.mapdata)}, xml = ${lit(paths.xml)} })`));

  let todo = list(init.list);
  const unknown = todo.filter((d) => d.zid < 0);
  todo = todo.filter((d) => d.zid >= 0);
  if (opt.only) {
    const want = new Set(opt.only.map((s) => s.toLowerCase()));
    todo = todo.filter((d) => want.has(d.alias.toLowerCase()));
  }
  if (opt.from) {
    const at = todo.findIndex((d) => d.alias.toLowerCase() === opt.from.toLowerCase());
    if (at < 0) throw new Error(`no destination named ${opt.from}`);
    todo = todo.slice(at);
  }
  if (opt.skip) {
    const skip = new Set(opt.skip.map((s) => s.toLowerCase()));
    todo = todo.filter((d) => !skip.has(d.alias.toLowerCase()));
  }
  // The server sends nobody to a guide they have never talked to, and says nothing: the warp just doesn't happen.
  const unregistered = todo.filter((d) => d.registered === false);
  todo = todo.filter((d) => d.registered !== false);

  console.log(`${todo.length} Survival Guides to warp to${opt.dry ? ', measuring only' : ''}; in zone ${init.zone}, ` +
    `${init.guide < 0 ? 'no guide in sight' : `the guide ${init.guide.toFixed(1)} yalms off`}, ${init.gil} gil`);
  for (const d of unknown) console.log(`  skipped ${d.alias}: Uberwarp has no guide by that name`);
  for (const d of unregistered) console.log(`  skipped ${d.alias}: not registered on this character; talk to its guide once`);
  if (init.guide < 0 || init.guide > 6) throw new Error('stand at a Survival Guide first: every warp starts from one');
  if (init.gil < FEE * todo.length) throw new Error(`${todo.length} warps take ${FEE * todo.length} gil`);

  // The last report's other destinations are kept, so a run resumed with --from adds to it.
  const file = resolve(ROOT, 'tools/guides.report.json');
  const kept = existsSync(file) ? JSON.parse(readFileSync(file, 'utf8')).results || [] : [];
  const taking = new Set(todo.map((d) => d.alias));
  const results = [];
  const report = () => writeFileSync(file, JSON.stringify({ when: new Date().toISOString(), dry: opt.dry,
    results: [...kept.filter((r) => !taking.has(r.alias)), ...results] }, null, 2) + '\n');
  let fails = 0;
  for (const [n, d] of todo.entries()) {
    const st = await lua(ret('G.state()'));
    let r;
    if (st.zone === d.zid) {
      r = { alias: d.alias, fail: 'already in its zone: the server sends nobody to the zone they stand in' };
    } else {
      r = await warp(d);
    }
    results.push(r);
    report();
    console.log(line(n + 1, todo.length, d, r));
    fails = r.fail ? fails + 1 : 0;
    if (r.stuck) {
      console.log(`stopping: the game is stuck loading. Once it's back at a guide, go on with --from <the next one> --skip "${d.alias}"`);
      break;
    }
    if (fails >= MAX_FAILS) {
      console.log(`stopping: ${MAX_FAILS} failures in a row`);
      break;
    }
    // Every warp starts from a guide; landing out of its reach ends the round here.
    if (!r.fail && !r.refused && (r.guide < 0 || r.guide > 6)) {
      console.log(`stopping: landed ${r.guide.toFixed(1)} yalms from the guide, out of its reach`);
      break;
    }
    await sleep(PAUSE);
  }

  const ok = results.filter((r) => !r.fail && !r.refused);
  const refused = results.filter((r) => r.refused).map((r) => r.alias);
  const written = ok.reduce((s, r) => s + (r.written || 0), 0);
  const odd = ok.flatMap((r) => list(r.rows).filter((w) => !w.pos_ok).map((w) => `${w.key} ${w.pos} -> ${r.grid}`));
  console.log(`\n${ok.length} of ${results.length} landed; ${opt.dry ? 'nothing written (--dry)' : `${written} rows written to lib/warps.lua`}`);
  if (refused.length) console.log(`refused by the server: ${refused.join(', ')}`);
  if (odd.length) console.log(`grid references the game disagrees with: ${odd.join(', ')}`);
  if (!opt.dry && written) console.log('/addon reload ubermap to see them');
  process.exit(results.some((r) => r.fail) ? 1 : 0);
}

main().catch((e) => {
  console.error(e.message);
  process.exit(2);
});
