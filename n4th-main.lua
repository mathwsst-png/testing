local G = (getgenv and getgenv()) or _G
for _, key in ipairs({ "__n4thOpus", "__GTFarm" }) do -- __GTFarm = nama versi lama
    if G[key] and G[key].Cleanup then pcall(G[key].Cleanup) end
    G[key] = nil
end
local Session = {}
Session.Version = "log-1.3"
Session.Build = "2026-12-13-logsenjata-4"
G.__n4thOpus = Session
local function alive()
    return G.__n4thOpus == Session
end
-- Alias executor tetap lokal agar lingkungan game tidak ikut berubah.
local getgc = getgc or get_gc_objects
local getmodules = getmodules or get_modules
local gethui = gethui or get_hidden_gui
function Session.connectionFunction(connection)
    if type(connection) == "function" then return connection end
    local ok, fn = pcall(function() return connection.Function end)
    if ok and type(fn) == "function" then return fn end
    if type(getconnectionfunction) == "function" then
        ok, fn = pcall(getconnectionfunction, connection)
        if ok and type(fn) == "function" then return fn end
    end
end
function Session.scanStep(budget, visited)
    if visited % 64 ~= 0 or os.clock() < budget.next then return end
    task.wait()
    budget.next = os.clock() + 0.001
end
Session.InitStep = "layanan game"
function Session.download(url)
    local lastError = "respons kosong"
    local function checked(source)
        if type(source) ~= "string" or source:match("^%s*$") then return nil, "respons kosong" end
        if source:match("^%s*<") then return nil, "server mengirim HTML, bukan script/metadata" end
        if source:match("^%s*[45]%d%d[:%s]") then return nil, source:sub(1, 120) end
        return source
    end
    local ok, source = pcall(function() return game:HttpGet(url) end)
    if ok then
        local valid, reason = checked(source)
        if valid then return valid end
        lastError = reason
    else lastError = tostring(source) end
    local seen = {}
    for _, api in ipairs({ request or false, http_request or false, (syn and syn.request) or false, (http and http.request) or false }) do
        if type(api) == "function" and not seen[api] then
            seen[api] = true
            local sent, response = pcall(api, { Url = url, Method = "GET" })
            if sent and type(response) == "table" then
                local status = tonumber(response.StatusCode or response.Status)
                if status and (status < 200 or status >= 300) then
                    lastError = "HTTP " .. tostring(status)
                else
                    local valid, reason = checked(response.Body or response.body)
                    if valid then return valid end
                    lastError = reason
                end
            else lastError = tostring(response) end
        end
    end
    error("[n4th] Unduh gagal: " .. tostring(lastError), 0)
end
print("[n4th] Memuat build " .. Session.Build)
task.delay(45, function()
    if alive() and not Session.Ready then
        warn("[n4th] Masih memuat: " .. tostring(Session.InitStep)
            .. ". Kirim baris ini jika menu belum muncul.")
    end
end)

do
    local getId = getthreadidentity or get_thread_identity or getidentity or (syn and syn.get_thread_identity)
    if type(getId) == "function" then pcall(function() Session.Ident = getId() end) end
    Session.Exec = coroutine.create(function(job)
        while true do
            local ok, err = pcall(job)
            job = coroutine.yield(ok, err)
        end
    end)
end

---------------------------------------------------------------------
-- SERVICES & MODULE GAME
---------------------------------------------------------------------
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local VirtualUser = game:GetService("VirtualUser")
local UserInputService = game:GetService("UserInputService")
local LocalPlayer = Players.LocalPlayer
local PlayerGui
local Shared, WorldRemotes, SetTileRemote
local ItemDB, InventoryModule, NetOk, Net
local GameGui, ParticlesOk, ParticlesModule, MenuModOk, MenuModule
local RolesOk, RolesModule, SfxOk, SfxModule
do
    local deadline = os.clock() + 15
    while not LocalPlayer and os.clock() < deadline do
        task.wait(0.1)
        LocalPlayer = Players.LocalPlayer
    end
    assert(LocalPlayer, "[n4th] LocalPlayer belum tersedia. Masuk ke game lalu execute ulang.")

    local function requiredChild(parent, name)
        Session.InitStep = parent:GetFullName() .. "/" .. name
        local child = parent:FindFirstChild(name) or parent:WaitForChild(name, 15)
        assert(child, "[n4th] Tidak menemukan " .. Session.InitStep .. " setelah 15 detik.")
        return child
    end
    PlayerGui = requiredChild(LocalPlayer, "PlayerGui")
    -- FIX: tunggu game benar-benar siap (GameReady + GameGui) sebelum memindai modul.
    do
        if not game:IsLoaded() then
            Session.InitStep = "menunggu game selesai dimuat"
            pcall(function() game.Loaded:Wait() end)
        end
        Session.InitStep = "menunggu GameReady / GameGui"
        local readyBy = os.clock() + 30
        while alive() and os.clock() < readyBy do
            if LocalPlayer:GetAttribute("GameReady") == true and PlayerGui:FindFirstChild("GameGui") then break end
            task.wait(0.25)
        end
        task.wait(0.5) -- beri waktu modul client selesai ter-require
    end
    Shared = ReplicatedStorage:FindFirstChild("Shared") or ReplicatedStorage
    GameGui = PlayerGui:FindFirstChild("GameGui")
    Session.Modules = {}
    local indexed, seen, loaded = {}, {}, {}
    local function isModule(object)
        local ok, yes = pcall(function() return object:IsA("ModuleScript") end)
        return ok and yes
    end
    local function add(object)
        if isModule(object) and not seen[object] then
            seen[object] = true
            indexed[#indexed + 1] = object
        end
    end
    local function refreshIndex()
        indexed, seen, loaded = {}, {}, {}
        for _, root in ipairs({ ReplicatedStorage, PlayerGui, LocalPlayer:FindFirstChild("PlayerScripts") or false }) do
            if root then
                local ok, descendants = pcall(root.GetDescendants, root)
                if ok and type(descendants) == "table" then for _, object in pairs(descendants) do add(object) end end
            end
        end
        local used = {}
        for _, api in ipairs({ getloadedmodules or false, getmodules or false }) do
            if type(api) == "function" and not used[api] then
                used[api] = true
                local ok, objects = pcall(api)
                if ok and type(objects) == "table" then
                    for key, value in pairs(objects) do
                        local object = isModule(value) and value or key
                        add(object)
                        if api == getloadedmodules and isModule(object) then loaded[object] = true end
                    end
                end
            end
        end
    end
    local function findModule(parent, name)
        if parent then
            local direct = parent:FindFirstChild(name)
            if isModule(direct) then return direct end
            local found
            for _, child in ipairs(parent:GetDescendants()) do
                if child.Name == name and isModule(child) then
                    if found then return nil, "lebih dari satu modul bernama " .. name .. " di " .. parent:GetFullName() end
                    found = child
                end
            end
            if found then return found end
        end
        local found
        for _, object in ipairs(indexed) do
            if object.Name == name then
                if found then return nil, "lebih dari satu modul bernama " .. name .. " dalam daftar client" end
                found = object
            end
        end
        return found
    end
    refreshIndex()
    local function report()
        local folders, names = {}, {}
        for _, child in ipairs(ReplicatedStorage:GetChildren()) do
            folders[#folders + 1] = child.Name .. ":" .. child.ClassName
        end
        for _, object in ipairs(indexed) do names[#names + 1] = object.Name end
        table.sort(folders)
        table.sort(names)
        return ("Place=%s | Version=%s | ReplicatedStorage=%s | Modules=%d [%s] | loadedmodules=%s | getmodules=%s"):format(
            tostring(game.PlaceId), tostring(game.PlaceVersion), table.concat(folders, ", "):sub(1, 900),
            #indexed, table.concat(names, ", "):sub(1, 1400), type(getloadedmodules), type(getmodules))
    end
    local moduleDeadline = os.clock() + 30
    local structuralNames = { "ItemDB", "Inventory", "Net", "WorldMenu", "Roles", "Sfx" }
    local runtimeMatches, exportMatches, triedModules = {}, {}, {}
    local lastGC, runtimeComplete, exportsComplete = -math.huge, false, false
    Session.ModuleScan = { Tables = 0, Loaded = 0, Errors = 0 }
    local function functions(value, names)
        for _, name in ipairs(names) do if type(rawget(value, name)) ~= "function" then return false end end
        return true
    end
    local function isItemDatabase(value)
        local checked, entries, named, metadata, seeds, solids = 0, 0, 0, 0, 0, 0
        for id, item in pairs(value) do
            checked += 1
            if type(id) == "number" and id >= 0 and id % 1 == 0 then
                entries += 1
                if type(item) == "table" and type(rawget(item, "name")) == "string" and rawget(item, "name") ~= "" then
                    named += 1
                    if type(rawget(item, "hits")) == "number" or type(rawget(item, "solid")) == "boolean" or rawget(item, "kind") == "seed" then metadata += 1 end
                    if rawget(item, "kind") == "seed" then seeds += 1 end
                    if rawget(item, "solid") == true then solids += 1 end
                end
            end
            if checked >= 160 or entries >= 64 then break end
        end
        return entries >= 12 and named / entries >= 0.85 and metadata >= 8 and (seeds > 0 or solids >= 4)
    end
    local function matches(name, value)
        if type(value) ~= "table" then return false end
        if name == "ItemDB" then return isItemDatabase(value) end
        if name == "Inventory" then
            return rawget(value, "capacity") == nil and functions(value, { "new", "add", "remove", "count", "used", "room", "select" })
        end
        if name == "Net" then
            return functions(value, { "call", "on", "worldTag" }) and type(rawget(value, "CALLS")) == "table"
                and type(rawget(value, "EVENTS")) == "table" and type(rawget(value, "punch")) == "table"
                and type(rawget(rawget(value, "punch"), "send")) == "function"
        end
        if name == "WorldMenu" then
            return functions(value, { "mount", "isDown" }) and type(rawget(value, "SKINS")) == "table"
                and type(rawget(value, "KEYS")) == "table" and type(rawget(value, "DEFAULT_SKIN")) == "number"
        end
        if name == "Roles" then return functions(value, { "isDeveloper", "isModerator", "isUndercover" }) end
        if name == "Sfx" then return functions(value, { "play", "playAt", "loop" }) end
        return false
    end
    local function rememberMatch(target, name, value, object)
        local previous = target[name]
        if not previous then
            target[name] = { Value = value, Object = object, Candidates = { { Value = value, Object = object } } }
        elseif not rawequal(previous.Value, value) then
            previous.Ambiguous = true
            for _, candidate in ipairs(previous.Candidates) do if rawequal(candidate.Value, value) then return end end
            if #previous.Candidates < 16 then previous.Candidates[#previous.Candidates + 1] = { Value = value, Object = object }
            else previous.Truncated = true end
        end
    end
    local function definitionEquals(a, b, visited, work, depth)
        if rawequal(a, b) then return true end
        if type(a) ~= "table" or type(b) ~= "table" or depth > 12 then return false end
        local paired = visited[a]
        if paired and paired[b] then return true end
        if not paired then paired = {}; visited[a] = paired end
        paired[b] = true
        for key, value in pairs(a) do
            work[1] += 1
            if work[1] > 200000 or not definitionEquals(value, rawget(b, key), visited, work, depth + 1) then return false end
        end
        for key in pairs(b) do if rawget(a, key) == nil then return false end end
        return true
    end
    local function containsDatabase(a, b)
        local visited, work, checked = {}, { 0 }, 0
        for id, definition in pairs(b) do
            if type(id) == "number" and id >= 0 and id % 1 == 0 then
                if not definitionEquals(rawget(a, id), definition, visited, work, 0) then return false end
                checked += 1
                if checked % 512 == 0 then
                    if not alive() or os.clock() >= moduleDeadline then return false end
                    task.wait()
                end
            end
        end
        return true
    end
    local function resolveDatabase(match)
        if match.Truncated then return nil end
        -- Pilih hanya jika semua definisi kandidat lain tercakup dan identik.
        for _, candidate in ipairs(match.Candidates) do
            local coherent = true
            for _, other in ipairs(match.Candidates) do
                if not containsDatabase(candidate.Value, other.Value) then coherent = false break end
            end
            if coherent then return candidate end
        end
    end
    local function readUpvalues(fn)
        for _, api in ipairs({ (debug and debug.getupvalues) or false, getupvalues or false }) do
            if type(api) == "function" then
                local ok, values = pcall(api, fn)
                if ok and type(values) == "table" and next(values) then return values end
            end
        end
        for _, api in ipairs({ (debug and debug.getupvalue) or false, getupvalue or false }) do
            if type(api) == "function" then
                local values = {}
                for index = 1, 80 do
                    local ok, first, second = pcall(api, fn, index)
                    if not ok then break end
                    if second ~= nil then values[index] = second else values[index] = first end
                end
                if next(values) then return values end
            end
        end
        return {}
    end
    local function actionFunction(fn)
        if fn == actionFunction then return false end
        for _, api in ipairs({ (debug and debug.getconstants) or false, getconstants or false }) do
            if type(api) == "function" then
                local ok, values = pcall(api, fn)
                if ok and type(values) == "table" then
                    local tile, placed, flips, vending, crack = false, false, false, false, false
                    for _, value in pairs(values) do
                        if value == "tile" or value == "SetTile" then tile = true
                        elseif value == "placedAt" then placed = true
                        elseif value == "flips" then flips = true
                        elseif value == "newCrack" or value == "HarvestProvider" then crack = true
                        elseif type(value) == "string" and value:lower():find("empty", 1, true) and value:lower():find("vending", 1, true) then vending = true end
                    end
                    if (tile and placed and flips) or (vending and crack) then return true end
                end
            end
        end
        return false
    end
    local bindingTried, boundDatabase = false, nil
    local function databaseFromActions()
        if bindingTried then return boundDatabase end
        bindingTried = true
        if type(getconnections) ~= "function" then return nil end
        local queue, seen, results = {}, {}, {}
        local function push(value)
            if (type(value) == "function" or type(value) == "table") and not seen[value] then
                seen[value] = true
                queue[#queue + 1] = value
            end
        end
        local function inspectAction(fn, depth, visited)
            if depth > 3 or visited[fn] then return end
            visited[fn] = true
            for _, value in pairs(readUpvalues(fn)) do
                if type(value) == "table" then
                    local ok, yes = pcall(isItemDatabase, value)
                    if ok and yes then rememberMatch(results, "ItemDB", value) end
                elseif type(value) == "function" then inspectAction(value, depth + 1, visited) end
            end
        end
        for _, entry in ipairs({ { RunService, { "RenderStepped", "Heartbeat", "PreRender", "Stepped" } },
            { UserInputService, { "InputBegan", "InputEnded", "TouchTap" } } }) do
            for _, name in ipairs(entry[2]) do
                local ok, signal = pcall(function() return entry[1][name] end)
                if ok and signal then
                    local got, connections = pcall(getconnections, signal)
                    if got and type(connections) == "table" then
                        for _, connection in pairs(connections) do
                            local read, fn = pcall(Session.connectionFunction, connection)
                            if read then push(fn) end
                        end
                    end
                end
            end
        end
        local index = 1
        while index <= #queue and index <= 900 and alive() and os.clock() < moduleDeadline do
            local value = queue[index]
            index += 1
            if type(value) == "function" then
                if actionFunction(value) then inspectAction(value, 0, {}) end
                for _, upvalue in pairs(readUpvalues(value)) do push(upvalue) end
            elseif not isItemDatabase(value) then
                for _, member in pairs(value) do if type(member) == "function" then push(member) end end
            end
            if index % 100 == 0 then task.wait() end
        end
        local found = results.ItemDB
        if found then
            local resolved = not found.Ambiguous and found or resolveDatabase(found)
            if resolved then
                boundDatabase = resolved.Value
                Session.ModuleScan.DatabaseResolution = "upvalue fungsi punch/place pada koneksi game aktif"
            end
        end
        return boundDatabase
    end
    local function inspectValue(target, value, object)
        if type(value) ~= "table" then return end
        for _, name in ipairs(structuralNames) do
            local ok, yes = pcall(matches, name, value)
            if ok and yes then rememberMatch(target, name, value, object) end
        end
    end
    local filteredMatches, filteredTried = {}, false
    local function scanFiltered()
        if filteredTried then return end
        filteredTried = true
        Session.ModuleScan.FilterAt = os.clock()
        local api = filtergc or filter_gc
        if type(api) ~= "function" then return end
        local filters = {
            ItemDB = { 2, 4 }, Inventory = { "new", "add", "remove", "count", "used", "room", "select" },
            Net = { "call", "on", "worldTag", "CALLS", "EVENTS", "punch" },
            WorldMenu = { "mount", "isDown", "SKINS", "KEYS", "DEFAULT_SKIN" },
            Roles = { "isDeveloper", "isModerator", "isUndercover" }, Sfx = { "play", "playAt", "loop" },
        }
        for _, name in ipairs(structuralNames) do
            if not alive() or os.clock() >= moduleDeadline then break end
            local ok, values = pcall(api, "table", { Keys = filters[name] }, false)
            if ok and type(values) == "table" then
                for _, value in pairs(values) do
                    local valid, yes = pcall(matches, name, value)
                    if valid and yes then rememberMatch(filteredMatches, name, value) end
                end
            else Session.ModuleScan.FilterError = tostring(values):sub(1, 160) end
            task.wait()
        end
        Session.ModuleScan.NativeFiltered = true
    end
    local function scanRuntime(retry)
        if runtimeComplete and not retry then return end
        if os.clock() - lastGC < 3 or type(getgc) ~= "function" then return end
        lastGC = os.clock()
        local ok, objects = pcall(getgc, true)
        if not ok or type(objects) ~= "table" then ok, objects = pcall(getgc) end
        if not ok or type(objects) ~= "table" then return end
        runtimeMatches = {}
        runtimeComplete = true
        local visited = 0
        for _, value in pairs(objects) do
            if not alive() or os.clock() >= moduleDeadline then runtimeComplete = false break end
            if type(value) == "table" then
                Session.ModuleScan.Tables += 1
                inspectValue(runtimeMatches, value)
            end
            visited += 1
            if visited % 1000 == 0 then task.wait() end
        end
        lastGC = os.clock()
    end
    local function clientModule(object)
        -- Jangan membaca export module CoreGui/engine atau menjalankan modul yang belum dimuat.
        local parent = object
        for _ = 1, 40 do
            if parent == ReplicatedStorage or parent == PlayerGui then return true end
            if not parent then break end
            parent = parent.Parent
        end
        return false
    end
    local function scanLoaded()
        exportsComplete = true
        for object in pairs(loaded) do
            if not alive() or os.clock() >= moduleDeadline then exportsComplete = false break end
            if not triedModules[object] and clientModule(object) then
                triedModules[object] = true
                Session.InitStep = "membaca export client " .. object:GetFullName()
                local done, ok, value = false, false, nil
                local worker = task.spawn(function()
                    ok, value = pcall(require, object)
                    done = true
                end)
                local untilTime = math.min(moduleDeadline, os.clock() + 1)
                while alive() and not done and os.clock() < untilTime do task.wait(0.05) end
                if done and ok then
                    Session.ModuleScan.Loaded += 1
                    inspectValue(exportMatches, value, object)
                else
                    Session.ModuleScan.Errors += 1
                    Session.ModuleScan.LastError = object:GetFullName() .. ": " .. (done and tostring(value):sub(1, 180) or "batas waktu membaca export")
                    if not done and task.cancel and worker then pcall(task.cancel, worker) end
                end
                task.wait()
            end
        end
    end
    local function structuralModule(name, retry)
        if not table.find(structuralNames, name) then return nil end
        if retry and os.clock() - (Session.ModuleScan.FilterAt or 0) > 3 then
            filteredTried, filteredMatches = false, {}
        end
        scanFiltered()
        local filtered = filteredMatches[name]
        if filtered then
            if not filtered.Ambiguous then return filtered.Value end
            if name == "ItemDB" then
                local resolved = resolveDatabase(filtered)
                if resolved then return resolved.Value end
                local bound = databaseFromActions()
                if bound then return bound end
            end
        end
        scanRuntime(retry)
        local found = runtimeMatches[name]
        if runtimeComplete and found and not found.Ambiguous then return found.Value, found.Object end
        if runtimeComplete and found and name == "ItemDB" then
            local resolved = resolveDatabase(found)
            if resolved then
                Session.ModuleScan.DatabaseResolution = "definisi identik/tercakup, kandidat=" .. #found.Candidates
                return resolved.Value, resolved.Object
            end
        end
        if name == "ItemDB" then
            local value = databaseFromActions()
            if value then return value end
        end
        scanLoaded()
        found = exportMatches[name]
        if exportsComplete and found then
            if found.Ambiguous and name == "ItemDB" then
                local resolved = resolveDatabase(found)
                if resolved then return resolved.Value, resolved.Object end
            end
            if found.Ambiguous then return nil, nil, "beberapa export cocok dengan bentuk " .. name end
            return found.Value, found.Object
        end
        if runtimeMatches[name] and runtimeMatches[name].Ambiguous then return nil, nil, "beberapa tabel runtime cocok dengan bentuk " .. name end
    end
    local function loadModule(parent, name, required)
        Session.InitStep = "mencari modul " .. name
        local object, reason = findModule(parent, name)
        local value, shapedObject
        if not object and not reason then value, shapedObject, reason = structuralModule(name) end
        while not object and not reason and required and alive() and os.clock() < moduleDeadline do
            if value then break end
            if parent then parent:WaitForChild(name, math.min(1, moduleDeadline - os.clock()))
            else task.wait(0.25) end
            task.wait(0.1)
            refreshIndex()
            object, reason = findModule(parent, name)
            if not object and not reason then value, shapedObject, reason = structuralModule(name, true) end
        end
        if value then
            Session.Modules[name] = shapedObject and shapedObject:GetFullName() or "runtime:" .. name
            print("[n4th] " .. name .. " dikenali dari data: " .. Session.Modules[name])
            return true, value, shapedObject
        end
        if object then
            Session.InitStep = "memuat " .. object:GetFullName()
            local ok, result = pcall(require, object)
            if ok and type(result) == "table" then
                Session.Modules[name] = object:GetFullName()
                return true, result, object
            end
            reason = ok and "hasil require bukan tabel" or tostring(result)
        end
        local message = "[n4th] Modul " .. name .. ": " .. (reason or (required and "tidak ditemukan setelah pencarian 30 detik" or "tidak ditemukan"))
        if required then
            Session.BootstrapReport = report()
            warn("[n4th] Struktur client: " .. Session.BootstrapReport)
            warn(("[n4th] Pemindaian data: tabel=%d | export=%d | gagal=%d | terakhir=%s"):format(
                Session.ModuleScan.Tables, Session.ModuleScan.Loaded, Session.ModuleScan.Errors, tostring(Session.ModuleScan.LastError)))
            error(message .. ". Jalankan n4th-diagnose.lua untuk membaca struktur client terbaru.", 0)
        end
        warn(message .. " (opsional, lanjut memuat menu)")
        return false, nil
    end
    function Session.findModule(name, parent)
        refreshIndex()
        return findModule(parent or Shared, name)
    end
    WorldRemotes = ReplicatedStorage:FindFirstChild("WorldRemotes")
    SetTileRemote = WorldRemotes and WorldRemotes:FindFirstChild("SetTile")
    -- ItemDB gagal ditemukan tidak mematikan script: menu tetap muncul, pencarian cadangan ada di bagian Log.
    local okDB, _, itemDB, itemModule = pcall(loadModule, Shared, "ItemDB", true)
    if okDB and type(itemDB) == "table" then
        ItemDB = itemDB
    else
        Session.ItemDBMissing = true
        warn("[n4th] ItemDB TIDAK ketemu (" .. tostring(_) .. "). Menu tetap dibuka; pencarian cadangan ItemDB akan dijalankan oleh script log.")
        ItemDB = {}
    end
    Shared = (itemModule and itemModule.Parent) or Shared
    local _, inventory = loadModule(Shared, "Inventory", false)
    InventoryModule = inventory
    NetOk, Net = loadModule(Shared, "Net", false)
    ParticlesOk, ParticlesModule = loadModule(GameGui, "Particles", false)
    local menuObject
    MenuModOk, MenuModule, menuObject = loadModule(GameGui, "WorldMenu", false)
    if not GameGui and menuObject then GameGui = menuObject.Parent end
    RolesOk, RolesModule = loadModule(Shared, "Roles", false)
    SfxOk, SfxModule = loadModule(Shared, "Sfx", false)
    Session.InitStep = "modul game siap"
end

-- Metadata item bersifat tetap selama satu sesi. Salin hanya ID yang dipakai;
-- membaca tabel lintas VM untuk setiap tile jauh lebih mahal daripada cache lokal.
do
    Session.ItemDBSource = ItemDB
    ItemDB = setmetatable({}, { __index = function(cache, id)
        local source = Session.ItemDBSource
        if type(source) ~= "table" then return nil end
        local item = source[id]
        if type(item) ~= "table" then return item end
        local copy = {}
        for key, value in pairs(item) do copy[key] = value end
        rawset(cache, id, copy)
        return copy
    end })
end

Session.InitStep = "WindUI"
local WindUI
do
    local urls = {
        "https://raw.githubusercontent.com/Footagesus/WindUI/1.6.66/dist/main.lua",
        "https://github.com/Footagesus/WindUI/releases/download/1.6.66/main.lua",
    }

    local function downloadWindUI()
        local lastError = "respons kosong"
        for attempt = 1, 2 do
            for _, url in ipairs(urls) do
                local ok, source = pcall(Session.download, url)
                if not ok then
                    lastError = tostring(source)
                elseif type(source) ~= "string" or source:match("^%s*$") then
                    lastError = "respons kosong"
                elseif source:match("^%s*<") then
                    lastError = "server mengirim HTML, bukan Lua (mungkin 504 Gateway Time-out)"
                else
                    local compiled, fn, compileError = pcall(loadstring, source, "WindUI")
                    if compiled and type(fn) == "function" then return fn end
                    lastError = tostring(compiled and compileError or fn)
                end
                warn("[n4th] Unduh WindUI gagal: " .. url .. " | " .. lastError)
            end
            if attempt < 2 then task.wait(1) end
        end
        error("[n4th] WindUI gagal diunduh setelah mencoba kedua URL: " .. lastError, 0)
    end

    WindUI = downloadWindUI()()
end
Session.InitStep = "config dan referensi game"

---------------------------------------------------------------------
-- LOG SENJATA: Flamethrower & Fuel Pack
-- Hanya MENCATAT (tidak mengirim apa pun ke server): paket keluar/masuk, perubahan stok, perubahan tile.
-- Baru di build 4: pencarian ItemDB cadangan + notifikasi/log "PAKAI" saat senjata dipakai.
---------------------------------------------------------------------
local Log = {
    On = false, Filter = false, Incoming = true, Raw = false, Diff = true,
    Lines = {}, Max = 600, Total = 0, T0 = os.clock(),
    Rate = {}, Dropped = {}, Wrapped = {}, Listened = {},
    HideNoise = true, Wear = {},
    Noise = { ["Net.move"] = true, ["SuperBroadcast"] = true },
    Notify = true, Use = {}, LastNotify = {}, WStock = {},
}

local function ser(v, depth, seen)
    depth = depth or 0
    local t = typeof(v)
    if t == "string" then
        return ("%q"):format(#v > 60 and (v:sub(1, 60) .. "...") or v)
    elseif t == "number" then
        if v % 1 == 0 then return tostring(v) end
        return ("%.3f"):format(v)
    elseif t == "boolean" or t == "nil" then
        return tostring(v)
    elseif t == "table" then
        if depth >= 3 then return "{...}" end
        seen = seen or {}
        if seen[v] then return "{siklus}" end
        seen[v] = true
        local parts, n = {}, 0
        local isArr = rawget(v, 1) ~= nil
        for k, val in pairs(v) do
            n = n + 1
            if n > 18 then parts[#parts + 1] = "..." break end
            if isArr and type(k) == "number" then
                parts[#parts + 1] = ser(val, depth + 1, seen)
            else
                parts[#parts + 1] = tostring(k) .. "=" .. ser(val, depth + 1, seen)
            end
        end
        seen[v] = nil
        return "{" .. table.concat(parts, ", ") .. "}"
    elseif t == "Instance" then
        local ok, s = pcall(function() return "<" .. v.ClassName .. ":" .. v.Name .. ">" end)
        return ok and s or tostring(v)
    end
    return tostring(v)
end

local function packArgs(...)
    local n = select("#", ...)
    local out = {}
    for i = 1, n do out[#out + 1] = ser((select(i, ...))) end
    return table.concat(out, ", ")
end

local NAME_KEYS = { "name", "Name", "displayName", "DisplayName", "display_name", "title", "Title", "label", "Label", "itemName", "ItemName", "n", "nm", "dn" }
local NAME_SKIP = { icon = true, image = true, texture = true, sound = true, sfx = true, desc = true, description = true, tip = true,
    kind = true, type = true, category = true, rarity = true, tag = true, tags = true, anim = true, model = true, id = true }
local function nameOf(it)
    if type(it) == "string" and it ~= "" then return it end
    if type(it) ~= "table" then return nil end
    for _, k in ipairs(NAME_KEYS) do
        local v = it[k]
        if type(v) == "string" and v ~= "" then return v end
    end
    local best
    for k, v in pairs(it) do
        if type(v) == "string" and #v >= 2 and #v <= 40 and not v:find("rbxasset") and not v:find("://")
            and v:find("%a") and not NAME_SKIP[tostring(k):lower()] then
            if not best or tostring(k) < best.k then best = { k = tostring(k), v = v } end
        end
    end
    return best and best.v
end
local function itemLabel(id)
    if type(id) ~= "number" then return tostring(id) end
    local nm = nameOf(ItemDB[id])
    return nm and (nm .. "#" .. id) or ("#" .. id)
end

-- ---------- referensi game: inventory, world, state pemain ----------
local function isInventory(value)
    if type(value) ~= "table" or type(rawget(value, "slots")) ~= "table"
        or type(rawget(value, "capacity")) ~= "number" then return false end
    if type(value.count) ~= "function" or type(value.remove) ~= "function"
        or type(value.add) ~= "function" or type(value.used) ~= "function"
        or type(value.select) ~= "function" or type(value.room) ~= "function" then return false end
    for _, slot in pairs(rawget(value, "slots")) do
        if type(slot) ~= "table" or type(slot.id) ~= "number" or type(slot.n) ~= "number" then return false end
    end
    return true
end
local function isWorld(v)
    return type(rawget(v, "fg")) == "table" and type(rawget(v, "bg")) == "table"
        and type(rawget(v, "w")) == "number" and type(rawget(v, "h")) == "number" and rawget(v, "spawn") ~= nil
end
local function isStateHolder(v)
    local fn = rawget(v, "state")
    if type(fn) ~= "function" then return false end
    local ok, s = pcall(fn)
    return ok and type(s) == "table" and type(s.x) == "number" and type(s.y) == "number"
        and s.facing ~= nil and s.vx ~= nil
end

function Log.scan()
    if Log.Scanning then return end
    Log.Scanning = true
    local ok, objs = pcall(getgc or function() error("getgc tidak ada") end, true)
    if ok and type(objs) == "table" then
        local n = 0
        for _, v in pairs(objs) do
            n = n + 1
            if n % 4000 == 0 then task.wait() end
            if type(v) == "table" then
                if not Log.Inv then
                    local okk, yes = pcall(isInventory, v)
                    if okk and yes then Log.Inv = v end
                end
                if not Log.World then
                    local okk, yes = pcall(isWorld, v)
                    if okk and yes then Log.World = v end
                end
                if not Log.StateFn then
                    local okk, yes = pcall(isStateHolder, v)
                    if okk and yes then Log.StateFn = rawget(v, "state") end
                end
                if Log.Inv and Log.World and Log.StateFn then break end
            end
        end
    end
    Log.Scanning = false
end

local function playerState()
    if not Log.StateFn then return nil end
    local ok, s = pcall(Log.StateFn)
    if ok and type(s) == "table" and type(s.x) == "number" then return s end
end

-- item yang sedang dipegang: coba beberapa nama field umum pada object inventory
local HELD_KEYS = { "selected", "sel", "held", "active", "current", "cur", "slot", "selectedSlot", "hand", "equipped" }
local function heldId()
    local inv = Log.Inv
    if not inv then return nil end
    for _, k in ipairs(HELD_KEYS) do
        local v = rawget(inv, k)
        if type(v) == "number" then
            for _, slot in pairs(inv.slots) do
                if type(slot) == "table" and slot.id == v then return v end -- selected = ID item
            end
            local slot = inv.slots[v]
            if slot and type(slot.id) == "number" then return slot.id end -- selected = nomor slot
        elseif type(v) == "table" and type(v.id) == "number" then
            return v.id
        end
    end
    return nil
end
local function heldText()
    local id = heldId()
    local t = "sel=" .. (id and itemLabel(id) or "?")
    local w = Log.Wear
    if w and (w.hand or w.back) then
        t = t .. " hand=" .. (w.hand and itemLabel(w.hand) or "-") .. " back=" .. (w.back and itemLabel(w.back) or "-")
    end
    return t
end

-- Peran item: "Flamethrower" / "Fuel Pack" dari nama ItemDB.
-- Kalau nama tidak terbaca, dugaan dari Net.wear: item di tangan = Flamethrower, di punggung = Fuel Pack.
local function weaponRole(id)
    if type(id) ~= "number" then return nil end
    local nm = nameOf(ItemDB[id])
    if nm then
        nm = nm:lower()
        if nm:find("flame", 1, true) then return "Flamethrower" end
        if nm:find("fuel", 1, true) then return "Fuel Pack" end
        return nil
    end
    local w = Log.Wear or {}
    if id == w.hand then return "Flamethrower (dugaan)" end
    if id == w.back then return "Fuel Pack (dugaan)" end
    return nil
end
local function isWeaponHeld()
    local ids = { heldId(), Log.Wear and Log.Wear.hand, Log.Wear and Log.Wear.back }
    local known = false
    for _, id in ipairs(ids) do
        local nm = id and nameOf(ItemDB[id])
        if nm then
            known = true
            nm = nm:lower()
            if nm:find("flame", 1, true) or nm:find("fuel", 1, true) then return true end
        end
    end
    return not known -- nama tidak terbaca: jangan sembunyikan apa pun
end

-- ---------- ItemDB cadangan ----------
local function dbCount()
    local src = Session.ItemDBSource
    local n = 0
    if type(src) == "table" then for _ in pairs(src) do n = n + 1 end end
    return n
end
local function scoreDB(v, want)
    local checked, entries, named = 0, 0, 0
    for id, it in pairs(v) do
        checked = checked + 1
        if type(id) == "number" and id >= 0 and id % 1 == 0 and type(it) == "table" then
            entries = entries + 1
            if nameOf(it) then named = named + 1 end
        end
        if checked >= 400 then break end
    end
    if entries < 10 or named / entries < 0.6 then return 0, 0 end
    local total, bonus = 0, 0
    for id, it in pairs(v) do
        if type(id) == "number" and type(it) == "table" then total = total + 1 end
        if total >= 5000 then break end
    end
    for _, id in ipairs(want) do
        if type(rawget(v, id)) == "table" then bonus = bonus + 1 end
    end
    return total + bonus * 100000, bonus
end
function Log.findDB(force)
    if not force and dbCount() > 0 then return true end
    if Log.FindingDB then return false end
    Log.FindingDB = true
    local want = {}
    local w = Log.Wear or {}
    for _, id in ipairs({ w.hand, w.back, heldId(), 1746, 1748 }) do
        if type(id) == "number" then want[#want + 1] = id end
    end
    local ok, objs = pcall(getgc or function() error("getgc tidak ada") end, true)
    local best, bestScore, bestBonus
    if ok and type(objs) == "table" then
        local n = 0
        for _, v in pairs(objs) do
            n = n + 1
            if n % 3000 == 0 then task.wait() end
            if type(v) == "table" and not rawequal(v, Session.ItemDBSource) then
                local okk, score, bonus = pcall(scoreDB, v, want)
                if okk and score > 0 and (not bestScore or score > bestScore) then
                    best, bestScore, bestBonus = v, score, bonus
                end
            end
        end
    end
    Log.FindingDB = false
    if best and (bestBonus > 0 or bestScore >= 50) then
        Session.ItemDBSource = best
        local count = dbCount()
        local function nm(id)
            return tostring(nameOf(best[id]))
        end
        Log.note(("ItemDB ditemukan: %d entri | #1746=%s #1748=%s"):format(count, nm(1746), nm(1748)))
        return true
    end
    Log.note("ItemDB belum ketemu lewat pencarian cadangan" .. (ok and "" or " (getgc tidak tersedia)"))
    return false
end

-- ---------- pencatat ----------
local function addLine(dir, chan, text)
    if not Log.On then return end
    if Log.HideNoise and Log.Noise[chan] then return end
    if Log.Filter and not isWeaponHeld() then return end
    -- batasi spam: channel yang > 15 kali/detik dibisukan 8 detik
    local now = os.clock()
    local r = Log.Rate[chan]
    if not r then r = { t = now, n = 0, mute = 0 }; Log.Rate[chan] = r end
    if now < r.mute then Log.Dropped[chan] = (Log.Dropped[chan] or 0) + 1 return end
    if now - r.t > 1 then r.t, r.n = now, 0 end
    r.n = r.n + 1
    if r.n > 15 then
        r.mute = now + 8
        text = text .. "  [channel ini terlalu ramai, dibisukan 8 detik]"
    end
    local s = playerState()
    local pos = s and ("(%.1f,%.1f f=%s)"):format(s.x, s.y, tostring(s.facing)) or "(?)"
    local line = ("%7.2f %-4s %-18s %s | pos%s | pegang=%s"):format(now - Log.T0, dir, chan, text, pos, heldText())
    Log.Lines[#Log.Lines + 1] = line
    Log.Total = Log.Total + 1
    if #Log.Lines > Log.Max then table.remove(Log.Lines, 1) end
end
-- baris catatan tanpa filter/rate (info, hasil tombol)
function Log.note(text)
    Log.Lines[#Log.Lines + 1] = ("%7.2f INFO %s"):format(os.clock() - Log.T0, text)
    Log.Total = Log.Total + 1
    if #Log.Lines > Log.Max then table.remove(Log.Lines, 1) end
    print("[n4th-log] " .. text)
end
local note = Log.note

-- ---------- notifikasi & log pemakaian senjata ----------
local function notify(title, content)
    pcall(function()
        WindUI:Notify({ Title = title, Content = content, Duration = 2.5, Icon = "flame" })
    end)
end
-- kind: "pukul" (paket pukulan terkirim), "stok" (jumlah item berkurang), "tile" (tile berubah saat pegang senjata)
function Log.useEvent(kind, role, text)
    local now = os.clock()
    Log.Use[kind] = (Log.Use[kind] or 0) + 1
    local s = playerState()
    local pos = s and ("(%.1f,%.1f f=%s)"):format(s.x, s.y, tostring(s.facing)) or "(?)"
    local line = ("%7.2f PAKAI %-6s %s | %s | pos%s"):format(now - Log.T0, kind, role, text, pos)
    Log.Lines[#Log.Lines + 1] = line
    Log.Total = Log.Total + 1
    if #Log.Lines > Log.Max then table.remove(Log.Lines, 1) end
    print("[n4th-log] " .. line)
    if Log.Notify then
        local last = Log.LastNotify[kind] or -10
        if now - last >= 0.8 then
            Log.LastNotify[kind] = now
            if kind == "stok" then
                notify(role .. " terpakai", text)
            elseif kind == "pukul" then
                notify(role .. " dipakai (pukulan ke-" .. Log.Use[kind] .. ")", text:sub(1, 90))
            else
                notify(role .. ": " .. kind, text:sub(1, 90))
            end
        end
    end
end
-- dipanggil dari hook saat paket pukulan dikirim
function Log.onHit(chan, ...)
    local w = Log.Wear or {}
    local role = weaponRole(heldId()) or weaponRole(w.hand)
    if not role then return end
    Log.useEvent("pukul", role, chan .. " " .. packArgs(...):sub(1, 120))
end

-- ---------- hook paket keluar (Net.*.send, Net.call) ----------
local function wrapFn(chan, owner, key)
    local orig = rawget(owner, key)
    if type(orig) ~= "function" or Log.Wrapped[orig] then return false end
    Log.Wrapped[orig] = true
    local function report(...)
        if not alive() then return end
        if chan == "Net.wear" then -- selalu catat apa yang dipakai di tangan/punggung
            local t = ...
            if type(t) == "table" then
                Log.Wear = { hand = rawget(t, "hand"), back = rawget(t, "back"), head = rawget(t, "head"), body = rawget(t, "body") }
            end
        end
        if chan == "Net.punch" or chan == "Net.act" then pcall(Log.onHit, chan, ...) end
        if Log.On then pcall(addLine, "OUT", chan, packArgs(...)) end
    end
    if type(hookfunction) == "function" then
        local old
        local ok = pcall(function()
            old = hookfunction(orig, function(...)
                report(...)
                return old(...)
            end)
        end)
        if ok and type(old) == "function" then return true end
    end
    local ok = pcall(function()
        owner[key] = function(...)
            report(...)
            return orig(...)
        end
    end)
    return ok
end

function Log.hookNet()
    if not (NetOk and type(Net) == "table") then note("Net tidak ditemukan: paket game tidak bisa dicatat") return end
    local n = 0
    for k, v in pairs(Net) do
        if type(v) == "table" and type(rawget(v, "send")) == "function" then
            if wrapFn("Net." .. tostring(k), v, "send") then n = n + 1 end
        end
    end
    if type(rawget(Net, "call")) == "function" and wrapFn("Net.call", Net, "call") then n = n + 1 end
    note(("hook paket keluar terpasang: %d"):format(n))
end

-- ---------- paket masuk (Net.on) ----------
function Log.listen()
    if not (NetOk and type(Net) == "table" and type(Net.on) == "function" and type(Net.EVENTS) == "table") then return end
    local worldTag = function()
        local w = Log.World
        return w and rawget(w, "name") or ""
    end
    local n = 0
    for name in pairs(Net.EVENTS) do
        if not Log.Listened[name] then
            Log.Listened[name] = true
            local ok = pcall(Net.on, name, function(...)
                if Log.On and Log.Incoming and alive() then pcall(addLine, "IN", tostring(name), packArgs(...)) end
            end, worldTag)
            if ok then n = n + 1 end
        end
    end
    note(("listener paket masuk terpasang: %d"):format(n))
end

-- ---------- remote mentah (opsional) ----------
function Log.hookRaw()
    if Log.RawHooked then return end
    if type(hookmetamethod) ~= "function" or type(getnamecallmethod) ~= "function" then
        note("hookmetamethod tidak tersedia di executor ini") return
    end
    local old
    local ok = pcall(function()
        old = hookmetamethod(game, "__namecall", function(self, ...)
            local m = getnamecallmethod()
            if Log.On and Log.Raw and alive() and (m == "FireServer" or m == "InvokeServer") then
                local args = packArgs(...)
                local okn, nm = pcall(function() return self.Name end)
                task.defer(addLine, "RAW", (okn and nm or "?") .. ":" .. m, args)
            end
            return old(self, ...)
        end)
    end)
    Log.RawHooked = ok
    note(ok and "hook remote mentah terpasang" or "hook remote mentah gagal")
end

-- ---------- perubahan stok & tile ----------
local function invSnapshot()
    local inv, snap = Log.Inv, {}
    if not inv then return snap end
    for _, slot in ipairs(inv.slots) do
        if type(slot.id) == "number" and (slot.n or 0) > 0 then
            snap[slot.id] = (snap[slot.id] or 0) + slot.n
        end
    end
    return snap
end
local function tileSnapshot()
    local w, s, snap = Log.World, playerState(), {}
    if not (w and s) then return snap end
    local cx, cy = math.floor(s.x), math.floor(s.y - 0.475)
    for _, layer in ipairs({ "fg", "bg" }) do
        local grid = rawget(w, layer)
        for y = cy - 8, cy + 8 do
            local row = grid and grid[y]
            if row then
                for x = cx - 8, cx + 8 do
                    snap[layer .. ":" .. x .. "," .. y] = row[x] or 0
                end
            end
        end
    end
    return snap
end
function Log.rebase()
    Log.PrevInv, Log.PrevTile = invSnapshot(), tileSnapshot()
end
task.spawn(function()
    while alive() do
        task.wait(0.1)
        if Log.On and Log.Diff then
            local okk, err = pcall(function()
                local inv = invSnapshot()
                local prev = Log.PrevInv or inv
                local ids = {}
                for id in pairs(inv) do ids[id] = true end
                for id in pairs(prev) do ids[id] = true end
                for id in pairs(ids) do
                    local a, b = prev[id] or 0, inv[id] or 0
                    if a ~= b then addLine("STOK", itemLabel(id), ("%d -> %d (%+d)"):format(a, b, b - a)) end
                end
                Log.PrevInv = inv
                local tiles = tileSnapshot()
                local pt = Log.PrevTile or tiles
                local c = 0
                for key, id in pairs(tiles) do
                    local old = pt[key]
                    if old ~= nil and old ~= id then
                        c = c + 1
                        if c <= 12 then addLine("TILE", key, itemLabel(old) .. " -> " .. itemLabel(id)) end
                    end
                end
                if c > 12 then addLine("TILE", "...", ("%d tile berubah sekaligus"):format(c)) end
                if c > 0 then
                    local w = Log.Wear or {}
                    local role = weaponRole(heldId()) or weaponRole(w.hand)
                    if role then Log.useEvent("tile", role, ("%d tile berubah di sekitar karakter"):format(c)) end
                end
                Log.PrevTile = tiles
            end)
            if not okk then Log.DiffErr = tostring(err) end
        end
    end
end)

-- pemantau stok senjata: selalu jalan (tidak perlu Mulai log), memberi PAKAI saat jumlah item berkurang
task.spawn(function()
    while alive() do
        task.wait(0.1)
        pcall(function()
            if not Log.Inv then return end
            local ids = {}
            local w = Log.Wear or {}
            for _, id in ipairs({ w.hand, w.back, heldId() }) do if id then ids[id] = true end end
            local snap = invSnapshot()
            for id in pairs(ids) do
                local role = weaponRole(id)
                if role then
                    local n = snap[id] or 0
                    local prev = Log.WStock[id]
                    if prev and n < prev then
                        Log.useEvent("stok", role, ("%s: %d -> %d (%+d)"):format(itemLabel(id), prev, n, n - prev))
                    end
                    Log.WStock[id] = n
                end
            end
        end)
    end
end)

-- ---------- info (tombol) ----------
function Log.infoItems()
    local src = Session.ItemDBSource
    local total, found = 0, 0
    local function dump(id, it, why)
        local keys = {}
        for k, v in pairs(it) do keys[#keys + 1] = tostring(k) .. "=" .. ser(v, 2) end
        table.sort(keys)
        note(("ITEM #%s %s [%s]: %s"):format(tostring(id), tostring(nameOf(it)), why, table.concat(keys, ", ")))
    end
    if type(src) == "table" then
        for id, it in pairs(src) do
            total = total + 1
            if type(it) == "table" then
                local nm = nameOf(it)
                nm = nm and nm:lower() or ""
                if nm:find("flame", 1, true) or nm:find("fuel", 1, true) then
                    found = found + 1
                    dump(id, it, "cocok nama")
                end
            end
        end
    end
    -- item yang terbukti dipakai (dari paket Net.wear) dan item terpilih di tas, apa pun namanya
    local ids = {}
    local w = Log.Wear or {}
    for _, id in ipairs({ w.hand, w.back, heldId() }) do if id then ids[id] = true end end
    for id in pairs(ids) do
        local it = src and src[id]
        if type(it) == "table" then dump(id, it, "dipakai/dipegang") else note(("ITEM #%s tidak ada di ItemDB (entri total %d)"):format(tostring(id), total)) end
    end
    if found == 0 then note(("tidak ada item bernama flame/fuel (ItemDB berisi %d entri)"):format(total)) end
end
function Log.infoInv()
    local inv = Log.Inv
    if not inv then note("Inventory belum ketemu (tekan Cari ulang referensi)") return end
    local keys = {}
    for k, v in pairs(inv) do
        if type(v) ~= "function" and k ~= "slots" then keys[#keys + 1] = tostring(k) .. "=" .. ser(v, 2) end
    end
    table.sort(keys)
    note("INV field: " .. table.concat(keys, ", "))
    note("INV pegang terbaca: " .. heldText())
    local items = {}
    for _, slot in ipairs(inv.slots) do
        if type(slot.id) == "number" and (slot.n or 0) > 0 then items[#items + 1] = itemLabel(slot.id) .. "x" .. slot.n end
    end
    note("INV isi: " .. table.concat(items, ", "):sub(1, 600))
end
function Log.infoNet()
    if not (NetOk and type(Net) == "table") then note("Net tidak ada") return end
    local ch = {}
    for k, v in pairs(Net) do
        if type(v) == "table" and type(rawget(v, "send")) == "function" then ch[#ch + 1] = tostring(k) end
    end
    table.sort(ch)
    note("Net pengirim: " .. table.concat(ch, ", "))
    local ev = {}
    if type(Net.EVENTS) == "table" then for k in pairs(Net.EVENTS) do ev[#ev + 1] = tostring(k) end end
    table.sort(ev)
    note("Net event masuk: " .. table.concat(ev, ", "))
end

-- ---------- refresh dari GitHub ----------
local REFRESH_URL = "https://raw.githubusercontent.com/mathwsst-png/testing/main/n4th-main.lua"
local function remoteSource()
    -- ?t= supaya tidak terbawa cache lama
    local ok, src = pcall(Session.download, REFRESH_URL .. "?t=" .. tostring(os.time()))
    if not ok then return nil, tostring(src) end
    return src
end
local function buildOf(src)
    local last
    for b in src:gmatch('Session%.Build%s*=%s*"([^"]+)"') do last = b end
    return last
end
function Log.refresh()
    note("refresh: mengunduh n4th-main.lua dari GitHub...")
    local src, err = remoteSource()
    if not src then note("refresh GAGAL unduh: " .. tostring(err) .. " (script sekarang tetap jalan)") return end
    local remoteBuild = buildOf(src)
    if remoteBuild == Session.Build then
        note("sudah versi terbaru (" .. tostring(Session.Build) .. ")")
        return
    end
    local fn, cerr = loadstring(src, "n4th-main")
    if type(fn) ~= "function" then note("refresh GAGAL compile: " .. tostring(cerr) .. " (script sekarang tetap jalan)") return end
    note(("update ditemukan: %s -> %s, memuat ulang..."):format(tostring(Session.Build), tostring(remoteBuild)))
    task.defer(fn) -- skrip baru menutup menu lama sendiri
end

-- ---------- UI: hanya satu tab ----------
Session.InitStep = "membuat menu log"
local Window = WindUI:CreateWindow({
    Title = "n4th log",
    Icon = "flame",
    Author = "Log Flamethrower & Fuel Pack",
    Folder = "n4thLog",
    Size = UDim2.fromOffset(640, 380),
    Theme = "Dark",
    Transparent = true,
    SideBarWidth = 150,
    ToggleKey = Enum.KeyCode.Insert,
})
local Tab = Window:Tab({ Title = "Log Senjata", Icon = "flame" })

Tab:Button({
    Title = "Refresh (update terbaru)",
    Desc = "Unduh n4th-main.lua terbaru dari GitHub. Kalau versinya beda, script dimuat ulang otomatis. Kalau unduhan gagal, script yang sekarang tetap jalan.",
    Callback = function() task.spawn(Log.refresh) end,
})
local StatusP = Tab:Paragraph({ Title = "Status", Desc = "Log mati. Nyalakan 'Mulai log', pegang Flamethrower atau Fuel Pack, lalu pukul block." })
local LogP = Tab:Paragraph({ Title = "Log terbaru", Desc = "-" })

Tab:Toggle({
    Title = "Notifikasi saat Flamethrower / Fuel Pack dipakai",
    Desc = "Muncul notif tiap pukulan dan tiap Fuel Pack berkurang. Barisnya juga masuk log sebagai PAKAI, walau Mulai log belum menyala.",
    Value = true,
    Callback = function(on) Log.Notify = on end,
})
Tab:Toggle({
    Title = "Mulai log",
    Desc = "Catat paket keluar/masuk, stok, dan perubahan tile di sekitar karakter. Tidak mengirim apa pun ke server.",
    Value = false,
    Callback = function(on)
        Log.On = on
        if on then
            Log.T0 = os.clock()
            task.spawn(function()
                if not (Log.Inv and Log.World and Log.StateFn) then Log.scan() end
                Log.rebase()
            end)
        end
    end,
})
Tab:Toggle({
    Title = "Sembunyikan Net.move dan broadcast chat",
    Desc = "Net.move terkirim tiap detik dan membuat log penuh. Matikan kalau mau lihat semuanya.",
    Value = true,
    Callback = function(on) Log.HideNoise = on end,
})
Tab:Toggle({
    Title = "Hanya saat pegang Flamethrower / Fuel Pack",
    Desc = "Sembunyikan log kalau item yang dipegang bukan keduanya. Kalau item dipegang tidak terbaca, semua tetap dicatat.",
    Value = false,
    Callback = function(on) Log.Filter = on end,
})
Tab:Toggle({
    Title = "Catat paket masuk dari server",
    Desc = "Respon server (efek api, retak block, dll)",
    Value = true,
    Callback = function(on) Log.Incoming = on end,
})
Tab:Toggle({
    Title = "Catat perubahan stok & tile",
    Desc = "Selisih jumlah item di tas dan tile yang berubah di sekitar karakter (radius 8)",
    Value = true,
    Callback = function(on) Log.Diff = on if on then Log.rebase() end end,
})
Tab:Toggle({
    Title = "Catat remote mentah (FireServer)",
    Desc = "Cadangan kalau paket tidak muncul lewat Net. Bisa ramai.",
    Value = false,
    Callback = function(on) Log.Raw = on if on then Log.hookRaw() end end,
})
Tab:Button({ Title = "Cari ulang ItemDB", Desc = "Pindai memori game untuk database item (nama item). Jalankan kalau nama item masih tampil sebagai #id",
    Callback = function() task.spawn(function() Log.findDB(true) end) end })
Tab:Button({ Title = "Info item Flamethrower / Fuel Pack", Desc = "Tulis semua data item dari ItemDB ke log (mencari ItemDB dulu kalau kosong)",
    Callback = function()
        task.spawn(function()
            Log.findDB()
            pcall(Log.infoItems)
        end)
    end })
Tab:Button({ Title = "Info Inventory dan item dipegang", Desc = "Lihat field inventory dan item yang terbaca sebagai dipegang",
    Callback = function() pcall(Log.infoInv) end })
Tab:Button({ Title = "Daftar paket Net", Desc = "Nama semua pengirim dan event Net",
    Callback = function() pcall(Log.infoNet) end })
Tab:Button({ Title = "Cari ulang referensi game", Desc = "Inventory, world, dan posisi pemain",
    Callback = function()
        Log.Inv, Log.World, Log.StateFn = nil, nil, nil
        task.spawn(function()
            Log.scan()
            note(("referensi: inventory=%s world=%s posisi=%s"):format(
                tostring(Log.Inv ~= nil), tostring(Log.World ~= nil), tostring(Log.StateFn ~= nil)))
        end)
    end })
Tab:Button({ Title = "Simpan log ke file", Desc = "workspace/n4thLog/log_senjata.txt",
    Callback = function()
        local text = table.concat(Log.Lines, "\n")
        local ok, err = pcall(function()
            if type(makefolder) == "function" then pcall(makefolder, "n4thLog") end
            writefile("n4thLog/log_senjata.txt", text)
        end)
        note(ok and ("log disimpan (%d baris) ke n4thLog/log_senjata.txt"):format(#Log.Lines) or ("gagal simpan: " .. tostring(err)))
    end })
Tab:Button({ Title = "Salin log ke clipboard", Desc = "Tempel di chat untuk dikirim",
    Callback = function()
        local ok = type(setclipboard) == "function" and pcall(setclipboard, table.concat(Log.Lines, "\n"))
        note(ok and ("log disalin (%d baris)"):format(#Log.Lines) or "setclipboard tidak tersedia, pakai Simpan ke file")
    end })
Tab:Button({ Title = "Bersihkan log",
    Callback = function() Log.Lines, Log.Total = {}, 0 Log.Rate, Log.Dropped = {}, {} end })

task.spawn(function()
    while alive() do
        task.wait(0.5)
        pcall(function()
            local mute = {}
            for ch, n in pairs(Log.Dropped) do mute[#mute + 1] = ch .. ":" .. n end
            StatusP:SetDesc(("%s | baris: %d | pegang: %s | ItemDB=%d entri | pakai: pukul=%d stok=%d tile=%d | referensi inv=%s world=%s pos=%s%s%s"):format(
                Log.On and "LOG JALAN" or "log mati", Log.Total, heldText(), dbCount(),
                Log.Use.pukul or 0, Log.Use.stok or 0, Log.Use.tile or 0,
                tostring(Log.Inv ~= nil), tostring(Log.World ~= nil), tostring(Log.StateFn ~= nil),
                #mute > 0 and (" | dibuang karena ramai: " .. table.concat(mute, ", ")) or "",
                Log.DiffErr and (" | error diff: " .. Log.DiffErr) or ""))
            local from = math.max(1, #Log.Lines - 17)
            local out = {}
            for i = from, #Log.Lines do out[#out + 1] = Log.Lines[i] end
            LogP:SetDesc(#out > 0 and table.concat(out, "\n") or "-")
        end)
    end
end)

-- ---------- pasang hook ----------
task.spawn(function()
    Log.scan()
    pcall(Log.hookNet)
    pcall(Log.listen)
    note(("siap. referensi: inventory=%s world=%s posisi=%s"):format(
        tostring(Log.Inv ~= nil), tostring(Log.World ~= nil), tostring(Log.StateFn ~= nil)))
    -- ItemDB kosong: cari lewat pemindaian cadangan, ulangi beberapa kali
    local tries = 0
    while alive() and dbCount() == 0 and tries < 5 do
        tries = tries + 1
        if Log.findDB() then break end
        task.wait(10)
    end
    -- cek diam-diam: hanya memberi tahu, tidak memuat ulang sendiri
    local src = remoteSource()
    local rb = src and buildOf(src)
    if rb and rb ~= Session.Build then note(("ada versi baru di GitHub (%s). Tekan Refresh."):format(rb)) end
end)

function Session.Cleanup()
    Log.On = false
    Log.Notify = false
    pcall(function() Window:Destroy() end)
end
Session.Ready = true
Session.InitStep = "siap"
print("[n4th-log] siap, build " .. Session.Build)
