#!/usr/bin/env node
// Places UberMap's Home Point markers on the crystals themselves, by standing a GM character on every home point of a
// live game through VanaCore's MCP server. Node 18 or later, nothing to install.
//
//   node tools/homepoints.mjs [--port 47800] [--dry] [--only "Norg,Kazham"] [--from Kazham] [--skip a,b] [--stay]
//
// Log in a GM character (level 1 or more: the run moves it with !pos) anywhere, with VanaCore's MCP on ([mcp]
// enabled=1 in vanacore.ini, or /vana > Client > AI MCP). It needs no gil and no home points registered, and Uberwarp
// needn't be loaded: only its homepoint.xml is read, for where each crystal stands. Zone by zone the run puts the
// player on each crystal in turn, and tools/homepoints.lua reads the 'Home Point #N' NPCs the client then holds,
// carries each one's position onto the game's own map and writes it to that number's rows in lib/warps.lua as xy
// (and map, where a zone map has several sheets for the zone). It starts in the zone the player stands in and ends
// by putting them back where they began.
//
//   --dry           measure every crystal, write nothing
//   --only a,b      only these zones, by the name lib/warps.lua's rows give them
//   --from name     start at this zone, after a run that stopped
//   --skip a,b      leave these zones out: one that never loads stops the run
//   --stay          leave the player at the last crystal rather than putting them back
//   --vanacore dir  VanaCore's folder, if this checkout isn't inside it (default: three folders up)
//
// Exits 1 if any row's crystal wasn't found or couldn't be measured. The results also go to
// tools/homepoints.report.json, where a later run replaces only the zones it visited.

import { existsSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { list, mcp, now, ret, sleep } from './mcp.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const fwd = (p) => p.replace(/\\/g, '/');

const opt = { port: 47800, dry: false, only: null, from: null, skip: null, stay: false, vanacore: resolve(ROOT, '../../..') };
const argv = process.argv.slice(2);
const names = (s) => s.split(',').map((x) => x.trim()).filter(Boolean);
for (let i = 0; i < argv.length; i++) {
  const a = argv[i];
  if (a === '--dry') opt.dry = true;
  else if (a === '--stay') opt.stay = true;
  else if (a === '--port') opt.port = Number(argv[++i]);
  else if (a === '--only') opt.only = names(argv[++i]);
  else if (a === '--from') opt.from = argv[++i];
  else if (a === '--skip') opt.skip = names(argv[++i]);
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

const ZONE_WAIT = 60;  // seconds for a !pos into another zone to land
const HOP_WAIT = 10;   // seconds for a !pos within the zone
const SPAWN_WAIT = 10; // seconds for the crystal to show once the player stands on it
const PAUSE = 1;       // seconds after landing in a zone before the next !pos, so the server has the player in it
const CHAT_GAP = 2;    // seconds between chat lines the run types
const SIGN_WAIT = 5;   // seconds for a !pos to show it took: the player moved, or the zone began to change
const SILENT = 15;     // seconds of nothing from the server, once a !pos has failed, that mean it has gone down
const MAX_FAILS = 3;   // zones in a row with no crystal found that end the run

// Lua runs in the MCP's own state, where tools/homepoints.lua is kept as UberMapHomePoints.
const game = mcp({ port: opt.port, name: 'ubermap-homepoints', prefix: 'local G = UberMapHomePoints' });
const { lua, command } = game;

const pad = (s, n) => String(s).padEnd(n);
const f4 = (n) => (n == null || n < 0 ? '  -   ' : n.toFixed(4));
const plane = (a, b) => Math.hypot(a.x - b.x, a.y - b.y);

// Polls until 'done' says yes, or 'seconds' run out: the last state either way, with ok.
async function until(seconds, done) {
  const end = now() + seconds;
  let st;
  for (;;) {
    st = await lua(ret('G.state()'));
    if (done(st)) return { ok: true, st };
    if (now() > end) return { ok: false, st };
    await sleep(0.5);
  }
}

// Types a chat line, no sooner than CHAT_GAP after the last: the client turns down a line typed too soon after another
// ('...A command error occurred.'), and a crystal already in view makes a hop take well under a second.
let lastLine = 0;
async function say(line) {
  const wait = lastLine + CHAT_GAP - now();
  if (wait > 0) await sleep(wait);
  await command(line);
  lastLine = now();
}

// Seconds since the server last sent the client anything, or -1 if the MCP doesn't say.
async function silence() {
  const ages = (await game.tool('packets', { direction: 'in', limit: 1, bytes: 0 })).match(/[\d.]+(?=s ago)/g);
  return ages ? parseFloat(ages[ages.length - 1]) : -1;
}

// A move that didn't happen, put down to the server when it has gone quiet. A map server that has died (its
// watchdog kills it when one tick runs past 4 s, as a zone change's save can on a slow database) leaves the client
// in its zone, talking to no one, until it is logged out.
async function failed(r) {
  const quiet = await silence();
  if (quiet > SILENT) {
    return { stuck: true, down: true, fail: `the server has sent nothing for ${Math.round(quiet)} s: it has likely gone down` };
  }
  return r;
}

// Stands the player on spot 's' of zone 'zid' with the GM's !pos. The server's order is x, the height, then the map
// plane's other axis, where the client's is x, y on the plane and z the height. Naming the zone rezones even into the
// zone already stood in, so it's named only to change zones. A line that shows no sign of taking is typed once more
// before the character is taken to be no GM.
async function standAt(s, zid, what) {
  const from = await lua(ret('G.state()'));
  const there = (st) => st.zone === zid && !st.loading && plane(st, s) < 1;
  if (there(from)) return { ok: true };
  const zoning = from.zone !== zid;
  const wait = zoning ? ZONE_WAIT : HOP_WAIT;
  const took = (st) => st.zone !== from.zone || st.loading || plane(st, from) >= 0.01;
  for (let tries = 0; tries < 2; tries++) {
    await say(`!pos ${s.x.toFixed(3)} ${s.z.toFixed(3)} ${s.y.toFixed(3)}${zoning ? ` ${zid}` : ''}`);
    if (!(await until(SIGN_WAIT, took)).ok) continue;
    const r = await until(wait, there);
    if (r.ok) {
      if (zoning) await sleep(PAUSE);
      return { ok: true, zoned: zoning };
    }
    // In no zone at all, the client is stuck mid-load, and nothing after this can go anywhere.
    if (r.st.zone < 0) return failed({ stuck: true, fail: `the zone never loaded in ${wait} s` });
    return { fail: `not at ${what} after ${wait} s (in zone ${r.st.zone} at ${r.st.x.toFixed(1)}, ${r.st.y.toFixed(1)})` };
  }
  return failed({ stuck: true, fail: `!pos didn't move the player to ${what}, twice: is the character a GM?` });
}

// One zone: stand on its stops until every crystal the xml has there is found, then decide and write its rows.
async function visit(z, near) {
  const t0 = now();
  const r = { zone: z.name, zid: z.zid, stops: [] };
  if (z.stops === 0) {
    r.fail = 'homepoint.xml has no spot in the zone to stand on';
  } else {
    // A zone the player is already in may have its crystals in hand.
    await lua(ret(`G.look(${z.i})`));
    for (;;) {
      // The xml's spots first, then, for a crystal none of them showed, where its row's marker puts it.
      let s = await lua(ret(`G.next_stop(${z.i})`));
      if (s.done) {
        const st = await lua(ret('G.state()'));
        s = await lua(ret(`G.row_stop(${z.i}, ${st.z})`));
        if (s.done) break;
      }
      const went = await standAt(s, z.zid, s.alias);
      if (!went.ok) {
        r.stops.push({ alias: s.alias, fail: went.fail });
        if (went.stuck) {
          Object.assign(r, { stuck: true, down: went.down, fail: went.fail });
          break;
        }
        continue;
      }
      // The crystal spawns a moment after the player lands on it.
      let seen = { near: -1 };
      const end = now() + SPAWN_WAIT;
      for (;;) {
        seen = await lua(ret(`G.look(${z.i})`));
        if ((seen.near >= 0 && seen.near <= near) || now() > end) break;
        await sleep(0.5);
      }
      r.stops.push({ alias: s.alias, near: seen.near });
    }
  }
  const out = await lua(ret(`G.rows(${z.i})`));
  r.rows = list(out.rows);
  r.crystals = list(out.crystals);
  r.extra = list(out.extra);
  if (!r.fail && r.crystals.length === 0) r.fail = 'no crystal found in the zone';
  if (!opt.dry && !r.stuck) {
    const w = await lua(ret(`G.save(${z.i})`));
    r.written = w.n;
    for (const e of list(w.errors)) {
      const row = r.rows.find((x) => x.label === e.label);
      if (row) Object.assign(row, { write: false, note: e.note });
    }
  }
  r.seconds = Math.round((now() - t0) * 10) / 10;
  return r;
}

const placed = (w) => w.u != null;

function lines(n, total, z, r, near) {
  const head = `${String(n).padStart(3)}/${total}  ${pad(z.name, 26)}`;
  const ind = ' '.repeat(10);
  const out = [];
  const nc = r.crystals?.length ?? 0;
  const stops = `${r.stops.length} stop${r.stops.length === 1 ? '' : 's'}`;
  out.push(r.fail ? `${head}FAIL  ${r.fail}`
    : `${head}${nc} crystal${nc === 1 ? '' : 's'}, ${stops}, ${r.seconds}s`);
  for (const s of r.stops) {
    if (s.fail) out.push(`${ind}! ${s.alias}: ${s.fail}`);
    else if (s.near < 0 || s.near > near) out.push(`${ind}! ${s.alias}: no crystal within ${near} yalms of it`);
  }
  for (const w of r.rows || []) {
    const lab = pad(w.label, 26);
    if (!placed(w)) {
      out.push(`${ind}${lab}FAIL  ${w.note}`);
      continue;
    }
    let s = `${ind}${lab}${pad(w.grid, 8)} u ${f4(w.u)} v ${f4(w.v)}  map ${pad(w.floor, 3)} moved ${f4(w.moved)}`;
    if (!w.write) s += `  not written: ${w.note}`;
    out.push(s);
    if (!w.pos_ok) out.push(`${ind}! ${w.label}: the data says ${w.pos}, the game ${w.grid}`);
  }
  for (const k of r.extra || []) out.push(`${ind}+ Home Point #${k}: in the game, and no row of lib/warps.lua is for it`);
  return out.join('\n');
}

async function main() {
  await game.connect('UberMap home point placement');
  const paths = {
    root: fwd(ROOT),
    mapdata: fwd(resolve(opt.vanacore, 'addons/vanacore/vanamaps/mapdata.lua')),
    xml: fwd(resolve(opt.vanacore, 'resources/ashitahelper/uberwarp/homepoint.xml')),
  };
  const lit = (s) => JSON.stringify(s); // ASCII paths: a JSON string is a Lua one
  const init = await lua(`UberMapHomePoints = dofile(${lit(paths.root + '/tools/homepoints.lua')}) ` +
    `G = UberMapHomePoints ` +
    ret(`G.init({ root = ${lit(paths.root)}, mapdata = ${lit(paths.mapdata)}, xml = ${lit(paths.xml)} })`));
  const near = init.near;

  let todo = list(init.list);
  const lower = (a) => new Set(a.map((s) => s.toLowerCase()));
  if (opt.only) {
    const want = lower(opt.only);
    todo = todo.filter((z) => want.has(z.name.toLowerCase()));
  }
  if (opt.from) {
    const at = todo.findIndex((z) => z.name.toLowerCase() === opt.from.toLowerCase());
    if (at < 0) throw new Error(`no zone named ${opt.from}`);
    todo = todo.slice(at);
  }
  if (opt.skip) {
    const skip = lower(opt.skip);
    todo = todo.filter((z) => !skip.has(z.name.toLowerCase()));
  }
  if (init.zone < 0 || init.loading) {
    const settled = await until(ZONE_WAIT, (st) => st.zone >= 0 && !st.loading);
    if (!settled.ok) throw new Error(`the game is still between zones after ${ZONE_WAIT} s`);
    Object.assign(init, settled.st);
  }

  const rows = todo.reduce((s, z) => s + z.rows, 0);
  console.log(`${rows} Home Point rows in ${todo.length} zones${opt.dry ? ', measuring only' : ''}; ` +
    `starting in zone ${init.zone} at ${init.x.toFixed(1)}, ${init.y.toFixed(1)}`);
  for (const w of list(init.lost)) console.log(`  skipped ${w.key}: ${w.label}: ${w.note}`);

  // The last report's other zones are kept, so a run resumed with --from adds to it.
  const file = resolve(ROOT, 'tools/homepoints.report.json');
  const kept = existsSync(file) ? JSON.parse(readFileSync(file, 'utf8')).results || [] : [];
  const taking = new Set(todo.map((z) => z.name));
  const results = [];
  const report = () => writeFileSync(file, JSON.stringify({ when: new Date().toISOString(), dry: opt.dry,
    results: [...kept.filter((r) => !taking.has(r.zone)), ...results] }, null, 2) + '\n');
  let fails = 0;
  let down = false;
  for (const [n, z] of todo.entries()) {
    const r = await visit(z, near);
    results.push(r);
    report();
    console.log(lines(n + 1, todo.length, z, r, near));
    fails = r.fail ? fails + 1 : 0;
    if (r.down) {
      // Nothing of this zone was the zone's fault: it is taken again from the top.
      down = true;
      console.log(`stopping: ${r.fail}. Log back in, then go on with --from "${z.name}"`);
      break;
    }
    if (r.stuck) {
      console.log(`stopping: ${r.fail}. Once the game is back, go on with --from <the next zone> --skip "${z.name}"`);
      break;
    }
    if (fails >= MAX_FAILS) {
      console.log(`stopping: ${MAX_FAILS} zones in a row with no crystal found`);
      break;
    }
  }

  if (!opt.stay && !down) {
    const back = await standAt(init, init.zone, 'where the run began');
    console.log(back.ok ? 'put the player back where the run began' : `couldn't put the player back: ${back.fail}`);
  }

  const all = results.flatMap((r) => r.rows || []);
  const ok = all.filter(placed);
  const missed = all.filter((w) => !placed(w));
  const written = results.reduce((s, r) => s + (r.written || 0), 0);
  const odd = ok.filter((w) => !w.pos_ok).map((w) => `${w.key} ${w.label} ${w.pos} -> ${w.grid}`);
  const extra = results.flatMap((r) => (r.extra || []).map((k) => `${r.zone} #${k}`));
  console.log(`\n${ok.length} of ${all.length} rows found their crystal; ` +
    `${opt.dry ? 'nothing written (--dry)' : `${written} rows written to lib/warps.lua`}`);
  if (missed.length) console.log(`not placed: ${missed.map((w) => `${w.key} ${w.label}`).join(', ')}`);
  if (odd.length) console.log(`grid references the game disagrees with:\n  ${odd.join('\n  ')}`);
  if (extra.length) console.log(`crystals no row is for: ${extra.join(', ')}`);
  if (!opt.dry && written) console.log('/addon reload ubermap to see them');
  process.exitCode = missed.length || results.some((r) => r.fail) ? 1 : 0;
}

// The exit code is set rather than exited with: process.exit() while fetch's sockets are still closing trips an
// assertion in libuv on Windows (Node 24), and the code comes out 127.
main().catch((e) => {
  console.error(e.message);
  process.exitCode = 2;
});
