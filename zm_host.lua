-- Explicit Windower4 boundary. No client memory addresses or Ashita globals.
local Host = {};
local config = require('config');
local packets = require('packets');
local resources = require('resources');
local unpack = unpack;
local function trailing(path) return path:gsub('/', '\\'):gsub('\\+$', '') .. '\\'; end
Host.root = trailing(windower.windower_path);
Host.addon_path = trailing(windower.addon_path);
Host.helper_ready = false;
Host.helper_error = 'ZMHelper has not started.';
Host.handlers = {};
Host.event_ids = {};
Host.callbacks = {};
Host.window = nil;

-- Diagnostics must not disappear when a fresh install has no logs folder.
Host.diagnostic_errors = {};
function Host.write_diagnostic(name, text, mode)
    local directory = Host.root .. 'logs/';
    local ok, err = pcall(function()
        if not windower.dir_exists(directory) then windower.create_dir(directory); end
        local file, reason = io.open(directory .. name, mode or 'a');
        if not file then error(reason, 0); end
        local written, why = file:write(text);
        file:close();
        if not written then error(why, 0); end
    end);
    if not ok and not Host.diagnostic_errors[name] then
        Host.diagnostic_errors[name] = true;
        Host.print('Cannot write ' .. directory .. name .. ': ' .. tostring(err));
    end
    return ok;
end
function Host.report_helper()
    if Host.helper_ready then return; end
    local message = 'Required ZMHelper: ' .. tostring(Host.helper_error);
    Host.print(message);
    Host.write_diagnostic('zonemusic_helper.log', os.date('[%Y-%m-%d %H:%M:%S] ') .. message .. '\n');
end
function Host.start_helper()
    package.cpath = windower.addon_path:gsub('\\', '/'):gsub('/+$', '') .. '/libs/?.dll;' .. package.cpath;
    local ok, result = pcall(require, 'zmhelper');
    if not ok then Host.helper_error = tostring(result); Host.helper_ready = false; Host.report_helper(); return false; end
    Host.helper = result;
    local started, active, err = pcall(result.start);
    if not started or active ~= true then
        Host.helper_error = tostring(started and err or active); Host.helper_ready = false; Host.report_helper(); return false;
    end
    local ready = Host.check_helper(); if not ready then Host.report_helper(); end; return ready;
end
function Host.check_helper()
    if not Host.helper then return false; end
    local ok, status = pcall(Host.helper.status);
    local valid=ok and type(status)=='table' and status.api_version==1;
    local invalid = not ok and tostring(status) or ('Required ZMHelper API/version invalid: ' .. tostring(type(status)=='table' and status.api_version or type(status)));
    local limits={counter={0,2147483647},music_id={-2,999999},tick_ms={0,4294967295},pid={1,4294967295},
        creation_high={0,4294967295},creation_low={0,4294967295}};
    if valid and status.active==true then
        for key,range in pairs(limits)do
            local n=status[key];if type(n)~='number' or n~=n or n<range[1] or n>range[2] or n~=math.floor(n)then valid=false;invalid='Invalid ZMHelper observation ' .. key .. ': ' .. tostring(n);break;end
        end
    end
    Host.observation=valid and status or nil;
    Host.helper_ready = valid and status.active == true;
    Host.helper_error = Host.helper_ready and '' or (valid and tostring(status.error or 'ZMHelper inactive') or invalid);
    return Host.helper_ready;
end
function Host.stop_helper()
    Host.helper_ready = false;
    if Host.helper then
        local ok, stopped, err = pcall(Host.helper.stop);
        if not ok or stopped ~= true then Host.helper_error = tostring(ok and err or stopped); return false; end
    end
    return true;
end

Host.preferences = {};
function Host.preferences.load(defaults)
    Host.settings = config.load(defaults);
    return Host.settings;
end
function Host.preferences.register(_, _, fn)
    config.register(Host.settings, function(value) fn(value); end);
end
function Host.preferences.save() return config.save(Host.settings); end
function Host.resident_ready(zone)
    if type(zone)~='number' or zone<=0 or not Host.settings then return false;end
    local zones=Host.settings.zone_bgm;
    local slots=type(zones)=='table' and zones[tostring(zone)];
    if type(slots)~='table' then return false;end
    for _,name in ipairs({'day','night','solo','party','mount'})do
        local id=slots[name];
        if type(id)~='number' or id~=id or id<0 or id>65535 or id~=math.floor(id)then return false;end
    end
    return true;
end

function Host.zone_name(zid, language)
    local zone = resources.zones[zid];
    if not zone then return nil; end
    if language == 1 then return zone.japanese or zone.ja; end
    if language == 2 then return zone.english or zone.en; end
    return zone.name or zone.english or zone.en;
end
function Host.logged_in() return windower.ffxi.get_player() ~= nil and 1 or 0; end
local function entity(mob, player)
    if not mob then return nil; end
    -- Both are documented Windower status fields. The original engine's local
    -- animation byte is not exposed; it was diagnostic only, so leave it nil.
    return { Name=mob.name, ServerId=mob.id, Status=mob.status,
        StatusServer=player and player.status or mob.status,
        HPPercent=mob.hpp, Index=mob.index };
end
function Host.player()
    local player = windower.ffxi.get_player();
    if not player then return nil; end
    return entity(windower.ffxi.get_mob_by_index(player.index), player);
end
function Host.entity(index) return entity(windower.ffxi.get_mob_by_index(index)); end
Host.party = {};
local function member(index)
    local party = windower.ffxi.get_party();
    if not party then return nil; end
    return party['p' .. tostring(index)];
end
function Host.party:GetMemberZone(index)
    local entry = member(index);
    if entry then return entry.zone; end
    if index == 0 then return (windower.ffxi.get_info() or {}).zone; end
    return 0;
end
function Host.party:GetMemberServerId(index)
    local entry = member(index);
    if entry and entry.mob then return entry.mob.id; end
    if index == 0 then local player=windower.ffxi.get_player(); return player and player.id or 0; end
    return 0;
end
function Host.party:GetMemberHPPercent(index)
    local entry = member(index);
    if entry then return entry.hpp or (entry.mob and entry.mob.hpp) or 0; end
    if index == 0 then local player=windower.ffxi.get_player(); return player and player.vitals and player.vitals.hpp or 0; end
    return 0;
end

function Host.read_uint(format, data, position)
    local size = format == 'H' and 2 or format == 'I' and 4 or 1;
    assert(type(data) == 'string' and position >= 1 and #data >= position + size - 1, 'truncated packet');
    local value = 0;
    for i=size-1,0,-1 do value=value*256+data:byte(position+i); end
    return value;
end
function Host.write_u16(event, offset, value)
    local data = event.data_modified;
    if type(data) ~= 'string' or #data < offset + 2 then return false; end
    event.data_modified = data:sub(1,offset) .. string.char(value%256, math.floor(value/256)%256) .. data:sub(offset+3);
    return true;
end
function Host.inject_music(slot, song)
    -- Restore calls remain allowed after helper loss; silence never is.
    if not Host.helper_ready and not Host.restoring then return false; end
    packets.inject(packets.new('incoming', 0x05F, { ['BGM Type']=slot, ['Song ID']=song }));
    return true;
end
function Host.print(value) windower.add_to_chat(207, tostring(value)); end
local message_mt = { __tostring=function(value) return value.value; end };
function message_mt:append(value) self.value=self.value..tostring(value); return self; end
message_mt.__index=message_mt;
Host.chat=setmetatable({}, {__index=function(_, kind)
    return function(value) return setmetatable({value=kind=='header' and ('['..tostring(value)..'] ') or tostring(value)},message_mt); end;
end});

function Host.register(kind, name, fn)
    Host.callbacks[name] = fn;
    if kind == 'prerender' then
        Host.event_ids[#Host.event_ids+1]=windower.register_event('prerender', fn);
    elseif kind == 'text' then
        Host.event_ids[#Host.event_ids+1]=windower.register_event('incoming text', function(original, modified, mode, modified_mode, blocked)
            if not blocked then fn({message=modified or original, mode=modified_mode or mode}); end
        end);
    elseif kind == 'packet' then
        Host.event_ids[#Host.event_ids+1]=windower.register_event('incoming chunk', function(id, original, modified, injected, blocked)
            if blocked then return; end
            -- Source handlers only read bounded layouts below. Validate before
            -- calling them, so truncated packets cannot leave partial ownership.
            local data=modified or original;
            if type(data)~='string' then return; end
            if (id==0x00A and #data<0x81) or (id==0x05F and #data<8) or (id==0x052 and #data<8) then return; end
            local event={id=id,data=data,data_modified=data,injected=injected,blocked=false};
            fn(event);
            if event.blocked then return true; end
            if event.data_modified~=data then return event.data_modified; end
        end);
    elseif kind == 'command' then
        Host.event_ids[#Host.event_ids+1]=windower.register_event('addon command', function(...)
            fn({args={'/zm',...},blocked=false});
        end);
    elseif kind == 'unload' then
        Host.event_ids[#Host.event_ids+1]=windower.register_event('unload', function()
            local ok,err=pcall(fn);
            if Host.window then pcall(Host.window.destroy,Host.window); end
            Host.stop_helper();
            if not ok then Host.print('ZoneMusic cleanup error: '..tostring(err));end
        end);
    end
end
return Host;
