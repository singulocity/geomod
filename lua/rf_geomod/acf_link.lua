-- ACF-3 link (RF-176). ACF has its own damage system and sends no engine damage
-- to props, so its hits are passed on to the shared wall damage functions here.
local G=RFGeoMod

-- Steel a shell can displace, in cubic cm, measures its strength. With this
-- scale, solid shells of about 30 mm and up count as heavy hits.
local DAMAGE_PER_CM3=10
-- 1 kg of filler makes the crater of 100 blast damage. Smaller charges than
-- about 30 g leave no hole, larger ones stop growing at the maximum.
local MIN_BLAST,MAX_BLAST=16,100

-- ACF calls ENT:ACF_OnDamage in place of its own prop damage.
function G.ACFDamage(ent,result,info)
    -- Explosions are handled below. Their fragments come in bulk.
    if info:GetType()==DMG_BLAST or result:GetCount()>1 then return result:GetBlank() end
    local position=info:GetHitPos()
    local cut=G.HitWall(ent,{position=position,direction=(position-info:GetOrigin()):GetNormalized(),
        damage=result:GetArea()*result:GetPenetration()*.1*DAMAGE_PER_CM3})
    -- A shell that breaks the wall flies on; anything weaker stops here.
    return cut and result:Compute() or result:GetBlank()
end

-- ACF's explosions cannot see map walls and have no hook of their own.
hook.Add('InitPostEntity','rf_geomod_acf',function()
    local damage=ACF and ACF.Damage
    local explode=damage and damage.createExplosion
    if not explode then return end
    function damage.createExplosion(position,filler,...)
        local radius=isnumber(filler) and filler>0 and math.min(G.BlastRadius(100)*filler^(1/3),MAX_BLAST) or 0
        if radius>=MIN_BLAST then G.BlastWalls(position,radius) end
        return explode(position,filler,...)
    end
end)
