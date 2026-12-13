-- Coordinates are in Windower UI space. Each addon owns its own button state.
-- Preserve prior consumption without forwarding the same click to a second UI.
return function(held, kind, over, blocked)
    local prior = blocked == true or (type(blocked) == 'number' and blocked ~= 0);
    local button = kind >= 1 and kind <= 9 and math.ceil(kind / 3) or nil;
    local owned = next(held) ~= nil;
    local release = button and kind % 3 == 2;
    local consume = over or owned;
    if release then
        held[button] = nil;
    elseif button and consume and not prior then
        held[button] = true;
    end
    return consume, prior;
end;