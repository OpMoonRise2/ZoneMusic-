-- crystal_windower: the only module that touches Windower's native prims, texts
-- and input events. crystal_imgui produces an ordered list of draw commands per
-- frame; this module maps them onto fixed pools of native objects.
--
-- Guarantees (SPEC.md rules 2, 7, 8):
--   * Native objects are created once and reused. A property is written only
--     when its value changed, so nothing flickers.
--   * Draw order = command order. Pools are created per layer in z order
--     (main, zone list, popup, tip, each with primitives then text);
--     if a lower pool must grow, every pool above it is re-created so order holds.
--   * Every mouse event over a window, and every event between a press that
--     started over a window and its release, is blocked from the game.
--   * Font or texture problems are printed once to the console; nothing is
--     silently replaced.
local Raster = require('crystal_raster');

local M = {};

local LAYERS = { 'main', 'zone_list', 'popup', 'tip' };
local KINDS = { 'prim', 'text' };
local CHUNK = 32;

-- Windower mouse event ids are Win32 message ids minus 0x200 (low byte).
local MOUSE_MOVE, LDOWN, LUP, LDBL, RDOWN, RUP, RDBL, MDOWN, MUP, MDBL, WHEEL = 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10;
local BUTTON_OF = { [LDOWN]=1, [LUP]=1, [LDBL]=1, [RDOWN]=2, [RUP]=2, [RDBL]=2, [MDOWN]=3, [MUP]=3, [MDBL]=3 };
local IS_DOWN = { [LDOWN]=true, [LDBL]=true, [RDOWN]=true, [RDBL]=true, [MDOWN]=true, [MDBL]=true };

-- US-layout DirectInput scan codes for text entry. Search boxes only.
local DIK = {
    [2]={'1','!'},[3]={'2','@'},[4]={'3','#'},[5]={'4','$'},[6]={'5','%'},[7]={'6','^'},[8]={'7','&'},
    [9]={'8','*'},[10]={'9','('},[11]={'0',')'},[12]={'-','_'},[13]={'=','+'},[26]={'[','{'},[27]={']','}'},
    [39]={';',':'},[40]={"'",'"'},[41]={'`','~'},[43]={'\\','|'},[51]={',','<'},[52]={'.','>'},[53]={'/','?'},
    [57]={' ',' '},
};
do
    local rows = { { 16, 'qwertyuiop' }, { 30, 'asdfghjkl' }, { 44, 'zxcvbnm' } };
    for _, row in ipairs(rows) do
        for i = 1, #row[2] do local c = row[2]:sub(i, i); DIK[row[1] + i - 1] = { c, c:upper() }; end
    end
end
local DIK_BACK, DIK_ENTER, DIK_ESC, DIK_LSHIFT, DIK_RSHIFT, DIK_NUMENTER = 14, 28, 1, 42, 54, 156;

local function inside(x, y, r) return x >= r.x and y >= r.y and x < r.x + r.w and y < r.y + r.h; end
local function overlaps(a, b) return a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h; end

-- options:
--   addon       display name for console errors, e.g. 'ZoneMusic'
--   path        addon path (windower.addon_path), with trailing slash
--   font_file   absolute path of the bundled Agave TTF
--   print       function(line) for console output
--   occlude_texts  hide main-layer texts covered by popup/tooltip rects (OPEN-5)
function M.new(options)
    local self = {
        addon = assert(options.addon), path = assert(options.path), print = options.print or print,
        occlude_texts = options.occlude_texts ~= false,
        pools = {}, order = {}, serial = 0, events = {}, rects = {}, capture = {}, shift = false,
        keyboard_capture = false, reported = {}, visible = false,
        font = { family = options.font_family or 'Agave', state = options.font_family and 'ready' or 'pending', pt_per_px = options.font_family and 0.75 or nil, probe = nil },
        system_font = options.font_family ~= nil, measurement_cache = {},
    };

    local function report(key, message)
        if self.reported[key] then return; end
        self.reported[key] = true;
        self.print(('[%s] %s'):format(self.addon, message));
    end
    self.report = report;
    local route_pointer = require('edition_pointer');
    ------------------------------------------------------------------
    -- Texture cache directory
    ------------------------------------------------------------------
    local cache_dir = self.path .. 'data/crystal_cache/';
    if windower.dir_exists and not windower.dir_exists(self.path .. 'data') then windower.create_dir(self.path .. 'data'); end
    if windower.dir_exists and not windower.dir_exists(cache_dir) then windower.create_dir(cache_dir); end
    Raster.init({ dir = cache_dir, write = function(file, bytes)
        local f, err = io.open(file, 'wb');
        if not f then return false, err; end
        f:write(bytes); f:close(); return true;
    end });
    self.solid = Raster.polygon({ { 0, 0 }, { 1, 0 }, { 1, 1 }, { 0, 1 } }).path;  -- 1x1 white

    ------------------------------------------------------------------
    -- Native pools
    ------------------------------------------------------------------
    local function native_create(kind)
        self.serial = self.serial + 1;
        local name = ('%s_crystal_%s_%d'):format(self.addon, kind, self.serial);
        if kind == 'prim' then
            windower.prim.create(name);
            windower.prim.set_fit_to_texture(name, false);
            windower.prim.set_visibility(name, false);
        else
            windower.text.create(name);
            windower.text.set_bg_visibility(name, false);
            windower.text.set_stroke_width(name, 0);
            windower.text.set_font(name, self.font.family);
            windower.text.set_visibility(name, false);
        end
        return { name = name, kind = kind, props = {} };
    end
    local function native_delete(item)
        if item.kind == 'prim' then windower.prim.delete(item.name); else windower.text.delete(item.name); end
    end
    local function pool_key(layer, kind) return layer .. ':' .. kind; end
    for _, layer in ipairs(LAYERS) do
        for _, kind in ipairs(KINDS) do
            local key = pool_key(layer, kind);
            self.pools[key] = { key = key, kind = kind, items = {}, used = 0 };
            self.order[#self.order + 1] = self.pools[key];
        end
    end
    local function grow(pool, need)
        local target = math.ceil(need / CHUNK) * CHUNK;
        -- Every pool above this one must be re-created after it to keep z order.
        local above, seen = {}, false;
        for _, p in ipairs(self.order) do
            if seen then above[#above + 1] = p; end
            if p == pool then seen = true; end
        end
        for _, p in ipairs(above) do for _, item in ipairs(p.items) do native_delete(item); end; end
        for _ = #pool.items + 1, target do pool.items[#pool.items + 1] = native_create(pool.kind); end
        for _, p in ipairs(above) do
            local n = #p.items; p.items = {};
            for _ = 1, n do p.items[#p.items + 1] = native_create(p.kind); end
        end
    end

    local function paint_prim(item, c)
        local p, n = item.props, item.name;
        if p.path ~= c.path then windower.prim.set_texture(n, c.path); p.path = c.path; end
        if p.x ~= c.x or p.y ~= c.y then windower.prim.set_position(n, c.x, c.y); p.x, p.y = c.x, c.y; end
        if p.w ~= c.w or p.h ~= c.h then windower.prim.set_size(n, c.w, c.h); p.w, p.h = c.w, c.h; end
        local col = c.color;
        if p.a ~= col[4] or p.r ~= col[1] or p.g ~= col[2] or p.b ~= col[3] then
            windower.prim.set_color(n, col[4], col[1], col[2], col[3]);
            p.r, p.g, p.b, p.a = col[1], col[2], col[3], col[4];
        end
        if not p.visible then windower.prim.set_visibility(n, true); p.visible = true; end
    end
    local function paint_text(item, c)
        local p, n = item.props, item.name;
        local family = c.font or self.font.family;
        if p.font ~= family then windower.text.set_font(n, family); p.font = family; end
        local pt = c.pt;
        if p.pt ~= pt then windower.text.set_font_size(n, pt); p.pt = pt; end
        if p.text ~= c.text then windower.text.set_text(n, c.text); p.text = c.text; end
        if p.x ~= c.x or p.y ~= c.y then windower.text.set_location(n, c.x, c.y); p.x, p.y = c.x, c.y; end
        local col = c.color;
        if p.a ~= col[4] or p.r ~= col[1] or p.g ~= col[2] or p.b ~= col[3] then
            windower.text.set_color(n, col[4], col[1], col[2], col[3]);
            p.r, p.g, p.b, p.a = col[1], col[2], col[3], col[4];
        end
        if not p.visible then windower.text.set_visibility(n, true); p.visible = true; end
    end
    local function hide(item)
        if item.props.visible then
            if item.kind == 'prim' then windower.prim.set_visibility(item.name, false);
            else windower.text.set_visibility(item.name, false); end
            item.props.visible = false;
        end
    end

    ------------------------------------------------------------------
    -- Frame submission
    -- frame = { main = {cmds}, popup = {cmds}, tip = {cmds}, occluders = {rects},
    --           capture_rects = {rects} }
    -- cmd   = { 'prim', x, y, w, h, color{r,g,b,a 0-255}, path|nil }
    --       | { 'text', x, y, text, px_size, color, family|nil }
    ------------------------------------------------------------------
    function self:submit(frame)
        self.rects = frame.capture_rects or {};
        self.visible = #self.rects > 0;
        local pt_per_px = self.font.pt_per_px;
        for _, layer in ipairs(LAYERS) do
            local cmds = frame[layer] or {};
            local prims, texts = self.pools[pool_key(layer, 'prim')], self.pools[pool_key(layer, 'text')];
            local np, nt = 0, 0;
            for _, c in ipairs(cmds) do
                if c[1] == 'prim' then np = np + 1; else nt = nt + 1; end
            end
            if np > #prims.items then grow(prims, np); end
            if nt > #texts.items then grow(texts, nt); end
            local ip, it = 0, 0;
            for _, c in ipairs(cmds) do
                if c[1] == 'prim' then
                    ip = ip + 1;
                    paint_prim(prims.items[ip], { path = c[7] or self.solid, x = c[2], y = c[3], w = c[4], h = c[5], color = c[6] });
                else
                    local occluded = false;
                    if (layer == 'main' or layer == 'zone_list') and self.occlude_texts and frame.occluders then
                        local r = { x = c[2], y = c[3], w = c.w or 1, h = c.h or 1 };
                        for _, o in ipairs(frame.occluders) do if overlaps(r, o) then occluded = true; break; end; end
                    end
                    if not occluded then
                        it = it + 1;
                        local pt = pt_per_px and (c[5] * pt_per_px) or c[5];
                        paint_text(texts.items[it], { x = c[2], y = c[3], text = c[4], pt = math.floor(pt * 100 + 0.5) / 100,
                            color = c[6], font = c[7] });
                    end
                end
            end
            for i = ip + 1, #prims.items do hide(prims.items[i]); end
            for i = it + 1, #texts.items do hide(texts.items[i]); end
        end
        if windower.has_focus and not windower.has_focus() then
            self.capture = {};
        end
        self:font_tick();
    end

    function self:hide_all()
        self.capture = {};
        for _, pool in ipairs(self.order) do for _, item in ipairs(pool.items) do hide(item); end; end
        self.rects, self.visible = {}, false;
    end

    ------------------------------------------------------------------
    -- Font: register the bundled Agave privately, then prove Windower's
    -- text engine actually uses it (monospace probe) and calibrate pt/px.
    ------------------------------------------------------------------
    function self:load_font(font_file)
        local cpath = self.path:gsub('\\', '/') .. 'libs/?.dll;';
        if not package.cpath:find(cpath, 1, true) then package.cpath = cpath .. package.cpath; end
        local ok, native = pcall(require, 'crystal_native');
        if not ok then
            self.font.state = 'failed';
            report('font-dll', 'crystal_native.dll could not load (' .. tostring(native) .. '). Text will use Windower\'s fallback font, not Agave.');
            return false;
        end
        self.native_dll = native;
        local ok2, count = pcall(native.load_font, font_file);
        if not ok2 or count == 0 then
            self.font.state = 'failed';
            report('font-load', 'Cannot register ' .. font_file .. ' (' .. tostring(ok2 and 'no faces added' or count) .. '). Text will use Windower\'s fallback font, not Agave.');
            return false;
        end
        -- Probes: same size, narrow vs wide glyphs. Agave advances 0.5 em for both.
        local base = 20;
        self.font.probe = { size = base, names = {} };
        for i, s in ipairs({ ('i'):rep(20), ('W'):rep(20) }) do
            self.serial = self.serial + 1;
            local name = ('%s_crystal_probe_%d'):format(self.addon, self.serial);
            windower.text.create(name);
            windower.text.set_font(name, self.font.family);
            windower.text.set_font_size(name, base);
            windower.text.set_bg_visibility(name, false);
            windower.text.set_text(name, s);
            windower.text.set_location(name, 0, 0);
            windower.text.set_color(name, 0, 0, 0, 0);
            windower.text.set_visibility(name, true);
            self.font.probe.names[i] = name;
        end
        self.font.state = 'probing';
        return true;
    end
    function self:font_tick()
        local probe = self.font.probe;
        if self.font.state ~= 'probing' or not probe then return; end
        local wi = windower.text.get_extents(probe.names[1]);
        local ww = windower.text.get_extents(probe.names[2]);
        if not wi or not ww or wi <= 0 or ww <= 0 then return; end  -- not rendered yet
        for _, name in ipairs(probe.names) do windower.text.delete(name); end
        self.font.probe = nil;
        if math.abs(wi - ww) > 1 then
            self.font.state = 'fallback';
            report('font-probe', ('Agave font not available to Windower text (narrow %dpx vs wide %dpx for 20 glyphs: a proportional fallback font is drawing). UI text will not match Ashita.'):format(wi, ww));
            return;
        end
        -- 20 glyphs x 0.5 em = 10 em at `size` points.
        local em_px = ww / 10;
        self.font.pt_per_px = probe.size / em_px;
        self.font.state = 'ready';
    end
    function self:font_ready() return self.font.state == 'ready'; end

    -- Width of text for proportional (Japanese) fonts. Agave is measured
    -- arithmetically by crystal_imgui and never comes here.
    function self:measure(family, px, text)
        if self.system_font and not self.native_dll then
            -- Windower text extents are updated by rendering, not set_text.
            -- Measure synchronously through the existing GDI service; system
            -- fonts need no private registration and no font substitution.
            local cpath = self.path:gsub('\\', '/') .. 'libs/?.dll;';
            if not package.cpath:find(cpath, 1, true) then package.cpath = cpath .. package.cpath; end
            local ok, native = pcall(require, 'crystal_native');
            if not ok then error('crystal_windower: text measurement service unavailable: ' .. tostring(native), 0); end
            self.native_dll = native;
        end
        if not self.native_dll then return nil, 'crystal_native.dll not loaded'; end
        local ok, w = pcall(self.native_dll.measure, family, math.max(1, math.floor(px + 0.5)), text);
        if not ok then return nil, w; end
        return w;
    end

    ------------------------------------------------------------------
    -- Input
    ------------------------------------------------------------------
    self.mouse_handler = windower.register_event('mouse', function(kind, x, y, delta, blocked)
        kind = kind % 256;
        -- Mouse and prim/text coordinates already share the native UI space.
        local over = false;
        for _, r in ipairs(self.rects) do if inside(x, y, r) then over = true; break; end; end
        local button = BUTTON_OF[kind];
        local ours, prior = route_pointer(self.capture, kind, over, blocked);
        if prior then
            if button and not IS_DOWN[kind] then
                self.events[#self.events + 1] = { 'up', -1, -1, button };
            end
            return true;
        end
        if not self.visible then return ours or nil; end
        if not button and kind ~= MOUSE_MOVE and kind ~= WHEEL then return ours or nil; end
        if not ours then
            -- Keep the pointer position current so hover clears when it leaves.
            if kind == MOUSE_MOVE then self.events[#self.events + 1] = { 'move', x, y };
            elseif button and IS_DOWN[kind] then self.events[#self.events + 1] = { 'outside_down', x, y, button }; end
            return;   -- the game gets this event
        end
        if kind == MOUSE_MOVE then self.events[#self.events + 1] = { 'move', x, y };
        elseif kind == WHEEL then self.events[#self.events + 1] = { 'wheel', x, y, (delta or 0) > 0 and 1 or -1 };
        elseif IS_DOWN[kind] then self.events[#self.events + 1] = { 'down', x, y, button, kind == LDBL };
        else self.events[#self.events + 1] = { 'up', x, y, button }; end
        return true;
    end);
    self.keyboard_handler = windower.register_event('keyboard', function(dik, pressed, flags, blocked)
        if dik == DIK_LSHIFT or dik == DIK_RSHIFT then self.shift = pressed; end
        if not self.keyboard_capture then return; end
        if pressed then
            if dik == DIK_BACK then self.events[#self.events + 1] = { 'key', 'backspace' };
            elseif dik == DIK_ENTER or dik == DIK_NUMENTER then self.events[#self.events + 1] = { 'key', 'enter' };
            elseif dik == DIK_ESC then self.events[#self.events + 1] = { 'key', 'escape' };
            elseif DIK[dik] then self.events[#self.events + 1] = { 'char', DIK[dik][self.shift and 2 or 1] }; end
        end
        return true;  -- every key belongs to the focused search box
    end);
    function self:take_events()
        local e = self.events; self.events = {}; return e;
    end
    function self:set_keyboard_capture(on) self.keyboard_capture = on and true or false; end

    function self:destroy()
        if self.measurement_name then windower.text.delete(self.measurement_name); end
        windower.unregister_event(self.mouse_handler);
        windower.unregister_event(self.keyboard_handler);
        for _, pool in ipairs(self.order) do
            for _, item in ipairs(pool.items) do native_delete(item); end
            pool.items = {};
        end
        if self.font.probe then for _, name in ipairs(self.font.probe.names) do windower.text.delete(name); end; end
    end

    return self;
end

return M;
