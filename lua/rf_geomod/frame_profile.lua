-- Client-only. No disk writes, networking or sampling between captures.
local G=RFGeoMod
local command='rf_geomod_profile'
local function context()
    local row={focused=system.HasFocus(),fields=0,cuts=0,triangles=0,
        queue=#G.Static.queue,active=G.Static.active~=nil,
        rocks=#ents.FindByClass('rf_geomod_debris'),movable=#ents.FindByClass('rf_geomod_dynamic')}
    for wall in pairs(G.Static.states) do
        if IsValid(wall) and wall.FieldVolume then
            row.fields=row.fields+1
            row.cuts=row.cuts+#wall.Cuts
            for _,chunk in pairs(wall.FieldVolume.chunks) do
                row.triangles=row.triangles+#chunk.triangles
            end
        end
    end
    return row
end
concommand.Add(command,function()
    if G.FrameProbe then return end
    local result={map=game.GetMap(),width=ScrW(),height=ScrH(),seconds={},settings={}}
    for _,name in ipairs({'fps_max','fps_max_nofocus','mat_vsync','rf_geomod_shadows',
        'rf_geomod_rock_shadows','rf_geomod_cut_radius','rf_geomod_cl_cut_budget_ms'}) do
        local cv=GetConVar(name)
        if cv then result.settings[name]=cv:GetString() end
    end
    print('[GeoMod] Recording 15 seconds of client frame timings.')
    local previous,started
    local frames={}
    local function begin()
        G.FrameProbe={jobs=0,shadows=0,draw=0,receivers=0}
    end
    begin()
    hook.Add('PreRender',command,function()
        local now=SysTime()
        if not previous then previous=now started=now return end
        local probe=G.FrameProbe
        local interval=(now-previous)*1000
        previous=now
        frames[#frames+1]=interval
        probe.receivers=probe.receivers+G.Shadows.Stats.ms
        if interval>(probe.worst or 0) then probe.worst=interval end
        if now-started<1 then return end
        local row=context()
        table.sort(frames)
        row.frames=#frames
        row.fps=#frames/(now-started)
        row.p95_ms=frames[math.ceil(#frames*.95)]
        row.max_ms=probe.worst
        row.jobs_ms=probe.jobs/#frames
        row.draw_ms=probe.draw/#frames
        row.shadows_ms=(probe.shadows+probe.receivers)/#frames
        result.seconds[#result.seconds+1]=row
        if #result.seconds<15 then
            frames={} started=now begin()
            return
        end
        hook.Remove('PreRender',command)
        G.FrameProbe=nil
        file.Write('rf_geomod_profile.json',util.TableToJSON(result,true))
        print('[GeoMod] Client timings saved to garrysmod/data/rf_geomod_profile.json')
    end)
end)
