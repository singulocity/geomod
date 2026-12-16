-- Exposed polygon boundaries of convex brush unions and static GeoMod cuts.
RFGeoMod=RFGeoMod or {}
local EPS=0.001

local function clipPolygon(points,n,d,inside)
    local count=#points
    if count==0 then return {} end
    local allIn,allOut=true,true
    for i=1,count do
        local dist=n:Dot(points[i])-d
        if inside then
            if dist>EPS then allIn=false else allOut=false end
        else
            if dist<-EPS then allIn=false else allOut=false end
        end
    end
    if allIn then return points end
    if allOut then return {} end
    local out={}
    local a=points[1]
    local da=n:Dot(a)-d
    local first,firstD=a,da
    for i=1,count do
        local b,db
        if i<count then
            b=points[i+1]
            db=n:Dot(b)-d
        else
            b,db=first,firstD
        end
        if (inside and da<=EPS) or (not inside and da>=-EPS) then out[#out+1]=a end
        if (da < -EPS and db > EPS) or (da > EPS and db < -EPS) then
            out[#out+1]=a+(b-a)*(da/(da-db))
        end
        a,da=b,db
    end
    return out
end

local function area(points)
    local sum=Vector()
    for i=2,#points-1 do sum=sum+(points[i]-points[1]):Cross(points[i+1]-points[1]) end
    return sum:Length()*.5
end

-- Each result lies outside at least one plane. Discard the remaining polygon
-- inside all planes. An untouched polygon keeps its original vertex order.
local function subtract(points,planes,normal)
    local interior=points
    for _,plane in ipairs(planes) do
        if normal and plane.normal:Dot(normal)<-.999999 then
            local coplanar=true
            for _,point in ipairs(points) do
                if math.abs(plane.normal:Dot(point)-plane.d)>EPS then coplanar=false break end
            end
            if coplanar then return {points} end
        end
        interior=clipPolygon(interior,plane.normal,plane.d,true)
        if #interior<3 then return {points} end
    end
    if area(interior)<.00001 then return {points} end
    local fragments={}
    for _,plane in ipairs(planes) do
        local outside=false
        for _,point in ipairs(points) do
            if plane.normal:Dot(point)-plane.d>EPS then outside=true break end
        end
        if outside then
            fragments[#fragments+1]=clipPolygon(points,plane.normal,plane.d,false)
            points=clipPolygon(points,plane.normal,plane.d,true)
            if #points<3 then break end
        end
    end
    return fragments,interior
end

local function polygonBounds(points)
    local low,high=Vector(math.huge,math.huge,math.huge),Vector(-math.huge,-math.huge,-math.huge)
    for _,p in ipairs(points) do
        low.x=math.min(low.x,p.x) low.y=math.min(low.y,p.y) low.z=math.min(low.z,p.z)
        high.x=math.max(high.x,p.x) high.y=math.max(high.y,p.y) high.z=math.max(high.z,p.z)
    end
    return low,high
end

local function overlaps(low,high,other)
    return low.x<=other.high.x+EPS and high.x>=other.low.x-EPS
        and low.y<=other.high.y+EPS and high.y>=other.low.y-EPS
        and low.z<=other.high.z+EPS and high.z>=other.low.z-EPS
end

local function polygonOverlaps(points,other)
    local lx,ly,lz=math.huge,math.huge,math.huge
    local hx,hy,hz=-math.huge,-math.huge,-math.huge
    for i=1,#points do
        local p=points[i]
        local x,y,z=p.x,p.y,p.z
        if x<lx then lx=x end if x>hx then hx=x end
        if y<ly then ly=y end if y>hy then hy=y end
        if z<lz then lz=z end if z>hz then hz=z end
    end
    return lx<=other.high.x+EPS and hx>=other.low.x-EPS
        and ly<=other.high.y+EPS and hy>=other.low.y-EPS
        and lz<=other.high.z+EPS and hz>=other.low.z-EPS
end

local function subtractFrom(polygons,solid,checkpoint)
    local result={}
    for _,polygon in ipairs(polygons) do
        local fragments=polygonOverlaps(polygon,solid) and subtract(polygon,solid.planes) or {polygon}
        for _,fragment in ipairs(fragments) do result[#result+1]=fragment end
        checkpoint()
    end
    return result
end

local function cutter(op)
    local planes=RFGeoMod.CutterPlanes(op.radius,op.seed,op.normal,op.bore,op.ram)
    local extent=op.ram and RFGeoMod.RamCutExtent(op.ram) or op.radius*3
    -- Contact cuts have six axis-aligned planes at exactly one radius.
    -- Keep the larger construction quad for clipping the diagonal faces.
    local bound=not op.ram and not op.bore and op.seed==0 and op.radius or extent
    local bounds=Vector(bound,bound,bound)
    local cuts={planes=planes,faces={},center=op.center,low=op.center-bounds,high=op.center+bounds}
    for _,p in ipairs(planes) do p.d=p.d+p.normal:Dot(op.center) end
    for _,p in ipairs(planes) do
        local n=p.normal
        local axis=math.abs(n.z)>.9 and Vector(1,0,0) or Vector(0,0,1)
        local u=n:Cross(axis):GetNormalized()*extent
        local v=n:Cross(u)
        local center=op.center+n*(p.d-n:Dot(op.center))
        -- The cutter's exterior faces point into the removed volume when
        -- they become cavity faces in the surviving solid.
        local polygon={center-u-v,center-u+v,center+u+v,center+u-v}
        for _,plane in ipairs(planes) do
            if plane~=p then polygon=clipPolygon(polygon,plane.normal,plane.d,true) end
            if #polygon<3 then break end
        end
        if #polygon>=3 then cuts.faces[#cuts.faces+1]={points=polygon,plane=p} end
    end
    return cuts
end

local function ownerKey(volume,p)
    if not volume.spacing then return 'local' end
    local relative=p-volume.origin
    return volume:ChunkKey(
        math.max(0,math.floor(relative.x/(volume.chunkCells[1]*volume.spacing.x))),
        math.max(0,math.floor(relative.y/(volume.chunkCells[2]*volume.spacing.y))),
        math.max(0,math.floor(relative.z/(volume.chunkCells[3]*volume.spacing.z))))
end

local function expandBounds(bounds,low,high)
    if not bounds then
        return {low=Vector(low.x,low.y,low.z),high=Vector(high.x,high.y,high.z)}
    end
    local bl,bh=bounds.low,bounds.high
    if low.x<bl.x then bl.x=low.x end if low.y<bl.y then bl.y=low.y end if low.z<bl.z then bl.z=low.z end
    if high.x>bh.x then bh.x=high.x end if high.y>bh.y then bh.y=high.y end if high.z>bh.z then bh.z=high.z end
    return bounds
end

local function addShape(state,key,points,normal,face)
    local low,high=polygonBounds(points)
    local list=state.byKey[key]
    if not list then list={} state.byKey[key]=list
    elseif not state.dirty[key] then
        -- Copy on first append so a rejected cut can restore the old lists.
        local copy={}
        for i,shape in ipairs(list) do copy[i]=shape end
        list=copy state.byKey[key]=list
        local b=state.keyBounds[key]
        if b then state.keyBounds[key]=expandBounds(nil,b.low,b.high) end
    end
    list[#list+1]={key=key,points=points,normal=normal,face=face,low=low,high=high}
    state.keyBounds[key]=expandBounds(state.keyBounds[key],low,high)
    state.dirty[key]=true
end

local function signedVolume(points,origin)
    if #points<3 then return 0 end
    local volume=0
    local a=points[1]-origin
    for i=2,#points-1 do
        volume=volume+a:Dot((points[i]-origin):Cross(points[i+1]-origin))
    end
    return volume/6
end

local function cutBoundary(volume,state,cut,checkpoint,removedFaces)
    local removed=0
    local changed=0
    local moved={}
    for key,previous in pairs(state.byKey) do
        local kb=state.keyBounds[key]
        if kb and overlaps(kb.low,kb.high,cut) then
            local nextList,localAdded,nextBounds,modified={},{},nil,false
            for _,shape in ipairs(previous) do
                local fragments,interior
                if overlaps(shape.low,shape.high,cut) then
                    fragments,interior=subtract(shape.points,cut.planes,shape.normal)
                end
                if not fragments or fragments[1]==shape.points then
                    nextList[#nextList+1]=shape
                    nextBounds=expandBounds(nextBounds,shape.low,shape.high)
                else
                    modified=true
                    state.dirty[key]=true
                    changed=changed+1
                    if removedFaces then removedFaces[#removedFaces+1]={points=interior,normal=shape.normal} end
                    removed=removed+signedVolume(shape.points,cut.center)
                    for _,points in ipairs(fragments) do
                        removed=removed-signedVolume(points,cut.center)
                        local low,high=polygonBounds(points)
                        local owner=volume.sourceChunkList and ownerKey(volume,(low+high)*.5) or key
                        if owner==key then
                            localAdded[#localAdded+1]={key=key,points=points,normal=shape.normal,face=shape.face,low=low,high=high}
                            nextBounds=expandBounds(nextBounds,low,high)
                        else
                            moved[#moved+1]={key=owner,points=points,normal=shape.normal,face=shape.face}
                        end
                    end
                end
                checkpoint()
            end
            if modified then
                for i=1,#localAdded do nextList[#nextList+1]=localAdded[i] end
                state.byKey[key]=nextList
                state.keyBounds[key]=nextBounds
            end
        end
    end
    -- Reassign only after clipping, so moved fragments aren't cut twice.
    for _,fragment in ipairs(moved) do
        addShape(state,fragment.key,fragment.points,fragment.normal,fragment.face)
        checkpoint()
    end
    local overlappingCuts={}
    for _,earlier in ipairs(state.cuts) do
        if overlaps(cut.low,cut.high,earlier) then overlappingCuts[#overlappingCuts+1]=earlier end
    end
    for _,face in ipairs(cut.faces) do
        local low,high=polygonBounds(face.points)
        local pieces=volume.boundaryPieces or volume.pieces
        for i,piece in ipairs(pieces) do
            if overlaps(low,high,piece) then
                local polygon=face.points
                for _,plane in ipairs(piece.planes) do
                    -- The surviving side of a cavity face must be in this
                    -- brush. This also covers cuts along a shared brush plane.
                    if plane.normal:Dot(face.plane.normal)>.999999
                        and math.abs(plane.normal:Dot(face.points[1])-plane.d)<EPS then
                        polygon={}
                        break
                    end
                    polygon=clipPolygon(polygon,plane.normal,plane.d,true)
                    if #polygon<3 then break end
                end
                if #polygon>=3 then
                    local pl,ph=polygonBounds(polygon)
                    local fragments={polygon}
                    for j=1,i-1 do
                        if overlaps(pl,ph,pieces[j]) then
                            fragments=subtractFrom(fragments,pieces[j],checkpoint)
                            if #fragments==0 then break end
                        end
                    end
                    if #fragments>0 then
                        for _,earlier in ipairs(overlappingCuts) do
                            if overlaps(pl,ph,earlier) then
                                fragments=subtractFrom(fragments,earlier,checkpoint)
                                if #fragments==0 then break end
                            end
                        end
                    end
                    local normal=-face.plane.normal
                    for _,points in ipairs(fragments) do
                        removed=removed-signedVolume(points,cut.center)
                        changed=changed+1
                        if removedFaces then removedFaces[#removedFaces+1]={points=points,normal=face.plane.normal} end
                        local fl,fh=polygonBounds(points)
                        local key=ownerKey(volume,volume.sourceChunkList and (fl+fh)*.5 or piece.low)
                        addShape(state,key,points,normal)
                    end
                end
            end
            checkpoint()
        end
    end
    return removed,changed
end

local function boundaryState(volume,checkpoint)
    local state=volume.authoredBoundary
    if not state then
        state={byKey={},keyBounds={},cuts={},triangles={},dirty={}}
        volume.authoredBoundary=state
        for _,polygon in ipairs(volume.boundaryExterior or volume.exterior) do
            local low=polygonBounds(polygon.points)
            addShape(state,ownerKey(volume,low),polygon.points,polygon.normal,polygon.origin_face)
            if checkpoint then checkpoint() end
        end
    end
    return state
end

function RFGeoMod.NewLocalBoundary(pieces,checkpoint)
    return {pieces=pieces,exterior=RFGeoMod.ExposedFaces(pieces,checkpoint),queryCuts={},revision=0}
end

function RFGeoMod.CloneLocalBoundary(old)
    local state=old.authoredBoundary
    local byKey,keyBounds,cuts,queryCuts={},{},{},{}
    for key,list in pairs(state.byKey) do
        local copy={}
        for i=1,#list do copy[i]=list[i] end
        byKey[key]=copy
    end
    for key,kb in pairs(state.keyBounds) do
        keyBounds[key]={low=Vector(kb.low.x,kb.low.y,kb.low.z),high=Vector(kb.high.x,kb.high.y,kb.high.z)}
    end
    for i=1,#state.cuts do cuts[i]=state.cuts[i] end
    for i=1,#old.queryCuts do queryCuts[i]=old.queryCuts[i] end
    return {pieces=old.pieces,exterior=old.exterior,queryCuts=queryCuts,revision=old.revision,
        authoredBoundary={byKey=byKey,keyBounds=keyBounds,cuts=cuts,triangles={},dirty={}}}
end

function RFGeoMod.AuthoredPolygons(volume,checkpoint)
    local state=boundaryState(volume,checkpoint)
    if state.byKey['local'] then return state.byKey['local'] end
    local all={}
    for _,list in pairs(state.byKey) do
        for i=1,#list do all[#all+1]=list[i] end
    end
    return all
end

-- Rebase the surviving shell after an entire connected island leaves.
-- Keep original face references for lightmaps and add the removed convex
-- solids to the same continuous query used by weapon traces.
function RFGeoMod.DropAuthoredIsland(volume,remaining,detached,checkpoint)
    for _,piece in ipairs(detached) do
        local query={}
        for _,plane in ipairs(piece.planes) do
            local n=plane.normal
            query[#query+1]={n.x,n.y,n.z,plane.d,n}
        end
        volume.queryCuts[#volume.queryCuts+1]=query
    end
    local physical={}
    for _,piece in ipairs(remaining) do
        local faces={}
        for _,face in ipairs(piece.faces) do
            faces[#faces+1]={points=face.points,normal=face.normal,d=face.d,mat=face.mat,
                uv=face.uv,origin_face=face.origin_face or face}
        end
        physical[#physical+1]={faces=faces,planes=piece.planes,low=piece.low,high=piece.high}
    end
    volume.boundaryPieces=remaining
    volume.boundaryExterior=RFGeoMod.ExposedFaces(physical,checkpoint)
    volume.authoredBoundary=nil
    volume.revision=volume.revision+1
end

-- Accept a static cut from the same boundary that will paint and collide.
-- A replay applies the server's accepted history in its original order.
function RFGeoMod.CutAuthoredBoundary(volume,op,checkpoint,replay,removedFaces)
    checkpoint=checkpoint or function() end
    local state=boundaryState(volume,checkpoint)
    local savedByKey,savedKeyBounds,dirty={},{},state.dirty
    if not replay then
        for key,list in pairs(state.byKey) do savedByKey[key]=list end
        for key,kb in pairs(state.keyBounds) do savedKeyBounds[key]=kb end
    end
    state.dirty={}
    local cut=cutter(op)
    local removed,changed=cutBoundary(volume,state,cut,checkpoint,removedFaces)
    if not replay and removed<=EPS then
        state.byKey,state.keyBounds,state.dirty=savedByKey,savedKeyBounds,dirty
        return 0,0
    end
    for key in pairs(dirty) do state.dirty[key]=true end
    cut.faces=nil
    state.cuts[#state.cuts+1]=cut
    local query={lx=cut.low.x,ly=cut.low.y,lz=cut.low.z,hx=cut.high.x,hy=cut.high.y,hz=cut.high.z}
    for _,plane in ipairs(cut.planes) do
        local n=plane.normal
        query[#query+1]={n.x,n.y,n.z,plane.d,n}
    end
    volume.queryCuts[#volume.queryCuts+1]=query
    volume.revision=volume.revision+1
    return math.max(0,removed),changed
end

-- Reuse untouched polygons. Only retriangulate changed source and destination chunks.
function RFGeoMod.AuthoredBoundary(volume,checkpoint)
    checkpoint=checkpoint or function() end
    local state=boundaryState(volume,checkpoint)
    for key in pairs(state.dirty) do
        local triangles={}
        state.triangles[key]=triangles
        for _,shape in ipairs(state.byKey[key] or {}) do
            local points=shape.points
            local face=shape.face
            for i=2,#points-1 do
                local a,b,c=points[1],points[i],points[i+1]
                if (b-a):Cross(c-a):LengthSqr()>1e-10 then
                    triangles[#triangles+1]={a,b,c,normal=shape.normal,mat=face and face.mat or 1,face=face}
                end
            end
            checkpoint()
        end
    end
    state.dirty={}
    return state.triangles
end

function RFGeoMod.ExposedFaces(pieces,checkpoint)
    checkpoint=checkpoint or function() end
    local result,stats={},{input_faces=0,output_faces=0,buried_faces=0,input_area=0,output_area=0}
    local count=#pieces
    local neighbors={}
    for i=1,count do neighbors[i]={} end
    local order={}
    for i=1,count do order[i]=i end
    table.sort(order,function(a,b) return pieces[a].low.x<pieces[b].low.x end)
    for oi=1,count-1 do
        local i=order[oi]
        local a=pieces[i]
        local limit=a.high.x+EPS
        for oj=oi+1,count do
            local j=order[oj]
            local b=pieces[j]
            if b.low.x>limit then break end
            if a.low.y<=b.high.y+EPS and b.low.y<=a.high.y+EPS and
                a.low.z<=b.high.z+EPS and b.low.z<=a.high.z+EPS then
                neighbors[i][#neighbors[i]+1]=j
                neighbors[j][#neighbors[j]+1]=i
            end
        end
        checkpoint()
    end
    for i=1,count do if #neighbors[i]>1 then table.sort(neighbors[i]) end end
    for owner,piece in ipairs(pieces) do
        local nearby=neighbors[owner]
        for _,face in ipairs(piece.faces) do
            if not face.nodraw then
                stats.input_faces=stats.input_faces+1 stats.input_area=stats.input_area+area(face.points)
                local fragments={face.points}
                local low,high=Vector(math.huge,math.huge,math.huge),Vector(-math.huge,-math.huge,-math.huge)
                for _,p in ipairs(face.points) do
                    low.x=math.min(low.x,p.x) low.y=math.min(low.y,p.y) low.z=math.min(low.z,p.z)
                    high.x=math.max(high.x,p.x) high.y=math.max(high.y,p.y) high.z=math.max(high.z,p.z)
                end
                for _,other in ipairs(nearby) do
                    local neighbor=pieces[other]
                    if low.x<=neighbor.high.x+EPS and high.x>=neighbor.low.x-EPS and
                        low.y<=neighbor.high.y+EPS and high.y>=neighbor.low.y-EPS and
                        low.z<=neighbor.high.z+EPS and high.z>=neighbor.low.z-EPS then
                        local overlaps=true
                        for _,plane in ipairs(neighbor.planes) do
                            local minimum,maximum=math.huge,-math.huge
                            for _,p in ipairs(face.points) do
                                local distance=plane.normal:Dot(p)-plane.d
                                minimum=math.min(minimum,distance) maximum=math.max(maximum,distance)
                            end
                            -- Preserve same-facing exterior boundaries once, using
                            -- piece order to resolve overlapping source brushes.
                            -- Opposite-facing coplanar seams are always buried.
                            if minimum>EPS or (math.abs(minimum)<=EPS and math.abs(maximum)<=EPS and
                                plane.normal:Dot(face.normal)>0 and other>owner) then overlaps=false break end
                        end
                        if overlaps then
                            local nextFragments={}
                            for _,polygon in ipairs(fragments) do
                                local remaining=polygon
                                for _,plane in ipairs(neighbor.planes) do
                                    if #remaining<3 then break end
                                    local minimum,maximum=math.huge,-math.huge
                                    for _,p in ipairs(remaining) do
                                        local distance=plane.normal:Dot(p)-plane.d
                                        minimum=math.min(minimum,distance) maximum=math.max(maximum,distance)
                                    end
                                    if minimum>EPS then nextFragments[#nextFragments+1]=remaining remaining={} break end
                                    if maximum>EPS then
                                        local outside=clipPolygon(remaining,plane.normal,plane.d,false)
                                        if #outside>=3 and area(outside)>0.00001 then nextFragments[#nextFragments+1]=outside end
                                        remaining=clipPolygon(remaining,plane.normal,plane.d,true)
                                    end
                                end
                                -- The remainder is covered by the neighboring solid.
                            end
                            fragments=nextFragments
                            checkpoint()
                            if #fragments==0 then break end
                        end
                    end
                end
                if #fragments==0 then stats.buried_faces=stats.buried_faces+1 end
                for _,polygon in ipairs(fragments) do
                    if #polygon>=3 and area(polygon)>0.00001 then
                        result[#result+1]={points=polygon,normal=face.normal,d=face.d,mat=face.mat,uv=face.uv,origin_face=face.origin_face or face}
                        stats.output_area=stats.output_area+area(polygon)
                    end
                end
                checkpoint()
            end
        end
    end
    stats.output_faces=#result
    return result,stats
end
