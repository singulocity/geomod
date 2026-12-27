-- One entry point for weapons that damage destructible walls. Engine damage
-- reaches it through OnTakeDamage; addons with their own damage system can call
-- RFGeoMod.HitWall directly.
local G=RFGeoMod
local R=G.Static
local heavyDamage=CreateConVar('rf_geomod_heavy_hit_damage','300',FCVAR_ARCHIVE,
    'Damage a single non-explosive hit needs to cut a destructible wall. 0 turns these cuts off.',0,100000)

-- Sizes are chosen by eye. Volume grows with damage, so radius grows with its
-- cube root: 14 units at 300 damage, 21 at 1000 and 45 at 10000.
local BASE_DAMAGE,BASE_RADIUS,MAX_RADIUS=300,14,64
local HIT_INTERVAL=.06
-- Collisions have their own rule (physics_impacts.lua); the rest never comes
-- from something striking the wall at a point.
local NOT_A_HIT=bit.bor(DMG_CRUSH,DMG_VEHICLE,DMG_FALL,DMG_BURN,DMG_SLOWBURN,DMG_DROWN,DMG_POISON,
    DMG_NERVEGAS,DMG_RADIATION,DMG_PARALYZE,DMG_ACID,DMG_PHYSGUN)

local function blast(wall,hit)
    local radius=hit.radius or (hit.damage or 0)>=10 and G.BlastRadius(hit.damage)
    if not radius then return false end
    if wall:GetClass()=='rf_geomod_field' then
        return R.Blast(hit.position,hit.direction and -hit.direction or vector_up,radius,hit.inflictor,true,nil,wall)
    end
    return wall:QueueCarve(wall:WorldToLocal(hit.position),nil,radius,nil,hit.done,hit.travel,nil,nil,nil,true)
end

local function heavy(wall,hit)
    local minimum=heavyDamage:GetFloat()
    if minimum<=0 or (hit.damage or 0)<minimum or not hit.direction then return false end
    if CurTime()<(wall.GeoModNextHeavyHit or 0) then return true end
    local radius=math.min(BASE_RADIUS*(hit.damage/BASE_DAMAGE)^(1/3),MAX_RADIUS)*G.HardnessCraterScale(wall.Hardness)
    -- Set the cut into the wall, so strong hits open the far side as well.
    if G.CutContact(wall,hit.position+hit.direction*radius*.4,-hit.direction,radius,nil,{rockDirection=hit.direction}) then
        wall.GeoModNextHeavyHit=CurTime()+HIT_INTERVAL
    end
    return true
end

-- hit.position   world position of the strike, or the center of an explosion
-- hit.direction  travel direction; required unless hit.blast
-- hit.damage     strength on the scale of ordinary Source damage
-- hit.blast      true for explosions
-- Optional for explosions: hit.radius (crater size instead of damage) and
-- hit.inflictor. Returns true when the hit was strong enough to cut.
function G.HitWall(ent,hit)
    local wall=G.WallFor(ent)
    if not IsValid(wall) or not isvector(hit.position) then return false end
    return (hit.blast and blast or heavy)(wall,hit) and true or false
end

-- Cuts every wall near an explosion the walls were not told about.
function G.BlastWalls(position,radius)
    if next(R.groups) then R.Blast(position,vector_up,radius,nil,true) end
    for _,wall in ipairs(ents.FindByClass('rf_geomod_dynamic')) do
        if wall.Pieces and position:DistToSqr(wall:NearestPoint(position))<=radius^2 then
            local point=wall:WorldToLocal(position)
            local surface=G.ClosestSurface(wall.Pieces,point)
            if surface and surface:DistToSqr(point)<=radius^2 then
                G.HitWall(wall,{blast=true,position=position,radius=radius})
            end
        end
    end
end

-- Passes through walls without marking them, despite its 587 damage.
local PASSES_THROUGH={weapon_rf_rail_driver=true}

-- Non-explosive engine damage.
function G.HitWallFromDamage(wall,info)
    if bit.band(info:GetDamageType(),NOT_A_HIT)~=0 then return false end
    local position,direction,source=info:GetDamagePosition(),info:GetDamageForce(),info:GetInflictor()
    if position:IsZero() or IsValid(source) and PASSES_THROUGH[source:GetClass()] then return false end
    if direction:IsZero() then
        if not IsValid(source) then source=info:GetAttacker() end
        if not IsValid(source) then return false end
        direction=position-source:WorldSpaceCenter()
    end
    return G.HitWall(wall,{position=position,direction=direction:GetNormalized(),damage=info:GetDamage()})
end
