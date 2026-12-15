#!/usr/bin/env node
// Places UberMap's Unity Concord markers where each Unity warp sets you down, by taking every one of the warps in a
// live game through VanaCore's MCP server. Node 18 or later, nothing to install.
//
//   node tools/unity.mjs [--port 47800] [--dry] [--only "Xarcabard,Fei'Yin"] [--from Xarcabard] [--skip a,b]
//
// Stand at a Unity Concord (Urbiolaine, Igsli, Teldro-Kesdrodo, Yonolala or Nunaarl Bthtrogg) on a GM character that
// has joined a Unity and carries the accolades (100 a warp). The game needs VanaCore's MCP on ([mcp] enabled=1 in
// vanacore.ini, or /vana > Client > AI MCP) and Uberwarp loaded. Each warp is sent as the map's row sends it, /uw uc
// <zone>. At the landing tools/unity.lua reads where the server put the player, carries it onto the game's own map and
// writes it to the zone's Unity row in lib/warps.lua as xy (and map, where a zone map has several sheets for the
// zone). Nothing stands at a landing to warp on from, so !pos then puts the player back beside the Concord.
//
// The run checks before it sends anything that the character has joined a Unity: until then the Concord offers its
// join menu, and Uberwarp's answer to it could sign the character up. A destination gated on a key item the character
// doesn't carry (lib/unlocks.lua's UNITY_KEYS) is skipped, as the map turns its row down. One Uberwarp reads as locked
// it answers by closing the Concord's menu, which the run sees in the packets and reports as refused at once.
//
// With --pos the warp isn't taken: !pos stands the player on the spot it would land on, read from the server's
// scripts/globals/unity.lua, and that is measured and written the same way. Every warp taken has landed on its spot to
// well under a hundredth of a yalm, so this places a marker whose warp Uberwarp refuses. It needs only a GM
// character, anywhere: no Concord, Unity, accolades or key item. It goes from spot to spot and ends by putting the
// player back where they began.
//
//   --dry           measure every landing, write nothing (the warps are still taken, and paid for)
//   --only a,b      only these destinations, by their /uw alias
//   --from name     start at this destination, after a run that stopped
//   --skip a,b      leave these destinations out: one whose zone never loads stops the run
//   --refused       only the destinations the last report has as refused by Uberwarp
//   --pos           stand on each landing spot with !pos rather than taking the warp
//   --server dir    the server's folder, for --pos (default: catseyexi beside catseyexi-client, five folders up)
//   --vanacore dir  VanaCore's folder, if this checkout isn't inside it (default: three folders up)
//
// Exits 1 if any destination failed (a refusal isn't a failure). The results also go to tools/unity.report.json, where
// a later run replaces only the destinations it took.

import { existsSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { list, mcp, now, ret, sleep } from './mcp.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const fwd = (p) => p.replace(/\\/g, '/');

const opt = { port: 47800, dry: false, only: null, from: null, skip: null, refused: false, pos: false,
  server: resolve(ROOT, '../../../../../catseyexi'), vanacore: resolve(ROOT, '../../..') };
const argv = process.argv.slice(2);
const names = (s) => s.split(',').map((x) => x.trim()).filter(Boolean);
for (let i = 0; i < argv.length; i++) {
  const a = argv[i];
  if (a === '--dry') opt.dry = true;
  else if (a === '--refused') opt.refused = true;
  else if (a === '--pos') opt.pos = true;
  else if (a === '--server') opt.server = resolve(argv[++i]);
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

const WARP_WAIT = 120;  // seconds for a warp to land. Uberwarp re-asks a Concord that hasn't answered for about a minute.
const SETTLE_WAIT = 30; // seconds for the landing zone to finish loading and the position to hold still
const BACK_WAIT = 60;   // seconds for !pos to put the player back beside the Concord
const SIGN_WAIT = 5;    // seconds for a !pos to show it took: the player moved, or the zone began to change
const CHAT_GAP = 2;     // seconds between chat lines the run types: the client turns down one typed too soon
const PAUSE = 2;        // seconds back at the Concord before the next warp, for Uberwarp to finish its task list
const CLOSE_GRACE = 3;  // seconds Uberwarp's closing of the Concord's menu has to stand before it's taken as a refusal
const SILENT = 15;      // seconds of nothing from the server, once something has failed, that mean it has gone down
const MAX_FAILS = 3;    // failures in a row that end the run

// Lua runs in the MCP's own state, where tools/unity.lua is kept as UberMapUnity.
const game = mcp({ port: opt.port, name: 'ubermap-unity', prefix: 'local G = UberMapUnity' });
const { lua, tool } = game;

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

// Types a chat line, no sooner than CHAT_GAP after the last ('...A command error occurred.' otherwise).
let lastLine = 0;
async function say(line) {
  const wait = lastLine + CHAT_GAP - now();
  if (wait > 0) await sleep(wait);
  await game.command(line);
  lastLine = now();
}

// The chat log's newest line number, to read what follows it with chatSince.
async function chatMark() {
  const m = (await tool('chat_log', { limit: 1 })).match(/newest seq (\d+)/);
  return m ? Number(m[1]) : 0;
}

// What Uberwarp, the Concord and the server said after 'mark': what tells a warp that never came apart.
async function chatSince(mark) {
  const text = await tool('chat_log', { since: mark, limit: 20 });
  return text.split('\n').filter((l) => /^#\d+/.test(l) && !/\[VanaCore\] MCP:/.test(l))
    .map((l) => l.replace(/^#\d+ \[[\d:]+\] \(\d+\) /, ''));
}

// The packet log's newest sequence number, to read what follows it with closedFor.
async function packetMark() {
  const m = (await tool('packets', { limit: 1, bytes: 0 })).match(/newest seq (\d+)/);
  return m ? Number(m[1]) : 0;
}

// How long ago Uberwarp closed the Concord's menu without choosing anything, or -1 if it hasn't since 'mark': the last
// event reply it sent (0x05B) carries the game's cancel, option 0x40000000, where a warp carries the destination's
// number. Uberwarp closes it for a destination its unitywarp.xml has a bitflag for that the menu doesn't set, says
// nothing, and waits on with the task unfinished.
async function closedFor(mark) {
  const text = await tool('packets', { direction: 'out', ids: ['0x05B'], since: mark, bytes: 20 });
  let last = null;
  for (const l of text.split('\n')) {
    const m = l.match(/([\d.]+)s ago out 0x05B\s+\d+ bytes: ((?:[0-9A-F]{2} ?)+)/i);
    if (m) last = { age: parseFloat(m[1]), b: m[2].trim().split(/\s+/).map((h) => parseInt(h, 16)) };
  }
  if (!last || last.b.length < 12) return -1;
  const option = (last.b[8] | (last.b[9] << 8) | (last.b[10] << 16) | (last.b[11] << 24)) >>> 0;
  return option === 0x40000000 ? last.age : -1;
}

// Seconds since the server last sent the client anything, or -1 if the MCP doesn't say.
async function silence() {
  const ages = (await tool('packets', { direction: 'in', limit: 1, bytes: 0 })).match(/[\d.]+(?=s ago)/g);
  return ages ? parseFloat(ages[ages.length - 1]) : -1;
}

// A move that didn't happen, put down to the server when it has gone quiet. A map server that has died (its
// watchdog kills it when one tick runs past 4 s, as a zone change's save can on a slow database) leaves the client
// in its zone, talking to no one, until it is logged out. A zone that's up sends something every second or so, so a
// server a few seconds quiet is watched until it either speaks or has been quiet for SILENT.
async function failed(r) {
  const end = now() + SILENT;
  for (;;) {
    const quiet = await silence();
    if (quiet > SILENT) {
      return { ...r, stuck: true, down: true, fail: `the server has sent nothing for ${Math.round(quiet)} s: it has likely gone down` };
    }
    if (quiet < 3 || now() > end) return r;
    await sleep(1);
  }
}

// Stands the player on spot 's' of zone 'zid' with the GM's !pos. The server's order is x, the height, then the map
// plane's other axis, where the client's is x, y on the plane and z the height. Naming the zone rezones even into the
// zone already stood in, so it's named only to change zones. 'also' is anything more the spot has to show, such as the
// Concord in reach. A line that shows no sign of taking is typed once more before the character is taken to be no GM.
async function standAt(s, zid, what, also = () => true) {
  const there = (st) => st.zone === zid && !st.loading && plane(st, s) < 1 && also(st);
  for (let tries = 0; tries < 2; tries++) {
    const was = await lua(ret('G.state()'));
    if (there(was)) return { ok: true };
    const zoning = was.zone !== zid;
    await say(`!pos ${s.x.toFixed(3)} ${s.z.toFixed(3)} ${s.y.toFixed(3)}${zoning ? ` ${zid}` : ''}`);
    const took = (st) => st.zone !== was.zone || st.loading || plane(st, was) >= 0.01;
    if (!(await until(SIGN_WAIT, took)).ok) continue;
    const r = await until(BACK_WAIT, there);
    if (r.ok) return { ok: true };
    if (r.st.zone < 0) return failed({ stuck: true, fail: `the zone never loaded in ${BACK_WAIT} s` });
    return failed({ stuck: true, fail: `not at ${what} after ${BACK_WAIT} s (in zone ${r.st.zone})` });
  }
  return failed({ stuck: true, fail: `!pos didn't move the player to ${what}, twice: is the character a GM?` });
}

// Puts the player back where the warp was asked for, beside the Concord.
const back = (from) => standAt(from, from.zone, 'the Concord', (st) => st.concord >= 0 && st.concord <= from.near);

// Waits for the zone 'zid' to finish loading and the position to hold still, as it does once the client has placed
// the player: whether it did in SETTLE_WAIT.
async function settle(zid) {
  let last = await lua(ret('G.state()'));
  const r = await until(SETTLE_WAIT, (st) => {
    const still = st.zone === zid && !st.loading && st.x === last.x && st.y === last.y;
    last = st;
    return still;
  });
  return r.ok;
}

// One warp: send it, wait for the landing, let the zone settle, measure, write, and go back to the Concord.
async function warp(d, near) {
  const t0 = now();
  const from = { ...(await lua(ret('G.state()'))), near };
  const mark = await chatMark();
  const pmark = await packetMark();
  await say(`/uw uc ${d.alias}`);
  // Any zone but the one left: the warp's own, or wherever else the server sent the player. Or Uberwarp closing the
  // menu, left a moment in case it talks to the Concord again.
  const end = now() + WARP_WAIT;
  let landed;
  for (;;) {
    const st = await lua(ret('G.state()'));
    if (st.zone >= 0 && st.zone !== from.zone && !st.loading) {
      landed = { ok: true, st };
      break;
    }
    if (!st.loading && st.zone === from.zone && (await closedFor(pmark)) >= CLOSE_GRACE) {
      await say('/uw stop');
      const flag = d.bitflag >= 0 ? ` (unitywarp.xml's bitflag ${d.bitflag})` : '';
      return { alias: d.alias, refused: true, spent: 0, seconds: Math.round((now() - t0) * 10) / 10,
        note: `Uberwarp closed the Concord's menu without choosing it: it reads this destination as locked${flag}` };
    }
    if (now() > end) {
      landed = { ok: false, st };
      break;
    }
    await sleep(0.5);
  }
  if (!landed.ok) {
    // Uberwarp would go on re-asking the Concord, and its next task would queue behind this one.
    await say('/uw stop');
    const chat = await chatSince(mark);
    // In no zone at all, the client is stuck mid-load, and nothing after this can go anywhere.
    if (landed.st.zone < 0) return failed({ alias: d.alias, stuck: true, fail: `the zone never loaded in ${WARP_WAIT} s`, chat });
    return failed({ alias: d.alias, fail: `no landing in ${WARP_WAIT} s (still in zone ${landed.st.zone})`, chat });
  }
  let r;
  if (landed.st.zone !== d.zid) {
    r = { alias: d.alias, fail: `landed in zone ${landed.st.zone}, not ${d.zid}`, chat: await chatSince(mark) };
  } else {
    r = await measure(d);
  }
  const home = await back(from);
  if (!home.ok) Object.assign(r, { stuck: true, down: home.down, back: home.fail });
  // What the warp cost, read once the server has sent the total again (it does on every zone-in).
  r.spent = from.accolades - (await lua(ret('G.state()'))).accolades;
  r.seconds = Math.round((now() - t0) * 10) / 10;
  return r;
}

// Where the player stands in d's zone, once it has settled: measured, and written unless --dry.
async function measure(d) {
  const settled = await settle(d.zid);
  const r = await lua(ret(`G.measure(${d.i})`));
  if (!settled && !r.fail) r.fail = `the zone didn't settle in ${SETTLE_WAIT} s`;
  if (!r.fail && !opt.dry) r.written = await lua(ret(`G.save(${d.i})`));
  return r;
}

// With --pos: d's landing spot stood on with !pos in place of its warp, then measured and written the same way.
async function place(d) {
  const t0 = now();
  const went = await standAt(d.spot, d.zid, `${d.alias}'s landing spot`);
  const r = went.ok ? await measure(d) : { alias: d.alias, stuck: went.stuck, down: went.down, fail: went.fail };
  r.pos = true;
  r.seconds = Math.round((now() - t0) * 10) / 10;
  return r;
}

function line(n, total, d, r) {
  const head = `${String(n).padStart(3)}/${total}  ${pad(d.alias, 26)}`;
  const ind = ' '.repeat(37);
  const out = [];
  if (r.fail) {
    out.push(`${head}FAIL  ${r.fail}`);
    for (const c of r.chat || []) out.push(`${ind}| ${c}`);
  } else if (r.refused) {
    out.push(`${head}refused: ${r.note}`);
  } else {
    const rows = list(r.rows);
    const moved = Math.max(...rows.map((w) => w.moved));
    out.push(`${head}${pad(r.grid, 8)} u ${f4(r.u)} v ${f4(r.v)}  map ${pad(r.floor, 3)} moved ${f4(moved)}  ${r.seconds}s`);
    for (const w of rows) {
      if (!w.pos_ok) out.push(`${ind}! ${w.key}: the data says ${w.pos}, the game ${r.grid}`);
      if (!w.write) out.push(`${ind}! ${w.key}: not written: ${w.note}`);
    }
  }
  if (r.back) out.push(`${ind}! not back at the Concord: ${r.back}`);
  return out.join('\n');
}

async function main() {
  await game.connect('UberMap Unity placement');
  const paths = {
    root: fwd(ROOT),
    mapdata: fwd(resolve(opt.vanacore, 'addons/vanacore/vanamaps/mapdata.lua')),
    xml: fwd(resolve(opt.vanacore, 'resources/ashitahelper/uberwarp/unitywarp.xml')),
    server: fwd(resolve(opt.server, 'scripts/globals/unity.lua')),
  };
  if (opt.pos && !existsSync(paths.server)) throw new Error(`no ${paths.server} for --pos: give the server's folder with --server`);
  const lit = (s) => JSON.stringify(s); // ASCII paths: a JSON string is a Lua one
  const init = await lua(`UberMapUnity = dofile(${lit(paths.root + '/tools/unity.lua')}) G = UberMapUnity ` +
    ret(`G.init({ root = ${lit(paths.root)}, mapdata = ${lit(paths.mapdata)}, xml = ${lit(paths.xml)}` +
      `${opt.pos ? `, server = ${lit(paths.server)}` : ''} })`));
  const near = await lua(ret('G.NEAR'));
  const cost = await lua(ret('G.COST'));

  // The last report's other destinations are kept, so a run resumed with --from adds to it. A destination Uberwarp
  // refused keeps saying so once --pos has placed it, so --refused finds it again.
  const file = resolve(ROOT, 'tools/unity.report.json');
  const kept = existsSync(file) ? JSON.parse(readFileSync(file, 'utf8')).results || [] : [];
  const refusedBefore = new Map(kept.filter((r) => r.refused || r.uberwarp).map((r) => [r.alias, r.note || r.uberwarp]));

  let todo = list(init.list);
  const lower = (a) => new Set(a.map((s) => s.toLowerCase()));
  if (opt.refused) {
    if (refusedBefore.size === 0) throw new Error('the last report has no destination Uberwarp refused');
    todo = todo.filter((d) => refusedBefore.has(d.alias));
  }
  if (opt.only) {
    const want = lower(opt.only);
    todo = todo.filter((d) => want.has(d.alias.toLowerCase()));
  }
  if (opt.from) {
    const at = todo.findIndex((d) => d.alias.toLowerCase() === opt.from.toLowerCase());
    if (at < 0) throw new Error(`no destination named ${opt.from}`);
    todo = todo.slice(at);
  }
  if (opt.skip) {
    const skip = lower(opt.skip);
    todo = todo.filter((d) => !skip.has(d.alias.toLowerCase()));
  }
  const skipped = [];
  todo = todo.filter((d) => {
    let why = null;
    if (d.zid < 0) why = 'the game has no zone by that name';
    else if (!d.listed) why = 'Uberwarp\'s unitywarp.xml has no destination by that name';
    else if (opt.pos && !d.spot) why = 'the server\'s unity.lua has no landing spot in that zone under its menu option';
    else if (!opt.pos && !d.carried) why = `the Concord sends only holders of the ${d.key} here: !addkeyitem ${d.key_id} to take it`;
    if (why) skipped.push({ alias: d.alias, note: why });
    return !why;
  });

  if (opt.pos) {
    console.log(`${todo.length} landing spots to stand on with !pos${opt.dry ? ', measuring only' : ''}; ` +
      `in zone ${init.zone} at ${init.x.toFixed(1)}, ${init.y.toFixed(1)}`);
  } else {
    console.log(`${todo.length} Unity warps to take${opt.dry ? ', measuring only' : ''}; in zone ${init.zone}, ` +
      `${init.concord < 0 ? 'no Unity Concord in sight' : `${init.npc} ${init.concord.toFixed(1)} yalms off`}, ` +
      `${init.accolades} accolades`);
  }
  for (const s of skipped) console.log(`  skipped ${s.alias}: ${s.note}`);
  if (init.zone < 0 || init.loading) throw new Error('the game is between zones: wait for it to load');
  if (!opt.pos) {
    if (init.concord < 0 || init.concord > near) throw new Error('stand at a Unity Concord first: every warp starts from one');
    if (init.unity === 0) {
      throw new Error('this character has joined no Unity, so the Concord offers its join menu and no warps. Join one at ' +
        'the Concord first (it asks for 10 Records of Eminence and the \'All for One\' objective)');
    }
    if (init.accolades < cost * todo.length) {
      throw new Error(`${todo.length} warps take ${cost * todo.length} accolades, and the character has ${init.accolades}: ` +
        `!addcurrency unity_accolades ${cost * todo.length - init.accolades}`);
    }
  }

  const taking = new Set(todo.map((d) => d.alias));
  const results = [];
  const report = () => writeFileSync(file, JSON.stringify({ when: new Date().toISOString(), dry: opt.dry,
    results: [...kept.filter((r) => !taking.has(r.alias)), ...results] }, null, 2) + '\n');
  let fails = 0;
  let down = false;
  for (const [n, d] of todo.entries()) {
    const r = opt.pos ? await place(d) : await warp(d, near);
    if (opt.pos && refusedBefore.has(d.alias)) r.uberwarp = refusedBefore.get(d.alias);
    results.push(r);
    report();
    console.log(line(n + 1, todo.length, d, r));
    fails = r.fail ? fails + 1 : 0;
    // Where to go on from: the next destination, or this one again if the server went down before it was measured.
    // A zone that never loads is left behind.
    const next = todo[n + 1] ? `--from "${todo[n + 1].alias}"` : 'nothing: it was the last';
    const where = opt.pos ? '' : ' at a Concord';
    if (r.down) {
      down = true;
      console.log(`stopping: ${r.fail || r.back}. Log back in${where}, then go on with ` +
        `${r.fail ? `--from "${d.alias}"` : next}`);
      break;
    }
    if (r.stuck) {
      console.log(`stopping: ${r.fail || r.back}. Once the game is back${where}, go on with ${next}`);
      break;
    }
    if (fails >= MAX_FAILS) {
      console.log(`stopping: ${MAX_FAILS} failures in a row`);
      break;
    }
    if (!opt.pos) await sleep(PAUSE);
  }

  // A warp run ends at the Concord it began at; a --pos run is taken back to where it began.
  if (opt.pos && !down) {
    const home = await standAt(init, init.zone, 'where the run began');
    console.log(home.ok ? 'put the player back where the run began' : `couldn't put the player back: ${home.fail}`);
  }

  const ok = results.filter((r) => !r.fail && !r.refused);
  const refused = results.filter((r) => r.refused).map((r) => r.alias);
  const written = ok.reduce((s, r) => s + (r.written || 0), 0);
  const spent = results.reduce((s, r) => s + (r.spent || 0), 0);
  const odd = ok.flatMap((r) => list(r.rows).filter((w) => !w.pos_ok).map((w) => `${w.key} ${w.pos} -> ${r.grid}`));
  console.log(`\n${ok.length} of ${results.length} ${opt.pos ? 'stood on' : `landed, for ${spent} accolades`}; ` +
    `${opt.dry ? 'nothing written (--dry)' : `${written} rows written to lib/warps.lua`}`);
  if (refused.length) console.log(`refused by Uberwarp: ${refused.join(', ')}`);
  const stood = ok.filter((r) => r.uberwarp).map((r) => r.alias);
  if (stood.length) console.log(`placed by !pos, though Uberwarp refuses their warp: ${stood.join(', ')}`);
  if (skipped.length) console.log(`skipped: ${skipped.map((s) => s.alias).join(', ')}`);
  if (odd.length) console.log(`grid references the game disagrees with:\n  ${odd.join('\n  ')}`);
  if (!opt.dry && written) console.log('/addon reload ubermap to see them');
  process.exitCode = results.some((r) => r.fail) ? 1 : 0;
}

// The exit code is set rather than exited with: process.exit() while fetch's sockets are still closing trips an
// assertion in libuv on Windows (Node 24), and the code comes out 127.
main().catch((e) => {
  console.error(e.message);
  process.exitCode = 2;
});
