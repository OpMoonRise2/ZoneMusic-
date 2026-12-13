-- Read-only diagnostics for the Windower edition; no plugin-specific ABI guesses.
local Doctor={};
function Doctor.run(env)
    local report={version=env.version,when=os.date('%Y-%m-%d %H:%M:%S'),items={},failures=0,warnings=0};
    local function add(level,title,detail)
        report.items[#report.items+1]={level=level,title=title,detail=detail};
        if level=='fail'then report.failures=report.failures+1;elseif level=='warn'then report.warnings=report.warnings+1;end
    end
    add(env.helper_loaded and 'ok' or 'fail','Required ZMHelper companion',env.helper_loaded and 'Native module reports active in this process.' or ('Error: ' .. tostring(env.helper_error or 'unknown') .. '. Cover playback and native suppression remain disabled. After resolving the module error, type //lua reload zonemusic to start it again.'));
    local files=env.list_dir(env.sounds_path,'*.wav');
    local mp3=env.list_dir(env.sounds_path,'*.mp3');
    local count=#files+#mp3;
    add(count>0 and 'ok' or 'warn','Sound library',tostring(count)..' WAV/MP3 files in '..env.sounds_path);
    local host=require('zm_host');
    local zid=host.party:GetMemberZone(0);
    add(host.resident_ready(zid) and 'ok' or 'warn','Resident BGM ownership',host.resident_ready(zid) and 'Current-zone native slots are captured.' or 'Waiting for a current-zone packet or valid saved native IDs. Native music remains untouched.');
    for _,fix in ipairs(env.settings_repairs or {})do add('warn','Repaired saved setting',fix);end
    for source,entry in pairs(env.errors or {})do add('fail','Runtime error: '..source,tostring(entry.last or entry.first));end
    add('info','Client behavior unverified','Standalone tests do not establish injected hooks, renderer, audio or live packet compatibility.');
    add('info','External DAT overlays','Overlay configuration is not certified through the music API; no native file is modified by this addon.');
    return report;
end
function Doctor.format(report,env)
    local lines={'ZoneMusic Windower4 diagnostics','Version '..tostring(report.version),'Sounds: '..env.sounds_path,string.format('%d problems; %d warnings',report.failures,report.warnings)};
    for _,item in ipairs(report.items)do lines[#lines+1]=item.level..': '..item.title..' — '..tostring(item.detail or '');end
    return table.concat(lines,'\n')..'\n';
end
return Doctor;
