--[[
    ZoneMusic - boss test mode (/zm testboss).

    Makes ZoneMusic believe a boss is engaged in front of you, so boss music
    can be checked without finding or spawning the boss. Nothing is sent to
    the server and nothing in the game changes: only ZoneMusic's own view of
    the monster list and of your character's engaged status is replaced
    while the test runs.

    The stand-in monster carries the boss's real monster ID and a name that
    matches nothing (テスト用ボス), the way a Japanese client sees it. Boss
    music can then only come from the ID lookup in zm_boss_ids.lua.

    Requirements are the addon's own: the boss's music file must exist and
    the zone you stand in must have ZoneMusic music (some bosses, like
    Tenzen, also require their own zone).
--]]

local M = { active = nil };

local real = { GetEntity = nil, GetPlayerEntity = nil };
local FAKE_NAME = '\227\131\134\227\130\185\227\131\136\231\148\168\227\131\156\227\130\185';  -- テスト用ボス (UTF-8)

-- Find a boss by monster ID or by name key ("Fafnir", "fafnir").
local function find(boss_ids, query)
    local id = tonumber(query);
    if (id ~= nil) then
        return id, boss_ids[id];
    end
    local want = string.lower(query or '');
    local best = nil;
    for mob_id, key in pairs(boss_ids) do
        if (string.lower(key) == want and (best == nil or mob_id < best)) then
            best = mob_id;
        end
    end
    if (best ~= nil) then return best, boss_ids[best]; end
    return nil, nil;
end

-- A free entity slot for the stand-in, from the top of the monster range.
local function free_index()
    for i = 1023, 512, -1 do
        if (real.GetEntity(i) == nil) then return i; end
    end
    return 1023;
end

function M.start(boss_ids, query)
    if (M.active ~= nil) then M.stop(); end
    local id, key = find(boss_ids, query);
    if (id == nil) then
        return false, string.format('No boss "%s" in zm_boss_ids.lua. Use a name like Fafnir or a monster ID.', tostring(query));
    end

    real.GetEntity = GetEntity;
    real.GetPlayerEntity = GetPlayerEntity;
    local fake = { ServerId = id, Name = FAKE_NAME, Status = 1, HPPercent = 100 };
    M.active = { id = id, key = key, index = free_index(), fake = fake };

    GetEntity = function(i)
        local t = M.active;
        if (t ~= nil and i == t.index) then return t.fake; end
        return real.GetEntity(i);
    end
    -- Your character reads as engaged; everything else is the real one.
    GetPlayerEntity = function()
        local player = real.GetPlayerEntity();
        if (M.active == nil or player == nil) then return player; end
        return setmetatable({ Status = 1 }, { __index = function(_, k) return player[k]; end });
    end
    return true, string.format('Test boss: %s (monster ID %d), engaged, name hidden. /zm testboss off to stop.', key, id);
end

function M.stop()
    if (M.active == nil) then return false; end
    GetEntity = real.GetEntity;
    GetPlayerEntity = real.GetPlayerEntity;
    M.active = nil;
    return true;
end

return M;
