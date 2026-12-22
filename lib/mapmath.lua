--[[
* UberMap - map view math.
*
* Kept free of Ashita/D3D dependencies so it can be exercised outside the game
* by test_zoom.lua.  All values are in screen pixels unless noted.
--]]

local M = { };

--[[
* Returns the zoom at which the map covers the whole viewport.  This is also
* the minimum zoom, so the frame is never letterboxed: the short side is what
* runs out of room first, and the long side overflows and pans.
--]]
function M.cover_zoom(map_w, map_h, view_w, view_h)
    return math.max(view_w / map_w, view_h / map_h);
end

--[[
* Returns the zoom at which a map_w x map_h span fits inside the viewport.  The
* opposite of cover_zoom: the long side is what runs out of room first, so the
* whole span stays visible and the short side gets slack.
--]]
function M.fit_zoom(map_w, map_h, view_w, view_h)
    return math.min(view_w / map_w, view_h / map_h);
end

function M.clamp(v, lo, hi)
    return math.max(lo, math.min(v, hi));
end

--[[
* Keeps the pan inside the drawn image.  When the image is smaller than the
* viewport on this axis the pan goes negative, which centers it.
--]]
function M.clamp_pan(pan, content, view)
    if (content <= view) then
        return (content - view) / 2;
    end
    return M.clamp(pan, 0, content - view);
end

--[[
* Keeps a panel of 'size' inside the 'view' long span that starts at 'origin',
* on one axis.  A panel too big for the span pins to the origin, so its head
* stays on screen and its tail is what runs off.
--]]
function M.clamp_box(v, size, origin, view)
    return math.max(origin, math.min(v, origin + view - size));
end

--[[
* Returns the pan that keeps the map pixel under the cursor pinned in place
* across a zoom change.  'cursor' is relative to the viewport's top-left.
--]]
function M.zoom_anchor(pan, cursor, old_zoom, new_zoom)
    return ((pan + cursor) / old_zoom) * new_zoom - cursor;
end

--[[
* Source-image pixel -> screen pixel.  The inverse of to_map.
--]]
function M.to_screen(map_v, pan, zoom, origin)
    return origin - pan + map_v * zoom;
end

--[[
* Screen pixel -> source-image pixel.  'origin' is the viewport's top-left.
* The result is locked to the image: the same spot on the map returns the same
* coordinate at any zoom or pan.
--]]
function M.to_map(screen_v, pan, zoom, origin)
    return (screen_v - origin + pan) / zoom;
end

--[[
* Zone maps.
*
* A zone map is not a separate view: it is drawn inside the world map, as a
* quad centred on the zone's own marker, so going into a zone is one zoom on
* one canvas rather than a cut from one image to another.  Everything below is
* in world-map pixels except u, v, which are 0..1 across the zone image.
--]]

-- A zone map takes over at ZONE_ENTER of the zoom at which its quad fits the
-- viewport, and lets go below ZONE_LEAVE, so a wheel resting near the boundary
-- does not flicker between the two images.
M.ZONE_ENTER = 0.9;
M.ZONE_LEAVE = 0.7;

--[[
* The world-space rect of a zone map centred on (cx, cy).  'span' is how many
* world pixels wide the zone lands, and 'aspect' the image's width / height, so
* a non-square map keeps its shape.
--]]
function M.zone_rect(cx, cy, span, aspect)
    local w = span;
    local h = span / (aspect or 1);
    return { x0 = cx - w / 2, y0 = cy - h / 2, x1 = cx + w / 2, y1 = cy + h / 2 };
end

-- World pixel -> 0..1 across the rect, and back.
function M.world_to_uv(r, wx, wy)
    return (wx - r.x0) / (r.x1 - r.x0), (wy - r.y0) / (r.y1 - r.y0);
end

function M.uv_to_world(r, u, v)
    return r.x0 + u * (r.x1 - r.x0), r.y0 + v * (r.y1 - r.y0);
end

-- The zoom at which the rect just fits the viewport.
function M.rect_fit(r, view_w, view_h)
    return M.fit_zoom(r.x1 - r.x0, r.y1 - r.y0, view_w, view_h);
end

--[[
* Whether the zone map holds the view.  'inside' is the answer last frame; the
* gap between ZONE_ENTER and ZONE_LEAVE is what keeps it from flickering.
--]]
function M.zone_hold(inside, zoom, fit)
    if (inside) then
        return zoom >= fit * M.ZONE_LEAVE;
    end
    return zoom >= fit * M.ZONE_ENTER;
end

-- The pan that puts world coordinate 'c' at the middle of a 'view' long span,
-- and the world coordinate a pan leaves there.  One axis at a time, like the
-- rest of this file.
function M.pan_for(c, zoom, view)
    return c * zoom - view / 2;
end

function M.centre_of(pan, zoom, view)
    return (pan + view / 2) / zoom;
end

-- Ease in and out: slow off the mark, slow into the landing.
function M.ease(t)
    t = M.clamp(t, 0, 1);
    return t * t * (3 - 2 * t);
end

--[[
* One step of a glide between two views, each { cx, cy, zoom }.  The zoom is
* walked on a log scale so every frame magnifies by the same factor, which is
* what makes a long zoom read as steady instead of lurching at the far end.
* The centre is weighted by how far the zoom has got, not by t, so the target
* drifts into the middle at the rate it grows rather than sliding past first.
--]]
function M.glide(a, b, t)
    local e  = M.ease(t);
    local la = math.log(a.zoom);
    local lb = math.log(b.zoom);
    local zoom = math.exp(la + (lb - la) * e);
    -- How much of the way the zoom has come, 0..1, in screen terms.
    local k = e;
    if (math.abs(b.zoom - a.zoom) > 1e-9) then
        k = (1 / a.zoom - 1 / zoom) / (1 / a.zoom - 1 / b.zoom);
    end
    return a.cx + (b.cx - a.cx) * k, a.cy + (b.cy - a.cy) * k, zoom;
end

--[[
* The zone image's alpha over a glide in.  The world map carries the first
* stretch on its own; the crossfade runs over the last 'span' of t.
--]]
function M.fade(t, span)
    span = span or 0.4;
    return M.clamp((t - (1 - span)) / span, 0, 1);
end

--[[
* Travel routes.
*
* A route is a Bezier curve between two markers, or a smooth curve through
* points (M.through).  Its middle points are given against the straight line
* joining the two (see lib/routes.lua), so it keeps its shape whichever pair of
* markers it is drawn between and wherever they are moved.  The work is done
* in screen pixels: a Bezier curve's points can be
* carried to the screen before it is drawn, and the dashes are a screen size,
* the same at every zoom the way the labels are.
--]]

--[[
* The curve's points, ends included, for a route from (ax, ay) to (bx, by).
* Each bend is { u, v }: u is how far along the line from a to b, and v how far
* off it to the left of travel, both as fractions of its length.  No bend is a
* straight line, one an arc and two an S.  A route's 'via' points are given
* the same way, for M.through.
--]]
function M.route_points(ax, ay, bx, by, bend)
    local dx, dy = bx - ax, by - ay;
    local pts = { { ax, ay } };
    for _, b in ipairs(bend or { }) do
        -- Left of travel is (dy, -dx): y runs down the screen.
        table.insert(pts, { ax + b[1] * dx + b[2] * dy, ay + b[1] * dy - b[2] * dx });
    end
    table.insert(pts, { bx, by });
    return pts;
end

-- The point t (0..1) along a Bezier curve of any degree, by de Casteljau.
function M.bezier(pts, t)
    local xs, ys = { }, { };
    for i, p in ipairs(pts) do
        xs[i], ys[i] = p[1], p[2];
    end
    for k = #pts - 1, 1, -1 do
        for i = 1, k do
            xs[i] = xs[i] + (xs[i + 1] - xs[i]) * t;
            ys[i] = ys[i] + (ys[i + 1] - ys[i]) * t;
        end
    end
    return xs[1], ys[1];
end

--[[
* The curve as a polyline of segments no longer than 'step', each point
* { x, y, s } with s how far along the curve it is.  The points are evenly
* spaced in t, not along the curve.  A degree d curve moves no faster than d
* times its longest control edge per unit of t, and no edge is longer than the
* outline of all of them, so d samples per step of outline is enough wherever
* the curve runs fastest.
--]]
function M.trace(pts, step)
    local hull = 0;
    for i = 2, #pts do
        hull = hull + math.sqrt((pts[i][1] - pts[i - 1][1]) ^ 2
                              + (pts[i][2] - pts[i - 1][2]) ^ 2);
    end
    local n = math.max(1, math.ceil((#pts - 1) * hull / step));
    local poly = { };
    local s, px, py = 0, nil, nil;
    for i = 0, n do
        local x, y = M.bezier(pts, i / n);
        if (px ~= nil) then
            s = s + math.sqrt((x - px) ^ 2 + (y - py) ^ 2);
        end
        poly[i + 1] = { x, y, s };
        px, py = x, y;
    end
    return poly;
end

--[[
* A smooth curve through every one of 'pts', as the cubic Bezier curves that
* join each point to the next, each { p, c0, c1, q } as M.bezier takes it.  A
* centripetal Catmull-Rom spline, which neither loops nor cusps between two
* points however unevenly they are spaced.  Each end is given a neighbour
* mirrored through it, so the curve leaves its first point heading for the
* second.  Like a Bezier curve, each piece stays inside its points' box.
--]]
function M.through(pts)
    local n = #pts;
    local function at(i)
        if (i < 1) then
            return { 2 * pts[1][1] - pts[2][1], 2 * pts[1][2] - pts[2][2] };
        elseif (i > n) then
            return { 2 * pts[n][1] - pts[n - 1][1], 2 * pts[n][2] - pts[n - 1][2] };
        end
        return pts[i];
    end
    -- The root of the distance between two points: what makes it centripetal.
    local function root(p, q)
        return math.max(1e-6, math.sqrt(math.sqrt((q[1] - p[1]) ^ 2 + (q[2] - p[2]) ^ 2)));
    end
    local segs = { };
    for i = 1, n - 1 do
        local p0, p1, p2, p3 = at(i - 1), pts[i], pts[i + 1], at(i + 2);
        local d1, d2, d3 = root(p0, p1), root(p1, p2), root(p2, p3);
        local c0, c1 = { }, { };
        for k = 1, 2 do
            c0[k] = (d1 * d1 * p2[k] - d2 * d2 * p0[k]
                     + (2 * d1 * d1 + 3 * d1 * d2 + d2 * d2) * p1[k]) / (3 * d1 * (d1 + d2));
            c1[k] = (d3 * d3 * p1[k] - d2 * d2 * p3[k]
                     + (2 * d3 * d3 + 3 * d3 * d2 + d2 * d2) * p2[k]) / (3 * d3 * (d3 + d2));
        end
        segs[i] = { { p1[1], p1[2] }, c0, c1, { p2[1], p2[2] } };
    end
    return segs;
end

--[[
* Bezier curves laid end to end, as M.through gives them, as one polyline the
* way M.trace gives a single curve: s runs on from each curve into the next.
--]]
function M.trace_path(segs, step)
    local poly = { };
    for _, pts in ipairs(segs) do
        local part = M.trace(pts, step);
        local base = (#poly > 0) and poly[#poly][3] or 0;
        for j = (#poly > 0) and 2 or 1, #part do
            local p = part[j];
            poly[#poly + 1] = { p[1], p[2], base + p[3] };
        end
    end
    return poly;
end

--[[
* How far along the polyline it clears a marker centred on one of its ends:
* the start, or the far end when 'at_end' is set.  'r' is the marker's half
* size, and 'square' says its corners are filled; a round marker is cleared at
* r from its centre.  The answer is measured from the start either way.  Nil
* when the polyline never leaves the marker.
--]]
function M.leave(poly, r, square, at_end)
    local n = #poly;
    local c = at_end and poly[n] or poly[1];
    local function past(p)
        local dx, dy = math.abs(p[1] - c[1]), math.abs(p[2] - c[2]);
        if (square) then
            return math.max(dx, dy) - r;
        end
        return math.sqrt(dx * dx + dy * dy) - r;
    end
    local first, last, dir = 1, n, 1;
    if (at_end) then
        first, last, dir = n, 1, -1;
    end
    local prev = poly[first];
    if (past(prev) > 0) then
        return prev[3];
    end
    for i = first + dir, last, dir do
        local p = poly[i];
        local d = past(p);
        if (d > 0) then
            -- Across one short segment the distance is close enough to
            -- straight to find the crossing by.
            local d0 = past(prev);
            local f = -d0 / (d - d0);
            return prev[3] + (p[3] - prev[3]) * f;
        end
        prev = p;
    end
    return nil;
end

--[[
* Dashes along the polyline between s0 and s1, each { x0, y0, x1, y1 }.  The
* gaps grow from 'gap' as needed for the run to start and end on a whole dash:
* a dashed line that stops in a gap reads as cut short.  Too short a run for
* two dashes gets one in its middle, and too short for one gets none.
--]]
function M.dashes(poly, s0, s1, dash, gap)
    local out = { };
    local len = s1 - s0;
    if (len < dash) then
        return out;
    end
    local n = math.floor((len + gap) / (dash + gap));
    local pitch = (n > 1) and (len - dash) / (n - 1) or 0;
    local first = (n > 1) and s0 or s0 + (len - dash) / 2;
    -- Dashes are asked for in order, so the segment holding each end only
    -- ever moves forward.
    local j = 2;
    local function at(s)
        while (j < #poly and poly[j][3] < s) do
            j = j + 1;
        end
        local a, b = poly[j - 1], poly[j];
        local f = (b[3] > a[3]) and (s - a[3]) / (b[3] - a[3]) or 0;
        return a[1] + (b[1] - a[1]) * f, a[2] + (b[2] - a[2]) * f;
    end
    for k = 0, n - 1 do
        local x0, y0 = at(first + k * pitch);
        local x1, y1 = at(first + k * pitch + dash);
        out[#out + 1] = { x0, y0, x1, y1 };
    end
    return out;
end

--[[
* The point s along the polyline, measured from its start, held to its ends:
* where a route's name goes, and where the pad steps to it.
--]]
function M.poly_at(poly, s)
    for j = 2, #poly do
        local a, b = poly[j - 1], poly[j];
        if (s <= b[3]) then
            local f = (b[3] > a[3]) and M.clamp((s - a[3]) / (b[3] - a[3]), 0, 1) or 0;
            return a[1] + (b[1] - a[1]) * f, a[2] + (b[2] - a[2]) * f;
        end
    end
    local last = poly[#poly];
    return last[1], last[2];
end

--[[
* How far (x, y) is from the stretch of the polyline between s0 and s1, the
* part a route is drawn along: the cursor in the gap it leaves round a marker
* is on the marker, not the route.  math.huge when the stretch is empty.
--]]
function M.poly_dist(poly, x, y, s0, s1)
    local best = math.huge;
    for j = 2, #poly do
        local a, b = poly[j - 1], poly[j];
        local len = b[3] - a[3];
        if (len > 0 and b[3] > s0 and a[3] < s1) then
            -- The segment, trimmed to the stretch where it crosses an end.
            local f0 = (a[3] < s0) and (s0 - a[3]) / len or 0;
            local f1 = (b[3] > s1) and (s1 - a[3]) / len or 1;
            local dx, dy = b[1] - a[1], b[2] - a[2];
            local px, py = a[1] + dx * f0, a[2] + dy * f0;
            local ex, ey = dx * (f1 - f0), dy * (f1 - f0);
            local ee = ex * ex + ey * ey;
            local t = (ee > 0) and M.clamp(((x - px) * ex + (y - py) * ey) / ee, 0, 1) or 0;
            local cx, cy = px + ex * t - x, py + ey * t - y;
            best = math.min(best, cx * cx + cy * cy);
        end
    end
    return math.sqrt(best);
end

return M;
