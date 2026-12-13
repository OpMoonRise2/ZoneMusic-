-- Shared voice hold transport. Win32 monotonic milliseconds, process creation
-- identity and one file per producer prevent wall-clock and writer collisions.
local M = {};
local MAX_HOLD = 3600;
local function finite(v) return type(v) == 'number' and v == v and v > -math.huge and v < math.huge; end
local function read(path)
    local ok, value = pcall(function()
        local f = io.open(path, 'r'); if not f then return nil; end
        local value = f:read(512); f:close(); return value;
    end);
    if ok then return value; end
end
local function write(path, value)
    local ok, result = pcall(function()
        local f = io.open(path, 'w'); if not f then return false; end
        local wrote = f:write(value); local closed = f:close(); return wrote ~= nil and closed ~= nil;
    end);
    return ok and result == true;
end
local function native()
    local ffi = require('ffi');
    -- Resolve private typed pointers so declarations from other addons cannot
    -- change calling convention/signatures in this Lua state (Win32 stdcall).
    pcall(ffi.cdef, 'void* __stdcall GetModuleHandleA(const char* name);');
    pcall(ffi.cdef, 'void* __stdcall GetProcAddress(void* module, const char* name);');
    local kernel = ffi.load('kernel32');
    local handle = kernel.GetModuleHandleA('kernel32.dll');
    local function proc(name, kind)
        local address = kernel.GetProcAddress(handle, name);
        assert(address ~= nil, name .. ' unavailable'); return ffi.cast(kind, address);
    end
    local tick = proc('GetTickCount64', 'uint64_t (__stdcall *)(void)');
    local pid = proc('GetCurrentProcessId', 'unsigned long (__stdcall *)(void)');
    local current = proc('GetCurrentProcess', 'void* (__stdcall *)(void)');
    local times = proc('GetProcessTimes', 'int (__stdcall *)(void*, void*, void*, void*, void*)');
    local created, exited, kt, ut = ffi.new('uint32_t[2]'), ffi.new('uint32_t[2]'), ffi.new('uint32_t[2]'), ffi.new('uint32_t[2]');
    assert(times(current(), created, exited, kt, ut) ~= 0, 'process identity unavailable');
    return { now=function() return tonumber(tick()); end, wall=os.time,
        pid=tonumber(pid()), session=string.format('%.0f-%.0f', tonumber(created[1]), tonumber(created[0])), read=read, write=write };
end
function M.new(root, producer, env)
    assert(producer == 'scvoice' or producer == 'beastvoice' or producer == 'zonemusic');
    if not env then local ok, value = pcall(native); if ok then env = value; end end
    local native_available = env ~= nil;
    if not env then env = { now=function() return os.clock()*1000; end, wall=os.time, pid=-1, session='unavailable', read=read, write=write }; end
    local state = { deadline=0, published=0, legacy_deadline=0, legacy_seen=nil };
    local base = root .. 'addons\\';
    local legacy = base .. 'voice_duck_signal.txt';
    local function path(name) return base .. 'voice_duck_v2_' .. name .. '_' .. string.format('%.0f', env.pid) .. '.txt'; end
    local function record(value, now)
        if type(value) ~= 'string' then return nil; end
        local pid, session, issued, deadline = value:match('^VD2 (%d+) ([%d%-]+) (%d+) (%d+)%s*$');
        pid, issued, deadline = tonumber(pid), tonumber(issued), tonumber(deadline);
        if pid ~= env.pid or session ~= env.session or not finite(issued) or not finite(deadline)
           or issued > now or deadline <= now or deadline < issued or deadline-issued > MAX_HOLD*1000 then return nil; end
        return deadline;
    end
    function state.publish(duration)
        if not finite(duration) or duration <= 0 or duration > MAX_HOLD then return false; end
        if not native_available then
            -- Older consumers still work if the native clock is unavailable.
            return write(legacy, string.format('%d,%.3f', os.time(), duration));
        end
        local now = env.now(); if not finite(now) then return false; end
        local previous = record(env.read(path(producer)), now) or 0;
        state.published = math.max(state.published, previous, math.ceil(now + duration*1000));
        local payload = string.format('VD2 %.0f %s %.0f %.0f', env.pid, env.session, now, state.published);
        local success = env.write(path(producer), payload);
        -- Old readers accept trailing whitespace in tonumber(duration). This
        -- fixed whitespace signature marks modern mirrors so a new reader never
        -- consumes an unscoped mirror from another process as a legacy event.
        local maximum = state.published;
        for _, name in ipairs({ 'scvoice', 'beastvoice' }) do
            maximum = math.max(maximum, record(env.read(path(name)), now) or 0);
        end
        local mirror = string.format('%d,%.3f\n\t \t\n', env.wall(), (maximum-now)/1000);
        env.write(legacy, mirror);
        return success;
    end
    function state.remaining(default_duration)
        local now = env.now(); if not finite(now) then return 0; end
        for _, name in ipairs({ 'scvoice', 'beastvoice' }) do
            state.deadline = math.max(state.deadline, record(env.read(path(name)), now) or 0);
        end
        local content = env.read(legacy);
        -- Modern mirrors are consumed through their process-scoped VD2 records.
        if type(content) == 'string' and not content:match('\n\t \t\n$') and content ~= state.legacy_seen then
            state.legacy_seen = content;
            if type(content) == 'string' then
                local stamp, duration = content:match('^%s*(%d+)%s*,%s*([%d%.]+)%s*$');
                if not stamp then stamp = content:match('^%s*(%d+)%s*$'); end
                stamp = tonumber(stamp); duration = tonumber(duration) or default_duration or 2.5;
                if finite(stamp) and finite(duration) and duration > 0 and duration <= MAX_HOLD then
                    local age = env.wall()-stamp;
                    if age >= 0 and age < duration then state.legacy_deadline = math.max(state.legacy_deadline, now+(duration-age)*1000); end
                end
            end
        end
        return math.max(0, math.max(state.deadline, state.legacy_deadline)-now)/1000;
    end
    return state;
end
return M;
