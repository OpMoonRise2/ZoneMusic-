-- Windower 4 only. Hosts Ashita's ZoneMusic window code -- zm_ui.lua and the
-- settings pages in zonemusic.lua, both unmodified ImGui calls -- on
-- crystal_imgui, which draws them with Windower prims and texts.
--
-- Files this needs next to zonemusic.lua:
--   zm_ui.lua                          (copied byte-for-byte from the Ashita addon)
--   crystal_imgui.lua, crystal_raster.lua, crystal_windower.lua
--   libs\crystal_native.dll            (synchronous system-font measurement)
--   Segoe UI uses the installed system font, without private registration.
-- Problems are printed to the Windower console by crystal_imgui; nothing is
-- replaced silently.
local imgui = require('crystal_imgui');

-- zm_ui.lua and the settings pages call require('imgui') / require('common').
-- Inside this addon's own Lua state those names resolve to crystal_imgui;
-- zm_ui uses nothing from Ashita's 'common'.
package.preload['imgui'] = function() return imgui; end;
package.preload['common'] = function() return true; end;

local console_print = print;   -- Windower routes print() to its console

local Window = { imgui = imgui, shown = false };
local NAME = 'ZoneMusic##zm_crystal';   -- the window zm_ui.lua opens

-- options:
--   path    addon folder, trailing backslash
--   config  function() -> live settings table (music_config)
--   save    function() saving settings for the current character
function Window.start(options)
    local path = assert(options.path, 'zm_window: path required');
    imgui.init({
        addon = 'ZoneMusic',
        path = path,
        print = console_print,
        font_family = 'Segoe UI', -- Same family as the other Windower addons.
        windows = {
            -- Position and size live in the per-character settings, in the
            -- window_x/y/w/h keys the Windower edition already used.
            get = function(name)
                if (name ~= NAME) then return nil; end
                local c = options.config();
                local x, y = tonumber(c.window_x), tonumber(c.window_y);
                local w, h = tonumber(c.window_w), tonumber(c.window_h);
                if (x and y and w and h) then return { x, y, w, h }; end
                return nil;
            end,
            set = function(name, x, y, w, h)
                if (name ~= NAME) then return; end
                local c = options.config();
                c.window_x, c.window_y = math.floor(x + 0.5), math.floor(y + 0.5);
                c.window_w, c.window_h = math.floor(w + 0.5), math.floor(h + 0.5);
                options.save();
            end,
        },
    });
    Window.started = true;
end

-- Called every prerender. Runs one ImGui frame while the window is open and
-- hides every native object (and stops taking input) once it closes. An
-- error inside the window is re-raised after crystal_imgui has printed it,
-- so the addon's own jukebox.guard('window', ...) reports it as on Ashita.
function Window.frame(open, render, ctx)
    if (not Window.started) then error('zm_window.start() was not called', 0); end
    if (not open) then
        if (Window.shown) then imgui.hide(); Window.shown = false; end
        return;
    end
    Window.shown = true;
    local _, ok, err = imgui.frame(function() render(ctx); end);
    if (not ok) then error(err, 0); end
end

-- zm_host calls host.window:destroy() on unload.
function Window:destroy()
    if (Window.started) then imgui.shutdown(); Window.started = false; end
end

return Window;
