// Vana'diel zone atlas viewer. Plain script, no dependencies.
// Data: data/atlas.json (see the data contract), data/shapes.json (what each map is cropped to in the
// patchwork), data/outlines.json on demand. x is east, z is north, in yalms.
{
  'use strict';

  const KIND_RANK = { field: 0, city: 1, dungeon: 2, arena: 3 };
  const DIM = 0.55;
  const SEARCH_DIM = 0.25;
  const ANIM_MS = 700;
  const PULSE_MS = 2600;
  const FULL_RATIO = 1.15;   // a full picture is worth loading once it is drawn this much bigger than its thumb
  const FULL_JOBS = 6;       // full pictures in flight at once
  const DOTS_BELOW = 0.09;   // px a yalm (a field's map 270 px wide) under which markers are dots
  const SHARED_FRAME = ['present', 'past']; // layers whose lands sit in the same places
  const WAY_TIP = { airship: 'By airship to ', ship: 'By ship to ', door: 'Through the door to ',
    maw: 'Through the Cavernous Maw to ', warp: 'Warp to ' };
  const WAY_SUB = { airship: 'by airship', ship: 'by ship', door: 'through a door',
    maw: 'through a Cavernous Maw', warp: 'by warp' };
  const reduceMotion = window.matchMedia('(prefers-reduced-motion: reduce)');

  const $ = (id) => document.getElementById(id);
  const canvas = $('map');
  const ctx = canvas.getContext('2d');
  const stage = $('stage');
  const tip = $('tip');
  const panel = $('panel');
  const panelBody = $('panel-body');

  let atlas = null;
  const zoneById = {};
  const zoneBySlug = {};
  const lineById = {};
  const sheetByKey = {};
  const LD = {};             // layer id -> what belongs to that layer (see buildData)
  const wayEnds = {};        // zone id -> the way ends in that zone
  const nameN = {};          // zone id -> normalised name, for searching
  // sheet key -> { img, x, y, w, h: its place in img, st: 0 loading | 1 ready | 2 failed, clip: { img, x, y } }
  const thumbE = {};
  const thumbFile = {};      // file -> { img, st, then }: a thumb file holds one map or many
  const fullE = {};          // sheet key -> { img, st, last }
  const bloom = {};          // zone id -> { v: 0 cropped .. 1 whole, from, to, t0, sheets }: maps opening or closing
  const boxCache = {};       // sheet key -> world corners of what the patchwork shows of it
  const zmCache = {}, smCache = {}, cwCache = {}, lwCache = {}, p2zCache = {};
  let outlines = null, outlinesLoading = false;
  let baseOrder = [];
  let W = 0, H = 0, dpr = 1;
  let frame = 0;             // draw counter, for "least recently drawn"
  let wantFull = [];         // full pictures the last frame asked for, most urgent first
  let fullBusy = 0;

  const view = { x: 0, z: 0, s: 0.1, phi: 0 };
  const state = {
    layer: null,      // layer id
    focus: null,      // zone id or null
    sheetKey: {},     // zone id -> chosen sheet key (floor tab)
    hoverZone: null,
    hoverLine: null,
    hoverWay: null,
    pulse: null,      // {X, Z, t0}
    note: '',
    query: '', match: null,  // search text; ids of zones matching it (null: not searching)
    links: true, labels: true, mesh: false,
    anim: null,
    autoFit: true,
    minS: 0.01, maxS: 12
  };
  const openRegions = {};    // layer|region -> the user's choice, kept for the page's life

  // ---------- affine helpers: [a, b, c, d, e, f], canvas convention ----------
  // x' = a x + c y + e ; y' = b x + d y + f
  function mul(A, B) { // apply B first, then A
    return [
      A[0] * B[0] + A[2] * B[1], A[1] * B[0] + A[3] * B[1],
      A[0] * B[2] + A[2] * B[3], A[1] * B[2] + A[3] * B[3],
      A[0] * B[4] + A[2] * B[5] + A[4], A[1] * B[4] + A[3] * B[5] + A[5]
    ];
  }
  function apply(m, x, y) { return [m[0] * x + m[2] * y + m[4], m[1] * x + m[3] * y + m[5]]; }
  function setT(m) { ctx.setTransform(m[0], m[1], m[2], m[3], m[4], m[5]); }

  // pixel (u,v) -> zone: x = x0 + u/ppy, z = z0 - v/ppy
  function pixelToZone(sh) {
    return p2zCache[sh.key] || (p2zCache[sh.key] = [1 / sh.ppy, 0, 0, -1 / sh.ppy, sh.x0, sh.z0]);
  }
  // zone -> world: k R(theta) * (p - c) + c + t   (poses never change, so keep the matrix)
  // k: the world map draws some lands bigger than others, so each land has a scale of its own
  function zoneScale(z) { return z.pose.s || 1; }
  function poseMatrix(p) {
    const k = p.s || 1, c = k * Math.cos(p.theta), s = k * Math.sin(p.theta);
    return [c, s, -s, c,
      p.cx + p.tx - (c * p.cx - s * p.cz),
      p.cz + p.tz - (s * p.cx + c * p.cz)];
  }
  function zoneToWorld(z) { return zmCache[z.id] || (zmCache[z.id] = poseMatrix(z.pose)); }
  // A sheet that draws a place apart from the rest of its zone (Purgonorgo Isle on Bibiki Bay's
  // second map, the far shore on Bhaflau's) has a pose of its own; zone lines on its floor follow it.
  function sheetPose(z, sh) { return sh.pose || z.pose; }
  function sheetToWorld(z, sh) { return sh.pose ? (smCache[sh.key] || (smCache[sh.key] = poseMatrix(sh.pose))) : zoneToWorld(z); }
  function floorSheet(z, floor) { return floor == null ? null : z.sheets.find((s) => s.pose && s.floor === floor) || null; }
  function floorPose(z, floor) { const sh = floorSheet(z, floor); return sh ? sh.pose : z.pose; }
  // world -> screen (css px) for the current camera
  function worldToScreen() {
    const c = Math.cos(view.phi), s = Math.sin(view.phi), k = view.s;
    return [k * c, -k * s, -k * s, -k * c,
      W / 2 - k * c * view.x + k * s * view.z,
      H / 2 + k * s * view.x + k * c * view.z];
  }
  function screenToWorld(sx, sy) {
    const c = Math.cos(view.phi), s = Math.sin(view.phi);
    const a = (sx - W / 2) / view.s, b = -(sy - H / 2) / view.s;
    return [view.x + c * a + s * b, view.z - s * a + c * b];
  }
  function worldToZoneXY(z, X, Z, pose) { // inverse of zoneToWorld (or of a sheet's own pose)
    const p = pose || z.pose, k = p.s || 1, c = Math.cos(p.theta) / k, s = Math.sin(p.theta) / k;
    const dx = X - p.cx - p.tx, dz = Z - p.cz - p.tz;
    return [c * dx + s * dz + p.cx, -s * dx + c * dz + p.cz];
  }
  function zoneWorldPt(z, x, zz, floor) {
    const sh = floorSheet(z, floor);
    return apply(sh ? sheetToWorld(z, sh) : zoneToWorld(z), x, zz);
  }
  function lineWorld(l) { return lwCache[l.id] || (lwCache[l.id] = zoneWorldPt(zoneById[l.zone], l.x, l.z, l.floor)); }
  function lineWorldDir(l) {
    const t = floorPose(zoneById[l.zone], l.floor).theta, c = Math.cos(t), s = Math.sin(t);
    return [c * l.dir[0] - s * l.dir[1], s * l.dir[0] + c * l.dir[1]];
  }
  function worldToScreenPt(X, Z) { return apply(worldToScreen(), X, Z); }
  function dirToScreen(dx, dz) { // world direction -> unit screen direction
    const c = Math.cos(view.phi), s = Math.sin(view.phi);
    const x = c * dx - s * dz, y = -(s * dx + c * dz);
    const n = Math.hypot(x, y) || 1;
    return [x / n, y / n];
  }

  // ---------- colours (canvas cannot take var() or light-dark()) ----------
  const probe = document.createElement('span');
  probe.hidden = true;
  document.body.appendChild(probe);
  function css(name) {
    probe.style.color = 'var(' + name + ')';
    return getComputedStyle(probe).color;
  }

  // ---------- layers and sheets ----------
  function cur() { return LD[state.layer]; }
  function sharesFrame(a, b) { return SHARED_FRAME.includes(a) && SHARED_FRAME.includes(b); }
  function layerHash(id) { return id === atlas.layers[0].id ? 'patchwork' : id; }

  function activeSheet(z) {
    const k = state.sheetKey[z.id];
    let s = k && z.sheets.find((x) => x.key === k);
    if (!s) s = z.sheets.find((x) => x.overview) || z.sheets[0];
    return s;
  }
  function shownSheets(z) {
    if (state.focus === z.id) {
      const k = state.sheetKey[z.id];
      const s = k && z.sheets.find((x) => x.key === k);
      if (s) return [s];
      const ov = z.sheets.filter((x) => x.overview);
      return ov.length ? ov : z.sheets.slice(0, 1);
    }
    return z.sheets.filter((x) => x.overview);
  }
  function sheetCornersZone(sh) {
    const m = pixelToZone(sh);
    return [apply(m, 0, 0), apply(m, sh.w, 0), apply(m, sh.w, sh.h), apply(m, 0, sh.h)];
  }
  function sheetCornersWorld(z, sh) {
    if (cwCache[sh.key]) return cwCache[sh.key];
    const m = sheetToWorld(z, sh);
    return (cwCache[sh.key] = sheetCornersZone(sh).map((p) => apply(m, p[0], p[1])));
  }
  // first non-empty of the named polygon sets, else the sheet rectangle
  function polysFor(sh, order) {
    for (const name of order) if (sh[name] && sh[name].length) return sh[name];
    return [sheetCornersZone(sh)];
  }
  // ---------- crop shapes: rings in zone yalms, read even-odd so a ring in a ring is a hole ----------
  function setShapes(shapes) {
    const rings = (flat) => (flat || []).map((r) => {
      const out = [];
      for (let i = 0; i < r.length; i += 2) out.push([r[i], r[i + 1]]);
      return out;
    });
    const path = (rs) => {
      const p = new Path2D();
      for (const r of rs) { r.forEach((q, i) => (i ? p.lineTo(q[0], q[1]) : p.moveTo(q[0], q[1]))); p.closePath(); }
      return p;
    };
    for (const sh of Object.values(sheetByKey)) {
      const s = shapes[sh.key];
      // core: the drawn ground, walls and all. With no shape for a map, its rougher content outline does.
      // (a map drawn from the mesh has a clear background: nothing to crop)
      sh.core = s ? rings(s.core) : sh.source !== 'mesh' && sh.clip && sh.clip.length ? sh.clip : null;
      sh.corePath = sh.core && path(sh.core);
      // land: the coast the map draws around that ground
      sh.land = s && s.land ? rings(s.land) : null;
      sh.landPath = sh.land && path(sh.land);
    }
  }
  function inRings(x, y, rs) { return rs.some((r) => pointInPoly(x, y, r)); }
  function cropBoxWorld(z, sh) {
    if (boxCache[sh.key]) return boxCache[sh.key];
    const m = sheetToWorld(z, sh);
    let x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity;
    for (const set of [sh.core, LD[z.layer].world ? null : sh.land]) for (const r of set || []) for (const q of r) {
      const p = apply(m, q[0], q[1]);
      x0 = Math.min(x0, p[0]); x1 = Math.max(x1, p[0]); y0 = Math.min(y0, p[1]); y1 = Math.max(y1, p[1]);
    }
    return (boxCache[sh.key] = x1 < x0 ? sheetCornersWorld(z, sh) : [[x0, y0], [x1, y0], [x1, y1], [x0, y1]]);
  }
  function pointInPoly(x, y, poly) {
    let inside = false;
    for (let i = 0, j = poly.length - 1; i < poly.length; j = i++) {
      const xi = poly[i][0], yi = poly[i][1], xj = poly[j][0], yj = poly[j][1];
      if ((yi > y) !== (yj > y) && x < (xj - xi) * (y - yi) / (yj - yi) + xi) inside = !inside;
    }
    return inside;
  }

  // ---------- camera ----------
  function fitPoints(pts, phi, pad) {
    if (!pts.length) return { x: 0, z: 0, s: 0.1, phi };
    const c = Math.cos(phi), s = Math.sin(phi);
    let a0 = Infinity, a1 = -Infinity, b0 = Infinity, b1 = -Infinity;
    for (const p of pts) {
      const a = c * p[0] - s * p[1], b = s * p[0] + c * p[1];
      a0 = Math.min(a0, a); a1 = Math.max(a1, a); b0 = Math.min(b0, b); b1 = Math.max(b1, b);
    }
    const ac = (a0 + a1) / 2, bc = (b0 + b1) / 2;
    const aw = Math.max(a1 - a0, 1), bh = Math.max(b1 - b0, 1);
    pad = Math.min(pad, W / 8, H / 8); // a phone's narrow pane keeps most of its width
    const k = Math.max(0.0001, Math.min((W - 2 * pad) / aw, (H - 2 * pad) / bh));
    return { x: c * ac + s * bc, z: -s * ac + c * bc, s: k, phi };
  }
  function fitPatchwork(layer) {
    const pts = [];
    for (const z of LD[layer || state.layer].zones) {
      for (const sh of z.sheets) if (sh.overview) pts.push(...cropBoxWorld(z, sh));
    }
    return fitPoints(pts, 0, 24);
  }
  // the whole of the map or maps shown, to the edge of the page
  function fitZone(z) {
    const pts = [], m = zoneToWorld(z), shown = shownSheets(z);
    for (const sh of shown) if (sh.source !== 'mesh') pts.push(...sheetCornersWorld(z, sh));
    if (!pts.length) {
      const e = z.extent;
      for (const p of [[e[0], e[1]], [e[2], e[1]], [e[2], e[3]], [e[0], e[3]]]) pts.push(apply(m, p[0], p[1]));
    }
    return fitPoints(pts, -(shown.length === 1 ? sheetPose(z, shown[0]) : z.pose).theta, 16);
  }
  function updateMinS() { state.minS = fitPatchwork().s * 0.3; }
  function wrapAngle(a) { return Math.atan2(Math.sin(a), Math.cos(a)); }
  function setTarget(t, animate) {
    state.autoFit = true;
    t = { x: t.x, z: t.z, s: t.s, phi: view.phi + wrapAngle(t.phi - view.phi) };
    if (!animate || reduceMotion.matches || !W) {
      Object.assign(view, t); state.anim = null; draw(); return;
    }
    state.anim = { from: Object.assign({}, view), to: t, t0: performance.now() };
    requestDraw();
  }
  function stepAnim(now) {
    const a = state.anim;
    if (!a) return;
    const u = Math.min(1, (now - a.t0) / ANIM_MS);
    const e = u < 0.5 ? 2 * u * u : 1 - Math.pow(-2 * u + 2, 2) / 2;
    view.x = a.from.x + (a.to.x - a.from.x) * e;
    view.z = a.from.z + (a.to.z - a.from.z) * e;
    view.phi = a.from.phi + (a.to.phi - a.from.phi) * e;
    view.s = Math.exp(Math.log(a.from.s) + (Math.log(a.to.s) - Math.log(a.from.s)) * e);
    if (u >= 1) state.anim = null;
  }
  // the map in focus opens from its crop to the whole page while the camera turns to it; the one left closes
  function setBloom(animate) {
    const t0 = performance.now(), now = !animate || reduceMotion.matches || !W;
    if (state.focus != null && !bloom[state.focus]) bloom[state.focus] = { v: 0 };
    for (const id in bloom) {
      const b = bloom[id], to = Number(id) === state.focus ? 1 : 0;
      if (now) { b.v = to; b.t0 = null; } else if (b.v !== to) Object.assign(b, { from: b.v, to, t0 });
      if (!to && (now || !b.v)) delete bloom[id];
    }
  }
  function stepBloom(now) {
    for (const id in bloom) {
      const b = bloom[id];
      if (b.t0 == null) continue;
      const u = Math.min(1, Math.max(0, (now - b.t0) / ANIM_MS));
      b.v = b.from + (b.to - b.from) * u;
      if (u >= 1) { b.t0 = null; if (!b.to) delete bloom[id]; }
    }
  }
  function blooming() { return Object.values(bloom).some((b) => b.t0 != null); }
  function fitCurrent() {
    const t = state.focus == null ? fitPatchwork() : fitZone(zoneById[state.focus]);
    setTarget(t, false);
  }
  function zoomAt(sx, sy, factor) {
    state.anim = null; state.autoFit = false;
    const w = screenToWorld(sx, sy);
    view.s = Math.min(state.maxS, Math.max(state.minS, view.s * factor));
    const c = Math.cos(view.phi), s = Math.sin(view.phi);
    const a = (sx - W / 2) / view.s, b = -(sy - H / 2) / view.s;
    view.x = w[0] - (c * a + s * b);
    view.z = w[1] - (-s * a + c * b);
    requestDraw();
  }
  function panBy(dx, dy) { // screen pixels
    state.anim = null; state.autoFit = false;
    const c = Math.cos(view.phi), s = Math.sin(view.phi);
    const a = dx / view.s, b = -dy / view.s;
    view.x -= c * a + s * b;
    view.z -= -s * a + c * b;
    requestDraw();
  }

  // ---------- pictures ----------
  // Thumbs (small, whole layer) are always wanted; full pictures only when a sheet is big enough on screen.
  function loadImg(entry, src, done) {
    entry.img = new Image();
    entry.img.onload = () => { entry.st = 1; done(); };
    entry.img.onerror = () => { entry.st = 2; done(); };
    entry.img.src = src;
    return entry;
  }
  // sh.thumb is a file of its own, or { src, x, y, w, h }: a place in a file of many
  function startThumb(sh) {
    const t = typeof sh.thumb === 'string' ? { src: sh.thumb, x: 0, y: 0 } : sh.thumb;
    const e = thumbE[sh.key] = { img: null, x: t.x, y: t.y, w: t.w, h: t.h, st: 0, clip: null };
    let file = thumbFile[t.src];
    if (!file) {
      file = thumbFile[t.src] = { img: null, st: 0, then: [] };
      loadImg(file, t.src, () => {
        file.then.forEach((f) => f());
        file.then = [];
        updateProgress();
        requestDraw();
      });
    }
    const ready = () => {
      e.img = file.img; e.st = file.st;
      if (e.st !== 1) return;
      e.w = e.w || file.img.naturalWidth; e.h = e.h || file.img.naturalHeight;
      buildClip(sh, e);
    };
    if (file.st) ready(); else file.then.push(ready);
    return e;
  }
  function thumbEntry(sh) { return sh.thumb ? (thumbE[sh.key] || startThumb(sh)) : null; }
  // the thumb already cut to the sheet's drawn ground, so the patchwork needs no per-frame clip;
  // no bigger than the content, as a phone's memory for canvases is small
  function buildClip(sh, e) {
    if (!(sh.core && sh.core.length)) return;
    const polys = sh.core.map((poly) => poly.map((p) =>
      [(p[0] - sh.x0) * sh.ppy * e.w / sh.w, (sh.z0 - p[1]) * sh.ppy * e.h / sh.h]));
    let x0 = e.w, y0 = e.h, x1 = 0, y1 = 0;
    for (const poly of polys) for (const p of poly) {
      x0 = Math.min(x0, p[0]); x1 = Math.max(x1, p[0]); y0 = Math.min(y0, p[1]); y1 = Math.max(y1, p[1]);
    }
    x0 = Math.max(0, Math.floor(x0)); y0 = Math.max(0, Math.floor(y0));
    const w = Math.min(e.w, Math.ceil(x1)) - x0, hh = Math.min(e.h, Math.ceil(y1)) - y0;
    if (w < 1 || hh < 1) return;
    const c = document.createElement('canvas');
    c.width = w; c.height = hh;
    const g = c.getContext('2d');
    g.beginPath();
    for (const poly of polys) {
      poly.forEach((p, i) => (i ? g.lineTo(p[0] - x0, p[1] - y0) : g.moveTo(p[0] - x0, p[1] - y0)));
      g.closePath();
    }
    g.clip('evenodd');
    g.drawImage(e.img, e.x, e.y, e.w, e.h, -x0, -y0, e.w, e.h);
    e.clip = { img: c, x: x0, y: y0 };
  }
  function ensureThumbs(layer) {
    for (const z of LD[layer].zones) for (const sh of z.sheets) if (sh.overview) thumbEntry(sh);
    updateProgress();
  }
  function updateProgress() {
    let total = 0, done = 0;
    for (const z of cur().zones) for (const sh of z.sheets) {
      if (!sh.overview || !sh.thumb) continue;
      total++;
      const e = thumbE[sh.key];
      if (e && e.st) done++;
    }
    const el = $('loading');
    el.textContent = 'Loading maps ' + done + ' / ' + total;
    el.hidden = done >= total;
  }
  function fullCap() { return Math.max(canvas.width, canvas.height) < 1200 ? 12 : 24; }
  function pumpFull() {
    for (const w of wantFull) {
      if (fullBusy >= FULL_JOBS) break;
      const sh = w.sh;
      if (fullE[sh.key]) continue;
      fullBusy++;
      const e = fullE[sh.key] = { img: null, st: 0, last: frame };
      loadImg(e, sh.img, () => {
        fullBusy--; pumpFull(); requestDraw();
        // one that failed may be asked for again a little later
        if (e.st === 2) window.setTimeout(() => { delete fullE[sh.key]; requestDraw(); }, 15000);
      });
    }
  }
  // drop the least recently drawn full pictures that are not on screen now
  function evictFull() {
    const ready = Object.keys(fullE).filter((k) => fullE[k].st === 1);
    let extra = ready.length - fullCap();
    if (extra <= 0) return;
    ready.filter((k) => fullE[k].last !== frame).sort((a, b) => fullE[a].last - fullE[b].last)
      .slice(0, extra).forEach((k) => { delete fullE[k]; });
  }

  // the painted map of the world a layer's zones lie on: { img, x0, z0, w, h }, its top left corner and size in yalms
  const worldE = {};
  function worldEntry(L) {
    if (!L.world) return null;
    return worldE[L.id] || (worldE[L.id] = loadImg({ st: 0 }, L.world.img, requestDraw));
  }
  function drawWorld(L, base) {
    const e = worldEntry(L), w = L.world;
    if (!w) return;
    ctx.setTransform(1, 0, 0, 1, 0, 0);
    ctx.fillStyle = css('--page');
    ctx.fillRect(0, 0, canvas.width, canvas.height);
    if (e.st !== 1) return;
    setT(mul(base, [1, 0, 0, -1, w.x0, w.z0]));
    ctx.drawImage(e.img, 0, 0, w.w, w.h);
  }

  // ---------- draw ----------
  let drawQueued = false;
  function requestDraw() {
    if (drawQueued) return;
    drawQueued = true;
    requestAnimationFrame((now) => { drawQueued = false; stepAnim(now); stepBloom(now); draw(); });
  }

  function pathPolys(polys) {
    ctx.beginPath();
    for (const poly of polys) {
      poly.forEach((p, i) => (i ? ctx.lineTo(p[0], p[1]) : ctx.moveTo(p[0], p[1])));
      ctx.closePath();
    }
  }
  function dimmed(z) { return !!state.match && !state.match.has(z.id); }

  // the sheets on screen, with the picture each is drawn from: the whole patchwork (cropped), and the
  // zones that are open; also queues full pictures to fetch
  function planSheets(order, base) {
    const patch = [], open = [], want = [];
    const CW = canvas.width, CH = canvas.height;
    function plan(z, sh, whole, into) {
      let x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity;
      for (const c of whole ? sheetCornersWorld(z, sh) : cropBoxWorld(z, sh)) {
        const p = apply(base, c[0], c[1]);
        x0 = Math.min(x0, p[0]); x1 = Math.max(x1, p[0]); y0 = Math.min(y0, p[1]); y1 = Math.max(y1, p[1]);
      }
      if (x1 < 0 || y1 < 0 || x0 > CW || y0 > CH) return;
      const te = thumbEntry(sh), fe = fullE[sh.key];
      if (fe) fe.last = frame;
      const th = te && te.st === 1 ? te : null;
      const tw = th ? th.w : Math.min(512, sh.w);
      const big = !sh.thumb || whole || sh.w / sh.ppy * zoneScale(z) * view.s * dpr > FULL_RATIO * tw;
      if (big && !fe) want.push({ sh, pri: whole ? 0 : 1 });
      const full = fe && fe.st === 1 && (big || !th) ? fe.img : null;
      into.push({ z, sh, zm: mul(base, sheetToWorld(z, sh)), full, th });
    }
    for (const z of order) {
      const b = bloom[z.id];
      if (!b || b.v < 1) for (const sh of z.sheets) if (sh.overview) plan(z, sh, false, patch);
      if (!b) continue;
      if (z.id === state.focus || !b.sheets) b.sheets = shownSheets(z);
      for (const sh of b.sheets) plan(z, sh, true, open);
    }
    want.sort((a, b) => a.pri - b.pri);
    wantFull = want;
    return { patch, open };
  }

  function draw() {
    if (!atlas || !W) return;
    frame++;
    const now = performance.now();
    const base = mul([dpr, 0, 0, dpr, 0, 0], worldToScreen()); // world -> device px
    ctx.setTransform(1, 0, 0, 1, 0, 0);
    ctx.clearRect(0, 0, canvas.width, canvas.height);
    ctx.imageSmoothingEnabled = true;
    ctx.imageSmoothingQuality = 'high';
    const L = cur();
    const order = L.order;
    const focus = state.focus;
    const { patch, open } = planSheets(order, base);
    drawWorld(L, base);

    // The matrix handed to setTransform for a sheet: device <- screen <- world <- zone <- pixel.
    function sheetPass(it, cropped) {
      const sh = it.sh;
      if (it.full) {
        ctx.save();
        if (cropped && sh.corePath) { setT(it.zm); ctx.clip(sh.corePath, 'evenodd'); }
        setT(mul(it.zm, pixelToZone(sh)));
        ctx.drawImage(it.full, 0, 0, sh.w, sh.h);
        ctx.restore();
      } else if (it.th) {
        setT(mul(it.zm, pixelToZone(sh)));
        const th = it.th, kx = sh.w / th.w, ky = sh.h / th.h;
        if (cropped && th.clip) {
          const c = th.clip;
          ctx.drawImage(c.img, c.x * kx, c.y * ky, c.img.width * kx, c.img.height * ky);
        } else ctx.drawImage(th.img, th.x, th.y, th.w, th.h, 0, 0, sh.w, sh.h);
      }
    }
    // The patchwork: every coast, then every land over them, so lands that touch join into one
    // with a single shore; then the drawn ground of each map. No page, no sea.
    function patchPass(items) {
      // on a world map, that map is the land and shore
      const lands = L.world ? [] : items.filter((it) => it.sh.landPath);
      if (lands.length) {
        ctx.strokeStyle = css('--coast'); ctx.fillStyle = css('--parchment'); ctx.lineJoin = 'round';
        ctx.lineWidth = 2 * Math.min(2, Math.max(1, view.s * 12)) / view.s;
        for (const it of lands) { setT(it.zm); ctx.stroke(it.sh.landPath); }
        for (const it of lands) { setT(it.zm); ctx.fill(it.sh.landPath, 'evenodd'); }
      }
      for (const it of items) {
        if (L.world && it.sh.corePath) { // a thin dark edge lifts the ground off the painted land
          setT(it.zm);
          ctx.strokeStyle = css('--coast'); ctx.lineJoin = 'round';
          ctx.lineWidth = Math.min(3, Math.max(0.8, view.s * 10)) / (view.s * (sheetPose(it.z, it.sh).s || 1));
          ctx.stroke(it.sh.corePath);
        }
        sheetPass(it, true);
      }
    }
    // dims all that is drawn so far; over the finished picture, so overlaps never show through
    function veil(a) {
      if (!(a > 0)) return;
      ctx.setTransform(1, 0, 0, 1, 0, 0);
      ctx.globalAlpha = a; ctx.fillStyle = css(L.world ? '--page' : '--bg');
      ctx.fillRect(0, 0, canvas.width, canvas.height);
      ctx.globalAlpha = 1;
    }
    if (state.match && focus == null) {
      patchPass(patch.filter((it) => dimmed(it.z)));
      veil(1 - SEARCH_DIM);
      patchPass(patch.filter((it) => !dimmed(it.z)));
    } else patchPass(patch);
    veil((1 - DIM) * Math.min(1, Object.values(bloom).reduce((t, b) => t + b.v, 0)));
    // open zones last, the one in focus on top: the page whole; of several maps, whole and then
    // cropped, so no floor's margin hides another's rooms
    open.sort((a, b) => (a.z.id === focus) - (b.z.id === focus));
    for (const z of new Set(open.map((it) => it.z))) {
      const oi = open.filter((it) => it.z === z);
      ctx.globalAlpha = bloom[z.id].v;
      for (const cropped of (oi.length > 1 ? [false, true] : [false])) for (const it of oi) sheetPass(it, cropped);
    }
    ctx.globalAlpha = 1;
    const items = patch.concat(open);

    // outlines in zone space (line width in css px / scale)
    function strokePolys(zm, polys, color, px) {
      const k = Math.hypot(zm[0], zm[1]) / dpr; // css px a zone yalm
      ctx.save();
      setT(zm);
      ctx.strokeStyle = color;
      ctx.lineWidth = px / k;
      ctx.lineJoin = 'round';
      pathPolys(polys);
      ctx.stroke();
      ctx.restore();
    }
    if (state.mesh && outlines) {
      for (const it of items) if (outlines[it.sh.key]) strokePolys(it.zm, outlines[it.sh.key], '#13b5cc', 1);
    }
    if (state.hoverZone != null && state.hoverZone !== focus) {
      const z = zoneById[state.hoverZone];
      for (const sh of shownSheets(z)) strokePolys(mul(base, sheetToWorld(z, sh)), polysFor(sh, L.world ? ['core', 'clip'] : ['land', 'core', 'clip']), css('--magenta'), 2);
    }

    // screen-space overlays
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    const magenta = css('--magenta'), grey = css('--grey'), ink = css('--ink'), land = css('--land'), brown = css('--brown');
    const wts = worldToScreen();
    const sp = (pt) => apply(wts, pt[0], pt[1]);
    const away = (a, b) => (a[0] < -60 && b[0] < -60) || (a[1] < -60 && b[1] < -60) ||
      (a[0] > W + 60 && b[0] > W + 60) || (a[1] > H + 60 && b[1] > H + 60);

    if (state.links) {
      ctx.save();
      ctx.strokeStyle = magenta; ctx.lineWidth = 2; ctx.setLineDash([7, 6]); ctx.globalAlpha = 0.9;
      for (const c of L.conns) {
        if (!(c.gap > 2) || c.loose) continue;
        const la = lineById[c.a], lb = lineById[c.b];
        if (focus != null && la.zone !== focus && lb.zone !== focus) continue;
        const pa = sp(lineWorld(la)), pb = sp(lineWorld(lb));
        if (away(pa, pb)) continue;
        ctx.beginPath(); ctx.moveTo(pa[0], pa[1]); ctx.lineTo(pb[0], pb[1]); ctx.stroke();
      }
      ctx.restore();
      drawWayLinks(L, brown, sp, away);
    }

    for (const l of L.lines) if (lineShown(l)) drawLine(l, magenta, grey, land);
    for (const e of L.ends) if (endShown(e)) drawWayEnd(e, brown, land);

    if (state.labels && focus == null) drawLabels(L, order, ink, land, brown);

    if (state.pulse) {
      const age = now - state.pulse.t0;
      if (age > PULSE_MS) state.pulse = null;
      else {
        const p = worldToScreenPt(state.pulse.X, state.pulse.Z);
        ctx.save();
        ctx.strokeStyle = magenta; ctx.lineWidth = 3;
        for (let i = 0; i < 3; i++) {
          const ph = ((age / 800) + i / 3) % 1;
          ctx.globalAlpha = (1 - ph) * (1 - age / PULSE_MS);
          ctx.beginPath(); ctx.arc(p[0], p[1], 8 + ph * 38, 0, Math.PI * 2); ctx.stroke();
        }
        ctx.restore();
      }
    }

    $('compass-rose').style.transform = 'rotate(' + (-view.phi) + 'rad)';
    pumpFull();
    evictFull();
    if (state.anim || state.pulse || blooming()) requestDraw();
  }

  function lineFaded(l) {
    if (state.focus == null) return false;
    return !shownSheets(zoneById[l.zone]).some((s) => s.floor === l.floor);
  }
  function lineShown(l) { return state.focus == null || l.zone === state.focus; }
  // far out in the patchwork the markers would hide the maps: small dots there, that a click goes past
  function dotsOnly() { return state.focus == null && view.s < DOTS_BELOW; }
  function drawDot(p, color) {
    ctx.beginPath(); ctx.arc(p[0], p[1], 1.6, 0, Math.PI * 2);
    ctx.fillStyle = color; ctx.fill();
  }
  // markers shrink in the patchwork, where they're many and close together
  function markScale() { return Math.max(0.55, Math.min(1, Math.sqrt(view.s / 0.6))); }
  function lineLen(l) { return Math.max(l.width * zoneScale(zoneById[l.zone]) * view.s, 10 * markScale()); }

  function drawLine(l, magenta, grey, land) {
    const w0 = lineWorld(l), d = lineWorldDir(l);
    const p = worldToScreenPt(w0[0], w0[1]);
    if (p[0] < -60 || p[1] < -60 || p[0] > W + 60 || p[1] > H + 60) return;
    const outside = !zoneById[l.to];
    const color = outside ? grey : magenta;
    if (dotsOnly()) { drawDot(p, color); return; }
    const v = dirToScreen(d[0], d[1]), n = [-v[1], v[0]];
    const len = lineLen(l);
    ctx.save();
    ctx.globalAlpha = lineFaded(l) ? 0.28 : (!outside && l.conn == null ? 0.7 : 1);
    ctx.lineCap = 'round'; ctx.lineJoin = 'round';
    function shape() {
      ctx.beginPath();
      ctx.moveTo(p[0] - n[0] * len / 2, p[1] - n[1] * len / 2);
      ctx.lineTo(p[0] + n[0] * len / 2, p[1] + n[1] * len / 2);
      const f = markScale();
      ctx.moveTo(p[0] + v[0] * 3 * f + n[0] * 6 * f, p[1] + v[1] * 3 * f + n[1] * 6 * f);
      ctx.lineTo(p[0] + v[0] * 11 * f, p[1] + v[1] * 11 * f);
      ctx.lineTo(p[0] + v[0] * 3 * f - n[0] * 6 * f, p[1] + v[1] * 3 * f - n[1] * 6 * f);
    }
    const f = markScale();
    shape(); ctx.strokeStyle = land; ctx.lineWidth = 8 * f; ctx.stroke();
    shape(); ctx.strokeStyle = color; ctx.lineWidth = 4 * f; ctx.stroke();
    if (state.hoverLine === l.id) {
      ctx.beginPath(); ctx.arc(p[0], p[1], Math.max(14, len / 2) + 2, 0, Math.PI * 2);
      ctx.strokeStyle = color; ctx.lineWidth = 2; ctx.stroke();
    }
    ctx.restore();
  }

  // ---------- ways: doors, ships, airships, maws and warps (links that are not zone lines) ----------
  function endShown(e) { return state.focus == null || e.from.zone === state.focus; }
  function endFaded(e) {
    if (state.focus == null) return false;
    return !shownSheets(zoneById[e.from.zone]).some((s) => s.floor === e.from.floor);
  }
  function wayRadius() { return 11 * markScale(); }

  function drawWayLinks(L, brown, sp, away) {
    ctx.save();
    ctx.strokeStyle = brown; ctx.lineWidth = 1.5;
    for (const k of L.links) {
      const w = k.w;
      if (state.focus != null && w.a.zone !== state.focus && w.b.zone !== state.focus) continue;
      const pa = sp(k.pa), pb = sp(k.pb);
      if (away(pa, pb)) continue;
      ctx.beginPath(); ctx.moveTo(pa[0], pa[1]);
      if (w.kind === 'ship' || w.kind === 'airship') {
        // a gentle bow, always to the same side of the way from a to b
        const dx = pb[0] - pa[0], dy = pb[1] - pa[1];
        ctx.quadraticCurveTo((pa[0] + pb[0]) / 2 - dy * 0.15, (pa[1] + pb[1]) / 2 + dx * 0.15, pb[0], pb[1]);
        ctx.setLineDash([]); ctx.globalAlpha = 0.7;
      } else {
        ctx.lineTo(pb[0], pb[1]);
        ctx.setLineDash([6, 5]); ctx.globalAlpha = 0.9;
      }
      ctx.stroke();
    }
    ctx.restore();
  }

  function drawWayEnd(e, brown, land) {
    const p = worldToScreenPt(e.pt[0], e.pt[1]);
    if (p[0] < -30 || p[1] < -30 || p[0] > W + 30 || p[1] > H + 30) return;
    if (dotsOnly()) { drawDot(p, brown); return; }
    const f = markScale(), r = wayRadius(), g = r / 11;
    ctx.save();
    ctx.globalAlpha = endFaded(e) ? 0.28 : 1;
    ctx.beginPath(); ctx.arc(p[0], p[1], r, 0, Math.PI * 2);
    ctx.lineWidth = 3 * f; ctx.strokeStyle = land; ctx.stroke();
    ctx.fillStyle = brown; ctx.fill();
    ctx.translate(p[0], p[1]); ctx.scale(g, g);
    ctx.fillStyle = land; ctx.strokeStyle = land; ctx.lineWidth = 1.7; ctx.lineCap = 'round'; ctx.lineJoin = 'round';
    ctx.beginPath();
    switch (e.w.kind) {
      case 'ship': // hull, mast and a sail
        ctx.moveTo(-6, 1.5); ctx.lineTo(6, 1.5); ctx.lineTo(3.5, 5.5); ctx.lineTo(-3.5, 5.5); ctx.closePath(); ctx.fill();
        ctx.beginPath(); ctx.moveTo(0, 1.5); ctx.lineTo(0, -6.5); ctx.stroke();
        ctx.beginPath(); ctx.moveTo(1, -5.5); ctx.lineTo(5, -0.5); ctx.lineTo(1, -0.5); ctx.closePath(); ctx.fill();
        break;
      case 'airship': // balloon, gondola and two ropes
        ctx.ellipse(0, -2.2, 6.5, 3.4, 0, 0, Math.PI * 2); ctx.fill();
        ctx.beginPath(); ctx.moveTo(-2.5, 1); ctx.lineTo(-1.8, 3); ctx.moveTo(2.5, 1); ctx.lineTo(1.8, 3); ctx.stroke();
        ctx.fillRect(-2.6, 3, 5.2, 3);
        break;
      case 'door':
        ctx.lineWidth = 1.9; ctx.strokeRect(-3.4, -5.5, 6.8, 11);
        ctx.beginPath(); ctx.arc(1.3, 0.5, 1, 0, Math.PI * 2); ctx.fill();
        break;
      case 'maw': // concentric ring
        ctx.arc(0, 0, 5.4, 0, Math.PI * 2); ctx.stroke();
        ctx.beginPath(); ctx.arc(0, 0, 2, 0, Math.PI * 2); ctx.fill();
        break;
      default: // warp: a diamond
        ctx.moveTo(0, -6.5); ctx.lineTo(5, 0); ctx.lineTo(0, 6.5); ctx.lineTo(-5, 0); ctx.closePath(); ctx.fill();
    }
    ctx.restore();
    if (state.hoverWay === e.id) {
      ctx.save();
      ctx.beginPath(); ctx.arc(p[0], p[1], r + 4, 0, Math.PI * 2);
      ctx.strokeStyle = brown; ctx.lineWidth = 2; ctx.stroke();
      ctx.restore();
    }
  }

  // ---------- labels ----------
  function drawLabels(L, order, ink, land, brown) {
    ctx.save();
    ctx.textAlign = 'center'; ctx.textBaseline = 'middle'; ctx.lineJoin = 'round';
    const taken = [];
    const hit = (box) => taken.some((b) => box[0] < b[2] && box[2] > b[0] && box[1] < b[3] && box[3] > b[1]);
    const skip = new Set();
    // far out, zone names crowd: name the region instead, once, and leave its zones unnamed
    for (const r of L.regions) {
      const med = r.med * view.s;
      if (med >= 90) continue;
      for (const z of r.zones) skip.add(z.id);
      const p = worldToScreenPt(r.cx, r.cz);
      if (p[0] < -80 || p[1] < -30 || p[0] > W + 80 || p[1] > H + 30) continue;
      const px = Math.max(15, Math.min(22, 22 - med * 0.08));
      ctx.font = '800 ' + px.toFixed(1) + 'px Overpass, sans-serif';
      const tw = ctx.measureText(r.name).width / 2 + 4, th = px * 0.7;
      // a name whose spot is on screen is kept whole on it
      if (p[0] >= 0 && p[0] <= W && 2 * tw < W) p[0] = Math.max(tw, Math.min(W - tw, p[0]));
      const box = [p[0] - tw, p[1] - th, p[0] + tw, p[1] + th];
      if (hit(box)) continue;
      taken.push(box);
      ctx.globalAlpha = 1;
      ctx.lineWidth = 4; ctx.strokeStyle = land; ctx.strokeText(r.name, p[0], p[1]);
      ctx.fillStyle = brown; ctx.fillText(r.name, p[0], p[1]);
    }
    const area = (z) => (z.extent[2] - z.extent[0]) * (z.extent[3] - z.extent[1]);
    const byKind = order.slice().sort((a, b) => (KIND_RANK[a.kind] - KIND_RANK[b.kind]) || (area(b) - area(a)));
    for (const z of byKind) {
      if (z.id === state.focus || skip.has(z.id)) continue;
      const e = z.extent;
      const diag = Math.hypot(e[2] - e[0], e[3] - e[1]) * zoneScale(z) * view.s;
      if (diag < 40) continue;
      const px = Math.max(12, Math.min(26, diag * 0.06));
      const w = zoneWorldPt(z, z.center[0], z.center[1]);
      const p = worldToScreenPt(w[0], w[1]);
      if (p[0] < -100 || p[1] < -30 || p[0] > W + 100 || p[1] > H + 30) continue;
      ctx.font = '800 ' + px.toFixed(1) + 'px Overpass, sans-serif';
      const tw = ctx.measureText(z.name).width / 2 + 4, th = px * 0.7;
      const box = [p[0] - tw, p[1] - th, p[0] + tw, p[1] + th];
      if (hit(box)) continue;
      taken.push(box);
      ctx.globalAlpha = dimmed(z) ? SEARCH_DIM : 1;
      ctx.lineWidth = 4; ctx.strokeStyle = land; ctx.strokeText(z.name, p[0], p[1]);
      ctx.fillStyle = ink; ctx.fillText(z.name, p[0], p[1]);
    }
    ctx.restore();
  }

  // ---------- hit testing ----------
  function hitLine(sx, sy) {
    if (dotsOnly()) return null;
    const lines = cur().lines;
    for (let i = lines.length - 1; i >= 0; i--) {
      const l = lines[i];
      if (!lineShown(l)) continue;
      const p = worldToScreenPt(...lineWorld(l));
      const r = Math.max(14, lineLen(l) / 2);
      if (Math.hypot(p[0] - sx, p[1] - sy) <= r) return l;
    }
    return null;
  }
  function hitWay(sx, sy) {
    if (dotsOnly()) return null;
    const ends = cur().ends, r = Math.max(14, wayRadius());
    for (let i = ends.length - 1; i >= 0; i--) {
      const e = ends[i];
      if (!endShown(e)) continue;
      const p = worldToScreenPt(e.pt[0], e.pt[1]);
      if (Math.hypot(p[0] - sx, p[1] - sy) <= r) return e;
    }
    return null;
  }
  function hitZone(sx, sy) {
    const w = screenToWorld(sx, sy);
    const order = cur().order;
    if (state.focus != null) { // the open map hides what lies under its page
      const z = zoneById[state.focus];
      for (const sh of shownSheets(z)) {
        const q = worldToZoneXY(z, w[0], w[1], sh.pose);
        if (inRings(q[0], q[1], sh.source === 'mesh' ? polysFor(sh, ['clip']) : [sheetCornersZone(sh)])) return z;
      }
    }
    // drawn ground first, then the rough outline around it (a corridor is thin to hit), then bare
    // land where the maps draw it themselves
    for (const name of cur().world ? ['core', 'clip'] : ['core', 'clip', 'land']) {
      for (let i = order.length - 1; i >= 0; i--) {
        const z = order[i];
        if (z.id === state.focus) continue;
        for (const sh of z.sheets) {
          if (!sh.overview || !sh[name]) continue;
          const q = worldToZoneXY(z, w[0], w[1], sh.pose);
          if (inRings(q[0], q[1], sh[name])) return z;
        }
      }
    }
    return null;
  }

  // ---------- navigation ----------
  function setHash(hash) {
    const cur = location.hash.slice(1);
    if (hash === 'patchwork' && cur === '') return;
    if (cur !== hash) location.hash = hash;
  }
  function focusZone(id, opts) {
    opts = opts || {};
    const z = zoneById[id];
    if (!z) return;
    // another layer is another world: jump there, never sweep the camera across
    if (z.layer !== state.layer) {
      state.layer = z.layer; opts.animate = false;
      updateMinS(); ensureThumbs(z.layer);
    }
    state.focus = id;
    state.note = '';
    state.sheetKey[id] = null;
    setQuery('');
    // arriving through a zone line: the map of the floor it lands on
    if (opts.floor != null && z.sheets.length > 1) {
      const sh = z.sheets.find((s) => s.floor === opts.floor);
      if (sh) state.sheetKey[id] = sh.key;
    }
    state.pulse = opts.pulse ? { X: opts.pulse[0], Z: opts.pulse[1], t0: performance.now() } : null;
    state.hoverZone = null; state.hoverLine = null; state.hoverWay = null;
    setBloom(opts.animate !== false);
    setTarget(fitZone(z), opts.animate !== false);
    renderPanel();
    setHash(z.slug);
  }
  // a floor tab: that map (null: all of them); a camera the user has moved stays unless the map lies off it
  function pickFloor(z, sh) {
    state.sheetKey[z.id] = sh ? sh.key : null;
    renderPanel();
    const q = worldToZoneXY(z, view.x, view.z, sh && sh.pose);
    if (state.autoFit || (sh && !pointInPoly(q[0], q[1], sheetCornersZone(sh)))) setTarget(fitZone(z), true);
    else requestDraw();
  }
  // layer: which layer's patchwork (default the current one); keepCam: stay where the user has moved to
  function showPatchwork(animate, layer, keepCam) {
    layer = layer || state.layer;
    const changed = layer !== state.layer;
    state.layer = layer;
    state.focus = null; state.note = ''; state.pulse = null;
    state.hoverZone = null; state.hoverLine = null; state.hoverWay = null;
    updateMinS(); ensureThumbs(layer);
    setBloom(animate !== false && !changed);
    if (changed && keepCam && !state.autoFit) { state.anim = null; view.s = Math.max(view.s, state.minS); draw(); }
    else setTarget(fitPatchwork(), animate !== false && !changed);
    renderPanel();
    setHash(layerHash(layer));
  }
  function switchLayer(id) {
    if (id === state.layer && state.focus == null) return;
    showPatchwork(false, id, sharesFrame(state.layer, id));
  }
  function followLine(l) {
    const to = zoneById[l.to];
    if (!to) {
      const o = atlas.outside && atlas.outside[String(l.to)];
      state.note = o ? 'Leads to ' + o.name + ' (' + o.region + '), not in this atlas yet.'
                     : 'Leads outside this atlas.';
      panel.classList.remove('collapsed');
      renderPanel();
      requestDraw();
      return;
    }
    let pulse = null, floor = null;
    if (l.conn != null) {
      const c = atlas.connections[l.conn];
      const o = c && lineById[c.a === l.id ? c.b : c.a];
      if (o) { pulse = lineWorld(o); floor = o.floor; }
    }
    if (!pulse) pulse = zoneWorldPt(to, l.land[0], l.land[1]);
    focusZone(to.id, { pulse, floor });
  }
  function followWay(e) {
    const to = zoneById[e.to.zone];
    focusZone(to.id, { pulse: zoneWorldPt(to, e.to.x, e.to.z, e.to.floor), floor: e.to.floor });
  }
  function applyHash(animate) {
    const hash = location.hash.slice(1);
    const first = atlas.layers[0].id;
    if (hash === '' || hash === 'patchwork' || !/^[A-Za-z0-9-]+$/.test(hash)) {
      if (state.focus != null || !animate || state.layer !== first) showPatchwork(animate, first);
      return;
    }
    if (LD[hash]) {
      if (state.focus != null || !animate || state.layer !== hash) showPatchwork(animate, hash);
      return;
    }
    const z = zoneBySlug[hash];
    if (!z) { if (!animate) showPatchwork(false, first); return; }
    if (state.focus !== z.id) focusZone(z.id, { animate });
  }

  // ---------- data ----------
  function buildData(data) {
    atlas = data;
    atlas.outside = atlas.outside || {};
    atlas.layers = Array.isArray(atlas.layers) && atlas.layers.length ? atlas.layers : [{ id: '_', name: '' }];
    for (const l of atlas.layers) {
      LD[l.id] = { id: l.id, name: l.name, world: l.world || null, zones: [], order: [], lines: [], conns: [], ends: [], links: [], regions: [] };
    }
    const first = atlas.layers[0].id;
    for (const z of atlas.zones) {
      if (!LD[z.layer]) z.layer = first;
      zoneById[z.id] = z; zoneBySlug[z.slug] = z;
      LD[z.layer].zones.push(z);
      nameN[z.id] = norm(z.name);
      for (const sh of z.sheets) sheetByKey[sh.key] = sh;
    }
    const area = (z) => (z.extent[2] - z.extent[0]) * (z.extent[3] - z.extent[1]);
    for (const L of Object.values(LD)) {
      L.order = L.zones.slice().sort((a, b) => (KIND_RANK[a.kind] - KIND_RANK[b.kind]) || (area(b) - area(a)));
      const regions = (atlas.regions || []).slice();
      for (const z of L.zones) if (!regions.includes(z.region)) regions.push(z.region);
      for (const name of regions) {
        const zs = L.zones.filter((q) => q.region === name)
          .sort((a, b) => (KIND_RANK[a.kind] - KIND_RANK[b.kind]) || a.name.localeCompare(b.name));
        if (!zs.length) continue;
        const cs = zs.map((z) => zoneWorldPt(z, z.center[0], z.center[1]));
        const ds = zs.map((z) => zoneScale(z) * Math.hypot(z.extent[2] - z.extent[0], z.extent[3] - z.extent[1])).sort((a, b) => a - b);
        L.regions.push({
          name, zones: zs, med: ds[Math.floor(ds.length / 2)],
          cx: cs.reduce((t, c) => t + c[0], 0) / cs.length, cz: cs.reduce((t, c) => t + c[1], 0) / cs.length
        });
      }
    }
    for (const l of atlas.lines) {
      lineById[l.id] = l;
      const z = zoneById[l.zone];
      if (z) LD[z.layer].lines.push(l);
    }
    for (const c of atlas.connections) {
      const a = lineById[c.a], b = lineById[c.b];
      const z = a && zoneById[a.zone];
      if (z && b && zoneById[b.zone] && zoneById[b.zone].layer === z.layer) LD[z.layer].conns.push(c);
    }
    // a way whose two ends are in one zone is no way at all
    for (const w of atlas.ways || []) {
      const za = w.a && zoneById[w.a.zone], zb = w.b && zoneById[w.b.zone];
      if (!za || !zb || za === zb) continue;
      const mk = (side, from, to) => {
        const e = { w, side, id: w.id + '-' + side, from, to, pt: zoneWorldPt(zoneById[from.zone], from.x, from.z, from.floor) };
        (wayEnds[from.zone] = wayEnds[from.zone] || []).push(e);
        LD[zoneById[from.zone].layer].ends.push(e);
        return e;
      };
      const ea = mk('a', w.a, w.b);
      if (!w.oneway) mk('b', w.b, w.a);
      if (za.layer === zb.layer) LD[za.layer].links.push({ w, pa: ea.pt, pb: zoneWorldPt(zb, w.b.x, w.b.z, w.b.floor) });
    }
  }

  // ---------- panel ----------
  function h(tag, props) {
    const e = document.createElement(tag);
    if (props) for (const k in props) {
      const v = props[k];
      if (k === 'class') e.className = v;
      else if (k === 'checked') e.checked = v;
      else if (k === 'open') e.open = v;
      else if (k.startsWith('on')) e.addEventListener(k.slice(2), v);
      else e.setAttribute(k, v);
    }
    for (let i = 2; i < arguments.length; i++) {
      const c = arguments[i];
      if (c == null) continue;
      e.appendChild(typeof c === 'string' ? document.createTextNode(c) : c);
    }
    return e;
  }
  function destName(l) {
    const z = zoneById[l.to];
    if (z) return z.name;
    const o = atlas.outside && atlas.outside[String(l.to)];
    return o ? o.name : 'Zone ' + l.to;
  }
  function exitSub(l) {
    if (l.conn != null) {
      const c = atlas.connections[l.conn];
      if (c) return c.loose ? 'through another room' : 'leads there and back';
    }
    return zoneById[l.to] ? 'one way' : 'outside the atlas';
  }
  // what build.py's checks found for a sheet (see check_text there)
  function checkText(c) {
    if (!c) return '';
    let t = c.art === 'exact' ? ' The art keeps the game\u2019s own map layout exactly, which the game places in yalms.'
      : c.art === 'game' ? ' This is the game\u2019s own map, which the game places in yalms.' : '';
    if (c.mesh === 'agrees') t += ' The zone\u2019s collision mesh agrees (scale ' + c.scale.toFixed(3) + ').';
    else if (c.mesh === 'unsure') t += ' The automatic mesh fit can\u2019t judge this map; turn on the walkable ground to compare by eye.';
    return t;
  }
  function wayTip(e) { return (WAY_TIP[e.w.kind] || 'To ') + zoneById[e.to.zone].name; }
  function waySub(e) {
    let t = WAY_SUB[e.w.kind] || 'by way';
    const to = LD[zoneById[e.to.zone].layer];
    if (to.id !== zoneById[e.from.zone].layer) t += ', to ' + (SHARED_FRAME.includes(to.id) ? 'the ' : '') + to.name;
    return t;
  }

  // The overview panel is built once and updated in place, so typing in the search box
  // survives every re-render of the panel.
  const ov = { inputs: {} };
  const noteEl = h('p', { class: 'note', role: 'status', id: 'note', hidden: '' });
  const content = h('div');
  function toggle(id, label, key, onchange) {
    const input = h('input', { type: 'checkbox', id, checked: state[key], onchange: (e) => {
      state[key] = e.target.checked;
      if (onchange) onchange(e.target.checked); else requestDraw();
    } });
    ov.inputs[key] = input;
    return h('label', { class: 'toggle' }, input, label);
  }
  function setMesh(on) {
    requestDraw();
    if (!on || outlines || outlinesLoading) return;
    outlinesLoading = true;
    fetch('data/outlines.json')
      .then((r) => { if (!r.ok) throw new Error('HTTP ' + r.status); return r.json(); })
      .then((d) => { outlines = d; requestDraw(); })
      .catch((err) => {
        if (!state.mesh) return;
        state.mesh = false; ov.inputs.mesh.checked = false;
        state.note = 'The walkable ground could not be loaded (' + err.message + ').';
        panel.classList.remove('collapsed');
        renderPanel(); requestDraw();
      })
      .then(() => { outlinesLoading = false; });
  }
  function buildOverview() {
    const layered = atlas.layers.length > 1;
    ov.layers = h('div', { class: 'tabs seg', role: 'group', 'aria-label': 'Layer' });
    ov.layerBtns = {};
    for (const l of atlas.layers) {
      ov.layerBtns[l.id] = h('button', { type: 'button', id: 'layer-' + l.id, 'aria-pressed': 'false',
        onclick: () => switchLayer(l.id) }, l.name);
      ov.layers.appendChild(ov.layerBtns[l.id]);
    }
    ov.input = h('input', { type: 'search', id: 'zone-search', autocomplete: 'off', spellcheck: 'false', enterkeyhint: 'search' });
    ov.input.addEventListener('input', () => { setQuery(ov.input.value); requestDraw(); });
    ov.input.addEventListener('keydown', (e) => {
      if (e.key === 'Escape') { e.preventDefault(); setQuery(''); requestDraw(); }
      else if (e.key === 'Enter') {
        e.preventDefault();
        const r = search(state.query);
        if (r.length) focusZone(r[0].id);
      }
    });
    ov.counts = h('p', { class: 'meta', id: 'counts' });
    ov.list = h('div', { id: 'zone-list' });
    ov.root = h('div', null,
      h('h1', null, atlas.title),
      layered ? ov.layers : null,
      ov.intro = h('p', null, ''),
      h('label', { class: 'lbl', for: 'zone-search' }, 'Find a zone'),
      ov.input,
      toggle('t-links', 'Show links between zone lines', 'links'),
      toggle('t-labels', 'Show zone names', 'labels'),
      toggle('t-mesh', 'Show walkable ground from the mesh', 'mesh', setMesh),
      ov.counts, ov.list);
  }
  function updateOverview() {
    const L = cur();
    for (const id in ov.layerBtns) ov.layerBtns[id].setAttribute('aria-pressed', String(id === state.layer));
    for (const k in ov.inputs) ov.inputs[k].checked = state[k];
    const conns = L.conns;
    ov.intro.textContent = (L.world
      ? 'Every zone, cropped to its walls, where it lies on the map of Vana\u2019diel. '
      : 'Realms the map of Vana\u2019diel does not show, each cropped to its shape. ') +
      'Click one to turn to it and see its map whole. Zoom in, or open a map, to click its zone lines, ships and airships and go where they lead.';
    ov.counts.textContent = L.zones.length + ' zones, ' + conns.length + ' connections' + (L.links.length ? ', ' + L.links.length + ' other ways' : '') +
      (atlas.built ? ' (built ' + atlas.built + ')' : '') + '.';
    renderList();
  }

  // names compare without case, apostrophes, accents or punctuation
  function norm(s) {
    return s.normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase()
      .replace(/['\u2019`]/g, '').replace(/[^a-z0-9]+/g, ' ').trim();
  }
  function search(q) {
    q = norm(q);
    if (!q) return [];
    const out = [], tight = (t) => t.replace(/ /g, ''); // "sandoria" finds San d'Oria
    for (const z of atlas.zones) {
      const n = nameN[z.id];
      const s = n.startsWith(q) ? 0 : (' ' + n).includes(' ' + q) ? 1 : tight(n).includes(tight(q)) ? 2 : -1;
      if (s >= 0) out.push({ z, id: z.id, s });
    }
    out.sort((a, b) => (a.s - b.s) || ((b.z.layer === state.layer) - (a.z.layer === state.layer)) ||
      a.z.name.localeCompare(b.z.name));
    return out.map((r) => r.z);
  }
  function setQuery(q) {
    state.query = q;
    state.match = norm(q) ? new Set(search(q).map((z) => z.id)) : null;
    if (ov.input) {
      if (ov.input.value !== q) ov.input.value = q;
      renderList();
    }
  }
  function zoneButton(z, sub) {
    return h('li', null, h('button', { type: 'button', id: 'zone-' + z.slug, onclick: () => focusZone(z.id) },
      z.name, h('span', { class: 'sub' }, sub)));
  }
  function renderList() {
    const L = cur();
    ov.list.textContent = '';
    if (norm(state.query)) {
      const res = search(state.query);
      ov.list.appendChild(h('p', { class: 'meta', role: 'status', id: 'results' },
        res.length ? res.length + (res.length === 1 ? ' zone' : ' zones') + ' found.' : 'No zone has that name.'));
      const ul = h('ul', { class: 'list' });
      for (const z of res) {
        ul.appendChild(zoneButton(z, z.region + (z.layer !== state.layer ? ', ' + LD[z.layer].name : '')));
      }
      ov.list.appendChild(ul);
      return;
    }
    const closedByDefault = L.zones.length > 30;
    for (const r of L.regions) {
      const key = L.id + '|' + r.name;
      const open = key in openRegions ? openRegions[key] : !closedByDefault;
      const ul = h('ul', { class: 'list' });
      for (const z of r.zones) ul.appendChild(zoneButton(z, z.kind));
      ov.list.appendChild(h('details', { class: 'region', open, id: 'region-' + r.name.replace(/[^A-Za-z0-9]+/g, '-'),
        ontoggle: (e) => { openRegions[key] = e.target.open; } },
        h('summary', null, r.name, h('span', { class: 'sub' }, String(r.zones.length))), ul));
    }
  }

  function renderPanel() {
    const act = document.activeElement;
    const aid = act && panelBody.contains(act) ? act.id : '';
    noteEl.textContent = state.note; noteEl.hidden = !state.note;
    if (state.focus == null) {
      if (content.firstChild !== ov.root) { content.textContent = ''; content.appendChild(ov.root); }
      updateOverview();
    } else {
      content.textContent = '';
      renderZonePanel(zoneById[state.focus]);
    }
    if (aid && act && !act.isConnected && $(aid)) $(aid).focus();
  }

  function renderZonePanel(z) {
    const act = activeSheet(z);
    const layered = atlas.layers.length > 1;
    content.append(
      h('button', { type: 'button', class: 'btn back', id: 'back', onclick: () => showPatchwork() }, 'Back to patchwork'),
      h('h1', null, z.name),
      h('p', { class: 'meta' }, z.region + ', ' + z.kind + (layered ? ', ' + LD[z.layer].name : '')));
    if (z.sheets.length > 1) {
      const tabs = h('div', { class: 'tabs', role: 'group', 'aria-label': 'Floors' });
      const key = state.sheetKey[z.id];
      const ovs = z.sheets.filter((x) => x.overview);
      if (ovs.length > 1) {
        tabs.appendChild(h('button', {
          type: 'button', id: 'floor-all', 'aria-pressed': String(!key),
          onclick: () => pickFloor(z, null)
        }, 'All maps'));
      }
      for (const sh of z.sheets) {
        const on = key ? sh.key === key : (ovs.length === 1 && sh === ovs[0]);
        tabs.appendChild(h('button', {
          type: 'button', id: 'floor-' + sh.key, 'aria-pressed': String(on),
          onclick: () => pickFloor(z, sh)
        }, sh.label || ('Floor ' + sh.floor)));
      }
      content.appendChild(tabs);
    }
    // a grid square is 32 of the map's 512 units: w / 16 px
    const square = Math.round(act.w / (16 * act.ppy));
    const scale = act.source === 'mesh'
      ? 'The game has no map of this zone: this one is drawn from its collision mesh, at its true scale.'
      : 'One grid square here is ' + square + ' yalms.' + checkText(act.scale_check);
    content.appendChild(h('p', { class: 'meta', id: 'scale' }, scale));
    const lines = atlas.lines.filter((l) => l.zone === z.id);
    const ways = wayEnds[z.id] || [];
    if (lines.length || !ways.length) content.appendChild(h('h2', null, 'Exits'));
    if (!lines.length && !ways.length) content.appendChild(h('p', null, 'No zone lines recorded.'));
    if (lines.length) {
      const ul = h('ul', { class: 'list' });
      for (const l of lines) {
        ul.appendChild(h('li', null, h('button', {
          type: 'button', id: 'exit-' + l.id, onclick: () => followLine(l),
          onmouseenter: () => { state.hoverLine = l.id; requestDraw(); },
          onmouseleave: () => { state.hoverLine = null; requestDraw(); }
        }, destName(l), h('span', { class: 'sub' }, exitSub(l)))));
      }
      content.appendChild(ul);
    }
    if (ways.length) {
      content.appendChild(h('h2', null, 'Other ways'));
      const ul = h('ul', { class: 'list' });
      for (const e of ways) {
        ul.appendChild(h('li', null, h('button', {
          type: 'button', id: 'way-' + e.id, onclick: () => followWay(e),
          onmouseenter: () => { state.hoverWay = e.id; requestDraw(); },
          onmouseleave: () => { state.hoverWay = null; requestDraw(); }
        }, zoneById[e.to.zone].name, h('span', { class: 'sub' }, waySub(e)))));
      }
      content.appendChild(ul);
    }
  }

  // ---------- pointer input ----------
  const pointers = new Map();
  let drag = null, gesture = false, pinchLast = null;
  function canvasXY(e) { const r = canvas.getBoundingClientRect(); return [e.clientX - r.left, e.clientY - r.top]; }

  canvas.addEventListener('pointerdown', (e) => {
    canvas.setPointerCapture(e.pointerId);
    const p = canvasXY(e);
    pointers.set(e.pointerId, p);
    if (pointers.size === 1) { drag = { x0: p[0], y0: p[1], moved: false }; gesture = false; }
    else { gesture = true; drag = null; pinchLast = pinchState(); }
    tip.hidden = true;
  });
  function pinchState() {
    const pts = [...pointers.values()];
    if (pts.length < 2) return null;
    return { d: Math.hypot(pts[0][0] - pts[1][0], pts[0][1] - pts[1][1]) || 1,
             mx: (pts[0][0] + pts[1][0]) / 2, my: (pts[0][1] + pts[1][1]) / 2 };
  }
  canvas.addEventListener('pointermove', (e) => {
    const p = canvasXY(e);
    if (!pointers.has(e.pointerId)) { hover(p); return; }
    const prev = pointers.get(e.pointerId);
    pointers.set(e.pointerId, p);
    if (pointers.size >= 2) {
      const now = pinchState();
      if (pinchLast && now) {
        panBy(now.mx - pinchLast.mx, now.my - pinchLast.my);
        zoomAt(now.mx, now.my, now.d / pinchLast.d);
      }
      pinchLast = now;
      return;
    }
    if (!drag) return;
    if (!drag.moved && Math.hypot(p[0] - drag.x0, p[1] - drag.y0) > 5) drag.moved = true;
    if (drag.moved) { panBy(p[0] - prev[0], p[1] - prev[1]); canvas.style.cursor = 'grabbing'; }
  });
  function endPointer(e, cancelled) {
    const p = canvasXY(e);
    pointers.delete(e.pointerId);
    pinchLast = null;
    canvas.style.cursor = '';
    if (drag && !drag.moved && !gesture && !cancelled) clickAt(p[0], p[1]);
    if (pointers.size === 0) drag = null;
  }
  canvas.addEventListener('pointerup', (e) => endPointer(e, false));
  canvas.addEventListener('pointercancel', (e) => endPointer(e, true));
  canvas.addEventListener('pointerleave', () => { if (!pointers.size) { setHover(null, null, null); tip.hidden = true; } });

  function clickAt(sx, sy) {
    const l = hitLine(sx, sy);
    if (l) { followLine(l); return; }
    const e = hitWay(sx, sy);
    if (e) { followWay(e); return; }
    const z = hitZone(sx, sy);
    if (z) focusZone(z.id);
  }
  function hover(p) {
    if (!atlas) return;
    const l = hitLine(p[0], p[1]);
    const e = l ? null : hitWay(p[0], p[1]);
    const z = l || e ? null : hitZone(p[0], p[1]);
    setHover(z ? z.id : null, l ? l.id : null, e ? e.id : null);
    canvas.style.cursor = l || e || z ? 'pointer' : '';
    if (l || e || z) {
      tip.textContent = l ? 'To ' + destName(l) : e ? wayTip(e) : z.name;
      tip.hidden = false;
      tip.style.left = Math.min(p[0] + 14, Math.max(0, W - tip.offsetWidth - 4)) + 'px';
      tip.style.top = Math.min(p[1] + 16, H - 30) + 'px';
    } else tip.hidden = true;
  }
  function setHover(zid, lid, wid) {
    if (zid !== state.hoverZone || lid !== state.hoverLine || wid !== state.hoverWay) {
      state.hoverZone = zid; state.hoverLine = lid; state.hoverWay = wid; requestDraw();
    }
  }
  canvas.addEventListener('wheel', (e) => {
    e.preventDefault();
    const p = canvasXY(e);
    const k = e.deltaMode === 1 ? 16 : 1;
    zoomAt(p[0], p[1], Math.exp(-e.deltaY * k * 0.0015));
  }, { passive: false });
  canvas.addEventListener('dblclick', (e) => { const p = canvasXY(e); zoomAt(p[0], p[1], 2); });

  document.addEventListener('keydown', (e) => {
    const t = e.target;
    if (t && (t.tagName === 'INPUT' || t.tagName === 'TEXTAREA' || t.tagName === 'SELECT' || t.isContentEditable)) return;
    if (e.ctrlKey || e.metaKey || e.altKey || !atlas) return;
    const step = 60;
    switch (e.key) {
      case '/':
        e.preventDefault();
        if (state.focus != null) showPatchwork();
        panel.classList.remove('collapsed');
        ov.input.focus();
        break;
      case 'Escape': if (state.focus != null) showPatchwork(); break;
      case '+': case '=': zoomAt(W / 2, H / 2, 1.3); break;
      case '-': case '_': zoomAt(W / 2, H / 2, 1 / 1.3); break;
      case 'ArrowLeft': panBy(step, 0); e.preventDefault(); break;
      case 'ArrowRight': panBy(-step, 0); e.preventDefault(); break;
      case 'ArrowUp': panBy(0, step); e.preventDefault(); break;
      case 'ArrowDown': panBy(0, -step); e.preventDefault(); break;
    }
  });
  $('compass').addEventListener('click', () => {
    setTarget({ x: view.x, z: view.z, s: view.s, phi: 0 }, true);
    state.autoFit = false;
  });
  $('panel-toggle').addEventListener('click', () => {
    const c = panel.classList.toggle('collapsed');
    $('panel-toggle').setAttribute('aria-expanded', String(!c));
    $('panel-toggle').textContent = c ? 'Show panel' : 'Collapse panel';
    window.setTimeout(resize, 0);
  });
  window.addEventListener('hashchange', () => applyHash(true));

  // ---------- sizing ----------
  function resize() {
    const r = stage.getBoundingClientRect();
    dpr = window.devicePixelRatio || 1;
    W = Math.round(r.width); H = Math.round(r.height);
    canvas.width = Math.max(1, Math.round(W * dpr));
    canvas.height = Math.max(1, Math.round(H * dpr));
    if (atlas && W) {
      updateMinS();
      if (state.autoFit && !state.anim) fitCurrent();
    }
    draw();
  }
  if (window.ResizeObserver) new ResizeObserver(resize).observe(stage);
  window.addEventListener('resize', resize);
  new MutationObserver(() => requestDraw()).observe(document.documentElement, { attributes: true, attributeFilter: ['data-theme'] });
  window.matchMedia('(prefers-color-scheme: dark)').addEventListener('change', () => requestDraw());

  function fail(msg) {
    $('loading').hidden = true;
    const m = $('message');
    m.textContent = msg; m.hidden = false;
    panelBody.textContent = '';
    panelBody.appendChild(h('p', null, msg));
  }

  const getJson = (src) => fetch(src).then((r) => { if (!r.ok) throw new Error('HTTP ' + r.status); return r.json(); });
  // without the shapes the maps are cropped to their rougher content outlines
  Promise.all([getJson('data/atlas.json'), getJson('data/shapes.json').catch(() => ({}))])
    .then(([data, shapes]) => {
      buildData(data);
      setShapes(shapes);
      state.layer = atlas.layers[0].id;
      panelBody.append(noteEl, content);
      buildOverview();
      resize();
      ensureThumbs(state.layer);
      applyHash(false);
      renderPanel();
      resize();
    })
    .catch((err) => fail('The atlas data could not be loaded (' + err.message + ').'));
}
