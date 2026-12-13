-- Explicit LuaCore-native services; Windower4 does not provide LuaJIT FFI.
local path = windower.addon_path:gsub('\\', '/');
package.cpath = path .. 'libs/?.dll;' .. package.cpath;
local native = require('edition_native');
assert(native.api_version == 1, 'Unsupported edition_native API');
local M = { native=native };
function M.buffer() return {value=''}; end
function M.text(buffer) return buffer.value; end
function M.send(command, buffer)
    local code, result = native.mci(command);
    if buffer then buffer.value = result or ''; end
    return code;
end
function M.error_string(code) return native.mci_error(code); end
return M;
