-- crystal_imgui: the ImGui subset Ashita's ZoneMusic / SCVoice / BeastVoice
-- windows call, with Dear ImGui 1.91 layout semantics, drawn on Windower 4.
--
-- This is not ImGui. It reproduces, for the functions listed in
-- verification/2026-12-12/SPEC.md §4, the geometry ImGui produces
-- (ItemSize, CalcItemSize, CalcItemWidth, text baseline offsets, word wrap,
-- window/child decorations, scrollbars, combo popups, button behaviour), so
-- Ashita's UI source runs unchanged. Any other ImGui call raises
--   crystal_imgui: unsupported ImGui call '<name>' (called from <file>:<line>)
--
-- Values that are not in any addon source come from Ashita's global style,
-- measured from the reference screenshots (SPEC.md §3 "Ashita global style").
local Raster = require('crystal_raster');
local Native = require('crystal_windower');
bit = bit or require('bit');

local floor, ceil, max, min, abs = math.floor, math.ceil, math.max, math.min, math.abs;
local function trunc(v) return v >= 0 and floor(v) or -floor(-v); end
local function round(v) return floor(v + 0.5); end
local function clamp(v, a, b) if v < a then return a; end if v > b then return b; end return v; end

local I = {};      -- the module returned as `imgui`
local g;           -- per-addon context (one Lua state per Windower addon)

------------------------------------------------------------------------
-- Constants exposed as globals, as Ashita does
------------------------------------------------------------------------
local COLOR_NAMES = {
    'Text', 'TextDisabled', 'WindowBg', 'ChildBg', 'PopupBg', 'Border', 'BorderShadow', 'FrameBg',
    'FrameBgHovered', 'FrameBgActive', 'TitleBg', 'TitleBgActive', 'TitleBgCollapsed', 'MenuBarBg',
    'ScrollbarBg', 'ScrollbarGrab', 'ScrollbarGrabHovered', 'ScrollbarGrabActive', 'CheckMark',
    'SliderGrab', 'SliderGrabActive', 'Button', 'ButtonHovered', 'ButtonActive', 'Header',
    'HeaderHovered', 'HeaderActive', 'Separator', 'SeparatorHovered', 'SeparatorActive', 'ResizeGrip',
    'ResizeGripHovered', 'ResizeGripActive',
};
local VAR_NAMES = {
    'Alpha', 'WindowPadding', 'WindowRounding', 'WindowBorderSize', 'WindowMinSize', 'ChildRounding',
    'ChildBorderSize', 'PopupRounding', 'PopupBorderSize', 'FramePadding', 'FrameRounding',
    'FrameBorderSize', 'ItemSpacing', 'ItemInnerSpacing', 'IndentSpacing', 'ScrollbarSize',
    'ScrollbarRounding', 'GrabMinSize', 'GrabRounding',
};
local FLAGS = {
    ImGuiWindowFlags_None = 0, ImGuiWindowFlags_NoTitleBar = 1, ImGuiWindowFlags_NoResize = 2,
    ImGuiWindowFlags_NoMove = 4, ImGuiWindowFlags_NoScrollbar = 8, ImGuiWindowFlags_NoScrollWithMouse = 16,
    ImGuiWindowFlags_NoCollapse = 32,
    ImGuiChildFlags_None = 0, ImGuiChildFlags_Borders = 1, ImGuiChildFlags_Border = 1,
    ImGuiChildFlags_AlwaysUseWindowPadding = 2,
    ImGuiCond_Always = 1, ImGuiCond_Once = 2, ImGuiCond_FirstUseEver = 4, ImGuiCond_Appearing = 8,
};
local WF_NoTitleBar, WF_NoResize, WF_NoMove, WF_NoScrollbar, WF_NoScrollWithMouse, WF_NoCollapse = 1, 2, 4, 8, 16, 32;
local CF_Borders, CF_AlwaysUseWindowPadding = 1, 2;
local function has(flags, f) return bit.band(flags or 0, f) ~= 0; end

function I.install_globals(env)
    env = env or _G;
    for _, n in ipairs(COLOR_NAMES) do env['ImGuiCol_' .. n] = 'ImGuiCol_' .. n; end
    for _, n in ipairs(VAR_NAMES) do env['ImGuiStyleVar_' .. n] = 'ImGuiStyleVar_' .. n; end
    for k, v in pairs(FLAGS) do env[k] = v; end
end

------------------------------------------------------------------------
-- Base style: Dear ImGui StyleColorsDark + sizes, then Ashita's global
-- overrides measured from the references (SPEC.md §3).
------------------------------------------------------------------------
local function base_colors()
    return {
        Text = { 1.00, 1.00, 1.00, 1.00 }, TextDisabled = { 0.50, 0.50, 0.50, 1.00 },
        WindowBg = { 0.06, 0.06, 0.06, 0.94 }, ChildBg = { 0, 0, 0, 0 }, PopupBg = { 0.08, 0.08, 0.08, 0.94 },
        Border = { 0.43, 0.43, 0.50, 0.50 }, BorderShadow = { 0, 0, 0, 0 },
        FrameBg = { 0.16, 0.29, 0.48, 0.54 }, FrameBgHovered = { 0.26, 0.59, 0.98, 0.40 }, FrameBgActive = { 0.26, 0.59, 0.98, 0.67 },
        TitleBg = { 0.04, 0.04, 0.04, 1.00 }, TitleBgActive = { 0.16, 0.29, 0.48, 1.00 }, TitleBgCollapsed = { 0, 0, 0, 0.51 },
        MenuBarBg = { 0.14, 0.14, 0.14, 1.00 },
        -- [measured] Ashita: opaque track (31,33,43), salmon grab (156,68,62).
        ScrollbarBg = { 31 / 255, 33 / 255, 43 / 255, 1.00 }, ScrollbarGrab = { 156 / 255, 68 / 255, 62 / 255, 1.00 },
        -- OPEN-1: hovered/active grab not captured yet; ImGui dark defaults until then.
        ScrollbarGrabHovered = { 0.41, 0.41, 0.41, 1.00 }, ScrollbarGrabActive = { 0.51, 0.51, 0.51, 1.00 },
        CheckMark = { 0.26, 0.59, 0.98, 1.00 }, SliderGrab = { 0.24, 0.52, 0.88, 1.00 }, SliderGrabActive = { 0.26, 0.59, 0.98, 1.00 },
        Button = { 0.26, 0.59, 0.98, 0.40 }, ButtonHovered = { 0.26, 0.59, 0.98, 1.00 }, ButtonActive = { 0.06, 0.53, 0.98, 1.00 },
        Header = { 0.26, 0.59, 0.98, 0.31 }, HeaderHovered = { 0.26, 0.59, 0.98, 0.80 }, HeaderActive = { 0.26, 0.59, 0.98, 1.00 },
        -- [measured] Separator matches ImGui dark default (64,66,78 over 18,21,28).
        Separator = { 0.43, 0.43, 0.50, 0.50 }, SeparatorHovered = { 0.10, 0.40, 0.75, 0.78 }, SeparatorActive = { 0.10, 0.40, 0.75, 1.00 },
        -- [measured] grip composites over grab (57,30,28), track (19,19,22) and
        -- WindowBg (15,15,18) all solve to (14,13,13) at alpha 0.70.
        ResizeGrip = { 14 / 255, 13 / 255, 13 / 255, 0.70 },
        ResizeGripHovered = { 0.26, 0.59, 0.98, 0.67 }, ResizeGripActive = { 0.26, 0.59, 0.98, 0.95 },
    };
end
local function base_vars()
    return {
        Alpha = 1.0, WindowPadding = { 8, 8 }, WindowRounding = 0, WindowBorderSize = 1, WindowMinSize = { 32, 32 },
        ChildRounding = 0, ChildBorderSize = 1, PopupRounding = 0, PopupBorderSize = 1,
        FramePadding = { 4, 3 }, FrameRounding = 0,
        FrameBorderSize = 1,            -- [measured] Ashita draws frame outlines
        ItemSpacing = { 8, 4 }, ItemInnerSpacing = { 4, 4 }, IndentSpacing = 21,
        ScrollbarSize = 14,             -- [measured]
        ScrollbarRounding = 0,          -- [measured] square grab ends
        GrabMinSize = 12,               -- [measured]
        GrabRounding = 0,
    };
end
local FONT_BASE = 18;                 -- Ashita default ImGui font: Agave 18
local AGAVE_ADVANCE = 0.5;            -- every Agave glyph advances 1024/2048 em
local AGAVE_ASCENT = 0.75;            -- ascent 1536/2048 em (13.5 px at 18)
local SCROLLBAR_INSET = 2;            -- [measured] grab inset inside the track
local TOOLTIP_OFFSET = { 0, 24 };     -- OPEN-3: ImGui tooltip avoid-rect placement below cursor
local POPUP_MAX_ITEMS = 8;            -- ImGuiComboFlags_HeightRegular

local unsupported_mt = {
    __index = function(_, k)
        local info = debug.getinfo(2, 'Sl');
        error(('crystal_imgui: unsupported ImGui call \'%s\' (called from %s:%s)'):format(
            tostring(k), info and info.short_src or '?', info and info.currentline or '?'), 2);
    end,
};

------------------------------------------------------------------------
-- Colours
------------------------------------------------------------------------
local function style_color(name, alpha_mul)
    local c = g.colors[name];
    if not c then error('crystal_imgui: unknown style colour ' .. tostring(name), 3); end
    return { c[1], c[2], c[3], c[4] * g.vars.Alpha * (alpha_mul or 1) };
end
local function u32_to_rgba(v)
    v = v % 4294967296;
    local r = v % 256; v = (v - r) / 256;
    local gg = v % 256; v = (v - gg) / 256;
    local b = v % 256; local a = (v - b) / 256;
    return { r / 255, gg / 255, b / 255, a / 255 };
end
local function as_rgba(c)
    if type(c) == 'number' then return u32_to_rgba(c); end
    if type(c) == 'table' then return { c[1], c[2], c[3], c[4] or 1 }; end
    error('crystal_imgui: colour must be a number or {r,g,b,a}', 3);
end

------------------------------------------------------------------------
-- Text measurement
------------------------------------------------------------------------
local function utf8_chars(s)
    local out, i, n = {}, 1, #s;
    while i <= n do
        local c = s:byte(i);
        local len = c < 128 and 1 or c < 194 and 0 or c < 224 and 2 or c < 240 and 3 or c <= 244 and 4 or 0;
        local valid = len > 0 and i + len - 1 <= n;
        for k = 1, len - 1 do
            local b = s:byte(i + k);
            if not b or b < 128 or b > 191 or (k == 1 and
                ((c == 224 and b < 160) or (c == 237 and b >= 160) or
                 (c == 240 and b < 144) or (c == 244 and b >= 144))) then
                valid = false; break;
            end
        end
        if valid then out[#out + 1] = s:sub(i, i + len - 1);
        else
            g.native.report('bad-utf8', 'Invalid UTF-8 in a UI label. Replacing damaged bytes with U+FFFD.');
            out[#out + 1] = string.char(239,191,189);
            len = 1;
        end
        i = i + len;
    end
    return out;
end
local function current_font() return g.font_stack[#g.font_stack] or g.default_font; end
local function font_size() return FONT_BASE * (g.window and g.window.font_scale or 1); end
-- Drawn advance of an Agave glyph at `size` px. Measured on the references
-- (SPEC §2): Ashita's ImGui bakes text at round(size) px with whole-pixel
-- advances and scales the result by size / round(size), so 15.3 px text
-- advances 8 * 15.3/15 = 8.16 px (measured 8.161), 20.7 px advances
-- 11 * 20.7/21 = 10.84 (measured 10.875), 18 px advances 9.
-- CalcTextSize is unaffected: it measures with the 18 px font and callers
-- scale that linearly, exactly as zm_ui's text_width() does.
local function drawn_advance(size)
    local baked = max(1, floor(size + 0.5));
    return floor(baked * AGAVE_ADVANCE + 0.5) * size / baked;
end
local function char_width(font, size, ch)
    if font.monospace then return size * AGAVE_ADVANCE; end
    local key = font.family .. '\0' .. size .. '\0' .. ch;
    local w = g.measure_cache[key];
    if not w then
        local err;
        w, err = g.native:measure(font.family, size, ch);
        if not w then
            g.native.report('measure', 'Cannot measure ' .. font.family .. ' text (' .. tostring(err) .. '); font measurement failed.');
            if g.native.system_font then error('crystal_imgui: cannot measure ' .. font.family .. ': ' .. tostring(err), 0); end
            w = size;
        end
        g.measure_cache[key] = w;
    end
    return w;
end
local function is_blank(ch) return ch == ' ' or ch == '\t' or ch == '\227\128\128'; end
-- Port of ImFont::CalcWordWrapPositionA + CalcWordWrapNextLineStartA.
-- Returns array of { text, width } lines.
local function layout_lines(text, size, wrap_width, font)
    font = font or current_font();
    local lines = {};
    for para in (text .. '\n'):gmatch('(.-)\n') do
        local chars = utf8_chars(para);
        local widths = {};
        for i, ch in ipairs(chars) do widths[i] = char_width(font, size, ch); end
        local start = 1;
        if not wrap_width then
            local w = 0; for i = 1, #chars do w = w + widths[i]; end
            lines[#lines + 1] = { para, w };
        else
            if #chars == 0 then lines[#lines + 1] = { '', 0 }; end
            while start <= #chars do
                local line_w, word_w, blank_w = 0, 0, 0;
                local word_end, prev_word_end = start, nil;
                local inside_word = true;
                local s = start;
                while s <= #chars do
                    local ch, cw = chars[s], widths[s];
                    if is_blank(ch) then
                        if inside_word then line_w = line_w + blank_w; blank_w = 0; word_end = s; end
                        blank_w = blank_w + cw; inside_word = false;
                    else
                        word_w = word_w + cw;
                        if inside_word then word_end = s + 1;
                        else prev_word_end = word_end; line_w = line_w + word_w + blank_w; word_w, blank_w = 0, 0; end
                        inside_word = (ch ~= '.' and ch ~= ',' and ch ~= ';' and ch ~= '!' and ch ~= '?' and ch ~= '"');
                    end
                    if line_w + word_w > wrap_width then
                        if word_w < wrap_width then s = prev_word_end or word_end; end
                        break;
                    end
                    s = s + 1;
                end
                if s == start then s = start + 1; end          -- always progress one char
                local w, parts = 0, {};
                for i = start, s - 1 do parts[#parts + 1] = chars[i]; w = w + widths[i]; end
                -- trailing blanks are not part of the measured line
                local j = #parts;
                while j > 0 and is_blank(parts[j]) do w = w - widths[start + j - 1]; j = j - 1; end
                lines[#lines + 1] = { table.concat(parts, '', 1, j), w };
                start = s;
                while start <= #chars and is_blank(chars[start]) do start = start + 1; end
            end
        end
    end
    return lines;
end
local function text_size(text, size, wrap_width, font)
    local lines = layout_lines(text, size, wrap_width, font);
    local w = 0;
    for _, l in ipairs(lines) do if l[2] > w then w = l[2]; end end
    return trunc(w + 0.99999), #lines * size, lines;
end
local function display_label(label)
    label = tostring(label);
    local cut = label:find('##', 1, true);
    if cut then return label:sub(1, cut - 1); end
    return label;
end

------------------------------------------------------------------------
-- Draw lists
------------------------------------------------------------------------
local DrawList = {};
DrawList.__index = function(t, k)
    local m = rawget(DrawList, k);
    if m ~= nil then return m; end
    return unsupported_mt.__index(t, 'ImDrawList:' .. tostring(k));
end
local function new_drawlist(clip)
    return setmetatable({ cmds = {}, clip_stack = { clip } }, DrawList);
end
local function dl_clip(dl) return dl.clip_stack[#dl.clip_stack]; end
local function push(dl, cmd) cmd.clip = dl_clip(dl); dl.cmds[#dl.cmds + 1] = cmd; end
local CORNERS_ALL = { tl = true, tr = true, bl = true, br = true };
local CORNERS_TOP = { tl = true, tr = true };
local CORNERS_BOTTOM = { bl = true, br = true };
local CORNERS_LEFT = { tl = true, bl = true };
local CORNERS_RIGHT = { tr = true, br = true };
local CORNERS_BR = { br = true };
local function corner_flags(flags)
    if type(flags) == 'table' then return flags; end
    if not flags or flags == 0 then return CORNERS_ALL; end
    if has(flags, 256) then return {}; end
    local t = {};
    if has(flags, 16) then t.tl = true; end
    if has(flags, 32) then t.tr = true; end
    if has(flags, 64) then t.bl = true; end
    if has(flags, 128) then t.br = true; end
    return t;
end
function DrawList:AddRectFilled(a, b, col, rounding, flags)
    push(self, { 'fill', a[1], a[2], b[1], b[2], as_rgba(col), rounding or 0, corner_flags(flags) });
end
function DrawList:AddRect(a, b, col, rounding, flags, thickness)
    push(self, { 'stroke', a[1], a[2], b[1], b[2], as_rgba(col), rounding or 0, corner_flags(flags), thickness or 1 });
end
function DrawList:AddRectFilledMultiColor(a, b, ul, ur, br, bl)
    push(self, { 'grad', a[1], a[2], b[1], b[2], as_rgba(ul), as_rgba(ur), as_rgba(br), as_rgba(bl) });
end
function DrawList:AddLine(a, b, col, thickness)
    push(self, { 'line', a[1], a[2], b[1], b[2], as_rgba(col), thickness or 1 });
end
function DrawList:AddTriangleFilled(a, b, c, col)
    push(self, { 'poly', { { a[1], a[2] }, { b[1], b[2] }, { c[1], c[2] } }, as_rgba(col) });
end
function DrawList:AddConvexPolyFilled(points, col)
    local pts = {};
    for i, p in ipairs(points) do pts[i] = { p[1], p[2] }; end
    push(self, { 'poly', pts, as_rgba(col) });
end
function DrawList:AddCircleFilled(c, r, col, segments)
    push(self, { 'disc', c[1], c[2], r, as_rgba(col) });
end
function DrawList:AddCircle(c, r, col, segments, thickness)
    -- ImGui strokes along radius - 0.5 (AddCircle -> PathArcTo(center, radius - 0.5f, ...))
    push(self, { 'ring', c[1], c[2], r - 0.5, as_rgba(col), thickness or 1 });
end
function DrawList:AddPolyline(points, col, closed, thickness)
    push(self, { 'polyline', points, as_rgba(col), thickness or 1 });
end
function DrawList:AddText(...)
    local n = select('#', ...);
    local font, size, pos, col, text;
    if n >= 5 then font, size, pos, col, text = ...; else pos, col, text = ...; end
    font = (type(font) == 'table' and font.family) and font or current_font();
    size = size or font_size();
    push(self, { 'text', pos[1], pos[2], tostring(text), size, as_rgba(col), font });
end
function DrawList:PushClipRect(a, b, intersect)
    local r = { a[1], a[2], b[1], b[2] };
    if intersect then
        local c = dl_clip(self);
        r = { max(r[1], c[1]), max(r[2], c[2]), min(r[3], c[3]), min(r[4], c[4]) };
    end
    self.clip_stack[#self.clip_stack + 1] = r;
end
function DrawList:PopClipRect()
    assert(#self.clip_stack > 1, 'crystal_imgui: PopClipRect without PushClipRect');
    self.clip_stack[#self.clip_stack] = nil;
end

------------------------------------------------------------------------
-- Emission: draw commands -> native prims/texts with clipping
------------------------------------------------------------------------
local function rgba255(c)
    return { round(clamp(c[1], 0, 1) * 255), round(clamp(c[2], 0, 1) * 255), round(clamp(c[3], 0, 1) * 255),
        round(clamp(c[4], 0, 1) * 255) };
end
local function clip_rect(x0, y0, x1, y1, clip)
    return max(x0, clip[1]), max(y0, clip[2]), min(x1, clip[3]), min(y1, clip[4]);
end
local function fully_inside(x0, y0, x1, y1, clip)
    return x0 >= clip[1] - 0.01 and y0 >= clip[2] - 0.01 and x1 <= clip[3] + 0.01 and y1 <= clip[4] + 0.01;
end
local function out_rect(out, x0, y0, x1, y1, col, clip)
    x0, y0, x1, y1 = clip_rect(x0, y0, x1, y1, clip);
    x0, y0, x1, y1 = round(x0), round(y0), round(x1), round(y1);
    if x1 - x0 < 1 or y1 - y0 < 1 or col[4] <= 0 then return; end
    out[#out + 1] = { 'prim', x0, y0, x1 - x0, y1 - y0, rgba255(col) };
end
local function out_tex(out, tex, x, y, w, h, col, clip)
    if col[4] <= 0 then return; end
    if not fully_inside(x, y, x + w, y + h, clip) then return; end  -- textures cannot be cropped
    out[#out + 1] = { 'prim', x, y, w, h, rgba255(col), tex.path };
end
local function emit_fill(out, x0, y0, x1, y1, col, r, corners, clip)
    x0, y0, x1, y1 = round(x0), round(y0), round(x1), round(y1);
    r = min(r or 0, (x1 - x0) * 0.5, (y1 - y0) * 0.5);
    if r < 0.5 then return out_rect(out, x0, y0, x1, y1, col, clip); end
    local n = Raster.corner_size(r);
    out_rect(out, x0 + n, y0, x1 - n, y1, col, clip);
    out_rect(out, x0, y0 + n, x0 + n, y1 - n, col, clip);
    out_rect(out, x1 - n, y0 + n, x1, y1 - n, col, clip);
    for which, pos in pairs({ tl = { x0, y0 }, tr = { x1 - n, y0 }, bl = { x0, y1 - n }, br = { x1 - n, y1 - n } }) do
        if corners[which] then out_tex(out, Raster.corner(which, r), pos[1], pos[2], n, n, col, clip);
        else out_rect(out, pos[1], pos[2], pos[1] + n, pos[2] + n, col, clip); end
    end
end
local function emit_stroke(out, x0, y0, x1, y1, col, r, corners, t, clip)
    x0, y0, x1, y1 = round(x0), round(y0), round(x1), round(y1);
    t = t or 1;
    local tt = max(1, round(t));
    r = min(r or 0, (x1 - x0) * 0.5 - 0.5, (y1 - y0) * 0.5 - 0.5);
    if r < 0.5 then
        out_rect(out, x0, y0, x1, y0 + tt, col, clip);
        out_rect(out, x0, y1 - tt, x1, y1, col, clip);
        out_rect(out, x0, y0 + tt, x0 + tt, y1 - tt, col, clip);
        out_rect(out, x1 - tt, y0 + tt, x1, y1 - tt, col, clip);
        return;
    end
    local n = Raster.corner_size(r, t);
    out_rect(out, x0 + n, y0, x1 - n, y0 + tt, col, clip);
    out_rect(out, x0 + n, y1 - tt, x1 - n, y1, col, clip);
    out_rect(out, x0, y0 + n, x0 + tt, y1 - n, col, clip);
    out_rect(out, x1 - tt, y0 + n, x1, y1 - n, col, clip);
    for which, pos in pairs({ tl = { x0, y0 }, tr = { x1 - n, y0 }, bl = { x0, y1 - n }, br = { x1 - n, y1 - n } }) do
        if corners[which] then out_tex(out, Raster.corner(which, r, t), pos[1], pos[2], n, n, col, clip);
        else
            -- square corner: the two edges meet
            local px, py = pos[1], pos[2];
            if which == 'tl' then out_rect(out, px, py, px + n, py + tt, col, clip); out_rect(out, px, py + tt, px + tt, py + n, col, clip);
            elseif which == 'tr' then out_rect(out, px, py, px + n, py + tt, col, clip); out_rect(out, px + n - tt, py + tt, px + n, py + n, col, clip);
            elseif which == 'bl' then out_rect(out, px, py + n - tt, px + n, py + n, col, clip); out_rect(out, px, py, px + tt, py + n - tt, col, clip);
            else out_rect(out, px, py + n - tt, px + n, py + n, col, clip); out_rect(out, px + n - tt, py, px + n, py + n - tt, col, clip); end
        end
    end
end
local function lerp_col(a, b, t) return { a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t, a[4] + (b[4] - a[4]) * t }; end
local function same_col(a, b) return abs(a[1] - b[1]) + abs(a[2] - b[2]) + abs(a[3] - b[3]) + abs(a[4] - b[4]) < 1e-6; end
local function emit_grad(out, x0, y0, x1, y1, ul, ur, br, bl, clip)
    local horizontal = same_col(ul, bl) and same_col(ur, br);
    local vertical = same_col(ul, ur) and same_col(bl, br);
    if not horizontal and not vertical then
        error('crystal_imgui: AddRectFilledMultiColor with a four-way gradient is not supported', 0);
    end
    if horizontal and vertical then return out_rect(out, x0, y0, x1, y1, ul, clip); end
    local cx0, cy0, cx1, cy1 = clip_rect(x0, y0, x1, y1, clip);
    cx0, cy0, cx1, cy1 = round(cx0), round(cy0), round(cx1), round(cy1);
    if cx1 - cx0 < 1 or cy1 - cy0 < 1 then return; end
    local c0, c1;
    if horizontal then
        local span = x1 - x0;
        c0, c1 = lerp_col(ul, ur, (cx0 - x0) / span), lerp_col(ul, ur, (cx1 - x0) / span);
    else
        local span = y1 - y0;
        c0, c1 = lerp_col(ul, bl, (cy0 - y0) / span), lerp_col(ul, bl, (cy1 - y0) / span);
    end
    if c0[4] <= 0 and c1[4] <= 0 then return; end
    local tex = Raster.gradient(rgba255(c0), rgba255(c1), not horizontal);
    out[#out + 1] = { 'prim', cx0, cy0, cx1 - cx0, cy1 - cy0, { 255, 255, 255, 255 }, tex.path };
end
local function emit_text(out, x, y, text, size, col, font, clip)
    if text == '' or col[4] <= 0 then return; end
    x, y = floor(x), floor(y);
    -- Windower texts cannot be cropped. ImGui crops per pixel, so a row cut by
    -- the clip still shows its glyph bodies (zones.png: "Konschtat Highlands"
    -- with clipped descenders). Draw a row when its glyph body - top of the
    -- line box to the baseline - lies inside the clip; drop it otherwise.
    if y < clip[2] - 0.01 or y + size * AGAVE_ASCENT > clip[4] + 0.01 then return; end
    local chars = utf8_chars(text);
    local first, last, cx = nil, nil, x;
    local start_x;
    local adv = font.monospace and drawn_advance(size) or nil;
    for i, ch in ipairs(chars) do
        local w = adv or char_width(font, size, ch);
        if cx >= clip[1] - 0.01 and cx + w <= clip[3] + 0.01 then
            if not first then first, start_x = i, cx; end
            last = i;
        elseif first then break; end
        cx = cx + w;
    end
    if not first then return; end
    local shown = table.concat(chars, '', first, last);
    local w = 0; for i = first, last do w = w + (adv or char_width(font, size, chars[i])); end
    -- Agave is drawn at the em size whose advance is ImGui's drawn advance,
    -- with the baseline kept where ImGui puts it.
    local em, ty = size, y;
    if adv then
        em = adv / AGAVE_ADVANCE;
        ty = y - floor((em - size) * AGAVE_ASCENT + 0.5);
    end
    local cmd = { 'text', floor(start_x), ty, shown, em, rgba255(col), not font.monospace and font.family or nil };
    cmd.w, cmd.h = w, size;
    out[#out + 1] = cmd;
end
-- Keep one primitive in the same draw position even in the gaps between rows.
function DrawList:ReserveRowHighlight(color)
    local slot = { 'row_highlight', as_rgba(color) };
    push(self, slot);
    return function(x, y, w, h)
        slot[3], slot[4], slot[5], slot[6] = x, y, x + w, y + h;
    end;
end
local function emit(out, cmd)
    local kind, clip = cmd[1], cmd.clip;
    if kind == 'row_highlight' then
        local count = #out;
        if cmd[3] then out_rect(out, cmd[3], cmd[4], cmd[5], cmd[6], cmd[2], clip); end
        if #out == count then
            out[count + 1] = { 'prim', 0, 0, 1, 1, { 0, 0, 0, 0 } };
        end
    elseif kind == 'fill' then emit_fill(out, cmd[2], cmd[3], cmd[4], cmd[5], cmd[6], cmd[7], cmd[8], clip);
    elseif kind == 'stroke' then emit_stroke(out, cmd[2], cmd[3], cmd[4], cmd[5], cmd[6], cmd[7], cmd[8], cmd[9], clip);
    elseif kind == 'grad' then emit_grad(out, cmd[2], cmd[3], cmd[4], cmd[5], cmd[6], cmd[7], cmd[8], cmd[9], clip);
    elseif kind == 'line' then
        local x1, y1, x2, y2, col, t = cmd[2], cmd[3], cmd[4], cmd[5], cmd[6], cmd[7];
        if y1 == y2 then
            -- ImGui: path through pixel centres (+0.5), butt caps
            local a, b = min(x1, x2), max(x1, x2);
            out_rect(out, a, y1 + 0.5 - t / 2, b, y1 + 0.5 + t / 2, col, clip);
        elseif x1 == x2 then
            local a, b = min(y1, y2), max(y1, y2);
            out_rect(out, x1 + 0.5 - t / 2, a, x1 + 0.5 + t / 2, b, col, clip);
        else
            local tex = Raster.polyline({ { x1 + 0.5, y1 + 0.5 }, { x2 + 0.5, y2 + 0.5 } }, t);
            out_tex(out, tex, tex.x, tex.y, tex.w, tex.h, col, clip);
        end
    elseif kind == 'poly' then
        local tex = Raster.polygon(cmd[2]);
        out_tex(out, tex, tex.x, tex.y, tex.w, tex.h, cmd[3], clip);
    elseif kind == 'polyline' then
        local tex = Raster.polyline(cmd[2], cmd[4]);
        out_tex(out, tex, tex.x, tex.y, tex.w, tex.h, cmd[3], clip);
    elseif kind == 'disc' then
        local tex = Raster.disc(cmd[2], cmd[3], cmd[4]);
        out_tex(out, tex, tex.x, tex.y, tex.w, tex.h, cmd[5], clip);
    elseif kind == 'ring' then
        local tex = Raster.ring(cmd[2], cmd[3], cmd[4], cmd[6]);
        out_tex(out, tex, tex.x, tex.y, tex.w, tex.h, cmd[5], clip);
    elseif kind == 'text' then
        emit_text(out, cmd[2], cmd[3], cmd[4], cmd[5], cmd[6], cmd[7], clip);
    else
        error('crystal_imgui: unknown draw command ' .. tostring(kind), 0);
    end
end

------------------------------------------------------------------------
-- Context
------------------------------------------------------------------------
-- options: addon, path, font_file, print, windows = { get(name)->{x,y,w,h}|nil, set(name,x,y,w,h) }
function I.init(options)
    assert(g == nil, 'crystal_imgui: init() called twice');
    I.install_globals(_G);
    local native = Native.new({ addon = options.addon, path = options.path, print = options.print,
        font_family = options.font_family, occlude_texts = options.occlude_texts });
    g = {
        native = native, store = options.windows or {}, print = options.print or print,
        colors = base_colors(), vars = base_vars(), color_stack = {}, var_stack = {},
        default_font = { family = options.font_family or 'Agave', monospace = not options.font_family, size = FONT_BASE },
        font_stack = {}, measure_cache = {},
        windows = {}, window_order = {}, window_stack = {}, window = nil,
        io = { x = -1, y = -1, down = {}, clicked = {}, released = {}, dbl = {}, wheel = 0, chars = {}, keys = {} },
        pending = {}, frame = 0, time = 0,
        active_id = nil, active_window = nil, active_prev = nil, active_alive = false, just_activated = false,
        hovered_id = nil, hovered_window = nil, last_item = {},
        next_window = {}, next_item_width = nil, popup = nil, popup_request = nil, tooltip = nil,
        moving = nil, text_focus = nil,
    };
    if options.font_file then native:load_font(options.font_file); end
    return I;
end
function I.shutdown()
    if g then g.native:destroy(); g = nil; end
end
function I.native() return g and g.native; end

------------------------------------------------------------------------
-- Style stacks
------------------------------------------------------------------------
local function color_key(idx)
    local name = type(idx) == 'string' and idx:match('^ImGuiCol_(.+)$');
    if not name or not g.colors[name] then error('crystal_imgui: unknown ImGuiCol ' .. tostring(idx), 3); end
    return name;
end
local function var_key(idx)
    local name = type(idx) == 'string' and idx:match('^ImGuiStyleVar_(.+)$');
    if not name or g.vars[name] == nil then error('crystal_imgui: unknown ImGuiStyleVar ' .. tostring(idx), 3); end
    return name;
end
function I.PushStyleColor(idx, col)
    local k = color_key(idx);
    g.color_stack[#g.color_stack + 1] = { k, g.colors[k] };
    g.colors[k] = as_rgba(col);
end
function I.PopStyleColor(n)
    for _ = 1, n or 1 do
        local e = table.remove(g.color_stack);
        if not e then error('crystal_imgui: PopStyleColor without PushStyleColor', 2); end
        g.colors[e[1]] = e[2];
    end
end
function I.PushStyleVar(idx, v)
    local k = var_key(idx);
    g.var_stack[#g.var_stack + 1] = { k, g.vars[k] };
    if type(g.vars[k]) == 'table' then
        assert(type(v) == 'table', 'crystal_imgui: ' .. k .. ' needs {x, y}');
        g.vars[k] = { v[1], v[2] };
    else
        assert(type(v) == 'number', 'crystal_imgui: ' .. k .. ' needs a number');
        g.vars[k] = v;
    end
end
function I.PopStyleVar(n)
    for _ = 1, n or 1 do
        local e = table.remove(g.var_stack);
        if not e then error('crystal_imgui: PopStyleVar without PushStyleVar', 2); end
        g.vars[e[1]] = e[2];
    end
end
function I.GetColorU32(c, alpha_mul)
    local col = type(c) == 'string' and style_color(color_key(c), alpha_mul) or as_rgba(c);
    local function byte(v) return clamp(round(v * 255), 0, 255); end
    return byte(col[4]) * 16777216 + byte(col[3]) * 65536 + byte(col[2]) * 256 + byte(col[1]);
end

------------------------------------------------------------------------
-- Fonts
------------------------------------------------------------------------
local JP_FAMILY = { ['yugothm.ttc'] = 'Yu Gothic Medium', ['yugothr.ttc'] = 'Yu Gothic', ['meiryo.ttc'] = 'Meiryo', ['msgothic.ttc'] = 'MS Gothic' };
function I.AddFontFromFileTTF(path, size)
    local file = tostring(path):match('([^\\/]+)$'):lower();
    local family = JP_FAMILY[file];
    if not family then error('crystal_imgui: AddFontFromFileTTF only maps the installed Japanese fonts, not ' .. tostring(path), 2); end
    local w, err = g.native:measure(family, size or FONT_BASE, '日本語');
    if not w then
        g.native.report('jp-font', 'Japanese font ' .. family .. ' cannot be measured (' .. tostring(err) .. '); Japanese zone names stay in English.');
        return nil;
    end
    return { family = family, monospace = false, size = size or FONT_BASE };
end
function I.GetFont() return current_font(); end
function I.PushFont(font)
    assert(type(font) == 'table' and font.family, 'crystal_imgui: PushFont needs a font from AddFontFromFileTTF');
    g.font_stack[#g.font_stack + 1] = font;
end
function I.PopFont()
    assert(#g.font_stack > 0, 'crystal_imgui: PopFont without PushFont');
    g.font_stack[#g.font_stack] = nil;
end
function I.GetFontSize() return font_size(); end
function I.SetWindowFontScale(s) g.window.font_scale = s; end
function I.CalcTextSize(text, hide_after_hash, wrap_width)
    text = tostring(text);
    if hide_after_hash then text = display_label(text); end
    local w, h = text_size(text, font_size(), (wrap_width and wrap_width >= 0) and wrap_width or nil);
    return w, h;
end
function I.GetFrameHeight() return font_size() + g.vars.FramePadding[2] * 2; end

------------------------------------------------------------------------
-- Windows
------------------------------------------------------------------------
local function window_state(name)
    local w = g.windows[name];
    if not w then
        w = { name = name, scroll_y = 0, content_h = 0, font_scale = 1, collapsed = false, first = true };
        g.windows[name] = w;
    end
    return w;
end
local function rect_contains(r, x, y) return x >= r[1] and y >= r[2] and x < r[3] and y < r[4]; end
local function intersect(a, b) return { max(a[1], b[1]), max(a[2], b[2]), min(a[3], b[3]), min(a[4], b[4]) }; end

-- Layout cursor state (ImGuiWindowTempData)
local function reset_dc(w)
    local dc = w.dc;
    dc.indent_x = w.padding[1];
    dc.x = trunc(w.pos[1] + dc.indent_x);
    dc.y = trunc(w.pos[2] + w.title_h + max(w.padding[2], w.border) - w.scroll_y);
    dc.start_x, dc.start_y = dc.x, dc.y;
    dc.prev_x, dc.prev_y = dc.x, dc.y;
    dc.max_x, dc.max_y = dc.x, dc.y;
    dc.curr_h, dc.prev_h, dc.curr_base, dc.prev_base = 0, 0, 0, 0;
    dc.same_line = false;
end
local function item_size(w_, h_, text_baseline_y)
    local w, dc = g.window, g.window.dc;
    local offset = (text_baseline_y and text_baseline_y >= 0) and max(0, dc.curr_base - text_baseline_y) or 0;
    local line_y1 = dc.same_line and dc.prev_y or dc.y;
    local line_h = max(dc.curr_h, dc.y - line_y1 + h_ + offset);
    dc.prev_x = dc.x + w_;
    dc.prev_y = line_y1;
    dc.x = trunc(w.pos[1] + dc.indent_x);
    dc.y = trunc(line_y1 + line_h + g.vars.ItemSpacing[2]);
    dc.max_x = max(dc.max_x, dc.prev_x);
    dc.max_y = max(dc.max_y, dc.y - g.vars.ItemSpacing[2]);
    dc.prev_h = line_h;
    dc.curr_h = 0;
    dc.prev_base = max(dc.curr_base, text_baseline_y or 0);
    dc.curr_base = 0;
    dc.same_line = false;
end
local function content_max() return g.window.content_max_x, g.window.content_max_y; end
local function calc_item_size(sx, sy, default_w, default_h)
    local mx, my = content_max();
    local dc = g.window.dc;
    if sx == 0 then sx = default_w; elseif sx < 0 then sx = max(4, mx - dc.x + sx); end
    if sy == 0 then sy = default_h; elseif sy < 0 then sy = max(4, my - dc.y + sy); end
    return sx, sy;
end
local function calc_item_width()
    local w;
    if g.next_item_width then w = g.next_item_width; g.next_item_width = nil;
    else w = g.window.item_width[#g.window.item_width]; end
    if w < 0 then
        local mx = content_max();
        w = max(1, mx - g.window.dc.x + w);
    end
    return trunc(w);
end

-- Hover / activation (ItemHoverable + ButtonBehavior)
local function item_hoverable(x0, y0, x1, y1, id)
    if g.hovered_window ~= g.window then return false; end
    if g.active_id and g.active_id ~= id then return false; end
    local c = g.window.dl.clip_stack[#g.window.dl.clip_stack];
    local cx0, cy0, cx1, cy1 = max(x0, c[1]), max(y0, c[2]), min(x1, c[3]), min(y1, c[4]);
    if not (g.io.x >= cx0 and g.io.y >= cy0 and g.io.x < cx1 and g.io.y < cy1) then return false; end
    if id then g.hovered_id = id; end
    return true;
end
local function set_active(id)
    g.active_id, g.active_window, g.just_activated = id, g.window, true;
    g.active_alive = true;
end
local function clear_active() g.active_id, g.active_window = nil, nil; end
local function button_behavior(x0, y0, x1, y1, id)
    local hovered = item_hoverable(x0, y0, x1, y1, id);
    if hovered and g.io.clicked[1] and g.active_id == nil then
        set_active(id);
        g.focused_root = g.window.root;
    end
    local pressed, held = false, false;
    if g.active_id == id then
        g.active_alive = true;
        if g.io.down[1] then held = true;
        else
            if hovered and g.io.released[1] then pressed = true; end
            clear_active();
        end
    end
    return pressed, hovered, held;
end
local function window_id(label) return g.window.name .. '\31' .. tostring(label); end
local function set_last_item(id, x0, y0, x1, y1, hovered)
    g.last_item = { id = id, x0 = x0, y0 = y0, x1 = x1, y1 = y1, hovered = hovered };
end

-- Window decorations (RenderWindowDecorations / title bar / scrollbar / grip)
local function draw_scrollbar(w)
    local dl, border = w.dl, w.border;
    local x1 = w.pos[1] + w.size[1] - border;
    local bx0, by0, bx1, by1 = max(w.pos[1], x1 - w.scrollbar_w), w.pos[2] + w.title_h, x1, w.pos[2] + w.size[2] - border;
    local id = w.name .. '#SCROLLY';
    local frame_h = by1 - by0;
    if frame_h <= 0 then return; end
    local inset_x = min(SCROLLBAR_INSET, trunc((bx1 - bx0 - 2) * 0.5));
    local inset_y = min(SCROLLBAR_INSET, trunc((frame_h - 2) * 0.5));
    local gx0, gy0, gx1, gy1 = bx0 + inset_x, by0 + inset_y, bx1 - inset_x, by1 - inset_y;
    local track = gy1 - gy0;
    local visible = w.inner_h;
    local contents = max(w.content_full_h, visible, 1);
    local grab_h = clamp(track * (visible / contents), g.vars.GrabMinSize, track);
    local scroll_max = max(1, w.content_full_h - visible);
    local ratio = clamp(w.scroll_y / scroll_max, 0, 1);
    local grab_norm = ratio * (track - grab_h) / track;
    -- interaction
    local saved = g.window; g.window = w;
    local hovered = item_hoverable(bx0, by0, bx1, by1, id);
    if hovered and g.io.clicked[1] and g.active_id == nil then set_active(id); end
    local held = false;
    if g.active_id == id then
        g.active_alive = true;
        if not g.io.down[1] then clear_active();
        else
            held = true;
            local clicked_norm = clamp((g.io.y - gy0) / track, 0, 1);
            local grab_hn = grab_h / track;
            if g.just_activated then
                local dir = clicked_norm < grab_norm and -1 or (clicked_norm > grab_norm + grab_hn) and 1 or 0;
                g.scroll_seek = dir;
                g.scroll_delta = dir == 0 and (clicked_norm - grab_norm - grab_hn * 0.5) or 0;
                if dir ~= 0 then w.scroll_y = clamp(w.scroll_y + dir * visible, 0, max(0, w.content_full_h - visible)); end
            elseif g.scroll_seek == 0 and grab_hn < 1 then
                local v = clamp((clicked_norm - g.scroll_delta - grab_hn * 0.5) / (1 - grab_hn), 0, 1);
                w.scroll_y = floor(v * max(0, w.content_full_h - visible));
            end
        end
    end
    g.window = saved;
    local corners = w.is_child and CORNERS_RIGHT or (w.has_title and CORNERS_BR or CORNERS_RIGHT);
    dl:AddRectFilled({ bx0, by0 }, { bx1, by1 }, style_color('ScrollbarBg'), w.rounding, corners);
    local gy = gy0 + grab_norm * track;
    dl:AddRectFilled({ gx0, gy }, { gx1, gy + grab_h },
        style_color(held and 'ScrollbarGrabActive' or hovered and 'ScrollbarGrabHovered' or 'ScrollbarGrab'), g.vars.ScrollbarRounding);
end
local function arrow(dl, x, y, dir, col, scale)
    local h = font_size();
    local r = h * 0.40 * (scale or 1);
    local cx, cy = x + h * 0.5, y + h * 0.5 * (scale or 1);
    local a, b, c;
    if dir == 'down' then a, b, c = { 0, 0.75 * r }, { -0.866 * r, -0.75 * r }, { 0.866 * r, -0.75 * r };
    else a, b, c = { 0.75 * r, 0 }, { -0.75 * r, 0.866 * r }, { -0.75 * r, -0.866 * r }; end
    dl:AddTriangleFilled({ cx + a[1], cy + a[2] }, { cx + b[1], cy + b[2] }, { cx + c[1], cy + c[2] }, col);
end
local function title_bar(w, p_open)
    local dl, fs, fp = w.dl, font_size(), g.vars.FramePadding;
    local x0, y0, x1, y1 = w.pos[1], w.pos[2], w.pos[1] + w.size[1], w.pos[2] + w.title_h;
    local focused = (g.focused_root == w);
    dl:AddRectFilled({ x0, y0 }, { x1, y1 }, style_color(w.collapsed and 'TitleBgCollapsed' or focused and 'TitleBgActive' or 'TitleBg'),
        w.rounding, w.collapsed and CORNERS_ALL or CORNERS_TOP);
    local pad_l, pad_r = fp[1], fp[1];
    local saved = g.window; g.window = w;
    -- collapse button
    if not has(w.flags, WF_NoCollapse) then
        local bx, by = x0 + pad_l, y0 + fp[2];
        local id = w.name .. '#COLLAPSE';
        local pressed, hovered = button_behavior(bx, by, bx + fs, by + fs, id);
        if hovered or g.active_id == id then
            dl:AddCircleFilled({ bx + fs * 0.5, by + fs * 0.5 }, max(2, fs * 0.5 + 1), style_color(g.active_id == id and 'ButtonActive' or 'ButtonHovered'));
        end
        arrow(dl, bx, by, w.collapsed and 'right' or 'down', style_color('Text'), 1);
        if pressed then w.toggle_collapse = true; end
        pad_l = pad_l + fs + g.vars.ItemInnerSpacing[1];
    end
    -- close button
    if p_open then
        local bx, by = x1 - pad_r - fs, y0 + fp[2];
        local id = w.name .. '#CLOSE';
        local pressed, hovered = button_behavior(bx, by, bx + fs, by + fs, id);
        if hovered or g.active_id == id then
            dl:AddCircleFilled({ bx + fs * 0.5, by + fs * 0.5 }, max(2, fs * 0.5 + 1), style_color(g.active_id == id and 'ButtonActive' or 'ButtonHovered'));
        end
        local ext = fs * 0.5 * 0.7071 - 1;
        local cx, cy = bx + fs * 0.5 - 0.5, by + fs * 0.5 - 0.5;
        dl:AddLine({ cx + ext, cy + ext }, { cx - ext, cy - ext }, style_color('Text'), 1);
        dl:AddLine({ cx + ext, cy - ext }, { cx - ext, cy + ext }, style_color('Text'), 1);
        if pressed then p_open[1] = false; end
        pad_r = pad_r + fs + g.vars.ItemInnerSpacing[1];
    end
    g.window = saved;
    -- ImGui: keeps centred titles unaffected by the buttons; for left-aligned
    -- titles it adds one more ItemInnerSpacing beside each button.
    if pad_l > fp[1] then pad_l = pad_l + g.vars.ItemInnerSpacing[1]; end
    if pad_r > fp[1] then pad_r = pad_r + g.vars.ItemInnerSpacing[1]; end
    -- title text, vertically centred (WindowTitleAlign 0, 0.5)
    local label = display_label(w.display_name);
    dl:PushClipRect({ x0 + pad_l, y0 }, { x1 - pad_r, y1 }, true);
    dl:AddText({ x0 + pad_l, y0 + (w.title_h - fs) * 0.5 }, style_color('Text'), label);
    dl:PopClipRect();
end
local function resize_grip(w)
    local fs = font_size();
    local size = trunc(max(fs * 1.10, w.rounding + 1 + fs * 0.2));   -- ImGui 1.91; [measured] 19 px at font 18
    local cx, cy = w.pos[1] + w.size[1], w.pos[2] + w.size[2];
    local id = w.name .. '#RESIZE';
    local saved = g.window; g.window = w;
    local pressed, hovered, held = button_behavior(cx - size, cy - size, cx, cy, id);
    g.window = saved;
    if held then
        if g.just_activated or not g.resize_origin then g.resize_origin = { g.io.x - cx, g.io.y - cy }; end
        w.request_size = { g.io.x - g.resize_origin[1] - w.pos[1], g.io.y - g.resize_origin[2] - w.pos[2] };
    elseif g.resize_origin and g.resize_window == w then
        g.resize_origin = nil;
        w.persist = true;
    end
    if held then g.resize_window = w; end
    -- ImGui: LineTo(corner-(size,b)), LineTo(corner-(b,size)), ArcToFast(corner-(r+b), r, 0..3)
    local b, r = w.border, w.rounding;
    local pts = { { cx - size, cy - b }, { cx - b, cy - size } };
    if r > 0 then
        local ax, ay = cx - r - b, cy - r - b;
        for i = 0, 3 do
            local a = i * math.pi / 6;
            pts[#pts + 1] = { ax + math.cos(a) * r, ay + math.sin(a) * r };
        end
    else
        pts[#pts + 1] = { cx - b, cy - b };
    end
    w.dl:AddConvexPolyFilled(pts,
        style_color(held and 'ResizeGripActive' or hovered and 'ResizeGripHovered' or 'ResizeGrip'));
end

local function begin_window(name, display_name, p_open, flags, child)
    local parent = g.window;
    local w = window_state(name);
    w.flags, w.display_name, w.is_child = flags or 0, display_name, child ~= nil;
    w.parent = child and parent or nil;
    w.root = child and parent.root or w;
    w.frame = g.frame;
    w.children = {};
    w.item_width, w.wrap_stack = {}, {};
    if child then
        parent.children[#parent.children + 1] = w;
        w.pos = { child.x, child.y };
        w.size = { child.w, child.h };
        w.padding = child.padding;
        w.border = child.border;
        w.rounding = g.vars.ChildRounding;
        w.bg = 'ChildBg';
        w.has_title = false;
        w.title_h = 0;
        w.font_scale = w.font_scale or 1;
    else
        if not w.pos then
            local saved = g.store.get and g.store.get(name);
            if saved then
                w.pos, w.size, w.has_saved_size = { saved[1], saved[2] }, { saved[3], saved[4] }, true;
            else
                w.pos, w.size = { 60, 60 }, { 400, 300 };
            end
        end
        local nw = g.next_window;
        if nw.size and (nw.size_cond ~= FLAGS.ImGuiCond_FirstUseEver or (w.first and not w.has_saved_size)) then
            w.size = { nw.size[1], nw.size[2] };
        end
        if w.request_size then w.size = w.request_size; w.request_size = nil; end
        if nw.min then
            w.size[1] = clamp(w.size[1], nw.min[1], max(nw.min[1], nw.max[1]));
            w.size[2] = clamp(w.size[2], nw.min[2], max(nw.min[2], nw.max[2]));
        end
        w.size[1], w.size[2] = max(w.size[1], g.vars.WindowMinSize[1]), max(w.size[2], g.vars.WindowMinSize[2]);
        -- keep a grabbable part on screen (DisplayWindowPadding 19,19)
        local screen = g.screen;
        w.pos[1] = clamp(w.pos[1], -(w.size[1] - 19), screen[1] - 19);
        w.pos[2] = clamp(w.pos[2], -(w.size[2] - 19), screen[2] - 19);
        w.pos[1], w.pos[2] = trunc(w.pos[1]), trunc(w.pos[2]);
        w.padding = { g.vars.WindowPadding[1], g.vars.WindowPadding[2] };
        w.border = g.vars.WindowBorderSize;
        w.rounding = g.vars.WindowRounding;
        w.bg = 'WindowBg';
        w.has_title = not has(flags, WF_NoTitleBar);
        if w.toggle_collapse then w.collapsed = not w.collapsed; w.toggle_collapse = nil; end
        if not w.has_title then w.collapsed = false; end
        w.title_h = w.has_title and (FONT_BASE * w.font_scale + g.vars.FramePadding[2] * 2) or 0;
        g.next_window = {};
        local found = false;
        for _, o in ipairs(g.window_order) do if o == w then found = true; end end
        if not found then g.window_order[#g.window_order + 1] = w; end
        if g.focused_root == nil then g.focused_root = w; end
    end
    w.first = false;
    w.active_frame = g.frame;
    g.window_stack[#g.window_stack + 1] = w;
    g.window = w;
    w.dc = w.dc or {};

    local screen_clip = { 0, 0, g.screen[1], g.screen[2] };
    local host_clip = child and parent.dl.clip_stack[#parent.dl.clip_stack] or screen_clip;
    w.dl = new_drawlist(host_clip);

    -- scrollbar from last frame's content size
    w.inner_h = w.size[2] - w.title_h;
    w.content_full_h = w.content_h + w.padding[2] * 2;
    w.scrollbar_w = (not has(w.flags, WF_NoScrollbar) and not w.collapsed and w.content_full_h > w.inner_h) and g.vars.ScrollbarSize or 0;
    w.scroll_max = max(0, w.content_full_h - w.inner_h);
    w.scroll_y = clamp(w.scroll_y, 0, w.scroll_max);

    -- background, title bar, scrollbar, resize grip, border
    local dl = w.dl;
    if not w.collapsed then
        dl:AddRectFilled({ w.pos[1], w.pos[2] + w.title_h }, { w.pos[1] + w.size[1], w.pos[2] + w.size[2] },
            style_color(w.bg), w.rounding, w.has_title and CORNERS_BOTTOM or CORNERS_ALL);
    end
    if w.has_title then title_bar(w, p_open); end
    if not w.collapsed then
        if w.scrollbar_w > 0 then draw_scrollbar(w); end
        if not child and not has(w.flags, WF_NoResize) then resize_grip(w); end
    end
    if w.border > 0 then
        local h = w.collapsed and w.title_h or w.size[2];
        dl:AddRect({ w.pos[1], w.pos[2] }, { w.pos[1] + w.size[1], w.pos[2] + h }, style_color('Border'), w.rounding, CORNERS_ALL, w.border);
    end
    if w.has_title and not w.collapsed then
        dl:AddLine({ w.pos[1] + g.vars.WindowBorderSize, w.pos[2] + w.title_h - 1 }, { w.pos[1] + w.size[1] - g.vars.WindowBorderSize, w.pos[2] + w.title_h - 1 },
            style_color('Border'), g.vars.FrameBorderSize);
    end

    -- inner clip (ImGui InnerClipRect), work/content rects
    local top_border = w.has_title and g.vars.FrameBorderSize or w.border;
    local half_pad = max(trunc(w.padding[1] * 0.5), w.border);
    local inner = { w.pos[1], w.pos[2] + w.title_h, w.pos[1] + w.size[1] - w.scrollbar_w, w.pos[2] + w.size[2] };
    local clip = {
        trunc(0.5 + inner[1] + half_pad), trunc(0.5 + inner[2] + top_border),
        trunc(0.5 + inner[3] - half_pad), trunc(0.5 + inner[4] - w.border),
    };
    dl.clip_stack = { intersect(clip, host_clip) };
    w.content_max_x = w.pos[1] + w.size[1] - w.padding[1] - w.scrollbar_w;
    w.content_max_y = w.pos[2] - w.scroll_y + w.size[2] - w.padding[2];
    w.item_width = { trunc(w.size[1] * 0.65) };
    reset_dc(w);
    return not w.collapsed;
end
local function end_window()
    local w = g.window;
    assert(w, 'crystal_imgui: End without Begin');
    local dc = w.dc;
    w.content_h = dc.max_y - dc.start_y;
    table.remove(g.window_stack);
    g.window = g.window_stack[#g.window_stack];
end

function I.SetNextWindowSize(size, cond)
    g.next_window.size = { size[1], size[2] };
    g.next_window.size_cond = cond or FLAGS.ImGuiCond_Always;
end
function I.SetNextWindowSizeConstraints(minimum, maximum)
    g.next_window.min = { minimum[1], minimum[2] };
    g.next_window.max = { maximum[1], maximum[2] };
end
function I.Begin(name, p_open, flags)
    assert(g.window == nil, 'crystal_imgui: nested Begin is not supported');
    name = tostring(name);
    local visible = begin_window(name, name, p_open, flags, nil);
    g.roots_this_frame[#g.roots_this_frame + 1] = g.window;
    return visible;
end
function I.End()
    local w = g.window;
    if w.is_child then error('crystal_imgui: End called while a child is open', 2); end
    end_window();
end
function I.BeginChild(id, size, child_flags, window_flags)
    local parent = g.window;
    local name = parent.name .. '/' .. tostring(id);
    local aw, ah = I.GetContentRegionAvail();
    local sx, sy = trunc(size and size[1] or 0), trunc(size and size[2] or 0);
    if sx <= 0 then sx = max(aw + sx, 4); end
    if sy <= 0 then sy = max(ah + sy, 4); end
    local borders = has(child_flags, CF_Borders);
    local uses_padding = borders or has(child_flags, CF_AlwaysUseWindowPadding);
    local padding = uses_padding and { g.vars.WindowPadding[1], g.vars.WindowPadding[2] } or { 0, 0 };
    local child = { x = parent.dc.x, y = parent.dc.y, w = sx, h = sy, padding = padding, border = borders and g.vars.ChildBorderSize or 0 };
    begin_window(name, name, nil, window_flags or 0, child);
    return true;
end
function I.EndChild()
    local w = g.window;
    if not w or not w.is_child then error('crystal_imgui: EndChild without BeginChild', 2); end
    local sx, sy = w.size[1], w.size[2];
    end_window();
    item_size(sx, sy, -1);
end

function I.GetWindowPos() return g.window.pos[1], g.window.pos[2]; end
function I.GetWindowSize() return g.window.size[1], g.window.size[2]; end
function I.GetWindowDrawList() return g.window.dl; end
function I.GetCursorScreenPos() return g.window.dc.x, g.window.dc.y; end
function I.SetCursorScreenPos(pos) g.window.dc.x, g.window.dc.y = pos[1], pos[2]; end
function I.GetContentRegionAvail()
    local mx, my = content_max();
    return mx - g.window.dc.x, my - g.window.dc.y;
end
function I.GetMousePos() return g.io.x, g.io.y; end

------------------------------------------------------------------------
-- Layout
------------------------------------------------------------------------
function I.SameLine(offset, spacing)
    local w, dc = g.window, g.window.dc;
    offset, spacing = offset or 0, spacing or -1;
    if offset ~= 0 then
        if spacing < 0 then spacing = 0; end
        dc.x = w.pos[1] + offset + spacing;
    else
        if spacing < 0 then spacing = g.vars.ItemSpacing[1]; end
        dc.x = dc.prev_x + spacing;
    end
    dc.y = dc.prev_y;
    dc.curr_h = dc.prev_h;
    dc.curr_base = dc.prev_base;
    dc.same_line = true;
end
function I.NewLine()
    if g.window.dc.curr_h > 0 then item_size(0, 0); else item_size(0, font_size()); end
end
function I.Spacing() item_size(0, 0); end
function I.Dummy(size) item_size(size[1], size[2]); end
function I.Separator()
    local w, dc = g.window, g.window.dc;
    local x1, x2, y = dc.x, w.content_max_x, dc.y;
    item_size(0, 0);
    w.dl:AddRectFilled({ x1, y }, { x2, y + 1 }, style_color('Separator'));
end
function I.PushItemWidth(v) local s = g.window.item_width; s[#s + 1] = (v == 0) and trunc(g.window.size[1] * 0.65) or v; end
function I.PopItemWidth()
    local s = g.window.item_width;
    if #s <= 1 then error('crystal_imgui: PopItemWidth without PushItemWidth', 2); end
    s[#s] = nil;
end
function I.SetNextItemWidth(v) g.next_item_width = v; end
function I.PushTextWrapPos(v) local s = g.window.wrap_stack; s[#s + 1] = v or 0; end
function I.PopTextWrapPos()
    local s = g.window.wrap_stack;
    if #s == 0 then error('crystal_imgui: PopTextWrapPos without PushTextWrapPos', 2); end
    s[#s] = nil;
end

------------------------------------------------------------------------
-- Text
------------------------------------------------------------------------
local function wrap_width_for(x)
    local s = g.window.wrap_stack;
    local wp = s[#s];
    if wp == nil or wp < 0 then return nil; end
    if wp == 0 then wp = g.window.content_max_x; else wp = wp + g.window.pos[1]; end
    return max(wp - x, 1);
end
local function text_item(text)
    local w, dc = g.window, g.window.dc;
    local fs = font_size();
    local x, y = dc.x, dc.y + dc.curr_base;
    local tw, th, lines = text_size(text, fs, wrap_width_for(x));
    local col = style_color('Text');
    for i, l in ipairs(lines) do
        if l[1] ~= '' then w.dl:AddText(current_font(), fs, { x, y + (i - 1) * fs }, col, l[1]); end
    end
    item_size(tw, th, 0);
end
function I.Text(text) text_item(tostring(text)); end
function I.TextUnformatted(text) text_item(tostring(text)); end
function I.TextColored(col, text)
    I.PushStyleColor('ImGuiCol_Text', col);
    text_item(tostring(text));
    I.PopStyleColor(1);
end
function I.TextWrapped(text)
    local need = #g.window.wrap_stack == 0 or g.window.wrap_stack[#g.window.wrap_stack] < 0;
    if need then I.PushTextWrapPos(0); end
    text_item(tostring(text));
    if need then I.PopTextWrapPos(); end
end
local function render_text_clipped(dl, x0, y0, x1, y1, text, tw, th, ax, ay, clip_box)
    local x, y = x0, y0;
    if ax > 0 then x = max(x, x + (x1 - x0 - tw) * ax); end
    if ay > 0 then y = max(y, y + (y1 - y0 - th) * ay); end
    local box = clip_box or { x0, y0, x1, y1 };
    dl:PushClipRect({ box[1], box[2] }, { box[3], box[4] }, true);
    dl:AddText(current_font(), font_size(), { x, y }, style_color('Text'), text);
    dl:PopClipRect();
end
local function render_frame(dl, x0, y0, x1, y1, col, border, rounding)
    dl:AddRectFilled({ x0, y0 }, { x1, y1 }, col, rounding);
    if border and g.vars.FrameBorderSize > 0 then
        local shadow = style_color('BorderShadow');
        if shadow[4] > 0 then dl:AddRect({ x0 + 1, y0 + 1 }, { x1 + 1, y1 + 1 }, shadow, rounding, 0, g.vars.FrameBorderSize); end
        dl:AddRect({ x0, y0 }, { x1, y1 }, style_color('Border'), rounding, 0, g.vars.FrameBorderSize);
    end
end

------------------------------------------------------------------------
-- Widgets
------------------------------------------------------------------------
function I.InvisibleButton(id, size)
    local w, dc = g.window, g.window.dc;
    local sx, sy = calc_item_size(size[1], size[2], 0, 0);
    local x0, y0 = dc.x, dc.y;
    item_size(sx, sy);
    local full = window_id(id);
    local pressed, hovered = button_behavior(x0, y0, x0 + sx, y0 + sy, full);
    set_last_item(full, x0, y0, x0 + sx, y0 + sy, hovered);
    return pressed;
end
function I.Button(label, size)
    local w, dc = g.window, g.window.dc;
    local fp, fs = g.vars.FramePadding, font_size();
    local text = display_label(label);
    local tw, th = text_size(text, fs);
    local sx, sy = calc_item_size(size and size[1] or 0, size and size[2] or 0, tw + fp[1] * 2, th + fp[2] * 2);
    local x0, y0 = dc.x, dc.y;
    item_size(sx, sy, fp[2]);
    local id = window_id(label);
    local pressed, hovered, held = button_behavior(x0, y0, x0 + sx, y0 + sy, id);
    set_last_item(id, x0, y0, x0 + sx, y0 + sy, hovered);
    local col = style_color((held and hovered) and 'ButtonActive' or hovered and 'ButtonHovered' or 'Button');
    render_frame(w.dl, x0, y0, x0 + sx, y0 + sy, col, true, g.vars.FrameRounding);
    render_text_clipped(w.dl, x0 + fp[1], y0 + fp[2], x0 + sx - fp[1], y0 + sy - fp[2], text, tw, th, 0.5, 0.5, { x0, y0, x0 + sx, y0 + sy });
    return pressed;
end
local function render_checkmark(dl, x, y, col, sz)
    local thickness = max(sz / 5, 1);
    sz = sz - thickness * 0.5;
    x, y = x + thickness * 0.25, y + thickness * 0.25;
    local third = sz / 3;
    local bx, by = x + third, y + sz - third * 0.5;
    dl:AddPolyline({ { bx - third, by - third }, { bx, by }, { bx + third * 2, by - third * 2 } }, col, false, thickness);
end
function I.Checkbox(label, ref)
    local w, dc = g.window, g.window.dc;
    local fp, fs = g.vars.FramePadding, font_size();
    local text = display_label(label);
    local tw, th = text_size(text, fs);
    local square = fs + fp[2] * 2;
    local x0, y0 = dc.x, dc.y;
    local tx1 = x0 + square + (tw > 0 and (g.vars.ItemInnerSpacing[1] + tw) or 0);
    local ty1 = y0 + th + fp[2] * 2;
    item_size(tx1 - x0, ty1 - y0, fp[2]);
    local id = window_id(label);
    local pressed, hovered, held = button_behavior(x0, y0, tx1, ty1, id);
    set_last_item(id, x0, y0, tx1, ty1, hovered);
    if pressed then ref[1] = not ref[1]; end
    render_frame(w.dl, x0, y0, x0 + square, y0 + square,
        style_color((held and hovered) and 'FrameBgActive' or hovered and 'FrameBgHovered' or 'FrameBg'), true, g.vars.FrameRounding);
    if ref[1] then
        local pad = max(1, trunc(square / 6));
        render_checkmark(w.dl, x0 + pad, y0 + pad, style_color('CheckMark'), square - pad * 2);
    end
    if tw > 0 then w.dl:AddText(current_font(), fs, { x0 + square + g.vars.ItemInnerSpacing[1], y0 + fp[2] }, style_color('Text'), text); end
    return pressed;
end
function I.RadioButton(label, active)
    local w, dc = g.window, g.window.dc;
    local fp, fs = g.vars.FramePadding, font_size();
    local text = display_label(label);
    local tw, th = text_size(text, fs);
    local square = fs + fp[2] * 2;
    local x0, y0 = dc.x, dc.y;
    local tx1 = x0 + square + (tw > 0 and (g.vars.ItemInnerSpacing[1] + tw) or 0);
    local ty1 = y0 + th + fp[2] * 2;
    item_size(tx1 - x0, ty1 - y0, fp[2]);
    local id = window_id(label);
    local pressed, hovered, held = button_behavior(x0, y0, tx1, ty1, id);
    set_last_item(id, x0, y0, tx1, ty1, hovered);
    local cx, cy = round(x0 + square * 0.5), round(y0 + square * 0.5);
    local radius = (square - 1) * 0.5;
    w.dl:AddCircleFilled({ cx, cy }, radius, style_color((held and hovered) and 'FrameBgActive' or hovered and 'FrameBgHovered' or 'FrameBg'));
    if active then
        local pad = max(1, trunc(square / 6));
        w.dl:AddCircleFilled({ cx, cy }, radius - pad, style_color('CheckMark'));
    end
    if g.vars.FrameBorderSize > 0 then w.dl:AddCircle({ cx, cy }, radius, style_color('Border'), 16, g.vars.FrameBorderSize); end
    if tw > 0 then w.dl:AddText(current_font(), fs, { x0 + square + g.vars.ItemInnerSpacing[1], y0 + fp[2] }, style_color('Text'), text); end
    return pressed;
end
local function format_value(fmt, v)
    local ok, s = pcall(string.format, fmt, v);
    if not ok then error('crystal_imgui: bad slider format ' .. tostring(fmt) .. ': ' .. tostring(s), 0); end
    return s;
end
local function slider(label, ref, lo, hi, fmt, is_float)
    local w, dc = g.window, g.window.dc;
    local fp, fs = g.vars.FramePadding, font_size();
    local text = display_label(label);
    local tw, th = text_size(text, fs);
    local width = calc_item_width();
    local x0, y0 = dc.x, dc.y;
    local x1, y1 = x0 + width, y0 + th + fp[2] * 2;
    item_size(width + (tw > 0 and (g.vars.ItemInnerSpacing[1] + tw) or 0), y1 - y0, fp[2]);
    local id = window_id(label);
    local hovered = item_hoverable(x0, y0, x1, y1, id);
    if hovered and g.io.clicked[1] and g.active_id == nil then set_active(id); g.focused_root = w.root; end
    local grab_pad = 2;
    local slider_sz = (x1 - x0) - grab_pad * 2;
    local range = hi - lo;
    local grab_sz = g.vars.GrabMinSize;
    if not is_float and range >= 0 then grab_sz = max(slider_sz / (range + 1), g.vars.GrabMinSize); end
    grab_sz = min(grab_sz, slider_sz);
    local usable = slider_sz - grab_sz;
    local pmin = x0 + grab_pad + grab_sz * 0.5;
    local changed = false;
    local decimals = is_float and tonumber((fmt or '%.3f'):match('%%%.(%d+)f')) or 0;
    local function t_of(v) return range ~= 0 and clamp((v - lo) / range, 0, 1) or 0; end
    if g.active_id == id then
        g.active_alive = true;
        if not g.io.down[1] then clear_active();
        else
            if g.just_activated then
                local gp = pmin + t_of(ref[1]) * usable;
                local on_grab = abs(g.io.x - gp) <= grab_sz * 0.5;
                g.slider_offset = on_grab and (g.io.x - gp) or 0;
            end
            local t = usable > 0 and clamp((g.io.x - g.slider_offset - pmin) / usable, 0, 1) or 0;
            local v;
            if is_float then
                v = lo + range * t;
                local m = 10 ^ decimals; v = floor(v * m + 0.5) / m;
            else
                v = lo + floor(range * t + 0.5);
            end
            if v ~= ref[1] then ref[1] = v; changed = true; end
        end
    end
    set_last_item(id, x0, y0, x1, y1, hovered);
    render_frame(w.dl, x0, y0, x1, y1, style_color(g.active_id == id and 'FrameBgActive' or hovered and 'FrameBgHovered' or 'FrameBg'), true, g.vars.FrameRounding);
    local gp = pmin + t_of(ref[1]) * usable;
    w.dl:AddRectFilled({ gp - grab_sz * 0.5, y0 + grab_pad }, { gp + grab_sz * 0.5, y1 - grab_pad },
        style_color(g.active_id == id and 'SliderGrabActive' or 'SliderGrab'), g.vars.GrabRounding);
    local value = format_value(fmt or (is_float and '%.3f' or '%d'), ref[1]);
    local vw, vh = text_size(value, fs);
    render_text_clipped(w.dl, x0, y0, x1, y1, value, vw, vh, 0.5, 0.5);
    if tw > 0 then w.dl:AddText(current_font(), fs, { x1 + g.vars.ItemInnerSpacing[1], y0 + fp[2] }, style_color('Text'), text); end
    return changed;
end
function I.SliderInt(label, ref, lo, hi, fmt) return slider(label, ref, lo, hi, fmt, false); end
function I.SliderFloat(label, ref, lo, hi, fmt) return slider(label, ref, lo, hi, fmt, true); end

function I.InputTextWithHint(label, hint, ref, limit)
    local w, dc = g.window, g.window.dc;
    local fp, fs = g.vars.FramePadding, font_size();
    local width = calc_item_width();
    local x0, y0 = dc.x, dc.y;
    local x1, y1 = x0 + width, y0 + fs + fp[2] * 2;
    item_size(width, y1 - y0, fp[2]);
    local id = window_id(label);
    local hovered = item_hoverable(x0, y0, x1, y1, id);
    local changed = false;
    if hovered and g.io.clicked[1] and g.active_id == nil then
        set_active(id); g.focused_root = w.root;
        g.text_focus = { id = id, initial = ref[1] or '' };
    end
    if g.text_focus and g.text_focus.id == id then
        if g.active_id == id and not g.io.down[1] then clear_active(); end
        g.text_focus.alive = true;
        if g.io.clicked[1] and not hovered then g.text_focus = nil;
        else
            local s = ref[1] or '';
            local max_len = (limit or 256) - 1;
            for _, c in ipairs(g.io.chars) do if #s + #c <= max_len then s = s .. c; end end
            for _, k in ipairs(g.io.keys) do
                if k == 'backspace' then s = s:match('^(.*)[%z\1-\127\194-\244][\128-\191]*$') or '';
                elseif k == 'enter' then g.text_focus = nil;
                elseif k == 'escape' then s = g.text_focus.initial; g.text_focus = nil; end
            end
            if s ~= (ref[1] or '') then ref[1] = s; changed = true; end
        end
    end
    set_last_item(id, x0, y0, x1, y1, hovered);
    local focused = g.text_focus and g.text_focus.id == id;
    render_frame(w.dl, x0, y0, x1, y1, style_color(focused and 'FrameBgActive' or hovered and 'FrameBgHovered' or 'FrameBg'), true, g.vars.FrameRounding);
    local value = ref[1] or '';
    local inner = { x0 + fp[1], y0, x1 - fp[1], y1 };
    w.dl:PushClipRect({ inner[1], inner[2] }, { inner[3], inner[4] }, true);
    if value == '' then
        if hint and hint ~= '' then w.dl:AddText(current_font(), fs, { x0 + fp[1], y0 + fp[2] }, style_color('TextDisabled'), hint); end
    end
    -- scroll so the caret stays visible (ImGui keeps the end of the text in view while typing)
    local vw = text_size(value, fs);
    local avail = inner[3] - inner[1];
    local shift = focused and max(0, vw + 1 - avail) or 0;
    if value ~= '' then w.dl:AddText(current_font(), fs, { x0 + fp[1] - shift, y0 + fp[2] }, style_color('Text'), value); end
    if focused and (g.time % 1.20) <= 0.80 then
        local cx = x0 + fp[1] - shift + vw;
        w.dl:AddLine({ cx, y0 + fp[2] - 0.5 }, { cx, y0 + fp[2] + fs - 1.5 }, style_color('Text'), 1);
    end
    w.dl:PopClipRect();
    return changed;
end
function I.InputText(label, ref, limit) return I.InputTextWithHint(label, nil, ref, limit); end

-- Combo
function I.BeginCombo(label, preview)
    local w, dc = g.window, g.window.dc;
    local fp, fs = g.vars.FramePadding, font_size();
    local arrow_size = fs + fp[2] * 2;
    local text = display_label(label);
    local tw, th = text_size(text, fs);
    local width = calc_item_width();
    local x0, y0 = dc.x, dc.y;
    local x1, y1 = x0 + width, y0 + th + fp[2] * 2;
    item_size(width + (tw > 0 and (g.vars.ItemInnerSpacing[1] + tw) or 0), y1 - y0, fp[2]);
    local id = window_id(label);
    local pressed, hovered = button_behavior(x0, y0, x1, y1, id);
    set_last_item(id, x0, y0, x1, y1, hovered);
    local popup_open = g.popup and g.popup.id == id;
    if pressed and not popup_open then
        g.popup_request = { id = id, x = x0, y = y1, w = width, owner = w, frame_rect = { x0, y0, x1, y1 } };
        popup_open = true;
    end
    local value_x2 = max(x0, x1 - arrow_size);
    w.dl:AddRectFilled({ x0, y0 }, { value_x2, y1 }, style_color(hovered and 'FrameBgHovered' or 'FrameBg'), g.vars.FrameRounding, CORNERS_LEFT);
    w.dl:AddRectFilled({ value_x2, y0 }, { x1, y1 }, style_color((popup_open or hovered) and 'ButtonHovered' or 'Button'), g.vars.FrameRounding,
        (width <= arrow_size) and CORNERS_ALL or CORNERS_RIGHT);
    if value_x2 + arrow_size - fp[1] <= x1 then arrow(w.dl, value_x2 + fp[2], y0 + fp[2], 'down', style_color('Text'), 1); end
    if g.vars.FrameBorderSize > 0 then w.dl:AddRect({ x0, y0 }, { x1, y1 }, style_color('Border'), g.vars.FrameRounding, 0, g.vars.FrameBorderSize); end
    if preview then
        local pw, ph = text_size(tostring(preview), fs);
        render_text_clipped(w.dl, x0 + fp[1], y0 + fp[2], value_x2, y1, tostring(preview), pw, ph, 0, 0);
    end
    if tw > 0 then w.dl:AddText(current_font(), fs, { x1 + g.vars.ItemInnerSpacing[1], y0 + fp[2] }, style_color('Text'), text); end
    if not (g.popup and g.popup.id == id and g.popup.window_state) then return false; end
    -- popup window (##Combo_00): root-level, drawn on the popup layer
    local p = g.popup;
    local pad = { fp[1], g.vars.WindowPadding[2] };
    local max_h = (fs + g.vars.ItemSpacing[2]) * POPUP_MAX_ITEMS - g.vars.ItemSpacing[2] + pad[2] * 2;
    local content_h = p.content_h or 0;
    local h = min(content_h + pad[2] * 2, max_h);
    local pw = max(p.w, (p.content_w or 0) + pad[1] * 2);
    local px, py = p.x, p.y;
    if py + h > g.screen[2] and p.frame_rect[2] - h >= 0 then py = p.frame_rect[2] - h; end
    local saved_window = g.window;
    g.popup_saved = { window = saved_window, stack = g.window_stack };
    g.window_stack = {};
    g.window = nil;
    local popup_name = '##Combo_00';
    I.PushStyleVar('ImGuiStyleVar_WindowPadding', pad);
    local pw_state = window_state(popup_name);
    pw_state.pos, pw_state.size = { px, py }, { pw, h };
    pw_state.font_scale = 1;
    I.PopStyleVar(1);
    -- build the popup like a borderless-title root window with PopupBg
    pw_state.flags = WF_NoTitleBar + WF_NoResize + WF_NoMove;
    pw_state.display_name, pw_state.is_child, pw_state.parent = popup_name, false, nil;
    pw_state.root, pw_state.children, pw_state.item_width, pw_state.wrap_stack = pw_state, {}, {}, {};
    pw_state.padding, pw_state.border, pw_state.rounding = pad, g.vars.PopupBorderSize, g.vars.PopupRounding;
    pw_state.bg, pw_state.has_title, pw_state.title_h = 'PopupBg', false, 0;
    pw_state.dc = pw_state.dc or {};
    pw_state.dl = new_drawlist({ 0, 0, g.screen[1], g.screen[2] });
    pw_state.inner_h = h;
    pw_state.content_full_h = content_h + pad[2] * 2;
    pw_state.scrollbar_w = (pw_state.content_full_h > h) and g.vars.ScrollbarSize or 0;
    pw_state.scroll_max = max(0, pw_state.content_full_h - h);
    pw_state.scroll_y = clamp(pw_state.scroll_y or 0, 0, pw_state.scroll_max);
    pw_state.content_h = content_h;
    g.window_stack[1] = pw_state;
    g.window = pw_state;
    local dl = pw_state.dl;
    dl:AddRectFilled({ px, py }, { px + pw, py + h }, style_color('PopupBg'), pw_state.rounding);
    if pw_state.scrollbar_w > 0 then draw_scrollbar(pw_state); end
    if pw_state.border > 0 then dl:AddRect({ px, py }, { px + pw, py + h }, style_color('Border'), pw_state.rounding, 0, pw_state.border); end
    local half_pad = max(trunc(pad[1] * 0.5), pw_state.border);
    dl.clip_stack = { { trunc(0.5 + px + half_pad), trunc(0.5 + py + pw_state.border), trunc(0.5 + px + pw - pw_state.scrollbar_w - half_pad), trunc(0.5 + py + h - pw_state.border) } };
    pw_state.content_max_x = px + pw - pad[1] - pw_state.scrollbar_w;
    pw_state.content_max_y = py - pw_state.scroll_y + h - pad[2];
    pw_state.item_width = { trunc(pw * 0.65) };
    reset_dc(pw_state);
    pw_state.max_label_w = 0;
    p.window = pw_state;
    return true;
end
function I.EndCombo()
    local p = g.popup;
    local w = g.window;
    assert(p and p.window == w, 'crystal_imgui: EndCombo without an open combo');
    -- ImGui hides an auto-sized popup on its first frame (size unknown yet)
    -- and shows it from the next frame at the measured size.
    local first = (p.content_h == nil);
    p.content_h = w.dc.max_y - w.dc.start_y;
    p.content_w = w.max_label_w or 0;
    if first then
        p.rect, p.drawlist = nil, nil;
    else
        p.rect = { w.pos[1], w.pos[2], w.pos[1] + w.size[1], w.pos[2] + w.size[2] };
        p.drawlist = w.dl;
    end
    g.window_stack = g.popup_saved.stack;
    g.window = g.popup_saved.window;
    g.popup_saved = nil;
end
function I.Selectable(label, selected)
    local w, dc = g.window, g.window.dc;
    local fs = font_size();
    local text = display_label(label);
    local tw, th = text_size(text, fs);
    local x, y = dc.x, dc.y + dc.curr_base;
    item_size(tw, th, 0);
    w.max_label_w = max(w.max_label_w or 0, tw);
    local min_x, max_x = x, w.content_max_x;
    local sx = max(tw, max_x - min_x);
    local sp = g.vars.ItemSpacing;
    local sl, su = trunc(sp[1] * 0.5), trunc(sp[2] * 0.5);
    local bx0, by0, bx1, by1 = min_x - sl, y - su, min_x + sx + (sp[1] - sl), y + th + (sp[2] - su);
    local id = window_id(label);
    local pressed, hovered, held = button_behavior(bx0, by0, bx1, by1, id);
    set_last_item(id, bx0, by0, bx1, by1, hovered);
    if hovered or selected then
        w.dl:AddRectFilled({ bx0, by0 }, { bx1, by1 }, style_color((held and hovered) and 'HeaderActive' or hovered and 'HeaderHovered' or 'Header'), 0);
    end
    render_text_clipped(w.dl, x, y, min_x + sx, y + th, text, tw, th, 0, 0, { bx0, by0, bx1, by1 });
    if pressed and g.popup and g.popup.window == w then g.popup.close = true; end
    return pressed;
end

-- Item queries
function I.IsItemHovered() return g.last_item.hovered == true; end
function I.IsItemActive() return g.last_item.id ~= nil and g.active_id == g.last_item.id; end
function I.IsItemDeactivated()
    local id = g.last_item.id;
    return id ~= nil and g.active_prev == id and g.active_id ~= id;
end
function I.SetTooltip(text) g.tooltip = tostring(text); g.tooltip_font_scale = g.window and g.window.font_scale or 1; end

------------------------------------------------------------------------
-- Frame
------------------------------------------------------------------------
local function compute_hovered_window()
    g.hovered_window = nil;
    local x, y = g.io.x, g.io.y;
    if g.popup and g.popup.rect and rect_contains(g.popup.rect, x, y) then
        g.hovered_window = g.popup.window_state; return;
    end
    if g.popup then return; end   -- an open popup blocks hovering of everything else
    for i = #g.window_order, 1, -1 do
        local w = g.window_order[i];
        if w.active_frame == g.frame - 1 then
            local h = w.collapsed and w.title_h or w.size[2];
            if rect_contains({ w.pos[1], w.pos[2], w.pos[1] + w.size[1], w.pos[2] + h }, x, y) then
                local found = w;
                local function descend(p)
                    for j = #(p.children or {}), 1, -1 do
                        local c = p.children[j];
                        local r = c.visible_rect;
                        if r and rect_contains(r, x, y) then found = c; descend(c); return; end
                    end
                end
                if not w.collapsed then descend(w); end
                g.hovered_window = found;
                return;
            end
        end
    end
end
local function apply_events()
    local io = g.io;
    io.clicked, io.released, io.dbl, io.wheel, io.chars, io.keys = {}, {}, {}, 0, {}, {};
    local queue = g.pending;
    for _, e in ipairs(g.native:take_events()) do queue[#queue + 1] = e; end
    local rest, button_done = {}, false;
    for _, e in ipairs(queue) do
        local kind = e[1];
        if button_done and (kind == 'down' or kind == 'up') then rest[#rest + 1] = e;
        elseif kind == 'move' then io.x, io.y = e[2], e[3];
        elseif kind == 'wheel' then io.x, io.y = e[2], e[3]; io.wheel = io.wheel + e[4];
        elseif kind == 'down' then
            io.x, io.y = e[2], e[3];
            io.down[e[4]] = true; io.clicked[e[4]] = true; if e[5] then io.dbl[e[4]] = true; end
            button_done = true;
        elseif kind == 'up' then
            io.x, io.y = e[2], e[3];
            io.down[e[4]] = false; io.released[e[4]] = true;
            button_done = true;
        elseif kind == 'outside_down' then
            -- a click in the game world: ImGui would unfocus, close popups and end text entry
            io.x, io.y = e[2], e[3];
            g.focused_root, g.popup, g.text_focus = nil, nil, nil;
        elseif kind == 'char' then io.chars[#io.chars + 1] = e[2];
        elseif kind == 'key' then io.keys[#io.keys + 1] = e[2]; end
    end
    g.pending = rest;
end
local function new_frame()
    g.frame = g.frame + 1;
    g.time = os.clock();
    local s = windower.get_windower_settings();
    g.screen = { s.ui_x_res or s.x_res, s.ui_y_res or s.y_res };
    apply_events();
    if g.popup_request then
        g.popup = g.popup_request; g.popup_request = nil;
        g.popup.window_state = window_state('##Combo_00');
    end
    compute_hovered_window();
    g.active_prev = g.active_id;
    g.active_alive = false;
    g.hovered_id = nil;
    g.tooltip = nil;
    g.roots_this_frame = {};
    g.window_stack, g.window = {}, nil;
    -- window moving continues while the button is held
    if g.moving then
        if g.io.down[1] then
            local w = g.moving.window;
            w.pos = { g.io.x - g.moving.dx, g.io.y - g.moving.dy };
        else
            local w = g.moving.window;
            g.moving = nil;
            w.persist = true;
        end
    end
end
local function end_frame()
    -- active item that was not submitted this frame dies (ImGui ActiveIdIsAlive)
    if g.active_id and not g.active_alive and not g.just_activated then clear_active(); end
    g.just_activated = false;
    -- popup close rules
    if g.popup then
        local p = g.popup;
        if p.close then g.popup = nil;
        elseif p.shown_frame and g.io.clicked[1] then
            local inside_popup = p.rect and rect_contains(p.rect, g.io.x, g.io.y);
            local on_owner = p.frame_rect and rect_contains(p.frame_rect, g.io.x, g.io.y);
            if not inside_popup and not on_owner then g.popup = nil; end
        end
        if g.popup and not p.shown_frame then p.shown_frame = g.frame; end
        if g.popup and p.owner and p.owner.active_frame ~= g.frame then g.popup = nil; end
        if g.popup and #g.io.keys > 0 then
            for _, k in ipairs(g.io.keys) do if k == 'escape' then g.popup = nil; end end
        end
    end
    -- text focus ends when its widget disappears
    if g.text_focus then
        if not g.text_focus.alive then g.text_focus = nil; else g.text_focus.alive = false; end
    end
    g.native:set_keyboard_capture(g.text_focus ~= nil);
    -- start moving a window when clicking on empty space (ImGui default)
    if g.io.clicked[1] and g.hovered_window and g.active_id == nil and g.hovered_id == nil and not g.moving and not g.popup then
        local root = g.hovered_window.root;
        if root and not has(root.flags, WF_NoMove) and root ~= g.windows['##Combo_00'] then
            g.moving = { window = root, dx = g.io.x - root.pos[1], dy = g.io.y - root.pos[2] };
            g.focused_root = root;
        end
    end
    if g.io.clicked[1] and g.hovered_window == nil and not g.popup then g.focused_root = nil; end
    -- double click on title bar collapses
    if g.io.dbl[1] and g.hovered_window and not g.hovered_window.is_child then
        local w = g.hovered_window;
        if w.has_title and g.io.y < w.pos[2] + w.title_h and not has(w.flags, WF_NoCollapse) then w.toggle_collapse = true; g.moving = nil; end
    end
    -- mouse wheel: hovered window, bubbling up children that cannot scroll
    if g.io.wheel ~= 0 and g.hovered_window then
        local w = g.hovered_window;
        while w.is_child and (w.scroll_max == 0 or has(w.flags, WF_NoScrollWithMouse)) do w = w.parent; end
        if not has(w.flags, WF_NoScrollWithMouse) then
            local step = trunc(min(5 * FONT_BASE * (w.font_scale or 1), w.inner_h * 0.67));
            w.scroll_y = clamp(w.scroll_y - g.io.wheel * step, 0, w.scroll_max);
        end
    end
end

-- Emit every root window's list, then its children (ImGui AddWindowToDrawData order).
local function collect(w, out, list)
    -- The zone list is clipped to its own child. Its visible command count
    -- changes with scrolling and must never renumber the detail card objects.
    if w.name:match('/##zm_list_scroll$') then out = list; end
    for _, c in ipairs(w.dl.cmds) do emit(out, c); end
    for _, child in ipairs(w.children) do
        local clip = child.dl.clip_stack[1];
        child.visible_rect = intersect({ child.pos[1], child.pos[2], child.pos[1] + child.size[1], child.pos[2] + child.size[2] },
            child.parent.dl.clip_stack[1]);
        collect(child, out, list);
    end
end
local function render()
    local frame = { main = {}, zone_list = {}, popup = {}, tip = {}, occluders = {}, capture_rects = {} };
    for _, w in ipairs(g.window_order) do
        if w.active_frame == g.frame and not w.is_child and w.name ~= '##Combo_00' then
            collect(w, frame.main, frame.zone_list);
            local h = w.collapsed and w.title_h or w.size[2];
            frame.capture_rects[#frame.capture_rects + 1] = { x = w.pos[1], y = w.pos[2], w = w.size[1], h = h };
            if w.persist then
                w.persist = nil;
                if g.store.set then g.store.set(w.name, w.pos[1], w.pos[2], w.size[1], w.size[2]); end
            end
        end
    end
    if g.popup and g.popup.drawlist then
        for _, c in ipairs(g.popup.drawlist.cmds) do emit(frame.popup, c); end
        local r = g.popup.rect;
        local rect = { x = r[1], y = r[2], w = r[3] - r[1], h = r[4] - r[2] };
        frame.capture_rects[#frame.capture_rects + 1] = rect;
        frame.occluders[#frame.occluders + 1] = rect;
        g.popup.window_state = g.windows['##Combo_00'];
    end
    if g.tooltip then
        local fs = FONT_BASE * g.tooltip_font_scale;
        local pad = g.vars.WindowPadding;
        local tw, th = text_size(g.tooltip, fs, nil, g.default_font);
        local x, y = g.io.x + TOOLTIP_OFFSET[1], g.io.y + TOOLTIP_OFFSET[2];
        local w_, h_ = tw + pad[1] * 2, th + pad[2] * 2;
        x = clamp(x, 0, max(0, g.screen[1] - w_)); y = clamp(y, 0, max(0, g.screen[2] - h_));
        local dl = new_drawlist({ 0, 0, g.screen[1], g.screen[2] });
        dl:AddRectFilled({ x, y }, { x + w_, y + h_ }, style_color('PopupBg'), g.vars.PopupRounding);
        if g.vars.PopupBorderSize > 0 then dl:AddRect({ x, y }, { x + w_, y + h_ }, style_color('Border'), g.vars.PopupRounding, 0, g.vars.PopupBorderSize); end
        dl:AddText(g.default_font, fs, { x + pad[1], y + pad[2] }, style_color('Text'), g.tooltip);
        for _, c in ipairs(dl.cmds) do emit(frame.tip, c); end
        frame.occluders[#frame.occluders + 1] = { x = x, y = y, w = w_, h = h_ };
    end
    g.native:submit(frame);
    return frame;
end

-- Run one frame. draw() makes the ImGui calls. Errors are reported once per
-- distinct message and the window stacks are unwound so the next frame is sane.
function I.frame(draw)
    new_frame();
    local ok, err = pcall(draw);
    if not ok then
        while g.window do end_window(); end
        g.color_stack, g.var_stack, g.font_stack = {}, {}, {};
        g.colors, g.vars = base_colors(), base_vars();
        g.native.report('frame:' .. tostring(err), 'UI error: ' .. tostring(err));
    end
    if g.window then
        g.native.report('unbalanced', 'UI error: a window was left open at the end of the frame (missing End/EndChild).');
        while g.window do end_window(); end
    end
    if #g.color_stack > 0 or #g.var_stack > 0 then
        g.native.report('unbalanced-style', ('UI error: style stack not balanced (%d colours, %d vars left).'):format(#g.color_stack, #g.var_stack));
        while #g.color_stack > 0 do I.PopStyleColor(1); end
        while #g.var_stack > 0 do I.PopStyleVar(1); end
    end
    end_frame();
    return render(), ok, err;
end
function I.hide()
    if g then g.native:hide_all(); g.popup, g.text_focus, g.moving = nil, nil, nil; g.native:set_keyboard_capture(false); end
end

-- Test hook: the context, for the offline harness only.
function I._context() return g; end

return setmetatable(I, unsupported_mt);
