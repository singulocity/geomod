TOOL.Category = "GeoMod"
TOOL.Name = "#tool.rf_geomod_cut.name"
TOOL.Information = {{name = "left"}}
TOOL.ClientConVar = {radius = "48"}

local function target(trace)
    if not trace.Hit or trace.HitSky or trace.StartSolid then return end
    return RFGeoMod.ContactWall(trace.Entity)
end

local DENY_MESSAGES = {
    complexity_limit = "Cut denied: wall would be too complex.",
    collision_limit = "Cut denied: wall would be too complex.",
    cut_history_limit = "Cut denied: wall cut limit reached.",
    physics_rebuild_failed = "Cut denied: wall physics could not rebuild this cut.",
}

function TOOL:LeftClick(trace)
    local wall = target(trace)
    if not IsValid(wall) then return false end
    if CLIENT then return true end
    local ply = self:GetOwner()
    local now = CurTime()
    if now < (ply.GeoModNextToolCut or 0) then return false end
    local function onCutResult(accepted, reason)
        if accepted or not IsValid(ply) then return end
        local message = DENY_MESSAGES[reason]
        if not message then return end
        local current = CurTime()
        if current < (ply.GeoModNextDenyNotify or 0) then return end
        ply.GeoModNextDenyNotify = current + 0.35
        RFGeoMod.NotifyError(ply, message)
    end
    local radius = self:GetClientNumber("radius", 48)
    local ok
    if wall:GetClass() == "rf_geomod_dynamic" then
        ok = wall:CutContact(trace.HitPos, trace.HitNormal, radius, nil, nil, onCutResult)
    else
        ok = RFGeoMod.CutContact(wall, trace.HitPos, trace.HitNormal, radius)
    end
    if not ok then return false end
    ply.GeoModNextToolCut = now + .15
    return true
end

if SERVER then return end

language.Add("tool.rf_geomod_cut.name", "GeoMod Cut")
language.Add("tool.rf_geomod_cut.desc", "Carve a crater into a GeoMod wall")
language.Add("tool.rf_geomod_cut.left", "Cut the highlighted volume")

local previewEdges
local previewColor = Color(90, 225, 255)
local function buildPreviewEdges()
    local edges, seen = {}, {}
    local function key(p)
        return math.Round(p.x * 1000) .. ':' .. math.Round(p.y * 1000) .. ':' .. math.Round(p.z * 1000)
    end
    for _, face in ipairs(RFGeoMod.ContactCutPreview()) do
        local pts = face.points
        local n = #pts
        for i = 1, n do
            local a, b = pts[i], pts[i % n + 1]
            local ka, kb = key(a), key(b)
            local ek = ka < kb and (ka .. '|' .. kb) or (kb .. '|' .. ka)
            if not seen[ek] then
                seen[ek] = true
                edges[#edges + 1] = {a, b}
            end
        end
    end
    return edges
end
hook.Add("PostDrawTranslucentRenderables", "rf_geomod_cut_ghost", function(depth, sky)
    if depth or sky then return end
    local ply = LocalPlayer()
    local weapon = IsValid(ply) and ply:GetActiveWeapon()
    if not IsValid(weapon) or weapon:GetClass() ~= "gmod_tool" or weapon:GetMode() ~= "rf_geomod_cut" then return end
    local trace = ply:GetEyeTrace()
    local wall = target(trace)
    if not IsValid(wall) then return end

    local dynamic = wall:GetClass() == "rf_geomod_dynamic"
    local point = dynamic and wall:WorldToLocal(trace.HitPos) or trace.HitPos
    local cut = RFGeoMod.ContactCut(point, GetConVar("rf_geomod_cut_radius"):GetFloat())
    local center, radius = cut.center, cut.radius
    previewEdges = previewEdges or buildPreviewEdges()
    for i = 1, #previewEdges do
        local edge = previewEdges[i]
        local a = center + edge[1] * radius
        local b = center + edge[2] * radius
        if dynamic then
            a = wall:LocalToWorld(a)
            b = wall:LocalToWorld(b)
        end
        render.DrawLine(a, b, previewColor, false)
    end
end)

function TOOL.BuildCPanel(panel)
    panel:NumSlider("Cut radius", "rf_geomod_cut_radius", 6, 150, 0)
    panel:ControlHelp("The wireframe shows the cut volume, including the part inside the wall.")
end
