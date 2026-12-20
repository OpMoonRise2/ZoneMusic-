local s=io.open('zonemusic.lua'):read('*a')
assert(loadfile('zonemusic.lua'))
local code=s:match('(function jukebox.background_audio.-local function apply_volumes%(%)%s*.-\nend)')
jukebox={alias='j',active=true}
music_config={volume=500,background_fade_ms=0,background_percent=25}
local time,fg,bg=0,true,'0'
os.clock=function()return time end
vana={config={game=function()return bg end},system={focused=function()return fg end}}
zone_alias,battle_alias='z','b'
zone_current_vol,battle_current_vol,duck_current_vol=400,800,0.5
zone_is_playing,battle_is_playing,idle_replay=true,true,{}
local vol,paused={},{}
winmm={mciSendStringA=function(cmd)
 local op,a=cmd:match('^(%a+) (%S+)')
 if op=='setaudio' then vol[a]=tonumber(cmd:match('%d+$'))
 elseif op=='pause' then assert(not paused[a]);paused[a]=true
 elseif op=='resume' then assert(paused[a]);paused[a]=nil
 else paused[a]=nil end
 return 0
end}
winmm.send=winmm.mciSendStringA
local apply=assert((loadstring or load)(code..'\nreturn apply_volumes'))()
local function check(mode,focus,g)
 music_config.background_mode,fg=mode,focus
 jukebox.focus_time=nil
 jukebox.update_focus()
 apply()
 assert(vol.z==math.floor(200*g) and vol.b==math.floor(400*g) and vol.j==math.floor(250*g),mode)
end
check(0,true,1);check(0,false,0);bg='1';check(0,false,1)
check(1,false,1);check(2,false,0);check(4,false,.25)
check(3,false,0);check(3,false,0)
assert(paused.z and paused.b and paused.j)
jukebox.transport('close b');jukebox.transport('play b repeat');assert(paused.b)
jukebox.transport('pause j');jukebox.paused=true
check(3,true,1);assert(paused.j and not paused.z and not paused.b)
music_config.background_fade_ms=1000
check(3,false,1);time=.5;check(3,false,.5);assert(not paused.z)
time=1;check(3,false,0);assert(paused.z)
check(3,true,0);assert(not paused.z and paused.j)
time=1.5;check(3,true,.5);check(2,false,.5);time=2;check(2,false,.25)
time=2.5;check(2,false,0)
print('PASS modes, volumes, pause ownership, replacement, fades and reversal')
