-- Addon-local boss simulation. No packets or client memory are changed.
local host=require('zm_host');
local Test={active=nil};
local real_entity,real_player;
function Test.stop()
    if not Test.active then return false;end
    host.entity,host.player=real_entity,real_player;Test.active=nil;return true;
end
function Test.start(ids,query)
    local id=tonumber(query);local name=id and ids[id];
    if not id then
        for candidate,key in pairs(ids)do
            if key:lower()==tostring(query or ''):lower() and (not id or candidate<id)then id,name=candidate,key;end
        end
    end
    if not id or not name then return false,'No matching boss name or ID.';end
    Test.stop();real_entity,real_player=host.entity,host.player;
    local index;
    for i=1023,512,-1 do if not real_entity(i)then index=i;break;end;end
    if not index then return false,'No free addon-view entity slot; simulation not started.';end
    Test.active={id=id,index=index,name=name};
    host.entity=function(i)
        if Test.active and i==index then return {ServerId=id,Name='ID-only test boss',Status=1,HPPercent=100,Index=index};end
        return real_entity(i);
    end;
    host.player=function()
        local player=real_player();if not player then return nil;end
        return setmetatable({Status=1},{__index=player});
    end;
    return true,'Addon-local boss simulation: '..name..' ('..id..').';
end
return Test;
