--[[
    PASSIVE SCANNER v1.3.0
    Tujuan:
      - Memindai script/module yang terlihat dari sisi client.
      - Mencari indikasi Kick, Disconnect, Teleport, Shutdown, dan pola timer.
      - Mencari KANDIDAT TIMER AUTO-KELUAR (Kick/Teleport + wait/delay/ambang waktu).
      - Memeriksa nama Remote/Value/Attribute yang berbau kick/afk/session/timer.
    Catatan:
      - Tidak melakukan Kick, Teleport, Rejoin, atau mengubah game.
      - Client tidak dapat membaca ServerScriptService/server source.
      - Pembacaan Source/decompile bergantung pada kemampuan executor.
]]

local SCANNER_VERSION = "v1.3.0" -- Versi UI scanner.
local AUTO_START_WATCH = true -- true: mode WATCH langsung aktif saat script dijalankan (ubah ke false untuk menyalakan manual).
local SCANNER_UPDATE_URL = "https://raw.githubusercontent.com/mathwsst-png/testing/refs/heads/main/n4th-main.lua"

local Players = game:GetService("Players")
local CoreGui = game:GetService("CoreGui")
local LocalPlayer = Players.LocalPlayer

local ENV = (getgenv and getgenv()) or _G
if ENV.__PassiveScanner and ENV.__PassiveScanner.Cleanup then
    pcall(ENV.__PassiveScanner.Cleanup)
end

local Scanner = {
    Running = false,
    Logs = {},
    Connections = {},
    Gui = nil,
    Results = {},
    LastReport = nil,
}
ENV.__PassiveScanner = Scanner

local SEVERITY_RANK = {TINGGI = 1, SEDANG = 2, RENDAH = 3, INFO = 4}

local function addLog(message)
    local line = os.date("%H:%M:%S") .. "  " .. tostring(message)
    table.insert(Scanner.Logs, line)
    if #Scanner.Logs > 250 then
        table.remove(Scanner.Logs, 1)
    end
    if Scanner.RefreshLog then
        pcall(Scanner.RefreshLog)
    end
    print("[SCANNER] " .. tostring(message))
end

local function safeFullName(obj)
    local ok, result = pcall(function()
        return obj:GetFullName()
    end)
    return ok and result or tostring(obj)
end

local function formatSeconds(n)
    n = tonumber(n) or 0
    if n >= 3600 then
        return string.format("%gs (%.2g jam)", n, n / 3600)
    elseif n >= 60 then
        return string.format("%gs (%.3g menit)", n, n / 60)
    end
    return string.format("%gs", n)
end

local function getSource(scriptObject)
    -- Script.Source biasanya dibatasi. Gunakan hanya jika executor mengizinkan.
    local ok, source = pcall(function()
        return scriptObject.Source
    end)
    if ok and type(source) == "string" and #source > 0 then
        return source, "Source"
    end

    -- Beberapa executor menyediakan decompile; hasilnya tetap hanya dibaca.
    if type(decompile) == "function" then
        local ok2, result = pcall(decompile, scriptObject)
        if ok2 and type(result) == "string" and #result > 0 then
            return result, "decompile"
        end
    end

    return nil, "source tidak dapat dibaca"
end

local PATTERNS = {
    -- Perbaikan v1.2.4: pola lama "%.Kick" tidak menangkap player:Kick(...). Sekarang ":" dan "." sama-sama dicocokkan.
    {name = "Kick", pattern = "[:%.]%s*Kick%s*%(", severity = "TINGGI",
     explanation = "Ada pemanggilan method Kick pada source."},
    {name = "Kick by name", pattern = "[^:%.%w_][Kk]ick%w*%s*%(",
     severity = "SEDANG", explanation = "Ada fungsi bernama kick (perlu verifikasi manual)."},
    {name = "Shutdown", pattern = "[:%.]%s*Shutdown%s*%(",
     severity = "TINGGI", explanation = "Ada pemanggilan Shutdown (menutup server/game)."},
    {name = "Teleport", pattern = "TeleportService%s*:%s*Teleport",
     severity = "SEDANG", explanation = "Ada pemanggilan TeleportService:Teleport*."},
    {name = "TeleportAsync", pattern = "TeleportAsync%s*%(",
     severity = "SEDANG", explanation = "Ada pemanggilan TeleportAsync."},
    {name = "Disconnect", pattern = "Disconnect%s*%(",
     severity = "RENDAH", explanation = "Ada pemanggilan Disconnect; biasanya hanya memutus koneksi event."},
    {name = "Error/disconnect UI", pattern = "ErrorMessageChanged",
     severity = "RENDAH", explanation = "Script memantau perubahan pesan error/disconnect."},
    {name = "WorldClosed", pattern = "WorldClosed",
     severity = "RENDAH", explanation = "Script merujuk event WorldClosed."},
    {name = "Kata kunci AFK/session", pattern = "[Aa][Ff][Kk]",
     severity = "INFO", explanation = "Ada kata AFK; bisa terkait sistem idle."},
    {name = "Kata kunci session/playtime", pattern = "[Ss]ession[%w_]*[Tt]ime",
     severity = "INFO", explanation = "Ada penghitung durasi sesi."},
}

local KICKLIKE = {
    ["Kick"] = true, ["Kick by name"] = true, ["Shutdown"] = true,
    ["Teleport"] = true, ["TeleportAsync"] = true,
}

local function excerpt(source, position)
    local startAt = math.max(1, position - 100)
    local endAt = math.min(#source, position + 180)
    local text = source:sub(startAt, endAt):gsub("[\r\n]+", " ")
    return text
end

-- Cari petunjuk timer di sekitar pemanggilan Kick/Teleport/Shutdown.
local TIMER_KEYWORDS = {
    {"AFK", "AFK"}, {"[Ii]dle", "idle"}, {"[Ss]ession", "session"},
    {"[Pp]lay[Tt]ime", "playtime"}, {"[Tt]ime[Ll]imit", "timelimit"},
    {"[Mm]ax[Tt]ime", "maxtime"}, {"[Ii]nactiv", "inactive"},
    {"[Ll]ifetime", "lifetime"}, {"[Cc]ountdown", "countdown"},
    {"[Aa]uto[Kk]ick", "autokick"},
}

local function findTimerHints(source, position)
    local window = source:sub(math.max(1, position - 1500), math.min(#source, position + 200))
    local hints, seen = {}, {}
    local hasNumeric, hasTime, hasKeyword = false, false, false
    local function add(text)
        if not seen[text] then
            seen[text] = true
            table.insert(hints, text)
        end
    end

    for _, pat in ipairs({"wait%s*%(%s*([%d%.]+)", "[Dd]elay%s*%(%s*([%d%.]+)"}) do
        for number in window:gmatch(pat) do
            local n = tonumber(number)
            if n and n >= 10 then
                add("wait/delay " .. formatSeconds(n))
                hasNumeric = true
            end
        end
    end
    for op, number in window:gmatch("([<>]=?)%s*([%d%.]+)") do
        local n = tonumber(number)
        if n and n >= 60 then
            add("ambang " .. op .. " " .. formatSeconds(n))
            hasNumeric = true
        end
    end
    for a, b in window:gmatch("(%d+)%s*%*%s*(%d+)") do
        local n = tonumber(a) * tonumber(b)
        if n >= 60 then
            add("hitungan " .. a .. "*" .. b .. " = " .. formatSeconds(n))
            hasNumeric = true
        end
    end
    if window:find("tick%s*%(") or window:find("os%.time") or window:find("os%.clock")
        or window:find("DistributedGameTime") or window:find("GetServerTimeNow") then
        add("memakai fungsi waktu (tick/os.time/dll)")
        hasTime = true
    end
    for _, kw in ipairs(TIMER_KEYWORDS) do
        if window:find(kw[1]) then
            add("kata kunci: " .. kw[2])
            hasKeyword = true
        end
    end

    local severity = (hasNumeric or hasKeyword) and "TINGGI" or (hasTime and "SEDANG" or nil)
    return hints, severity
end

local function analyzeSource(scriptObject, source, sourceType)
    local found = {}
    local hasKickLike = false
    for _, item in ipairs(PATTERNS) do
        local startAt = 1
        while true do
            local s, e = source:find(item.pattern, startAt)
            if not s then break end
            table.insert(found, {
                name = item.name,
                severity = item.severity,
                explanation = item.explanation,
                excerpt = excerpt(source, s),
                position = s,
            })
            if KICKLIKE[item.name] then hasKickLike = true end
            startAt = e + 1
        end
    end

    -- Hubungkan Kick/Teleport/Shutdown dengan petunjuk timer di sekitarnya.
    local candidateAdded = false
    local extra = {}
    for _, hit in ipairs(found) do
        if KICKLIKE[hit.name] then
            local hints, severity = findTimerHints(source, hit.position)
            if severity then
                candidateAdded = true
                table.insert(extra, {
                    name = "KANDIDAT TIMER AUTO-KELUAR",
                    severity = severity,
                    explanation = "Pemanggilan " .. hit.name .. " berdekatan dengan penanda waktu. Kemungkinan sistem keluar otomatis.",
                    excerpt = "Petunjuk: " .. table.concat(hints, "; ") .. " || Kode: " .. hit.excerpt,
                    position = hit.position,
                })
            end
        end
    end
    for _, hit in ipairs(extra) do table.insert(found, hit) end

    -- Cari indikasi loop/timer. Ini bukan bukti bahwa loop menjalankan Kick.
    local hasLoop = source:find("while%s+true") or source:find("while%s+[%w_%.]+%s+do")
    local waits, longWaits = {}, {}
    for _, pat in ipairs({"task%.wait%s*%(%s*([%d%.]+)", "wait%s*%(%s*([%d%.]+)", "task%.delay%s*%(%s*([%d%.]+)"}) do
        for number in source:gmatch(pat) do
            local n = tonumber(number)
            if n then
                table.insert(waits, n)
                if n >= 60 then table.insert(longWaits, n) end
            end
        end
    end

    if hasKickLike and not candidateAdded and #longWaits > 0 then
        table.sort(longWaits)
        local shown = {}
        for _, n in ipairs(longWaits) do table.insert(shown, formatSeconds(n)) end
        table.insert(found, {
            name = "Kick/Teleport + wait panjang (script sama)",
            severity = "SEDANG",
            explanation = "Script punya Kick/Teleport dan juga wait/delay >= 60 detik, tetapi tidak berdekatan. Perlu dicek manual.",
            excerpt = "Nilai wait panjang: " .. table.concat(shown, ", "),
            position = 0,
        })
    end

    if hasLoop and #waits > 0 then
        local unique = {}
        for _, n in ipairs(waits) do
            unique[tostring(n)] = true
        end
        local values = {}
        for n in pairs(unique) do table.insert(values, n) end
        table.sort(values, function(a, b) return tonumber(a) < tonumber(b) end)
        table.insert(found, {
            name = "Pola loop + timer",
            severity = "INFO",
            explanation = "Ditemukan loop dan nilai delay/wait.",
            excerpt = "wait/delay: " .. table.concat(values, ", ") .. " detik",
            position = 0,
        })
    end

    local counts = {}
    for _, hit in ipairs(found) do
        table.insert(Scanner.Results, {
            script = safeFullName(scriptObject),
            class = scriptObject.ClassName,
            sourceType = sourceType,
            hit = hit,
        })
        -- Hanya temuan penting yang dicatat satu per satu di log.
        if hit.severity == "TINGGI" or hit.severity == "SEDANG" then
            addLog("[" .. hit.severity .. "] " .. hit.name .. " | " .. safeFullName(scriptObject))
        else
            counts[hit.name] = (counts[hit.name] or 0) + 1
        end
    end
end

-- Pemeriksaan nama instance (server script tidak terlihat, tetapi Remote/Value/Attribute sering terlihat).
local NAME_KEYS = {
    {"autokick", "TINGGI"}, {"kick", "SEDANG"}, {"afk", "SEDANG"}, {"idle", "SEDANG"},
    {"session", "SEDANG"}, {"rejoin", "SEDANG"}, {"shutdown", "SEDANG"}, {"autoexit", "SEDANG"},
    {"timelimit", "SEDANG"}, {"serverlife", "SEDANG"}, {"timeleft", "INFO"}, {"countdown", "INFO"},
    {"playtime", "INFO"}, {"maxtime", "INFO"}, {"timer", "INFO"},
}

local function matchNameKey(text)
    text = tostring(text):lower()
    for _, item in ipairs(NAME_KEYS) do
        if text:find(item[1], 1, true) then
            return item[1], item[2]
        end
    end
    return nil
end

local function scanInstances()
    local roots = {}
    for _, name in ipairs({"ReplicatedStorage", "ReplicatedFirst", "Workspace"}) do
        local ok, svc = pcall(function() return game:GetService(name) end)
        if ok and svc then table.insert(roots, svc) end
    end
    if LocalPlayer then table.insert(roots, LocalPlayer) end

    local count, checked = 0, 0
    local function report(obj, key, severity, what)
        count = count + 1
        local info = obj.ClassName
        if obj:IsA("ValueBase") then
            local okV, v = pcall(function() return obj.Value end)
            if okV then info = info .. " = " .. tostring(v) end
        end
        table.insert(Scanner.Results, {
            script = safeFullName(obj),
            class = obj.ClassName,
            sourceType = "instance",
            hit = {
                name = "Nama mencurigakan (" .. key .. ")",
                severity = severity,
                explanation = what,
                excerpt = info,
                position = 0,
            },
        })
        if severity ~= "INFO" then
            addLog("[" .. severity .. "] Nama '" .. key .. "' | " .. safeFullName(obj))
        end
    end

    for _, root in ipairs(roots) do
        local list = {}
        pcall(function() list = root:GetDescendants() end)
        for _, obj in ipairs(list) do
            checked = checked + 1
            if checked % 400 == 0 then task.wait() end
            if not Scanner.Running then return count end
            local isInteresting = obj:IsA("RemoteEvent") or obj:IsA("RemoteFunction")
                or obj:IsA("BindableEvent") or obj:IsA("BindableFunction")
                or obj:IsA("ValueBase") or obj:IsA("Configuration")
            if isInteresting then
                local key, severity = matchNameKey(obj.Name)
                if key then
                    report(obj, key, severity, "Nama instance berkaitan dengan sistem kick/timer. Dilihat dari nama saja, belum tentu terbukti.")
                end
            end
            if isInteresting or obj:IsA("Folder") or obj:IsA("ModuleScript") then
                local okA, attrs = pcall(function() return obj:GetAttributes() end)
                if okA and type(attrs) == "table" then
                    for attrName, attrValue in pairs(attrs) do
                        local key, severity = matchNameKey(attrName)
                        if key then
                            report(obj, key, severity, "Attribute '" .. tostring(attrName) .. "' = " .. tostring(attrValue))
                        end
                    end
                end
            end
        end
    end
    return count
end

local function getRoots()
    local roots = {}
    local function push(obj)
        if obj then table.insert(roots, obj) end
    end

    push(game:GetService("ReplicatedStorage"))
    push(game:GetService("ReplicatedFirst"))
    push(game:GetService("StarterPlayer"))
    push(game:GetService("StarterGui"))
    push(game:GetService("Workspace"))
    push(game:GetService("Lighting"))
    push(game:GetService("Players"))
    pcall(function() push(LocalPlayer:FindFirstChildOfClass("PlayerGui")) end)

    -- CoreGui berisi UI client; hanya scan yang bisa diakses.
    pcall(function() push(CoreGui) end)

    return roots
end

-- Lewati script bawaan Roblox (DevConsole, PlayerModule, dll) agar laporan tidak penuh noise.
local INTERNAL_SEGMENTS = {"PlayerModule", "RbxCharacterSounds", "PlayerScriptsLoader", "BubbleChat"}

local function isRobloxInternal(obj)
    local ok, name = pcall(function() return obj:GetFullName() end)
    if not ok or type(name) ~= "string" then return false end
    if name:find("CoreGui.RobloxGui", 1, true) == 1 then return true end
    local padded = "." .. name .. "."
    for _, segment in ipairs(INTERNAL_SEGMENTS) do
        if padded:find("." .. segment .. ".", 1, true) then
            return true
        end
    end
    return false
end

local function collectScripts()
    local found, seen = {}, {}
    for _, root in ipairs(getRoots()) do
        local descendants = {}
        pcall(function() descendants = root:GetDescendants() end)
        for _, obj in ipairs(descendants) do
            if (obj:IsA("LocalScript") or obj:IsA("ModuleScript")) and not seen[obj]
                and not isRobloxInternal(obj) then
                seen[obj] = true
                table.insert(found, obj)
            end
        end
        if root:IsA("LocalScript") or root:IsA("ModuleScript") then
            if not seen[root] and not isRobloxInternal(root) then
                seen[root] = true
                table.insert(found, root)
            end
        end
    end
    return found
end

local function trim(text, limit)
    text = tostring(text)
    if #text > limit then
        return text:sub(1, limit) .. "..."
    end
    return text
end

local function buildScanReport(readable, unreadable)
    -- Urutkan: TINGGI -> SEDANG -> RENDAH -> INFO.
    table.sort(Scanner.Results, function(a, b)
        local ra, rb = SEVERITY_RANK[a.hit.severity] or 9, SEVERITY_RANK[b.hit.severity] or 9
        if ra ~= rb then return ra < rb end
        if a.script ~= b.script then return a.script < b.script end
        return (a.hit.position or 0) < (b.hit.position or 0)
    end)

    local totals = {TINGGI = 0, SEDANG = 0, RENDAH = 0, INFO = 0}
    for _, result in ipairs(Scanner.Results) do
        totals[result.hit.severity] = (totals[result.hit.severity] or 0) + 1
    end

    local lines = {
        "PASSIVE SCANNER " .. SCANNER_VERSION .. " - HASIL PEMINDAIAN",
        "Waktu: " .. os.date("%Y-%m-%d %H:%M:%S"),
        "Script terbaca: " .. tostring(readable) .. " | tidak terbaca: " .. tostring(unreadable),
        string.format("Temuan: %d  (TINGGI %d | SEDANG %d | RENDAH %d | INFO %d)",
            #Scanner.Results, totals.TINGGI, totals.SEDANG, totals.RENDAH, totals.INFO),
        string.rep("=", 55),
    }

    if #Scanner.Results == 0 then
        table.insert(lines, "Tidak ada pola yang cocok pada source yang berhasil dibaca.")
    end

    -- Bagian 1: TINGGI dan SEDANG, lengkap dengan potongan kode.
    local condensed, condensedOrder = {}, {}
    local index = 0
    for _, result in ipairs(Scanner.Results) do
        local sev = result.hit.severity
        if sev == "TINGGI" or sev == "SEDANG" then
            index = index + 1
            table.insert(lines, "")
            table.insert(lines, string.format("[%d] [%s] %s", index, sev, result.hit.name))
            table.insert(lines, "Script: " .. result.script .. " (" .. tostring(result.class) .. ", " .. tostring(result.sourceType) .. ")")
            table.insert(lines, "Keterangan: " .. result.hit.explanation)
            table.insert(lines, "Potongan: " .. trim(result.hit.excerpt, 420))
        else
            -- Bagian 2: RENDAH/INFO diringkas satu baris per script + jenis temuan.
            local key = sev .. "|" .. result.script .. "|" .. result.hit.name
            if not condensed[key] then
                condensed[key] = {severity = sev, script = result.script, name = result.hit.name,
                    count = 0, note = result.hit.name == "Pola loop + timer" and result.hit.excerpt or nil}
                table.insert(condensedOrder, key)
            end
            condensed[key].count = condensed[key].count + 1
        end
    end

    if #condensedOrder > 0 then
        table.insert(lines, "")
        table.insert(lines, string.rep("-", 55))
        table.insert(lines, "RINGKASAN TEMUAN RENDAH/INFO (tanpa potongan kode)")
        for _, key in ipairs(condensedOrder) do
            local c = condensed[key]
            local line = string.format("[%s] %dx %s | %s", c.severity, c.count, c.name, c.script)
            if c.note then line = line .. " | " .. trim(c.note, 100) end
            table.insert(lines, line)
        end
    end

    table.insert(lines, "")
    table.insert(lines, "CATATAN: Hasil berupa indikasi pola, bukan bukti pasti. Script server tersembunyi tidak dapat diperiksa dari client.")
    return table.concat(lines, "\n")
end

-- Bersihkan teks agar aman disalin (karakter kontrol / byte non-UTF8 bisa membuat clipboard gagal).
local function sanitizeText(text)
    text = tostring(text)
    text = text:gsub("%c", function(c)
        if c == "\n" or c == "\t" then return c end
        return " "
    end)
    if utf8 and utf8.len and not utf8.len(text) then
        text = text:gsub("[\128-\255]", "?")
    end
    return text
end

local function copyTextToClipboard(report)
    report = sanitizeText(report)

    -- Panggil langsung sebagai global (paling andal di executor).
    local candidates = {
        {"setclipboard", type(setclipboard) == "function" and setclipboard or nil},
        {"toclipboard", type(toclipboard) == "function" and toclipboard or nil},
        {"writeclipboard", type(writeclipboard) == "function" and writeclipboard or nil},
        {"Clipboard.set", (type(Clipboard) == "table" and type(Clipboard.set) == "function") and Clipboard.set or nil},
    }

    for _, item in ipairs(candidates) do
        local name, fn = item[1], item[2]
        if fn then
            local ok = pcall(fn, report)
            if ok then return true, name end
        end
    end

    -- Fallback: cari lewat environment.
    for _, environment in ipairs({ENV, _G}) do
        for _, name in ipairs({"setclipboard", "toclipboard", "writeclipboard"}) do
            local fn = environment and environment[name]
            if type(fn) == "function" and pcall(fn, report) then
                return true, name
            end
        end
    end

    return false, "API clipboard tidak tersedia/ditolak executor"
end

local function scan()
    if Scanner.Running then return end
    Scanner.Running = true
    Scanner.Results = {}
    addLog("Mulai pemindaian script yang terlihat dari client...")
    local scripts = collectScripts()
    addLog("Objek script ditemukan: " .. #scripts .. " (PlayerModule & script bawaan dilewati)")

    local readable, unreadable = 0, 0
    for index, scriptObject in ipairs(scripts) do
        if not Scanner.Running then break end
        local source, sourceType = getSource(scriptObject)
        if source then
            readable = readable + 1
            analyzeSource(scriptObject, source, sourceType)
        else
            unreadable = unreadable + 1
        end
        if index % 30 == 0 then task.wait() end
    end

    if Scanner.Running then
        addLog("Memeriksa nama Remote/Value/Attribute yang berbau kick/timer...")
        local instanceHits = scanInstances()
        addLog("Temuan dari nama instance: " .. tostring(instanceHits))
    end

    Scanner.Running = false
    addLog("Selesai. Terbaca: " .. readable .. " | Tidak terbaca: " .. unreadable ..
        " | Temuan: " .. #Scanner.Results)
    if #Scanner.Results == 0 then
        addLog("Tidak ada pola yang cocok pada source yang berhasil dibaca. Ini bukan jaminan server bebas dari mekanisme tersebut.")
    end

    local report = buildScanReport(readable, unreadable)
    Scanner.LastReport = report
    local copied, method = copyTextToClipboard(report)
    if copied then
        addLog("Perintah salin otomatis dijalankan via " .. method .. ". Coba paste untuk memastikan.")
    else
        addLog("Gagal auto-copy: " .. method .. ". Tekan COPY LOG untuk salin manual.")
    end
end

-- ====================== MODE WATCH (pasif) ======================
-- Hanya MENGAMATI: event Remote dari server, perubahan Value/Attribute, teks di layar,
-- pesan error/disconnect, teleport, dan pemain keluar. Tidak mengirim apa pun ke server.
-- Hasil otomatis disalin ke clipboard saat ada kejadian penting (disconnect, teleport, dll),
-- berkala tiap 60 detik jika ada catatan baru, dan saat WATCH dihentikan.
local WATCH_FILE = "PassiveScanner_watch.txt"
local WATCH_PREV_FILE = "PassiveScanner_watch_prev.txt"
local MAX_ENTRIES = 1200
local MAX_IMPORTANT = 300

local Watch = {
    Active = false,
    Token = 0,
    Entries = {},
    Important = {},
    Connections = {},
    Limiters = {},
    Counts = {},
    Hooked = {},
    HookedAttr = {},
    LastText = {},
    RecentLeaves = {},
    Start = 0,
    StartTime = 0,
    SrvStart = nil,
    Dirty = false,
    LastCopy = 0,
    EndedManual = false,
    DiscTime = nil,
    DiscSess = nil,
    DiscSrv = nil,
    DiscKind = nil,
    Prev = nil,
}
Scanner.Watch = Watch

local function fmtClock(sec)
    sec = math.max(0, math.floor(tonumber(sec) or 0))
    return string.format("%d:%02d:%02d", math.floor(sec / 3600), math.floor((sec % 3600) / 60), sec % 60)
end

local function serverNow()
    local ok, t = pcall(function() return workspace.DistributedGameTime end)
    if ok and type(t) == "number" then return t end
    return nil
end

-- Pembatas frekuensi: tampilkan maxFirst kejadian pertama, sesudahnya paling cepat tiap 'interval' detik.
local function allow(key, maxFirst, interval)
    local now = os.clock()
    local state = Watch.Limiters[key]
    if not state then
        Watch.Limiters[key] = {n = 1, last = now, skipped = 0}
        return true, 0
    end
    state.n = state.n + 1
    if state.n <= maxFirst or (now - state.last) >= interval then
        local skipped = state.skipped
        state.skipped = 0
        state.last = now
        return true, skipped
    end
    state.skipped = state.skipped + 1
    return false, 0
end

local function skipNote(skipped)
    if skipped and skipped > 0 then
        return " [+" .. skipped .. " kejadian serupa diabaikan]"
    end
    return ""
end

local WARN_WORDS = {
    "kick", "afk", "restart", "shutdown", "server akan", "server will", "sisa waktu",
    "time left", "timeleft", "minutes left", "menit", "expire", "dikeluarkan", "disconnect",
    "rejoin", "waktu habis", "time's up", "times up", "peringatan", "inactiv", "maintenance",
    "server closing", "session", "sesi",
}

local function containsWarn(text)
    if type(text) ~= "string" then return false end
    local lower = text:lower()
    for _, word in ipairs(WARN_WORDS) do
        if lower:find(word, 1, true) then return true, word end
    end
    return false
end

local function describe(v, depth)
    depth = depth or 0
    local tv = typeof(v)
    if tv == "string" then
        local clean = v:gsub("%c", " ")
        return '"' .. trim(clean, 100) .. '"'
    elseif tv == "number" or tv == "boolean" or tv == "nil" then
        return tostring(v)
    elseif tv == "Instance" then
        return safeFullName(v)
    elseif tv == "table" then
        if depth >= 2 then return "{...}" end
        local parts, n = {}, 0
        for k, val in pairs(v) do
            n = n + 1
            if n > 6 then
                table.insert(parts, "...")
                break
            end
            table.insert(parts, tostring(k) .. "=" .. describe(val, depth + 1))
        end
        return "{" .. table.concat(parts, ", ") .. "}"
    end
    return trim(tostring(v), 60)
end

-- importance: 0 = biasa, 1 = penting (masuk ringkasan + log UI), 2 = kritis (juga memicu auto-salin).
local function record(category, text, importance)
    if not Watch.Active then return end
    importance = importance or 0
    local entry = {
        t = os.clock() - Watch.Start,
        srv = serverNow(),
        category = category,
        text = tostring(text),
        important = importance >= 1,
    }
    table.insert(Watch.Entries, entry)
    if #Watch.Entries > MAX_ENTRIES then table.remove(Watch.Entries, 1) end
    if entry.important then
        table.insert(Watch.Important, entry)
        if #Watch.Important > MAX_IMPORTANT then table.remove(Watch.Important, 1) end
        addLog("[WATCH] " .. category .. ": " .. trim(entry.text, 140))
    end
    if category ~= "HB" then Watch.Dirty = true end
    -- Tandai momen pertama terputus, agar durasi sesi tidak ikut bertambah selama dialog error dibiarkan terbuka.
    local discKind
    if category == "DISCONNECT" then
        discKind = "DISCONNECT"
    elseif category == "PEMAIN" and entry.text:find("LocalPlayer", 1, true) == 1 then
        discKind = "KELUAR"
    elseif category == "TELEPORT" and entry.text:find("OnTeleport", 1, true) == 1
        and not entry.text:find("Failed", 1, true) then
        discKind = "TELEPORT"
    end
    if discKind then
        if not Watch.DiscTime then
            Watch.DiscTime = os.time()
            Watch.DiscSess = entry.t
            Watch.DiscSrv = entry.srv
            Watch.DiscKind = discKind
        elseif Watch.DiscKind == "KELUAR" and discKind ~= "KELUAR" then
            Watch.DiscKind = discKind -- jenis yang lebih spesifik menggantikan "keluar" umum
        end
    end
    if importance >= 2 then
        task.defer(function() Watch.Flush(category, true) end)
    end
end

local function formatEntry(e)
    local srv = e.srv and (" srv " .. fmtClock(e.srv)) or ""
    return string.format("[+%s%s] %s%s: %s", fmtClock(e.t), srv, e.important and "!! " or "", e.category, e.text)
end

-- ---------- laporan ----------
function Scanner.BuildWatchReport(reason)
    local lines = {}
    local function add(text) table.insert(lines, text) end
    local srv = serverNow()

    add("PASSIVE SCANNER " .. SCANNER_VERSION .. " - LAPORAN WATCH")
    add("Dibuat: " .. os.date("%Y-%m-%d %H:%M:%S") .. " | pemicu: " .. tostring(reason) ..
        " | status: " .. (Watch.Active and "AKTIF" or "BERHENTI"))
    add("Durasi pantau: " .. fmtClock(os.clock() - Watch.Start) ..
        " | umur server sekarang: " .. (srv and fmtClock(srv) or "?") ..
        " | saat mulai pantau: " .. (Watch.SrvStart and fmtClock(Watch.SrvStart) or "?"))
    add("PlaceId: " .. tostring(game.PlaceId) .. " | PlaceVersion: " .. tostring(game.PlaceVersion))
    add("JobId: " .. tostring(game.JobId))
    add(string.rep("=", 55))

    local prev = Watch.Prev
    if prev then
        add("")
        add("SESI SEBELUMNYA (dari file " .. WATCH_FILE .. ")")
        add("    mulai: " .. prev.startText .. " | terakhir tercatat: " .. prev.lastText)
        add("    durasi tercatat: " .. fmtClock(prev.duration) .. " | akhir: " .. prev.endText)
        add("    umur server saat berakhir/terakhir tercatat: " .. tostring(prev.srv) .. " detik")
        add("    PlaceId: " .. tostring(prev.place) .. " -> " .. tostring(game.PlaceId) ..
            (tostring(prev.place) ~= tostring(game.PlaceId) and "  (BERBEDA: kamu dipindah ke place lain)" or "  (place sama)"))
        add("    JobId sama dengan sesi ini: " .. (prev.job == tostring(game.JobId)
            and "YA (server sama)" or "TIDAK (server berbeda)"))
        add("    PlaceVersion: " .. tostring(prev.ver) .. " -> " .. tostring(game.PlaceVersion) ..
            (tostring(prev.ver) ~= tostring(game.PlaceVersion) and "  (game di-update di antara dua sesi)" or ""))
        if #prev.important > 0 then
            add("    Peristiwa penting terakhir sesi lalu:")
            for _, line in ipairs(prev.important) do add("      " .. line) end
        end
    end

    add("")
    add("PERISTIWA PENTING (" .. #Watch.Important .. ")")
    if #Watch.Important == 0 then add("  (belum ada)") end
    for _, e in ipairs(Watch.Important) do add("  " .. formatEntry(e)) end

    local top = {}
    for name, count in pairs(Watch.Counts) do
        if count >= 5 then table.insert(top, {name, count}) end
    end
    table.sort(top, function(a, b) return a[2] > b[2] end)
    if #top > 0 then
        add("")
        add("REMOTE PALING SERING DARI SERVER")
        for i = 1, math.min(#top, 12) do
            add("  " .. top[i][2] .. "x  " .. top[i][1])
        end
    end

    add("")
    local total = #Watch.Entries
    local first = math.max(1, total - 249)
    add("LINIMASA (" .. (total - first + 1) .. " dari " .. total .. " catatan)")
    for i = first, total do add("  " .. formatEntry(Watch.Entries[i])) end

    add("")
    add("CARA BACA: bandingkan '+' (umur sesi) dan 'srv' (umur server) pada baris DISCONNECT.")
    add("- '+' selalu sama di tiap kejadian -> timer per pemain. 'srv' selalu sama -> restart server terjadwal.")
    add("- Banyak pemain keluar bersamaan, atau JobId berubah + PlaceVersion naik -> server ditutup/update, bukan kick.")
    add("- Baris TELEPORT/PEMAIN 'LocalPlayer dihapus' = kamu dipindah/dikeluarkan server; bandingkan '+' dan 'srv' antar kejadian.")
    add("- Remote/teks dengan kata kick/restart/sisa waktu sebelum keluar -> game memberi peringatan lebih dulu.")
    return table.concat(lines, "\n")
end

function Watch.SaveFile(report)
    if type(writefile) ~= "function" then return end
    report = report or Scanner.BuildWatchReport("simpan otomatis")
    local srv = serverNow()
    local meta = string.format("WATCHMETA|start=%d|last=%d|job=%s|ver=%s|place=%s|srv0=%s|srv=%s|end=%s|disc=%s|discsess=%s|discsrv=%s|disckind=%s",
        Watch.StartTime, os.time(), tostring(game.JobId), tostring(game.PlaceVersion), tostring(game.PlaceId),
        tostring(Watch.SrvStart and math.floor(Watch.SrvStart) or "?"),
        tostring(srv and math.floor(srv) or "?"),
        Watch.EndedManual and "manual" or "tidak",
        tostring(Watch.DiscTime or "-"),
        tostring(Watch.DiscSess and math.floor(Watch.DiscSess) or "-"),
        tostring(Watch.DiscSrv and math.floor(Watch.DiscSrv) or "-"),
        tostring(Watch.DiscKind or "-"))
    pcall(writefile, WATCH_FILE, meta .. "\n" .. sanitizeText(report))
end

function Watch.Flush(reason, force)
    local now = os.clock()
    if not force and (now - Watch.LastCopy) < 2 then return end
    Watch.LastCopy = now
    local report = Scanner.BuildWatchReport(reason)
    Watch.SaveFile(report)
    local copied, method = copyTextToClipboard(report)
    Watch.Dirty = false
    if copied then
        addLog("[WATCH] Auto-salin ke clipboard (" .. tostring(reason) .. ") via " .. tostring(method) ..
            " | " .. #report .. " karakter")
    else
        addLog("[WATCH] Auto-salin GAGAL: " .. tostring(method) .. ". Laporan tetap ada di file " .. WATCH_FILE)
    end
end

function Scanner.GetCombinedReport()
    local parts = {}
    if Watch.Start > 0 then
        table.insert(parts, Scanner.BuildWatchReport("COPY LOG"))
    end
    table.insert(parts, Scanner.LastReport or buildScanReport(0, 0))
    return table.concat(parts, "\n\n" .. string.rep("=", 55) .. "\n\n")
end

-- ---------- sesi sebelumnya ----------
local function loadPrevious()
    Watch.Prev = nil
    if type(readfile) ~= "function" or type(isfile) ~= "function" then return end
    local okE, exists = pcall(isfile, WATCH_FILE)
    if not okE or not exists then return end
    local okR, content = pcall(readfile, WATCH_FILE)
    if not okR or type(content) ~= "string" or #content == 0 then return end
    if type(writefile) == "function" then pcall(writefile, WATCH_PREV_FILE, content) end

    local metaLine = content:match("^WATCHMETA|([^\r\n]*)")
    if not metaLine then return end
    local info = {}
    for k, v in metaLine:gmatch("(%w+)=([^|]*)") do info[k] = v end
    local startT, lastT = tonumber(info.start) or 0, tonumber(info.last) or 0

    local important, seen = {}, {}
    for line in content:gmatch("[^\r\n]+") do
        local entry = line:match("^  (%[%+.*)$")
        if entry and entry:find("!! ", 1, true) and not seen[entry] then
            seen[entry] = true
            table.insert(important, entry)
        end
    end
    while #important > 12 do table.remove(important, 1) end

    local discTime = tonumber(info.disc)
    local duration = math.max(0, lastT - startT)
    local endText = info["end"] == "manual" and "dihentikan manual"
        or "TANPA STOP manual (kemungkinan terputus/keluar/kick)"
    local srvText = info.srv or "?"
    if discTime then
        duration = tonumber(info.discsess) or math.max(0, discTime - startT)
        local label = "KELUAR dari server"
        if info.disckind == "TELEPORT" then
            label = "DIPINDAHKAN via teleport"
        elseif info.disckind == "DISCONNECT" then
            label = "TERPUTUS/di-kick (ada dialog error)"
        end
        endText = label .. " pada " .. os.date("%Y-%m-%d %H:%M:%S", discTime) .. " (sesi berjalan " .. fmtClock(duration) .. ")"
        srvText = info.discsrv or srvText
        lastT = discTime
    end
    Watch.Prev = {
        startText = os.date("%Y-%m-%d %H:%M:%S", startT),
        lastText = os.date("%Y-%m-%d %H:%M:%S", lastT),
        duration = duration,
        endText = endText,
        job = info.job or "?",
        place = info.place or "?",
        ver = info.ver or "?",
        srv = srvText,
        important = important,
    }
end

-- ---------- pengamat ----------
local function hookRemote(remote)
    if Watch.Hooked[remote] then return end
    Watch.Hooked[remote] = true
    local name = safeFullName(remote)
    local ok, conn = pcall(function()
        return remote.OnClientEvent:Connect(function(...)
            if not Watch.Active then return end
            local n = select("#", ...)
            local args = {...}
            local parts = {}
            for i = 1, math.min(n, 5) do parts[i] = describe(args[i]) end
            if n > 5 then table.insert(parts, "+" .. (n - 5) .. " argumen lagi") end
            local text = table.concat(parts, ", ")
            Watch.Counts[name] = (Watch.Counts[name] or 0) + 1
            local hot = containsWarn(text) or containsWarn(remote.Name)
            local pass, skipped
            if hot then
                pass, skipped = allow("remote!" .. name, 40, 5)
            else
                pass, skipped = allow("remote:" .. name, 3, 30)
            end
            if pass then
                record("REMOTE", name .. "(" .. trim(text, 220) .. ")" .. skipNote(skipped), hot and 1 or 0)
            end
        end)
    end)
    if ok and conn then table.insert(Watch.Connections, conn) end
end

local function hookValue(obj)
    if Watch.Hooked[obj] then return end
    Watch.Hooked[obj] = true
    local name = safeFullName(obj)
    local timerLike = matchNameKey(obj.Name) ~= nil
    if timerLike then
        local okV, v = pcall(function() return obj.Value end)
        if okV and allow("snapshot", 25, 1e9) then
            record("SNAPSHOT", name .. " = " .. describe(v), 1)
        end
    end
    local ok, conn = pcall(function()
        return obj.Changed:Connect(function(value)
            if not Watch.Active then return end
            local pass, skipped
            if timerLike then
                pass, skipped = allow("value:" .. name, 5, 30)
            else
                pass, skipped = allow("value:" .. name, 3, 60)
            end
            if pass then
                record("VALUE", name .. " = " .. trim(describe(value), 120) .. skipNote(skipped), timerLike and 1 or 0)
            end
        end)
    end)
    if ok and conn then table.insert(Watch.Connections, conn) end
end

local function hookAttrs(obj)
    if Watch.HookedAttr[obj] then return end
    Watch.HookedAttr[obj] = true
    local name = safeFullName(obj)
    pcall(function()
        for attr, value in pairs(obj:GetAttributes()) do
            if matchNameKey(attr) and allow("snapshot", 25, 1e9) then
                record("SNAPSHOT", name .. "." .. tostring(attr) .. " = " .. describe(value), 1)
            end
        end
    end)
    local ok, conn = pcall(function()
        return obj.AttributeChanged:Connect(function(attr)
            if not Watch.Active then return end
            local timerLike = matchNameKey(attr) ~= nil
            local pass, skipped = allow("attr:" .. name .. "." .. tostring(attr),
                timerLike and 5 or 3, timerLike and 30 or 60)
            if pass then
                record("ATTR", name .. "." .. tostring(attr) .. " = " ..
                    trim(describe(obj:GetAttribute(attr)), 120) .. skipNote(skipped), timerLike and 1 or 0)
            end
        end)
    end)
    if ok and conn then table.insert(Watch.Connections, conn) end
end

local function hookInstance(obj, allValues)
    if obj:IsA("RemoteEvent") then
        hookRemote(obj)
    elseif obj:IsA("ValueBase") then
        if allValues or matchNameKey(obj.Name) then hookValue(obj) end
    end
end

local function hookSweep(token)
    local function service(name)
        local ok, svc = pcall(function() return game:GetService(name) end)
        return ok and svc or nil
    end
    local function alive() return Watch.Active and Watch.Token == token end

    local deepRoots = {service("ReplicatedStorage"), service("ReplicatedFirst"), LocalPlayer}
    for _, root in ipairs(deepRoots) do
        if root then
            hookAttrs(root)
            pcall(function()
                table.insert(Watch.Connections, root.DescendantAdded:Connect(function(obj)
                    if Watch.Active then pcall(hookInstance, obj, true) end
                end))
            end)
            local list = {}
            pcall(function() list = root:GetDescendants() end)
            for i, obj in ipairs(list) do
                if not alive() then return end
                pcall(hookInstance, obj, true)
                if i <= 400 then pcall(hookAttrs, obj) end
                if i % 300 == 0 then task.wait() end
            end
        end
    end

    local ws = service("Workspace")
    if ws then
        hookAttrs(ws)
        local list = {}
        pcall(function() list = ws:GetDescendants() end)
        for i, obj in ipairs(list) do
            if not alive() then return end
            pcall(hookInstance, obj, false)
            if i % 500 == 0 then task.wait() end
        end
    end
    for _, name in ipairs({"Lighting", "Players"}) do
        local svc = service(name)
        if svc then hookAttrs(svc) end
    end
    if alive() then
        record("MULAI", "Pengait selesai: " .. #Watch.Connections .. " koneksi aktif", 0)
    end
end

local function checkText(obj, text)
    if Watch.LastText[obj] == text then return end
    Watch.LastText[obj] = text
    local warn = containsWarn(text)
    local clock = text:find("%d+:%d%d") ~= nil
    if not (warn or clock) then return end
    local name = safeFullName(obj)
    local pass, skipped = allow("text:" .. name, warn and 8 or 3, warn and 30 or 60)
    if pass then
        local clean = text:gsub("%c", " ")
        record("LAYAR", name .. ' -> "' .. trim(clean, 160) .. '"' .. skipNote(skipped), warn and 1 or 0)
    end
end

local function textLoop(token)
    while Watch.Active and Watch.Token == token do
        local playerGui = LocalPlayer and LocalPlayer:FindFirstChildOfClass("PlayerGui")
        if playerGui then
            local list = {}
            pcall(function() list = playerGui:GetDescendants() end)
            for i, obj in ipairs(list) do
                if not (Watch.Active and Watch.Token == token) then return end
                if obj:IsA("TextLabel") or obj:IsA("TextButton") then
                    local okV, visible = pcall(function() return obj.Visible end)
                    if okV and visible and not (Scanner.Gui and obj:IsDescendantOf(Scanner.Gui)) then
                        local okT, text = pcall(function() return obj.Text end)
                        if okT and type(text) == "string" and #text > 0 and #text <= 200 then
                            pcall(checkText, obj, text)
                        end
                    end
                end
                if i % 300 == 0 then task.wait() end
            end
        end
        task.wait(3)
    end
end

local function pingText()
    local ok, v = pcall(function()
        return game:GetService("Stats").Network.ServerStatsItem["Data Ping"]:GetValueString()
    end)
    return ok and tostring(v) or "?"
end

local function readPromptTexts()
    local texts = {}
    pcall(function()
        local prompt = CoreGui:FindFirstChild("RobloxPromptGui")
        local overlay = prompt and prompt:FindFirstChild("promptOverlay")
        if overlay then
            for _, obj in ipairs(overlay:GetDescendants()) do
                if obj:IsA("TextLabel") and obj.Text ~= "" then table.insert(texts, obj.Text) end
            end
        end
    end)
    return table.concat(texts, " | ")
end

local function hookRobloxEvents()
    local GuiService = game:GetService("GuiService")

    pcall(function()
        table.insert(Watch.Connections, GuiService.ErrorMessageChanged:Connect(function(message)
            if not Watch.Active or not message or message == "" then return end
            record("DISCONNECT", "Pesan error client: " .. trim(tostring(message), 300), 2)
            task.spawn(function()
                task.wait(0.5)
                local prompt = readPromptTexts()
                local codeText = ""
                pcall(function() codeText = tostring(GuiService:GetErrorCode()) end)
                if prompt ~= "" or codeText ~= "" then
                    record("DISCONNECT", "Dialog: " .. trim(prompt, 300) .. " | ErrorCode(enum): " .. codeText, 2)
                end
            end)
        end))
    end)

    pcall(function()
        table.insert(Watch.Connections, LocalPlayer.Idled:Connect(function(seconds)
            if allow("idled", 5, 60) then
                record("IDLED", "Roblox menganggap pemain idle " .. formatSeconds(seconds) ..
                    " (idle kick bawaan sekitar 20 menit)", 1)
            end
        end))
    end)

    pcall(function()
        table.insert(Watch.Connections, LocalPlayer.OnTeleport:Connect(function(state, placeId)
            record("TELEPORT", "OnTeleport state=" .. tostring(state) .. " placeId=" .. tostring(placeId), 2)
        end))
    end)
    pcall(function()
        local TeleportService = game:GetService("TeleportService")
        table.insert(Watch.Connections, TeleportService.TeleportInitFailed:Connect(function(player, result, message)
            record("TELEPORT", "TeleportInitFailed " .. tostring(result) .. " " .. trim(tostring(message), 150), 2)
        end))
    end)

    pcall(function()
        table.insert(Watch.Connections, Players.PlayerRemoving:Connect(function(player)
            local now = os.clock()
            table.insert(Watch.RecentLeaves, now)
            local fresh = {}
            for _, t in ipairs(Watch.RecentLeaves) do
                if now - t <= 5 then table.insert(fresh, t) end
            end
            Watch.RecentLeaves = fresh
            if player == LocalPlayer then
                record("PEMAIN", "LocalPlayer dihapus dari Players (kamu keluar dari server)", 2)
                return
            end
            local pass, skipped = allow("leave", 15, 10)
            if pass then
                record("PEMAIN", player.Name .. " keluar | sisa " .. math.max(0, #Players:GetPlayers() - 1) ..
                    skipNote(skipped), 0)
            end
            if #fresh >= 3 and allow("massleave", 3, 60) then
                record("PEMAIN", #fresh .. " pemain keluar dalam 5 detik: indikasi server ditutup/restart", 2)
            end
        end))
    end)
end

local function heartbeatLoop(token)
    local lastSave, lastCopy, ticks = os.clock(), os.clock(), 0
    while Watch.Active and Watch.Token == token do
        task.wait(1)
        if not (Watch.Active and Watch.Token == token) then return end
        ticks = ticks + 1
        local now = os.clock()
        if ticks % 60 == 0 then
            record("HB", "sesi " .. fmtClock(now - Watch.Start) .. " | pemain " .. #Players:GetPlayers() ..
                " | ping " .. pingText(), 0)
        end
        if now - lastSave >= 20 then
            lastSave = now
            Watch.SaveFile()
        end
        if now - lastCopy >= 60 then
            lastCopy = now
            if Watch.Dirty then Watch.Flush("berkala", false) end
        end
        if Scanner.RefreshStatus then pcall(Scanner.RefreshStatus) end
    end
end

function Scanner.StartWatch()
    if Watch.Active then return end
    Watch.Token = Watch.Token + 1
    local token = Watch.Token
    Watch.Entries, Watch.Important, Watch.Connections = {}, {}, {}
    Watch.Limiters, Watch.Counts, Watch.Hooked, Watch.HookedAttr = {}, {}, {}, {}
    Watch.LastText = setmetatable({}, {__mode = "k"})
    Watch.RecentLeaves = {}
    Watch.EndedManual = false
    Watch.DiscTime, Watch.DiscSess, Watch.DiscSrv = nil, nil, nil
    Watch.Dirty = false
    Watch.LastCopy = 0
    Watch.Start = os.clock()
    Watch.StartTime = os.time()
    Watch.SrvStart = serverNow()
    pcall(loadPrevious)
    Watch.Active = true

    record("MULAI", "Watch dimulai | JobId=" .. tostring(game.JobId) .. " PlaceVersion=" ..
        tostring(game.PlaceVersion) .. " pemain=" .. #Players:GetPlayers(), 0)
    if Watch.Prev then
        record("MULAI", "Ada catatan sesi sebelumnya (durasi " .. fmtClock(Watch.Prev.duration) ..
            ", " .. Watch.Prev.endText .. "); lihat bagian SESI SEBELUMNYA di laporan", 1)
    end
    -- Data yang dibawa dari place sebelumnya lewat teleport (kadang berisi alasan/asal perpindahan).
    pcall(function()
        local data = game:GetService("TeleportService"):GetLocalPlayerTeleportData()
        if data ~= nil then
            record("MULAI", "TeleportData dari place sebelumnya: " .. trim(describe(data), 300), 1)
        end
    end)
    hookRobloxEvents()
    task.spawn(function() pcall(hookSweep, token) end)
    task.spawn(function() pcall(textLoop, token) end)
    task.spawn(function() pcall(heartbeatLoop, token) end)
    Watch.SaveFile()
    if Scanner.OnWatchState then pcall(Scanner.OnWatchState, true) end
    addLog("WATCH aktif. Hasil otomatis disalin ke clipboard saat ada disconnect/teleport, berkala tiap 60 dtk, dan saat dihentikan.")
end

function Scanner.StopWatch(reason)
    if not Watch.Active then return end
    record("BERHENTI", tostring(reason or "dihentikan manual"), 0)
    Watch.EndedManual = true
    Watch.Flush("watch dihentikan", true)
    Watch.Active = false
    Watch.Token = Watch.Token + 1
    for _, conn in ipairs(Watch.Connections) do
        pcall(function() conn:Disconnect() end)
    end
    Watch.Connections = {}
    if Scanner.OnWatchState then pcall(Scanner.OnWatchState, false) end
    addLog("WATCH dihentikan.")
end


-- UI minimal: satu halaman SCANNER saja.
local gui = Instance.new("ScreenGui")
gui.Name = "PassiveScannerUI"
gui.ResetOnSpawn = false
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
Scanner.Gui = gui

local parent
if type(gethui) == "function" then
    pcall(function() parent = gethui() end)
end
if not parent then
    parent = CoreGui
end
pcall(function() gui.Parent = parent end)
if not gui.Parent then
    gui.Parent = LocalPlayer:WaitForChild("PlayerGui")
end

local frame = Instance.new("Frame")
frame.Name = "Main"
frame.Size = UDim2.fromOffset(560, 410)
frame.Position = UDim2.new(0.5, -280, 0.5, -205)
frame.BackgroundColor3 = Color3.fromRGB(18, 20, 24)
frame.BorderSizePixel = 0
frame.Parent = gui
Instance.new("UICorner", frame).CornerRadius = UDim.new(0, 10)

local stroke = Instance.new("UIStroke")
stroke.Color = Color3.fromRGB(65, 70, 80)
stroke.Thickness = 1
stroke.Parent = frame

local title = Instance.new("TextLabel")
title.Size = UDim2.new(1, -24, 0, 42)
title.Position = UDim2.fromOffset(12, 5)
title.BackgroundTransparency = 1
title.Font = Enum.Font.GothamBold
title.Text = "SCANNER  /  CLIENT DIAGNOSTIC  " .. SCANNER_VERSION
title.TextColor3 = Color3.fromRGB(240, 242, 245)
title.TextSize = 16
title.TextXAlignment = Enum.TextXAlignment.Left
title.Parent = frame

local subtitle = Instance.new("TextLabel")
subtitle.Size = UDim2.new(1, -24, 0, 25)
subtitle.Position = UDim2.fromOffset(12, 43)
subtitle.BackgroundTransparency = 1
subtitle.Font = Enum.Font.Gotham
subtitle.Text = "AUTO-COPY REPORT  •  Kick / Teleport / Timer auto-keluar"
subtitle.TextColor3 = Color3.fromRGB(155, 163, 175)
subtitle.TextSize = 11
subtitle.TextXAlignment = Enum.TextXAlignment.Left
subtitle.Parent = frame

local function makeButton(text, x, width)
    local b = Instance.new("TextButton")
    b.Size = UDim2.fromOffset(width, 32)
    b.Position = UDim2.fromOffset(x, 76)
    b.BackgroundColor3 = Color3.fromRGB(42, 48, 59)
    b.BorderSizePixel = 0
    b.Font = Enum.Font.GothamSemibold
    b.Text = text
    b.TextColor3 = Color3.fromRGB(240, 242, 245)
    b.TextSize = 11
    b.Parent = frame
    Instance.new("UICorner", b).CornerRadius = UDim.new(0, 6)
    return b
end

local scanButton = makeButton("MULAI SCAN", 12, 84)
local watchButton = makeButton("WATCH", 102, 88)
local copyButton = makeButton("COPY LOG", 196, 70)
local dumpButton = makeButton("DUMP", 272, 56)
local updateButton = makeButton("REFRESH", 334, 66)
local clearButton = makeButton("CLEAR LOG", 406, 76)
local closeButton = makeButton("TUTUP", 488, 56)

local status = Instance.new("TextLabel")
status.Size = UDim2.new(1, -236, 0, 22)
status.Position = UDim2.fromOffset(12, 114)
status.BackgroundTransparency = 1
status.Font = Enum.Font.Gotham
status.Text = "Status: Siap | " .. SCANNER_VERSION
status.TextColor3 = Color3.fromRGB(120, 205, 150)
status.TextSize = 11
status.TextXAlignment = Enum.TextXAlignment.Left
status.Parent = frame

-- Kotak nama script untuk tombol DUMP (cocok sebagian nama, tidak peka huruf besar/kecil).
local dumpInput = Instance.new("TextBox")
dumpInput.Name = "DumpInput"
dumpInput.Size = UDim2.fromOffset(200, 24)
dumpInput.Position = UDim2.fromOffset(348, 113)
dumpInput.BackgroundColor3 = Color3.fromRGB(11, 13, 16)
dumpInput.BorderSizePixel = 0
dumpInput.Font = Enum.Font.Code
dumpInput.PlaceholderText = "nama script, mis. CoreGuiWatch"
dumpInput.PlaceholderColor3 = Color3.fromRGB(110, 118, 130)
dumpInput.Text = ""
dumpInput.TextColor3 = Color3.fromRGB(205, 212, 222)
dumpInput.TextSize = 11
dumpInput.ClearTextOnFocus = false
dumpInput.Parent = frame
Instance.new("UICorner", dumpInput).CornerRadius = UDim.new(0, 6)

local logFrame = Instance.new("ScrollingFrame")
logFrame.Name = "Logs"
logFrame.Size = UDim2.new(1, -24, 1, -158)
logFrame.Position = UDim2.fromOffset(12, 142)
logFrame.BackgroundColor3 = Color3.fromRGB(11, 13, 16)
logFrame.BorderSizePixel = 0
logFrame.ScrollBarThickness = 5
logFrame.CanvasSize = UDim2.new()
logFrame.Parent = frame
Instance.new("UICorner", logFrame).CornerRadius = UDim.new(0, 6)

local logText = Instance.new("TextLabel")
logText.Size = UDim2.new(1, -14, 0, 0)
logText.Position = UDim2.fromOffset(7, 7)
logText.BackgroundTransparency = 1
logText.Font = Enum.Font.Code
logText.Text = "Scanner siap.\nTekan MULAI SCAN untuk memeriksa script client."
logText.TextColor3 = Color3.fromRGB(205, 212, 222)
logText.TextSize = 11
logText.TextXAlignment = Enum.TextXAlignment.Left
logText.TextYAlignment = Enum.TextYAlignment.Top
logText.TextWrapped = true
logText.AutomaticSize = Enum.AutomaticSize.Y
logText.Parent = logFrame

-- Kotak laporan untuk salin manual jika clipboard executor tidak berfungsi.
local reportBox = Instance.new("TextBox")
reportBox.Name = "ReportBox"
reportBox.Size = UDim2.new(1, -24, 1, -158)
reportBox.Position = UDim2.fromOffset(12, 142)
reportBox.BackgroundColor3 = Color3.fromRGB(11, 13, 16)
reportBox.BorderSizePixel = 0
reportBox.TextColor3 = Color3.fromRGB(205, 212, 222)
reportBox.Font = Enum.Font.Code
reportBox.TextSize = 11
reportBox.TextXAlignment = Enum.TextXAlignment.Left
reportBox.TextYAlignment = Enum.TextYAlignment.Top
reportBox.TextWrapped = true
reportBox.MultiLine = true
reportBox.ClearTextOnFocus = false
reportBox.TextEditable = true -- agar teks bisa diblok/disalin manual
reportBox.Visible = false
reportBox.ZIndex = 5
reportBox.Parent = frame
Instance.new("UICorner", reportBox).CornerRadius = UDim.new(0, 6)

local BOX_LIMIT = 15000 -- TextBox Roblox bisa gagal menampilkan teks yang terlalu panjang.

local function saveTextFile(text, fileName)
    if type(writefile) == "function" then
        local ok = pcall(writefile, fileName, text)
        if ok then
            addLog("Teks lengkap juga disimpan ke file workspace executor: " .. fileName)
        end
    end
end

local function showTextBox(text, fileName)
    text = sanitizeText(text)
    saveTextFile(text, fileName)
    if #text > BOX_LIMIT then
        text = text:sub(1, BOX_LIMIT) .. "\n\n[... dipotong, teks lengkap ada di file " .. fileName .. " jika executor mendukung writefile ...]"
    end
    reportBox.Text = text
    reportBox.Visible = true
    addLog("Salin manual: tekan lama di kotak > Select All > Copy. Tekan COPY LOG lagi untuk menutup.")
end

local function showReportBox(report)
    showTextBox(report, "PassiveScanner_report.txt")
end

local function refreshStatus()
    if Scanner.Watch and Scanner.Watch.Active then
        status.Text = "Status: WATCH AKTIF | catatan: " .. #Scanner.Watch.Entries ..
            " | penting: " .. #Scanner.Watch.Important .. " | " .. SCANNER_VERSION
        status.TextColor3 = Color3.fromRGB(120, 205, 150)
    else
        status.Text = Scanner.Running and "Status: Memindai..." or
            ("Status: Selesai | Temuan: " .. #Scanner.Results .. " | " .. SCANNER_VERSION)
    end
end
Scanner.RefreshStatus = refreshStatus

local function refreshLog()
    logText.Text = table.concat(Scanner.Logs, "\n")
    task.defer(function()
        logFrame.CanvasSize = UDim2.fromOffset(0, logText.AbsoluteSize.Y + 14)
        logFrame.CanvasPosition = Vector2.new(0, math.max(0, logFrame.CanvasSize.Y.Offset))
    end)
    refreshStatus()
end
Scanner.RefreshLog = refreshLog

table.insert(Scanner.Connections, scanButton.MouseButton1Click:Connect(function()
    if Scanner.Running then return end
    task.spawn(scan)
end))

table.insert(Scanner.Connections, copyButton.MouseButton1Click:Connect(function()
    -- Klik kedua menutup kotak laporan manual.
    if reportBox.Visible then
        reportBox.Visible = false
        return
    end

    local report = Scanner.GetCombinedReport()
    local copied, method = copyTextToClipboard(report)
    -- Selalu tampilkan kotak laporan: executor bisa melapor sukses padahal clipboard tidak terisi.
    showReportBox(report)
    if copied then
        addLog("Perintah salin dijalankan via " .. method .. ". Jika paste kosong, salin manual dari kotak laporan.")
        status.Text = "Status: SALIN DIJALANKAN | " .. SCANNER_VERSION
        status.TextColor3 = Color3.fromRGB(120, 205, 150)
    else
        addLog("COPY GAGAL: " .. method)
        status.Text = "Status: CLIPBOARD TIDAK DIDUKUNG | " .. SCANNER_VERSION
        status.TextColor3 = Color3.fromRGB(235, 165, 105)
    end
end))

table.insert(Scanner.Connections, updateButton.MouseButton1Click:Connect(function()
    if Scanner.Running then
        addLog("Refresh dibatalkan: scanner sedang memindai.")
        return
    end
    addLog("Memeriksa versi terbaru dari GitHub...")
    -- Parameter waktu menghindari cache CDN GitHub.
    local ok, source = pcall(function()
        return game:HttpGet(SCANNER_UPDATE_URL .. "?t=" .. os.time())
    end)
    if not ok or type(source) ~= "string" or #source == 0 then
        addLog("Gagal mengambil file dari GitHub. Periksa URL RAW dan koneksi.")
        return
    end
    local version = source:match('SCANNER_VERSION%s*=%s*["\']([^"\']+)["\']')
    if not version then
        addLog("File berhasil diambil, tetapi nomor versi tidak ditemukan. Update dibatalkan.")
        return
    end
    addLog("Versi GitHub: " .. version .. " | Versi aktif: " .. SCANNER_VERSION)
    if version == SCANNER_VERSION then
        addLog("Scanner sudah menggunakan versi terbaru.")
        return
    end

    -- Versi berbeda: kompilasi dulu, baru ganti scanner yang sedang berjalan.
    local loader = type(loadstring) == "function" and loadstring or load
    local fn, compileError = loader(source)
    if not fn then
        addLog("Update dibatalkan, file baru gagal dikompilasi: " .. tostring(compileError))
        return
    end
    addLog("Memuat versi " .. version .. "...")
    task.defer(function()
        Scanner.Cleanup()
        task.spawn(fn)
    end)
end))

-- DUMP: baca (hanya baca) source satu/beberapa script yang namanya cocok, lalu salin ke clipboard.
local function dumpScripts(query)
    local q = tostring(query or ""):match("^%s*(.-)%s*$"):lower()
    local scripts = collectScripts()

    if q == "" then
        addLog("DUMP: isi nama script di kotak kanan atas (contoh: CoreGuiWatch), lalu tekan DUMP. Daftar script:")
        for _, obj in ipairs(scripts) do
            addLog(" - " .. safeFullName(obj))
        end
        return
    end

    local parts, seenSources, matched, duplicates = {}, {}, 0, 0
    for _, obj in ipairs(scripts) do
        local fullName = safeFullName(obj)
        if fullName:lower():find(q, 1, true) then
            matched = matched + 1
            local source, sourceType = getSource(obj)
            if not source then
                table.insert(parts, "-- ===== " .. fullName .. " : " .. tostring(sourceType) .. " =====")
            elseif seenSources[source] then
                duplicates = duplicates + 1
                table.insert(parts, "-- ===== " .. fullName .. " : salinan identik dari " .. seenSources[source] .. " (tidak diulang) =====")
            else
                seenSources[source] = fullName
                table.insert(parts, string.format("-- ===== %s (%s, %s, %d karakter) =====\n%s",
                    fullName, obj.ClassName, sourceType, #source, source))
            end
        end
    end

    if matched == 0 then
        addLog("DUMP: tidak ada script yang namanya mengandung '" .. q .. "'. Kosongkan kotak lalu tekan DUMP untuk melihat daftar.")
        return
    end

    local text = table.concat(parts, "\n\n")
    local copied, method = copyTextToClipboard(text)
    showTextBox(text, "PassiveScanner_dump.txt")
    addLog("DUMP: " .. matched .. " script cocok (" .. duplicates .. " salinan identik), " .. #text .. " karakter.")
    if copied then
        addLog("Dump disalin via " .. method .. ". Jika paste kosong, salin dari kotak atau file PassiveScanner_dump.txt.")
    else
        addLog("Clipboard gagal: " .. method .. ". Salin manual dari kotak.")
    end
end

table.insert(Scanner.Connections, dumpButton.MouseButton1Click:Connect(function()
    if Scanner.Running then
        addLog("DUMP dibatalkan: scanner sedang memindai.")
        return
    end
    task.spawn(function()
        local ok, err = pcall(dumpScripts, dumpInput.Text)
        if not ok then addLog("DUMP error: " .. tostring(err)) end
    end)
end))

Scanner.OnWatchState = function(active)
    watchButton.Text = active and "STOP WATCH" or "WATCH"
    watchButton.BackgroundColor3 = active and Color3.fromRGB(46, 92, 66) or Color3.fromRGB(42, 48, 59)
    refreshStatus()
end

table.insert(Scanner.Connections, watchButton.MouseButton1Click:Connect(function()
    if Scanner.Watch.Active then
        Scanner.StopWatch("dihentikan manual")
    else
        task.spawn(Scanner.StartWatch)
    end
end))

table.insert(Scanner.Connections, clearButton.MouseButton1Click:Connect(function()
    Scanner.Logs = {}
    Scanner.Results = {}
    reportBox.Visible = false
    addLog("Log dibersihkan.")
end))

table.insert(Scanner.Connections, closeButton.MouseButton1Click:Connect(function()
    Scanner.Cleanup()
end))

-- Pantau sinyal error client sebagai informasi tambahan, bukan penyebabnya.
-- v1.2.4: catat juga waktu sesi server saat pesan muncul, supaya interval auto-keluar bisa diketahui.
pcall(function()
    local GuiService = game:GetService("GuiService")
    table.insert(Scanner.Connections, GuiService.ErrorMessageChanged:Connect(function(message)
        if message and message ~= "" then
            local okT, serverTime = pcall(function() return workspace.DistributedGameTime end)
            local timeText = okT and formatSeconds(serverTime) or "tidak diketahui"
            local line = "Sinyal error/disconnect client: " .. tostring(message) .. " | waktu sesi server: " .. timeText
            addLog(line)
            if type(writefile) == "function" then
                pcall(writefile, "PassiveScanner_lastdisconnect.txt",
                    os.date("%Y-%m-%d %H:%M:%S") .. "  " .. sanitizeText(line))
            end
        end
    end))
end)

function Scanner.Cleanup()
    Scanner.Running = false
    pcall(Scanner.StopWatch, "scanner ditutup")
    for _, connection in ipairs(Scanner.Connections) do
        pcall(function() connection:Disconnect() end)
    end
    table.clear(Scanner.Connections)
    if Scanner.Gui then pcall(function() Scanner.Gui:Destroy() end) end
    if ENV.__PassiveScanner == Scanner then
        ENV.__PassiveScanner = nil
    end
end

addLog("Scanner aktif. Hanya satu halaman; mode pasif.")
if AUTO_START_WATCH then
    task.spawn(Scanner.StartWatch)
end
