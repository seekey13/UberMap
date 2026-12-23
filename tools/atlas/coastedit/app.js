{
const $ = id => document.getElementById(id);
const canvas = $("map"), ctx = canvas.getContext("2d"), stage = $("stage");
const DRAFT_KEY = "coastedit:v1", LANDS_KEY = "coastedit:lands:v1";
const MAGENTA = "#d6127e";

let data = null, worldImg = null;
let sheets = [], byKey = {};
// The world map's size against the zone maps, per land: k = 1 at the start (k = 1.05 draws the world map 5%
// larger under the maps), and the shift (tx, ty) that kept the maps still while it changed. A map's start
// pose follows it; landY0 is each land's starting yalms per world-map px.
let lands = {}, landY0 = {};
let W = 800, H = 600, dpr = 1;
let view = { cx: 2752, cy: 1536, z: 0.2 };
let sel = null;
let opacity = 0.6, showCoast = true, showTowns = true, showLinks = true;
let undoStack = [], redoStack = [];
let edit = null;          // {before: Map key -> snap} while an edit is open
let drag = null;          // current pointer gesture
const pointers = new Map();
let pinch = null;
let db = null, dbState = "wait";   // wait | none | ok
let lastError = "";
let raf = 0;

const POSE = ["x", "y", "deg", "ypp", "apart", "done", "note"];
const snap = s => ({ x: s.x, y: s.y, deg: s.deg, ypp: s.ypp, apart: s.apart, done: s.done, note: s.note });
const setSnap = (s, p) => { for (const k of POSE) s[k] = p[k]; };
const eq = (a, b) => a === b || (typeof a === "number" && typeof b === "number" && Math.abs(a - b) < 1e-6);
const same = (a, b) => POSE.every(k => eq(a[k], b[k]));

// ---------- geometry ----------
// Sheet size in world px, and the canvas transform: translate(x,y); rotate(deg); picture at (-w/2,-h/2).
const sw = s => s.size[0] / s.ypp, sh = s => s.size[1] / s.ypp;
const rad = d => d * Math.PI / 180;
function localToWorld(s, lx, ly) {
  const c = Math.cos(rad(s.deg)), n = Math.sin(rad(s.deg));
  return [s.x + lx * c - ly * n, s.y + lx * n + ly * c];
}
function worldToLocal(s, wx, wy) {
  const c = Math.cos(rad(s.deg)), n = Math.sin(rad(s.deg));
  const dx = wx - s.x, dy = wy - s.y;
  return [dx * c + dy * n, -dx * n + dy * c];
}
// A coast point (u,v) in 0..1 sits at local (u*w - w/2, v*h - h/2).
const coastLocal = (s, u, v) => [u * sw(s) - sw(s) / 2, v * sh(s) - sh(s) / 2];
const toScreen = (wx, wy) => [(wx - view.cx) * view.z + W / 2, (wy - view.cy) * view.z + H / 2];
const toWorld = (sx, sy) => [(sx - W / 2) / view.z + view.cx, (sy - H / 2) / view.z + view.cy];

function members(s) {
  if (s.apart) return [s];
  return sheets.filter(t => t.zone === s.zone && !t.apart);
}
// A map's size is locked to its zone mesh: its yalms per world px is its land's world-map scale (the seed's,
// times the world map's size), so a person moves and turns maps, and scales only the world map under them.
const landOf = s => lands[s.land] || (lands[s.land] = { k: 1, tx: 0, ty: 0 });
const lockedYpp = s => s.pose0[3] * landOf(s).k;
// Apply a new pose to s and the same move and turn (about s's centre) to its linked siblings.
function applyPose(s, pose, base) {
  const b = base.get(s.key), d = pose.deg - b.deg;
  const c = Math.cos(rad(d)), n = Math.sin(rad(d));
  for (const t of members(s)) {
    const bt = base.get(t.key);
    t.ypp = lockedYpp(t);
    if (t === s) { s.x = pose.x; s.y = pose.y; s.deg = pose.deg; continue; }
    const dx = bt.x - b.x, dy = bt.y - b.y;
    t.x = pose.x + (dx * c - dy * n);
    t.y = pose.y + (dx * n + dy * c);
    t.deg = bt.deg + d;
  }
}

// ---------- edits, undo ----------
function beginEdit(group) {
  if (edit) return;
  edit = { before: new Map(group.map(t => [t.key, snap(t)])) };
}
// extra: entries that aren't a map's pose, such as a land's world-map size ({key: "land:<id>", land, before, after})
function endEdit(delay, merge, extra) {
  if (!edit) return;
  const entries = [];
  for (const [key, before] of edit.before) {
    const after = snap(byKey[key]);
    if (!same(before, after)) entries.push({ key, before, after });
  }
  if (extra) entries.push(...extra);
  edit = null;
  if (!entries.length) return;
  const last = undoStack[undoStack.length - 1];
  if (merge && last && last.merge && Date.now() - last.at < 1000 &&
      last.entries.length === entries.length && last.entries.every(e => entries.some(n => n.key === e.key))) {
    for (const e of last.entries) e.after = entries.find(n => n.key === e.key).after;
    last.at = Date.now();
  } else {
    undoStack.push({ entries, merge: !!merge, at: Date.now() });
  }
  redoStack = [];
  for (const e of entries) if (e.land) saveLand(e.land, delay || 0); else save(e.key, delay || 0);
  afterChange();
}
function restore(x, v) {
  if (x.land) { Object.assign(lands[x.land], v); saveLand(x.land, 0); }
  else { setSnap(byKey[x.key], v); save(x.key, 0); }
}
function undo() {
  if (edit) return;
  const e = undoStack.pop(); if (!e) return;
  for (const x of e.entries) restore(x, x.before);
  redoStack.push(e); afterChange();
}
function redo() {
  if (edit) return;
  const e = redoStack.pop(); if (!e) return;
  for (const x of e.entries) restore(x, x.after);
  undoStack.push(e); afterChange();
}
// Scale the world map under one land's maps: the maps keep their size and their places against each other,
// and the view zooms with them, so on screen they stay still and the world map grows or shrinks about the
// view's centre.
function scaleLand(L, kNew, merge) {
  const st = lands[L];
  if (!st || edit || !Number.isFinite(kNew)) return;
  kNew = Math.min(4, Math.max(0.25, kNew));
  const g = st.k / kNew;
  if (Math.abs(g - 1) < 1e-9) { updateLandFields(); return; }
  const A = [view.cx, view.cy], group = sheets.filter(t => t.land === L);
  const before = { k: st.k, tx: st.tx, ty: st.ty };
  beginEdit(group);
  st.k = kNew; st.tx = g * st.tx + A[0] * (1 - g); st.ty = g * st.ty + A[1] * (1 - g);
  for (const t of group) { t.x = A[0] + g * (t.x - A[0]); t.y = A[1] + g * (t.y - A[1]); t.ypp = lockedYpp(t); }
  view.z = Math.min(8, Math.max(0.03, view.z / g));
  endEdit(merge ? 600 : 0, merge, [{ key: "land:" + L, land: L, before, after: { k: st.k, tx: st.tx, ty: st.ty } }]);
}
// A land's size from elsewhere (the database, a draft): the maps still at their start follow it.
function applyLand(L, v) {
  if (!lands[L] || !v) return;
  const k = Number(v.k), tx = Number(v.tx), ty = Number(v.ty);
  if (!(k > 0) || !Number.isFinite(k) || !Number.isFinite(tx) || !Number.isFinite(ty)) return;
  const mine = sheets.filter(s => s.land === L);
  const home = new Set(mine.filter(s => { const a = start(s); return eq(s.x, a.x) && eq(s.y, a.y) && eq(s.deg, a.deg); }));
  Object.assign(lands[L], { k, tx, ty });
  for (const s of mine) {
    if (home.has(s) && !busy(s)) { const a = start(s); s.x = a.x; s.y = a.y; }
    s.ypp = lockedYpp(s);
  }
}
function afterChange() {
  $("undo").disabled = !undoStack.length;
  $("redo").disabled = !redoStack.length;
  updateSel(); updateLandFields(); renderTicks(); requestDraw();
}
function doEdit(s, fn, delay, merge) {
  const g = members(s);
  beginEdit(g); fn(edit.before); endEdit(delay, merge);
}

// ---------- saving ----------
const timers = {}, inflight = {}, queued = {};
function dataFor(s) { return Object.assign(snap(s), { t: Date.now() }); }
function save(key, delay) {
  const s = byKey[key]; s.dirty = true;
  clearTimeout(timers[key]); delete timers[key];
  if (delay) timers[key] = setTimeout(() => flush(key), delay); else flush(key);
  setStatus();
}
function flush(key) {
  delete timers[key];
  const s = byKey[key];
  saveDraft();
  if (!db) { setStatus(); return; }
  if (inflight[key]) { queued[key] = true; return; }
  inflight[key] = true; lastError = "";
  db.doc("sheets/" + key).set(dataFor(s)).then(() => {
    inflight[key] = false;
    if (queued[key]) { queued[key] = false; flush(key); }
    else if (!timers[key]) s.dirty = false;
    setStatus();
  }, e => {
    inflight[key] = false; queued[key] = false;
    lastError = (e && e.message) || String(e); setStatus();
  });
  setStatus();
}
function busy(s) { return s.dirty || inflight[s.key] || timers[s.key] || (drag && drag.group && drag.group.includes(s)); }
// a land's world-map size saves to world/<land>, after the last of a quick run of changes
const landTimer = {}, landSending = {}, landDirty = {}, landChain = {};
const landBusy = L => !!(landTimer[L] || landSending[L] || landDirty[L]);
const landData = L => ({ k: lands[L].k, tx: lands[L].tx, ty: lands[L].ty, ypp: landY0[L] * lands[L].k });
function saveLand(L, delay) {
  landDirty[L] = true;
  clearTimeout(landTimer[L]); landTimer[L] = 0;
  if (delay) landTimer[L] = setTimeout(() => sendLand(L), delay); else sendLand(L);
  setStatus();
}
function sendLand(L) {
  landTimer[L] = 0;
  saveDraft();
  if (!db) { setStatus(); return; }
  landSending[L] = (landSending[L] || 0) + 1; landDirty[L] = false; lastError = "";
  landChain[L] = (landChain[L] || Promise.resolve())
    .then(() => db.doc("world/" + L).set(Object.assign(landData(L), { t: Date.now() })))
    .then(() => {}, e => { landDirty[L] = true; lastError = (e && e.message) || String(e); })
    .then(() => { landSending[L]--; setStatus(); });
  setStatus();
}
function setStatus() {
  const el = $("status");
  const working = sheets.some(s => inflight[s.key] || timers[s.key]) || Object.keys(lands).some(L => landTimer[L] || landSending[L]);
  if (dbState === "wait") el.textContent = "Connecting to saved placements\u2026";
  else if (dbState === "none") el.textContent = "Not saved: sign in to save your changes";
  else if (lastError) el.textContent = "Couldn't save: " + lastError;
  else el.textContent = working ? "Saving\u2026" : "Saved";
}
function placements() {
  const out = {};
  for (const s of sheets) {
    if (same(snap(s), start(s)) && !s.done && !s.note) continue;
    out[s.key] = snap(s);
  }
  return out;
}
// a map's start: its seed pose, moved with its land's world-map size
function start(s) {
  const L = landOf(s), f = 1 / L.k;
  return { x: f * s.pose0[0] + L.tx, y: f * s.pose0[1] + L.ty, deg: s.pose0[2], ypp: lockedYpp(s), apart: s.apart0, done: false, note: "" };
}
function saveDraft() {
  try {
    localStorage.setItem(DRAFT_KEY, JSON.stringify(placements()));
    localStorage.setItem(LANDS_KEY, JSON.stringify(lands));
  } catch (e) {}
}
function loadDraft() {
  try {
    const w = JSON.parse(localStorage.getItem(LANDS_KEY) || "{}");
    for (const L in w) applyLand(L, w[L]);
  } catch (e) {}
  try {
    const d = JSON.parse(localStorage.getItem(DRAFT_KEY) || "{}");
    for (const k in d) if (byKey[k]) applyDoc(byKey[k], d[k]);
  } catch (e) {}
}
function applyDoc(s, v) {
  for (const k of ["x", "y", "deg"]) if (Number.isFinite(Number(v[k])) && v[k] !== null) s[k] = Number(v[k]);
  s.ypp = lockedYpp(s);   // a saved scale is ignored: the size stays the mesh's
  if (typeof v.apart === "boolean") s.apart = v.apart;
  if (typeof v.done === "boolean") s.done = v.done;
  if (typeof v.note === "string") s.note = v.note;
}
function onDb(d) {
  db = d; dbState = d ? "ok" : "none";
  if (!d) { loadDraft(); afterChange(); setStatus(); return; }
  d.collection("world").onSnapshot(snapshot => {
    for (const doc of snapshot.docs) {
      if (!doc.exists || !lands[doc.id] || landBusy(doc.id)) continue;
      applyLand(doc.id, doc.data());
    }
    afterChange();
  }, e => { lastError = (e && e.message) || String(e); setStatus(); });
  d.collection("sheets").onSnapshot(snapshot => {
    for (const doc of snapshot.docs) {
      if (!doc.exists) continue;
      const s = byKey[doc.id];
      if (!s || busy(s)) continue;
      applyDoc(s, Object.assign({}, doc.data()));
    }
    afterChange();
  }, e => { lastError = (e && e.message) || String(e); setStatus(); });
  for (const L in lands) if (landDirty[L]) sendLand(L);
  for (const s of sheets) if (s.dirty) flush(s.key);
  setStatus();
}

// ---------- drawing ----------
// Leave out ring segments that run along the picture's frame (both ends within 0.035 of the same edge).
const EDGE = 0.035;
function onFrame(u0, v0, u1, v1) {
  return (u0 < EDGE && u1 < EDGE) || (u0 > 1 - EDGE && u1 > 1 - EDGE) || (v0 < EDGE && v1 < EDGE) || (v0 > 1 - EDGE && v1 > 1 - EDGE);
}
function coastPath(c, s) {
  for (const ring of s.coast) {
    const n = ring.length >> 1; let pen = false;
    for (let i = 0; i < n; i++) {
      const j = (i + 1) % n;
      if (n < 2 || onFrame(ring[2 * i], ring[2 * i + 1], ring[2 * j], ring[2 * j + 1])) { pen = false; continue; }
      if (!pen) { const p = coastLocal(s, ring[2 * i], ring[2 * i + 1]); c.moveTo(p[0], p[1]); }
      const q = coastLocal(s, ring[2 * j], ring[2 * j + 1]); c.lineTo(q[0], q[1]); pen = true;
    }
  }
}
function drawLinks() {
  for (const l of data.links || []) {
    const A = byKey[l.a.key], B = byKey[l.b.key];
    if (!A || !B || (!showTowns && (A.kind === "town" || B.kind === "town"))) continue;
    const pa = localToWorld(A, ...coastLocal(A, l.a.u, l.a.v)), pb = localToWorld(B, ...coastLocal(B, l.b.u, l.b.v));
    const ok = Math.hypot(pa[0] - pb[0], pa[1] - pb[1]) <= 3;
    ctx.globalAlpha = l.loose ? 0.55 : 1;
    ctx.strokeStyle = ctx.fillStyle = ok ? "#1f9d3a" : MAGENTA;
    ctx.lineWidth = (l.loose ? 1 : 2) / view.z;
    ctx.setLineDash([6 / view.z, 4 / view.z]);
    ctx.beginPath(); ctx.moveTo(pa[0], pa[1]); ctx.lineTo(pb[0], pb[1]); ctx.stroke();
    ctx.setLineDash([]);
    for (const p of [pa, pb]) { ctx.beginPath(); ctx.arc(p[0], p[1], 3.5 / view.z, 0, Math.PI * 2); ctx.fill(); }
    ctx.globalAlpha = 1;
  }
}
function requestDraw() { if (!raf) raf = requestAnimationFrame(draw); }
function ordered() {
  return sheets.filter(s => s.kind !== "town").concat(showTowns ? sheets.filter(s => s.kind === "town") : []);
}
function draw() {
  raf = 0;
  if (!data) return;       // the first resize can ask for a frame before the map data has loaded
  ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
  ctx.clearRect(0, 0, W, H);
  ctx.imageSmoothingQuality = "high";
  ctx.save();
  ctx.setTransform(dpr * view.z, 0, 0, dpr * view.z, dpr * (W / 2 - view.cx * view.z), dpr * (H / 2 - view.cy * view.z));
  const ww = data.world.w, wh = data.world.h;
  if (worldImg && worldImg.complete && worldImg.naturalWidth) ctx.drawImage(worldImg, 0, 0, ww, wh);
  else { ctx.fillStyle = "#e8cd8c"; ctx.fillRect(0, 0, ww, wh); }
  const list = ordered();
  ctx.globalAlpha = opacity;
  for (const s of list) {
    if (!s.img || !s.img.complete || !s.img.naturalWidth) continue;
    ctx.save();
    ctx.translate(s.x, s.y); ctx.rotate(rad(s.deg));
    ctx.drawImage(s.img, -sw(s) / 2, -sh(s) / 2, sw(s), sh(s));
    ctx.restore();
  }
  ctx.globalAlpha = 1;
  if (showCoast) {
    ctx.lineJoin = "round";
    for (const s of list) {
      if (!s.coast.length) continue;
      ctx.save();
      ctx.translate(s.x, s.y); ctx.rotate(rad(s.deg));
      ctx.beginPath(); coastPath(ctx, s);
      ctx.strokeStyle = "rgba(255,255,255,.75)"; ctx.lineWidth = 4 / view.z; ctx.stroke();
      ctx.strokeStyle = MAGENTA; ctx.lineWidth = 2 / view.z; ctx.stroke();
      ctx.restore();
    }
  }
  if (showLinks) drawLinks();
  ctx.restore();
  if (sel) drawSelection();
}
function handles(s) {
  const w = sw(s) / 2, h = sh(s) / 2;
  const corners = [[-w, -h], [w, -h], [w, h], [-w, h]].map(p => toScreen(...localToWorld(s, p[0], p[1])));
  const top = toScreen(...localToWorld(s, 0, -h));
  const rot = toScreen(...localToWorld(s, 0, -h - 36 / view.z));
  return { corners, top, rot };
}
function drawSelection() {
  const hd = handles(sel);
  ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
  const trace = () => { ctx.beginPath(); hd.corners.forEach((p, i) => i ? ctx.lineTo(p[0], p[1]) : ctx.moveTo(p[0], p[1])); ctx.closePath(); };
  trace(); ctx.strokeStyle = "#fff"; ctx.lineWidth = 4; ctx.stroke();
  trace(); ctx.strokeStyle = MAGENTA; ctx.lineWidth = 2; ctx.stroke();
  ctx.beginPath(); ctx.moveTo(hd.top[0], hd.top[1]); ctx.lineTo(hd.rot[0], hd.rot[1]);
  ctx.strokeStyle = "#fff"; ctx.lineWidth = 4; ctx.stroke();
  ctx.strokeStyle = MAGENTA; ctx.lineWidth = 2; ctx.stroke();
  ctx.beginPath(); ctx.arc(hd.rot[0], hd.rot[1], 9, 0, Math.PI * 2);
  ctx.fillStyle = "#fff"; ctx.fill(); ctx.strokeStyle = MAGENTA; ctx.lineWidth = 2; ctx.stroke();
}
function resize() {
  const r = stage.getBoundingClientRect();
  W = Math.max(1, r.width); H = Math.max(1, r.height);
  dpr = window.devicePixelRatio || 1;
  canvas.width = Math.round(W * dpr); canvas.height = Math.round(H * dpr);
  requestDraw();
}
function fit() {
  view.z = Math.min(W / data.world.w, H / data.world.h) * 0.98;
  view.cx = data.world.w / 2; view.cy = data.world.h / 2;
  requestDraw();
}
function focusSheet(s) {
  const c = Math.abs(Math.cos(rad(s.deg))), n = Math.abs(Math.sin(rad(s.deg)));
  const bw = sw(s) * c + sh(s) * n, bh = sw(s) * n + sh(s) * c;
  view.z = 0.7 * Math.min(W / bw, H / bh);
  view.cx = s.x; view.cy = s.y;
  requestDraw();
}

// ---------- selection and hit tests ----------
function inside(s, wx, wy) {
  const l = worldToLocal(s, wx, wy);
  return Math.abs(l[0]) <= sw(s) / 2 && Math.abs(l[1]) <= sh(s) / 2;
}
function hit(wx, wy) {
  let best = null, area = Infinity;
  for (const s of ordered()) {
    if (inside(s, wx, wy)) {
      const a = sw(s) * sh(s);
      if (a <= area) { area = a; best = s; }
    }
  }
  return best;
}
function handleAt(sx, sy, touch) {
  if (!sel) return null;
  const hd = handles(sel), r = touch ? 24 : 15;
  const d = p => Math.hypot(p[0] - sx, p[1] - sy);
  if (d(hd.rot) <= r) return "rotate";
  return null;
}
function select(s, centre) {
  if (sel === s && !centre) return;
  sel = s;
  if (s) {
    const h = "#map-" + s.key.replace(/_/g, "-");
    if (location.hash !== h) location.hash = h;
  } else if (location.hash) history.replaceState(null, "", location.pathname + location.search);
  if (s && centre) focusSheet(s);
  updateSel(); renderTicks(); requestDraw();
}
function fromHash() {
  const m = /^#map-([\w-]+)$/.exec(location.hash);
  if (!m) return;
  const s = byKey[m[1].replace(/-/g, "_")];
  if (s && s !== sel) select(s, true);
}

// ---------- pointer ----------
function pos(e) { const r = canvas.getBoundingClientRect(); return [e.clientX - r.left, e.clientY - r.top]; }
canvas.addEventListener("pointerdown", e => {
  canvas.setPointerCapture(e.pointerId);
  const p = pos(e); pointers.set(e.pointerId, p);
  if (pointers.size === 2) {
    if (drag && drag.group) endEdit(0);
    const [a, b] = [...pointers.values()];
    const mid = [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2];
    pinch = { d0: Math.hypot(a[0] - b[0], a[1] - b[1]) || 1, z0: view.z, anchor: toWorld(mid[0], mid[1]) };
    drag = { type: "none" };
    return;
  }
  if (pointers.size > 2) return;
  const touch = e.pointerType === "touch";
  const w = toWorld(p[0], p[1]);
  const h = handleAt(p[0], p[1], touch);
  const base = { p0: p, w0: w, moved: false };
  if (h) {
    const g = members(sel); beginEdit(g);
    const b = edit.before.get(sel.key);
    drag = Object.assign(base, { type: h, group: g, b, a0: Math.atan2(w[1] - sel.y, w[0] - sel.x) });
    return;
  }
  const hs = hit(w[0], w[1]);
  // a drag that starts anywhere on the selected map moves it, even under a smaller map; a plain click
  // there still picks the smaller map on top (on release)
  if (sel && inside(sel, w[0], w[1])) {
    const g = members(sel); beginEdit(g);
    drag = Object.assign(base, { type: "move", group: g, b: edit.before.get(sel.key), hs });
  } else {
    drag = Object.assign(base, { type: "pan", hs, cx0: view.cx, cy0: view.cy });
  }
});
canvas.addEventListener("pointermove", e => {
  const p = pos(e);
  if (!pointers.has(e.pointerId)) { hover(p, e); return; }
  pointers.set(e.pointerId, p);
  if (pinch && pointers.size === 2) {
    const [a, b] = [...pointers.values()];
    const mid = [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2];
    view.z = Math.min(8, Math.max(0.03, pinch.z0 * Math.hypot(a[0] - b[0], a[1] - b[1]) / pinch.d0));
    view.cx = pinch.anchor[0] - (mid[0] - W / 2) / view.z;
    view.cy = pinch.anchor[1] - (mid[1] - H / 2) / view.z;
    requestDraw(); return;
  }
  if (!drag || drag.type === "none") return;
  if (Math.hypot(p[0] - drag.p0[0], p[1] - drag.p0[1]) > 4) drag.moved = true;
  const w = toWorld(p[0], p[1]), b = drag.b;
  if (drag.type === "pan") {
    if (!drag.moved) return;
    view.cx = drag.cx0 - (p[0] - drag.p0[0]) / view.z;
    view.cy = drag.cy0 - (p[1] - drag.p0[1]) / view.z;
    requestDraw(); return;
  }
  if (!drag.moved) return;
  const pose = { x: b.x, y: b.y, deg: b.deg, ypp: b.ypp };
  if (drag.type === "move") { pose.x = b.x + w[0] - drag.w0[0]; pose.y = b.y + w[1] - drag.w0[1]; }
  else if (drag.type === "rotate") {
    pose.deg = b.deg + (Math.atan2(w[1] - b.y, w[0] - b.x) - drag.a0) * 180 / Math.PI;
    if (e.shiftKey) pose.deg = Math.round(pose.deg);
  }
  applyPose(sel, pose, edit.before);
  updateFields(); requestDraw();
});
function release(e) {
  const had = pointers.delete(e.pointerId);
  if (!had) return;
  if (pointers.size < 2) pinch = null;
  if (pointers.size === 1 && drag && drag.type === "none") return;
  if (pointers.size > 0) return;
  const d = drag; drag = null;
  if (!d) return;
  if (d.group) {
    endEdit(0);
    if (d.type === "move" && !d.moved && e.type === "pointerup" && d.hs && d.hs !== sel) select(d.hs);
  } else if (d.type === "pan" && !d.moved && e.type === "pointerup") select(d.hs || null);
}
canvas.addEventListener("pointerup", release);
canvas.addEventListener("pointercancel", release);
canvas.addEventListener("wheel", e => {
  e.preventDefault();
  const p = pos(e), w = toWorld(p[0], p[1]);
  view.z = Math.min(8, Math.max(0.03, view.z * Math.exp(-e.deltaY * 0.0015)));
  view.cx = w[0] - (p[0] - W / 2) / view.z;
  view.cy = w[1] - (p[1] - H / 2) / view.z;
  requestDraw();
}, { passive: false });
function hover(p, e) {
  const h = handleAt(p[0], p[1], false);
  let c = "grab";
  if (h === "rotate") c = "crosshair";
  else if (sel) { const w = toWorld(p[0], p[1]); if (inside(sel, w[0], w[1])) c = "move"; }
  canvas.style.cursor = c;
}

// ---------- keyboard ----------
window.addEventListener("keydown", e => {
  const t = e.target, tag = t && t.tagName;
  if (tag === "INPUT" && t.type !== "checkbox" && t.type !== "range" || tag === "TEXTAREA" || tag === "SELECT") return;
  const k = e.key, mod = e.ctrlKey || e.metaKey;
  if (mod && (k === "z" || k === "Z")) { e.preventDefault(); if (e.shiftKey) redo(); else undo(); return; }
  if (mod && (k === "y" || k === "Y")) { e.preventDefault(); redo(); return; }
  if (mod || e.altKey) return;
  if (k === "Escape") { select(null); return; }
  if (!sel) return;
  // [ and ]: the world map smaller or larger under the selected map's land, 0.5% a press (Shift: 2%)
  if (k === "[" || k === "]" || k === "{" || k === "}") {
    e.preventDefault();
    const d = (e.shiftKey ? 0.02 : 0.005) * (k === "[" || k === "{" ? -1 : 1);
    scaleLand(sel.land, lands[sel.land].k + d, true);
    return;
  }
  const step = e.shiftKey ? 10 : 1, tn = e.shiftKey ? 2 : 0.5;
  let fn = null;
  const mv = (dx, dy) => b => { const q = b.get(sel.key); applyPose(sel, { x: q.x + dx, y: q.y + dy, deg: q.deg, ypp: q.ypp }, b); };
  if (k === "ArrowLeft") fn = mv(-step, 0);
  else if (k === "ArrowRight") fn = mv(step, 0);
  else if (k === "ArrowUp") fn = mv(0, -step);
  else if (k === "ArrowDown") fn = mv(0, step);
  else if (k === "q" || k === "Q") fn = b => { const q = b.get(sel.key); applyPose(sel, { x: q.x, y: q.y, deg: q.deg - tn, ypp: q.ypp }, b); };
  else if (k === "e" || k === "E") fn = b => { const q = b.get(sel.key); applyPose(sel, { x: q.x, y: q.y, deg: q.deg + tn, ypp: q.ypp }, b); };
  if (!fn) return;
  e.preventDefault();
  doEdit(sel, fn, 600, true);
});

// ---------- panel ----------
const F = { x: $("f-x"), y: $("f-y"), deg: $("f-deg") };
const fmt = { x: 1, y: 1, deg: 2 };
function updateFields() {
  if (!sel) return;
  for (const k in F) if (document.activeElement !== F[k]) F[k].value = sel[k].toFixed(fmt[k]);
}
function scaleText(s) {
  return "Size locked to the game's zone mesh. To fit it, scale the world map under it: " + data.lands[s.land] +
    " world map at " + pct(lands[s.land].k) + "% ([ and ] keys).";
}
const pct = k => (Math.round(k * 1000) / 10).toFixed(1);
const yppText = L => (Math.round(landY0[L] * lands[L].k * 100) / 100).toFixed(2) + " yalms to a world-map pixel";
// one row per land: the world map's size under that land's maps, in % of its start
function renderLands() {
  const box = $("lands"); box.textContent = "";
  for (const L in data.lands) {
    const row = document.createElement("div"); row.className = "wrow"; row.dataset.land = L;
    const name = document.createElement("label"); name.className = "wname"; name.textContent = data.lands[L];
    name.htmlFor = "w-" + L;
    const ctl = document.createElement("div"); ctl.className = "wctl";
    const btn = (txt, d, label) => {
      const b = document.createElement("button"); b.type = "button"; b.className = "btn wbtn"; b.textContent = txt;
      b.setAttribute("aria-label", label + ", " + data.lands[L]);
      b.addEventListener("click", e => scaleLand(L, lands[L].k + d * (e.shiftKey ? 0.02 : 0.005), true));
      return b;
    };
    const inp = document.createElement("input"); inp.type = "number"; inp.id = "w-" + L; inp.step = "0.1"; inp.min = "25"; inp.max = "400";
    inp.inputMode = "decimal";
    inp.addEventListener("change", () => {
      const v = Number(inp.value);
      if (inp.value === "" || !Number.isFinite(v) || v <= 0) { updateLandFields(); return; }
      scaleLand(L, v / 100, false); updateLandFields();
    });
    const unit = document.createElement("span"); unit.textContent = "%";
    ctl.append(btn("\u2212", -1, "World map smaller"), inp, unit, btn("+", 1, "World map larger"));
    const note = document.createElement("div"); note.className = "meta wypp";
    row.append(name, ctl, note);
    box.appendChild(row);
  }
  updateLandFields();
}
function updateLandFields() {
  for (const row of $("lands").querySelectorAll(".wrow")) {
    const L = row.dataset.land, inp = row.querySelector("input");
    if (document.activeElement !== inp) inp.value = pct(lands[L].k);
    row.querySelector(".wypp").textContent = yppText(L);
  }
}
function updateSel() {
  $("sel").hidden = !sel;
  if (!sel) return;
  $("sel-name").textContent = sel.name;
  $("sel-sub").textContent = sel.sub || "";
  updateFields();
  const multi = sheets.filter(t => t.zone === sel.zone).length > 1;
  $("link-row").hidden = !multi;
  $("f-link").checked = !sel.apart;
  $("f-done").checked = !!sel.done;
  if (document.activeElement !== $("f-note")) $("f-note").value = sel.note || "";
  $("sel-scale").textContent = scaleText(sel);
}
for (const k in F) {
  F[k].addEventListener("change", () => {
    if (!sel) return;
    const v = Number(F[k].value);
    if (!Number.isFinite(v) || F[k].value === "") { updateFields(); return; }
    doEdit(sel, b => {
      const q = b.get(sel.key), pose = { x: q.x, y: q.y, deg: q.deg, ypp: q.ypp };
      pose[k] = v; applyPose(sel, pose, b);
    }, 0);
    F[k].value = sel[k].toFixed(fmt[k]);
  });
}
$("f-link").addEventListener("change", () => {
  if (!sel) return;
  doEdit(sel, () => { sel.apart = !$("f-link").checked; }, 0);
});
$("f-done").addEventListener("change", () => {
  if (!sel) return;
  doEdit(sel, () => { sel.done = $("f-done").checked; }, 0);
});
let noteBefore = null;
$("f-note").addEventListener("input", () => {
  if (!sel) return;
  if (!noteBefore) noteBefore = { s: sel, v: sel.note };
  sel.note = $("f-note").value;
  save(sel.key, 800);
});
$("f-note").addEventListener("change", () => {
  const nb = noteBefore; noteBefore = null;
  if (!nb || nb.v === nb.s.note) return;
  const before = snap(nb.s); before.note = nb.v;
  undoStack.push({ entries: [{ key: nb.s.key, before, after: snap(nb.s) }], merge: false, at: Date.now() });
  redoStack = []; afterChange();
});
$("reset").addEventListener("click", () => {
  if (!sel) return;
  doEdit(sel, b => {
    // return every linked sheet to its start pose
    for (const t of members(sel)) { const p = start(t); t.x = p.x; t.y = p.y; t.deg = p.deg; t.ypp = lockedYpp(t); }
  }, 0);
});
$("opacity").addEventListener("input", e => { opacity = Number(e.target.value); requestDraw(); });
$("show-coast").addEventListener("change", e => { showCoast = e.target.checked; requestDraw(); });
$("show-links").addEventListener("change", e => { showLinks = e.target.checked; requestDraw(); });
$("show-towns").addEventListener("change", e => { showTowns = e.target.checked; if (!showTowns && sel && sel.kind === "town") select(null); requestDraw(); });
$("fit").addEventListener("click", fit);
$("undo").addEventListener("click", undo);
$("redo").addEventListener("click", redo);
$("search").addEventListener("input", renderList);
$("copy").addEventListener("click", () => {
  const world = {}; for (const L in lands) world[L] = landData(L);
  const text = JSON.stringify(Object.assign(placements(), { world }), null, 1);
  const fail = () => { $("dlg-text").value = text; $("dialog").hidden = false; $("dlg-text").focus(); $("dlg-text").select(); };
  try {
    navigator.clipboard.writeText(text).then(() => { $("status").textContent = "Placements copied"; setTimeout(setStatus, 2000); }, fail);
  } catch (e) { fail(); }
});
$("dlg-close").addEventListener("click", () => { $("dialog").hidden = true; });

function renderList() {
  const q = $("search").value.trim().toLowerCase(), box = $("list");
  box.textContent = "";
  for (const land in data.lands) {
    const mine = sheets.filter(s => s.land === land && (!q || (s.name + " " + s.sub).toLowerCase().includes(q)));
    if (!mine.length) continue;
    const h = document.createElement("h2"); h.className = "land-h"; h.textContent = data.lands[land]; box.appendChild(h);
    for (const kind of ["field", "town"]) {
      const ks = mine.filter(s => (s.kind === "town") === (kind === "town"));
      if (!ks.length) continue;
      const kh = document.createElement("div"); kh.className = "meta kind-h"; kh.textContent = kind === "field" ? "Fields" : "Towns"; box.appendChild(kh);
      const rows = document.createElement("div"); rows.className = "rows";
      for (const s of ks) {
        const b = document.createElement("button"); b.type = "button"; b.className = "row"; b.dataset.key = s.key;
        const n = document.createElement("span"); n.textContent = s.name; b.appendChild(n);
        if (s.sub) { const u = document.createElement("span"); u.className = "sub"; u.textContent = s.sub; b.appendChild(u); }
        const t = document.createElement("span"); t.className = "tick"; t.textContent = "\u2713"; t.hidden = !s.done; b.appendChild(t);
        b.addEventListener("click", () => select(byKey[s.key], true));
        rows.appendChild(b);
      }
      box.appendChild(rows);
    }
  }
  renderTicks();
}
function renderTicks() {
  for (const b of $("list").querySelectorAll(".row")) {
    const s = byKey[b.dataset.key];
    b.querySelector(".tick").hidden = !s.done;
    if (s === sel) b.setAttribute("aria-current", "true"); else b.removeAttribute("aria-current");
  }
}

// ---------- markup image ----------
let dl = null;
function say(t) { $("status").textContent = t; setTimeout(setStatus, 3000); }
function markupCanvas() {
  const c = document.createElement("canvas"); c.width = data.world.w; c.height = data.world.h;
  const x = c.getContext("2d");
  if (worldImg && worldImg.naturalWidth) x.drawImage(worldImg, 0, 0, c.width, c.height);
  for (const s of sheets) {
    if (!s.coast.length) continue;
    x.save(); x.translate(s.x, s.y); x.rotate(rad(s.deg));
    if (s.kind !== "town") {
      x.beginPath();
      for (const ring of s.coast) {
        for (let i = 0; i + 1 < ring.length; i += 2) {
          const p = coastLocal(s, ring[i], ring[i + 1]);
          if (i === 0) x.moveTo(p[0], p[1]); else x.lineTo(p[0], p[1]);
        }
        x.closePath();
      }
      x.fillStyle = "rgba(40,160,60,0.18)"; x.fill("evenodd");
    }
    x.beginPath(); coastPath(x, s);
    x.strokeStyle = MAGENTA; x.lineWidth = 3; x.lineJoin = "round";
    x.setLineDash(s.done ? [] : [12, 8]); x.stroke();
    x.restore();
  }
  return c;
}
$("markup").addEventListener("click", () => {
  if (!dl) return;
  markupCanvas().toBlob(async blob => {
    try { await dl.save({ filename: "vanadiel-coast-markup.png", data: blob }); say("Markup image saved"); }
    catch (e) { say(e && e.code === "declined" ? "Download cancelled" : "Couldn't save the image: " + ((e && (e.message || e.code)) || "unknown error")); }
  }, "image/png");
});
function initDownloads() {
  Promise.resolve().then(() => (window.claude && window.claude.use) ? window.claude.use("downloads") : null)
    .then(d => { dl = d || null; }, () => { dl = null; })
    .then(() => { $("markup").hidden = !dl; $("markup-note").hidden = !!dl; });
}

// ---------- loading ----------
function loadImages() {
  let n = 0; const total = sheets.length + 1;
  const tick = () => { n++; $("loading").textContent = "Loading maps " + n + "/" + total; if (n >= total) $("loading").hidden = true; requestDraw(); };
  const mk = (src, set) => {
    const im = new Image(); im.onload = tick; im.onerror = tick; im.src = src; set(im);
  };
  mk(data.world.img, im => { worldImg = im; });
  const order = sheets.filter(s => s.kind !== "town").concat(sheets.filter(s => s.kind === "town"));
  for (const s of order) mk(s.imgSrc, im => { s.img = im; });
}

// ---------- boot ----------
function begin(saved) {
  fetch("data/coast.json").then(r => r.json()).then(d => {
    data = d;
    sheets = d.sheets.map(s => Object.assign({}, s, {
      imgSrc: s.img, img: null, pose0: s.pose.slice(), apart0: !!s.apart, apart: !!s.apart,
      x: s.pose[0], y: s.pose[1], deg: s.pose[2], ypp: s.pose[3], done: false, note: "", dirty: false, coast: s.coast || []
    }));
    byKey = {}; for (const s of sheets) byKey[s.key] = s;
    lands = {}; landY0 = {};
    for (const L in d.lands) {
      lands[L] = { k: 1, tx: 0, ty: 0 };
      const s0 = sheets.find(s => s.land === L); landY0[L] = s0 ? s0.pose0[3] : 1;
    }
    resize(); fit();
    renderList(); renderLands();
    if (saved.lands) for (const L in saved.lands) if (lands[L]) {
      applyLand(L, saved.lands[L]);
      if (lands[L].k !== 1 || lands[L].tx || lands[L].ty) landDirty[L] = true;
    }
    if (saved.view) { view = Object.assign(view, saved.view); }
    if (typeof saved.opacity === "number") { opacity = saved.opacity; $("opacity").value = opacity; }
    if (typeof saved.showCoast === "boolean") { showCoast = saved.showCoast; $("show-coast").checked = showCoast; }
    if (typeof saved.showLinks === "boolean") { showLinks = saved.showLinks; $("show-links").checked = showLinks; }
    if (typeof saved.showTowns === "boolean") { showTowns = saved.showTowns; $("show-towns").checked = showTowns; }
    if (saved.edits) for (const k in saved.edits) if (byKey[k]) { applyDoc(byKey[k], saved.edits[k]); byKey[k].dirty = true; }
    if (saved.selected && byKey[saved.selected]) sel = byKey[saved.selected];
    fromHash();
    updateSel(); renderTicks(); afterChange();
    loadImages(); initDownloads();
    Promise.resolve().then(() => (window.claude && window.claude.use) ? window.claude.use("db") : null)
      .then(d2 => onDb(d2 || null), () => onDb(null));
    window.claude?.hot?.snapshot(() => ({
      view: Object.assign({}, view), selected: sel ? sel.key : null, opacity, showCoast, showTowns, showLinks,
      edits: placements(), lands: JSON.parse(JSON.stringify(lands))
    }));
  }).catch(e => { $("loading").textContent = "Couldn't load map data: " + e.message; });
}
new ResizeObserver(resize).observe(stage);
window.addEventListener("hashchange", fromHash);
if (window.claude?.hot?.ready) window.claude.hot.ready(begin); else begin(window.claude?.hot?.data ?? {});
}
