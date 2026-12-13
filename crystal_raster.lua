-- crystal_raster: antialiased shape masks and baked gradients written as PNG.
--
-- Windower prims can only show a solid colour or a texture file. Every curved
-- or slanted ImGui primitive (rounded corners, circles, triangles, diagonal
-- lines, check marks) is drawn here once, at its exact pixel size, into a
-- white-on-transparent mask that the prim tints. Gradients are baked with
-- their real colours. Files are cached by geometry key, so each shape is
-- rasterized once per session.
--
-- Spec: verification/2026-12-12/SPEC.md §3 (draw list), rule 2 (no silent fallback).
local bit = bit or require('bit');
local band, bxor, rshift = bit.band, bit.bxor, bit.rshift;
local floor, ceil, sqrt, max, min, abs = math.floor, math.ceil, math.sqrt, math.max, math.min, math.abs;
local char, concat = string.char, table.concat;

local R = {};

------------------------------------------------------------------------
-- PNG encoding (RGBA8, zlib "stored" deflate blocks; no compression needed)
------------------------------------------------------------------------
local crc_table = {};
for n = 0, 255 do
    local c = n;
    for _ = 1, 8 do
        if band(c, 1) == 1 then c = bxor(0xEDB88320, rshift(c, 1)); else c = rshift(c, 1); end
    end
    crc_table[n] = c;
end
local function crc32(s, crc)
    crc = bxor(crc or 0, 0xFFFFFFFF);
    for i = 1, #s do crc = bxor(crc_table[band(bxor(crc, s:byte(i)), 0xFF)], rshift(crc, 8)); end
    return bxor(crc, 0xFFFFFFFF);
end
local function u32be(n)
    n = n % 4294967296;
    return char(floor(n / 16777216) % 256, floor(n / 65536) % 256, floor(n / 256) % 256, n % 256);
end
local function chunk(kind, data)
    return u32be(#data) .. kind .. data .. u32be(crc32(kind .. data));
end
local function zlib_stored(raw)
    local parts, a, b = { char(0x78, 0x01) }, 1, 0;
    local s1, s2 = 1, 0;
    for i = 1, #raw do s1 = (s1 + raw:byte(i)) % 65521; s2 = (s2 + s1) % 65521; end
    local pos, n = 1, #raw;
    repeat
        local len = min(65535, n - pos + 1);
        local final = (pos + len > n) and 1 or 0;
        parts[#parts + 1] = char(final, len % 256, floor(len / 256), (65535 - len) % 256, floor((65535 - len) / 256));
        parts[#parts + 1] = raw:sub(pos, pos + len - 1);
        pos = pos + len;
    until pos > n;
    parts[#parts + 1] = u32be(s2 * 65536 + s1);
    return concat(parts);
end
-- pixels: array of rows; row = array of {r,g,b,a} 0-255 integers.
function R.encode_png(w, h, pixel)
    assert(w >= 1 and h >= 1 and w <= 4096 and h <= 4096, 'crystal_raster: bad image size');
    local rows = {};
    for y = 0, h - 1 do
        local row = { char(0) };
        for x = 0, w - 1 do
            local r, g, b, a = pixel(x, y);
            row[#row + 1] = char(r, g, b, a);
        end
        rows[#rows + 1] = concat(row);
    end
    local ihdr = u32be(w) .. u32be(h) .. char(8, 6, 0, 0, 0);
    return '\137PNG\r\n\26\n' .. chunk('IHDR', ihdr) .. chunk('IDAT', zlib_stored(concat(rows))) .. chunk('IEND', '');
end

------------------------------------------------------------------------
-- Coverage tests (4x4 supersampling per pixel)
------------------------------------------------------------------------
local SS = 4;
local function coverage_mask(w, h, inside)
    local cov = {};
    for y = 0, h - 1 do
        local row = {};
        for x = 0, w - 1 do
            local hits = 0;
            for sy = 0, SS - 1 do
                local py = y + (sy + 0.5) / SS;
                for sx = 0, SS - 1 do
                    if inside(x + (sx + 0.5) / SS, py) then hits = hits + 1; end
                end
            end
            row[x] = hits / (SS * SS);
        end
        cov[y] = row;
    end
    return cov;
end
local function seg_dist2(px, py, ax, ay, bx, by)
    local dx, dy = bx - ax, by - ay;
    local l2 = dx * dx + dy * dy;
    local t = l2 > 0 and max(0, min(1, ((px - ax) * dx + (py - ay) * dy) / l2)) or 0;
    local qx, qy = ax + t * dx - px, ay + t * dy - py;
    return qx * qx + qy * qy;
end
local function in_convex(px, py, pts)
    local sign = 0;
    for i = 1, #pts do
        local a, b = pts[i], pts[i % #pts + 1];
        local cross = (b[1] - a[1]) * (py - a[2]) - (b[2] - a[2]) * (px - a[1]);
        if cross ~= 0 then
            local s = cross > 0 and 1 or -1;
            if sign == 0 then sign = s; elseif s ~= sign then return false; end
        end
    end
    return true;
end

------------------------------------------------------------------------
-- Cache
------------------------------------------------------------------------
local function q(v) return floor(v * 4 + 0.5) / 4; end  -- quarter-pixel key precision
local writer;   -- function(path, bytes) -> ok, err
local directory;
local cache = {};
local count = 0;

-- options.dir: absolute directory ending in a slash; options.write(path, bytes)
function R.init(options)
    assert(type(options.dir) == 'string' and options.dir:sub(-1):match('[/\\]'), 'crystal_raster: dir must end with a slash');
    assert(type(options.write) == 'function', 'crystal_raster: write function required');
    directory, writer, cache, count = options.dir, options.write, {}, 0;
end

local function store(key, w, h, pixel)
    local hit = cache[key];
    if hit then return hit; end
    assert(writer, 'crystal_raster: init() was not called');
    count = count + 1;
    local name = ('c%05d.png'):format(count);
    local path = directory .. name;
    local ok, err = writer(path, R.encode_png(w, h, pixel));
    if not ok then error('crystal_raster: cannot write texture ' .. path .. ': ' .. tostring(err), 0); end
    hit = { path = path, w = w, h = h };
    cache[key] = hit;
    return hit;
end
local function mask_png(key, w, h, inside)
    -- Cache first: the coverage mask is the expensive part (it was being
    -- rebuilt every frame before the cache was consulted).
    local hit = cache[key];
    if hit then return hit; end
    return store(key, w, h, (function()
        local cov = coverage_mask(w, h, inside);
        return function(x, y)
            local a = floor(cov[y][x] * 255 + 0.5);
            return 255, 255, 255, a;
        end;
    end)());
end

------------------------------------------------------------------------
-- Shapes. Each returns { path, x, y, w, h }: integer placement in screen px.
-- Geometry is given in absolute float coordinates exactly as ImGui gets it.
------------------------------------------------------------------------
local function placed(tex, x, y) return { path = tex.path, x = x, y = y, w = tex.w, h = tex.h }; end

-- Filled convex polygon (triangles, quads).
function R.polygon(points)
    local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge;
    for _, p in ipairs(points) do
        x0, y0, x1, y1 = min(x0, p[1]), min(y0, p[2]), max(x1, p[1]), max(y1, p[2]);
    end
    local bx, by = floor(x0), floor(y0);
    local w, h = max(1, ceil(x1) - bx), max(1, ceil(y1) - by);
    local rel, key = {}, { 'poly', w, h };
    for i, p in ipairs(points) do
        rel[i] = { q(p[1] - bx), q(p[2] - by) };
        key[#key + 1] = rel[i][1]; key[#key + 1] = rel[i][2];
    end
    local tex = mask_png(concat(key, ','), w, h, function(px, py) return in_convex(px, py, rel); end);
    return placed(tex, bx, by);
end

-- Thick polyline (ImGui PathStroke without closing): lines, check marks.
function R.polyline(points, thickness)
    local half = thickness / 2;
    local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge;
    for _, p in ipairs(points) do
        x0, y0, x1, y1 = min(x0, p[1]), min(y0, p[2]), max(x1, p[1]), max(y1, p[2]);
    end
    local bx, by = floor(x0 - half - 1), floor(y0 - half - 1);
    local w, h = ceil(x1 + half + 1) - bx, ceil(y1 + half + 1) - by;
    local rel, key = {}, { 'line', w, h, q(thickness) };
    for i, p in ipairs(points) do
        rel[i] = { q(p[1] - bx), q(p[2] - by) };
        key[#key + 1] = rel[i][1]; key[#key + 1] = rel[i][2];
    end
    local h2 = half * half;
    local tex = mask_png(concat(key, ','), w, h, function(px, py)
        for i = 1, #rel - 1 do
            local a, b = rel[i], rel[i + 1];
            -- ImGui strokes are butt-capped quads: project, then test perpendicular distance.
            local dx, dy = b[1] - a[1], b[2] - a[2];
            local l2 = dx * dx + dy * dy;
            local t = l2 > 0 and ((px - a[1]) * dx + (py - a[2]) * dy) / l2 or 0;
            local inner = (i > 1 or t >= 0) and (i < #rel - 1 or t <= 1);
            if inner and seg_dist2(px, py, a[1], a[2], b[1], b[2]) <= h2 then return true; end
        end
        return false;
    end);
    return placed(tex, bx, by);
end

-- Filled circle.
function R.disc(cx, cy, r)
    local bx, by = floor(cx - r), floor(cy - r);
    local w, h = ceil(cx + r) - bx, ceil(cy + r) - by;
    local ox, oy, rr = q(cx - bx), q(cy - by), q(r);
    local tex = mask_png(concat({ 'disc', w, h, ox, oy, rr }, ','), w, h, function(px, py)
        local dx, dy = px - ox, py - oy; return dx * dx + dy * dy <= rr * rr;
    end);
    return placed(tex, bx, by);
end

-- Circle outline (stroke centred on radius r, as ImGui AddCircle).
function R.ring(cx, cy, r, thickness)
    local half = thickness / 2;
    local bx, by = floor(cx - r - half), floor(cy - r - half);
    local w, h = ceil(cx + r + half) - bx, ceil(cy + r + half) - by;
    local ox, oy, rr, hh = q(cx - bx), q(cy - by), q(r), q(half);
    local tex = mask_png(concat({ 'ring', w, h, ox, oy, rr, hh }, ','), w, h, function(px, py)
        local d = sqrt((px - ox) ^ 2 + (py - oy) ^ 2); return abs(d - rr) <= hh;
    end);
    return placed(tex, bx, by);
end

-- Size in px of the square tile that holds one rounded corner.
-- Fill (ImGui PathRect(a, b, r) filled): arc centre r px in from the corner.
-- Stroke (ImGui AddRect: path inset 0.5 px, stroke t centred on the path):
-- arc centre r + 0.5 px in, covering |d - r| <= t/2.
function R.corner_size(r, stroke_t)
    if stroke_t then return max(1, ceil(r + 0.5 + stroke_t / 2)); end
    return max(1, ceil(r));
end
-- One corner tile: which = 'tl','tr','bl','br'. The tile also carries the
-- straight edges up to its border, so straight edge prims start at n px.
function R.corner(which, r, stroke_t)
    local n = R.corner_size(r, stroke_t);
    local key = concat({ 'corner', which, q(r), stroke_t and q(stroke_t) or 'f' }, ',');
    local k = stroke_t and (r + 0.5) or r;
    local flip_x = (which == 'tr' or which == 'br');
    local flip_y = (which == 'bl' or which == 'br');
    local half = stroke_t and stroke_t / 2 or 0;
    local tex = mask_png(key, n, n, function(px, py)
        if flip_x then px = n - px; end
        if flip_y then py = n - py; end
        local qx, qy = k - px, k - py;  -- > 0 means toward the outer corner
        local d;
        if qx > 0 and qy > 0 then d = sqrt(qx * qx + qy * qy);
        elseif qy > 0 then d = qy;
        elseif qx > 0 then d = qx;
        else d = 0; end
        if stroke_t then return abs(d - r) <= half; end
        return d <= r;
    end);
    return { path = tex.path, w = n, h = n };
end

-- Two-colour linear gradient baked with straight (non-premultiplied) RGBA,
-- interpolated per channel as ImGui's vertex colours are.
-- c0/c1: {r,g,b,a} 0-255. vertical=false: c0 left -> c1 right.
function R.gradient(c0, c1, vertical)
    local n = 256;
    local key = concat({ 'grad', vertical and 'v' or 'h', c0[1], c0[2], c0[3], c0[4], c1[1], c1[2], c1[3], c1[4] }, ',');
    local w, h = vertical and 1 or n, vertical and n or 1;
    local tex = store(key, w, h, function(x, y)
        local t = (vertical and y or x) / (n - 1);
        local function mix(i) return floor(c0[i] + (c1[i] - c0[i]) * t + 0.5); end
        return mix(1), mix(2), mix(3), mix(4);
    end);
    return { path = tex.path, w = w, h = h };
end

function R.stats() return { textures = count }; end

return R;
