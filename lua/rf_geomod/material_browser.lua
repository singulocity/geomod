local GAP, TILE_WIDTH, TILE_HEIGHT = 8, 142, 132
local BACKGROUND = Color(28, 32, 38)
local TILE = Color(39, 45, 53)
local HOVER = Color(52, 61, 72)
local SELECTED = Color(63, 97, 112)
local BORDER = Color(126, 204, 223)
local TEXT = Color(233, 237, 241)
local MUTED = Color(174, 187, 198)
local DEFAULT_SOURCE = "game:hl2"
local active
-- RF-170: one catalog per content source (a mounted game, an addon, the map),
-- scanned only once that source is opened, so players can see where a
-- material comes from and pick ones other players also have.
local catalogs = {}

-- Walk root/ (a materials folder) under one search path, yielding whenever the
-- deadline passed to resume() has elapsed. Paths are relative to root.
local function scanMaterials(root, pathId, validPath, catalog)
    local folders, knownFolders = {{find = root, relative = ""}}, {[""] = true}
    local known = {}
    local folderIndex = 1
    local deadline = coroutine.yield()
    local function checkpoint()
        if SysTime() >= deadline then deadline = coroutine.yield() end
    end
    while folderIndex <= #folders do
        local folder = folders[folderIndex]
        local files, subfolders = file.Find(folder.find .. "/*", pathId)
        checkpoint()
        local prefix = folder.relative == "" and "" or folder.relative .. "/"
        for _, fileName in ipairs(files or {}) do
            local lowerName = fileName:lower()
            if lowerName:sub(-4) == ".vmt" then
                local path = validPath(prefix .. lowerName:sub(1, -5))
                if path and not known[path] then
                    known[path] = true
                    catalog[#catalog + 1] = path
                end
            end
            checkpoint()
        end
        for _, child in ipairs(subfolders or {}) do
            local relative = prefix .. child:lower()
            if child ~= "." and child ~= ".." and validPath(relative) and not knownFolders[relative] then
                knownFolders[relative] = true
                folders[#folders + 1] = {find = folder.find .. "/" .. child, relative = relative}
            end
            checkpoint()
        end
        folderIndex = folderIndex + 1
    end
end

local function sourceCatalog(source, validPath)
    local entry = catalogs[source.key]
    if entry then return entry end
    entry = {catalog = {}}
    catalogs[source.key] = entry
    if source.list then
        local known = {}
        for _, value in pairs(source.list()) do
            local path = validPath(tostring(value):lower():gsub("^materials/", ""):gsub("%.vmt$", ""))
            if path and not known[path] then
                known[path] = true
                entry.catalog[#entry.catalog + 1] = path
            end
        end
        table.sort(entry.catalog)
    else
        entry.scan = coroutine.create(scanMaterials)
        assert(coroutine.resume(entry.scan, source.root, source.pathId, validPath, entry.catalog))
    end
    return entry
end

local function gameIcon(folder)
    local icon = "games/16/" .. folder .. ".png"
    return file.Exists("materials/" .. icon, "GAME") and icon or "icon16/controller.png"
end

-- Every source the client can browse. Games and Workshop addons use the same
-- search path IDs as the Sandbox spawn menu; legacy folder addons are read
-- from addons/<name>/materials.
local function sourceTree()
    local games, hasHalfLife = {}, false
    for _, info in ipairs(engine.GetGames()) do
        if info.mounted and info.folder then
            games[#games + 1] = {title = info.title, folder = info.folder}
            hasHalfLife = hasHalfLife or info.folder == "hl2"
        end
    end
    if not hasHalfLife then games[#games + 1] = {title = "Half-Life 2", folder = "hl2"} end
    games[#games + 1] = {title = "Garry's Mod", folder = "garrysmod"}
    table.sort(games, function(a, b) return a.title:lower() < b.title:lower() end)
    for i, info in ipairs(games) do
        games[i] = {key = "game:" .. info.folder, title = info.title, pathId = info.folder, root = "materials",
            icon = gameIcon(info.folder)}
    end

    local addons = {}
    for _, info in ipairs(engine.GetAddons()) do
        if info.mounted and info.downloaded ~= false and info.title then
            addons[#addons + 1] = {key = "addon:" .. tostring(info.wsid or info.title), title = info.title,
                pathId = info.title, root = "materials", icon = "icon16/bricks.png"}
        end
    end
    local _, folders = file.Find("addons/*", "MOD")
    for _, name in ipairs(folders or {}) do
        local root = "addons/" .. name .. "/materials"
        if file.IsDir(root, "MOD") then
            addons[#addons + 1] = {key = "legacy:" .. name:lower(), title = name, pathId = "MOD", root = root,
                icon = "icon16/folder_brick.png"}
        end
    end
    table.sort(addons, function(a, b) return a.title:lower() < b.title:lower() end)

    return {
        all = {key = "all", title = "All", pathId = "GAME", root = "materials", icon = "games/16/all.png"},
        games = games,
        addons = addons,
        map = {key = "map:" .. game.GetMap(), title = "This map", pathId = "BSP", root = "materials",
            icon = "icon16/map.png"},
        tool = {key = "tool", title = "Material tool list", icon = "icon16/palette.png",
            list = function() return list.Get("OverrideMaterials") or {} end},
    }
end

local function fitText(value, font, width)
    surface.SetFont(font)
    if surface.GetTextSize(value) <= width then return value end
    while #value > 0 and surface.GetTextSize(value .. "...") > width do
        value = value:sub(1, -2)
    end
    return value .. "..."
end

local function queryTerms(query)
    local terms = {}
    for word in query:lower():gmatch("%S+") do
        word = word:gsub("^materials/", ""):gsub("%.vmt$", "")
        if word ~= "" then terms[#terms + 1] = word end
    end
    return terms
end

return function(title, current, validPath, previewMaterial, applyMaterial)
    if IsValid(active) then active:Remove() end
    local frame = vgui.Create("DFrame")
    active = frame
    frame:SetName("GeoModMaterialBrowser")
    frame:SetTitle(title)
    frame:SetSize(math.min(1140, ScrW() - 32), math.min(820, ScrH() - 32))
    frame:SetMinWidth(math.min(680, ScrW() - 32))
    frame:SetMinHeight(math.min(380, ScrH() - 32))
    frame:SetSizable(true)
    frame:DockPadding(10, 30, 10, 10)
    frame:Center()
    frame:MakePopup()

    local filterBar = vgui.Create("DPanel", frame)
    filterBar:Dock(TOP)
    filterBar:DockMargin(0, 0, 0, 8)
    filterBar:SetTall(28)
    filterBar:SetPaintBackground(false)
    local clear = vgui.Create("DButton", filterBar)
    clear:Dock(RIGHT)
    clear:SetWide(64)
    clear:SetText("Clear")
    local search = vgui.Create("DTextEntry", filterBar)
    search:SetName("MaterialFilter")
    search:Dock(FILL)
    search:DockMargin(0, 0, 8, 0)
    search:SetPlaceholderText("Filter materials by name or path")
    search:SetUpdateOnType(true)

    local footer = vgui.Create("DPanel", frame)
    footer:Dock(BOTTOM)
    footer:DockMargin(0, 8, 0, 0)
    footer:SetTall(36)
    footer:SetPaintBackground(false)
    local use = vgui.Create("DButton", footer)
    use:Dock(RIGHT)
    use:SetWide(116)
    use:SetText("Use material")
    local status = vgui.Create("DLabel", footer)
    status:SetName("MaterialCount")
    status:Dock(LEFT)
    status:SetWide(130)
    status:SetDark(true)
    status:SetText("Indexing materials...")
    local selection = vgui.Create("DLabel", footer)
    selection:Dock(FILL)
    selection:DockMargin(0, 0, 8, 0)
    selection:SetWrap(true)
    selection:SetDark(true)

    local tree = vgui.Create("DTree", frame)
    tree:SetName("MaterialSources")
    tree:Dock(LEFT)
    tree:DockMargin(0, 0, 8, 0)
    tree:SetWide(230)

    local view = vgui.Create("DPanel", frame)
    view:SetName("MaterialGrid")
    view:Dock(FILL)
    view.Paint = function(_, w, h) draw.RoundedBox(4, 0, 0, w, h, BACKGROUND) end
    local scrollbar = vgui.Create("DVScrollBar", view)
    local canvas = vgui.Create("Panel", view)
    canvas:SetMouseInputEnabled(true)
    local empty = vgui.Create("DLabel", canvas)
    empty:SetContentAlignment(5)
    empty:SetTextColor(MUTED)
    empty:Dock(FILL)
    empty:SetText("Indexing materials...")

    local source, catalog, scan
    local results = {}
    local visibleTiles, freeTiles, previews = {}, {}, {}
    local selected = validPath(current:lower():gsub("^materials/", ""):gsub("%.vmt$", ""))
    if selected and not file.Exists("materials/" .. selected .. ".vmt", "GAME") then selected = nil end
    local function selectPath(path)
        selected = path
        selection:SetText(path or "")
        selection:SetTooltip(path or "")
        use:SetEnabled(path ~= nil)
    end
    selectPath(selected)

    use.DoClick = function()
        if not selected then return end
        applyMaterial(selected)
        frame:Close()
    end

    local columns, tileWidth = 1, TILE_WIDTH
    local rowStep = TILE_HEIGHT + GAP
    local previewFrame = -1
    local function paintTile(tile, w, h)
        local path = tile.Path
        if path == selected then
            draw.RoundedBox(4, 0, 0, w, h, BORDER)
            draw.RoundedBox(3, 2, 2, w - 4, h - 4, SELECTED)
        else
            draw.RoundedBox(4, 0, 0, w, h, tile:IsHovered() and HOVER or TILE)
        end
        local preview = previews[path]
        if preview == nil and FrameNumber() ~= previewFrame then
            previewFrame = FrameNumber()
            local material = previewMaterial(path)
            preview = material and {
                material = material,
                width = math.max(1, material:Width()),
                height = math.max(1, material:Height()),
            } or false
            previews[path] = preview
        end
        if preview then
            local scale = math.min((w - 14) / preview.width, 86 / preview.height)
            local iw, ih = preview.width * scale, preview.height * scale
            surface.SetMaterial(preview.material)
            surface.SetDrawColor(255, 255, 255)
            surface.DrawTexturedRect((w - iw) / 2, 6 + (86 - ih) / 2, iw, ih)
        elseif preview == false then
            draw.SimpleText("No preview", "DermaDefault", w / 2, 49, MUTED, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
        end
        draw.SimpleText(tile.Caption, "DermaDefaultBold", w / 2, 98, TEXT, TEXT_ALIGN_CENTER)
        draw.SimpleText(tile.Folder, "DermaDefault", w / 2, 114, MUTED, TEXT_ALIGN_CENTER)
    end

    local function updateTiles()
        local scroll = math.floor(scrollbar:GetScroll())
        local height = canvas:GetTall()
        local first = math.floor(scroll / rowStep) * columns + 1
        local last = math.min(#results, math.ceil((scroll + height - GAP) / rowStep) * columns)
        local nextTiles = {}
        for i = first, last do
            local path = results[i]
            nextTiles[path] = visibleTiles[path] or false
        end
        for path, tile in pairs(visibleTiles) do
            if nextTiles[path] == nil then
                tile:SetVisible(false)
                freeTiles[#freeTiles + 1] = tile
            end
        end
        for i = first, last do
            local path = results[i]
            local tile = nextTiles[path] or table.remove(freeTiles)
            if not tile then
                tile = vgui.Create("DButton", canvas)
                tile:SetName("MaterialTile")
                tile:SetText("")
                tile.Paint = paintTile
                tile.OnMouseWheeled = function(_, delta) return view:OnMouseWheeled(delta) end
                tile.DoClick = function(self) selectPath(self.Path) end
                tile.DoDoubleClick = function(self)
                    selectPath(self.Path)
                    use:DoClick()
                end
            end
            if tile.Path ~= path or tile:GetWide() ~= tileWidth then
                tile.Path = path
                tile.Caption = fitText(string.GetFileFromFilename(path), "DermaDefaultBold", tileWidth - 12)
                tile.Folder = fitText(string.GetPathFromFilename(path), "DermaDefault", tileWidth - 12)
                tile:SetTooltip(path)
                tile:SetSize(tileWidth, TILE_HEIGHT)
            end
            local row, col = math.floor((i - 1) / columns), (i - 1) % columns
            tile:SetPos(GAP + col * (tileWidth + GAP), GAP + row * rowStep - scroll)
            if not tile:IsVisible() then tile:SetVisible(true) end
            nextTiles[path] = tile
        end
        visibleTiles = nextTiles
    end

    function view:PerformLayout(w, h)
        if w < 32 or h < 32 then return end
        local canvasWidth = w - 16
        columns = math.max(1, math.floor((canvasWidth - GAP) / (TILE_WIDTH + GAP)))
        tileWidth = math.floor((canvasWidth - GAP) / columns) - GAP
        canvas:SetSize(canvasWidth, h)
        scrollbar:SetPos(canvasWidth, 0)
        scrollbar:SetSize(16, h)
        scrollbar:SetUp(h, math.ceil(#results / columns) * rowStep + GAP)
        updateTiles()
    end
    function view:OnVScroll() updateTiles() end
    function view:OnMouseWheeled(delta)
        return scrollbar:AddScroll(-delta * rowStep * 2 / 25)
    end
    canvas.OnMouseWheeled = function(_, delta) return view:OnMouseWheeled(delta) end

    local terms, cursor, filterAt = {}, 1, 0
    local nextRefresh, shownCount, shownWorking = 0, -1, nil
    local applySingle = false
    local function scanning() return scan ~= nil and coroutine.status(scan) ~= "dead" end
    local function refresh(working)
        status:SetText(string.format(working and "%d found so far" or "%d materials", #results))
        empty:SetText(working and "Searching materials..." or
            (#catalog == 0 and "No materials in " .. source.title or "No materials match the filter"))
        empty:SetVisible(#results == 0)
        shownCount, shownWorking = #results, working
        view:InvalidateLayout(true)
    end

    search.OnValueChange = function()
        applySingle = false
        filterAt = RealTime() + .12
    end
    clear.DoClick = function()
        search:SetText("")
        search:RequestFocus()
        applySingle = false
        filterAt = 0
    end
    search.OnEnter = function()
        applySingle = true
        if filterAt then filterAt = 0 end
    end

    function view:Think()
        local now = RealTime()
        if scanning() then
            assert(coroutine.resume(scan, SysTime() + .0015))
        end
        if filterAt then
            if now < filterAt then return end
            filterAt = nil
            terms, cursor = queryTerms(search:GetValue()), 1
            results = {}
            scrollbar:SetScroll(0)
            shownCount = -1
            nextRefresh = 0
        end
        if #terms == 0 then
            results, cursor = catalog, #catalog + 1
        else
            local deadline = SysTime() + .0005
            local last = math.min(#catalog, cursor + 1023)
            while cursor <= last do
                local path = catalog[cursor]
                local match = true
                for _, term in ipairs(terms) do
                    if not path:find(term, 1, true) then match = false break end
                end
                if match then results[#results + 1] = path end
                cursor = cursor + 1
                if cursor % 64 == 0 and SysTime() >= deadline then break end
            end
        end
        local working = scanning() or cursor <= #catalog
        if now >= nextRefresh and (shownCount ~= #results or shownWorking ~= working) then
            nextRefresh = now + .12
            refresh(working)
        end
        if applySingle and not working then
            applySingle = false
            if #results == 1 then
                selectPath(results[1])
                use:DoClick()
            end
        end
    end

    -- Switching source restarts the filter over that source's catalog. Each
    -- catalog keeps its own paused scan, so returning to a source resumes it.
    local function openSource(nextSource)
        if source == nextSource then return end
        source = nextSource
        local entry = sourceCatalog(source, validPath)
        catalog, scan = entry.catalog, entry.scan
        results, cursor = {}, 1
        applySingle = false
        filterAt = 0
        frame.MaterialSource, frame.MaterialCatalog = source.key, catalog
    end
    frame.MaterialIndexing = scanning

    local sources = sourceTree()
    local defaultNode
    local function addSource(parent, info)
        local node = parent:AddNode(info.title, info.icon)
        node.Source = info
        node:SetTooltip(info.pathId and info.pathId ~= info.title and info.title .. " (" .. info.root .. ", " .. info.pathId .. ")" or info.title)
        if info.key == DEFAULT_SOURCE then defaultNode = node end
        return node
    end
    local allNode = addSource(tree, sources.all)
    local gamesNode = allNode:AddNode("Games", "icon16/joystick.png")
    for _, info in ipairs(sources.games) do addSource(gamesNode, info) end
    local addonsNode = allNode:AddNode("Addons", "icon16/plugin.png")
    for _, info in ipairs(sources.addons) do addSource(addonsNode, info) end
    if #sources.addons == 0 then addonsNode:AddNode("No mounted addons", "icon16/information.png") end
    addSource(tree, sources.map)
    addSource(tree, sources.tool)
    allNode:SetExpanded(true)
    gamesNode:SetExpanded(true)
    function tree:OnNodeSelected(node)
        if node.Source then openSource(node.Source) end
    end
    defaultNode = defaultNode or allNode
    tree:SetSelectedItem(defaultNode)
    openSource(defaultNode.Source)
    frame.MaterialSourceTree = tree

    search:RequestFocus()
    return frame
end
