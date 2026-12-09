--[[
    PASSIVE SCANNER
    Tujuan:
      - Memindai script/module yang terlihat dari sisi client.
      - Mencari indikasi Kick, Disconnect, Teleport, dan pola interval.
      - Menampilkan lokasi dan potongan kode yang cocok.
    Catatan:
      - Tidak melakukan Kick, Teleport, Rejoin, atau mengubah game.
      - Client tidak dapat membaca ServerScriptService/server source.
      - Pembacaan Source/decompile bergantung pada kemampuan executor.
]]

local SCANNER_VERSION = "v1.2.3" -- Versi UI scanner.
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
    {name = "Kick", pattern = "%.Kick%s*%(", severity = "TINGGI",
     explanation = "Ada pemanggilan method Kick pada source."},
    {name = "Teleport", pattern = "TeleportService%s*:%s*Teleport",
     severity = "SEDANG", explanation = "Ada pemanggilan TeleportService:Teleport."},
    {name = "TeleportAsync", pattern = "TeleportAsync%s*%(",
     severity = "SEDANG", explanation = "Ada pemanggilan TeleportAsync."},
    {name = "Disconnect", pattern = "Disconnect%s*%(",
     severity = "RENDAH", explanation = "Ada pemanggilan Disconnect; bisa juga hanya memutus koneksi event."},
    {name = "Error/disconnect UI", pattern = "ErrorMessageChanged",
     severity = "RENDAH", explanation = "Script memantau perubahan pesan error/disconnect."},
    {name = "WorldClosed", pattern = "WorldClosed",
     severity = "RENDAH", explanation = "Script merujuk event WorldClosed."},
    {name = "Kick by name", pattern = "kick%s*%(",
     severity = "SEDANG", explanation = "Ada teks pemanggilan bernama kick (perlu verifikasi manual)."},
}

local function excerpt(source, position)
    local startAt = math.max(1, position - 100)
    local endAt = math.min(#source, position + 180)
    local text = source:sub(startAt, endAt):gsub("\r", " ")
    return text
end

local function analyzeSource(scriptObject, source, sourceType)
    local found = {}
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
            startAt = e + 1
        end
    end

    -- Cari indikasi loop/timer. Ini bukan bukti bahwa loop menjalankan Kick.
    local hasLoop = source:find("while%s+true") or source:find("while%s+[%w_%.]+%s+do")
    local waits = {}
    for number in source:gmatch("task%.wait%s*%(%s*([%d%.]+)") do
        table.insert(waits, tonumber(number))
    end
    for number in source:gmatch("wait%s*%(%s*([%d%.]+)") do
        table.insert(waits, tonumber(number))
    end
    for number in source:gmatch("task%.delay%s*%(%s*([%d%.]+)") do
        table.insert(waits, tonumber(number))
    end

    if hasLoop and #waits > 0 then
        local unique = {}
        for _, n in ipairs(waits) do
            unique[tostring(n)] = true
        end
        local values = {}
        for n in pairs(unique) do table.insert(values, n) end
        table.sort(values)
        table.insert(found, {
            name = "Pola loop + timer",
            severity = "INFO",
            explanation = "Ditemukan loop dan nilai delay/wait. Perlu dilihat apakah jalurnya terhubung ke Kick/Teleport.",
            excerpt = "Nilai delay/wait yang tertulis: " .. table.concat(values, ", ") .. " detik",
            position = 0,
        })
    end

    for _, hit in ipairs(found) do
        table.insert(Scanner.Results, {
            script = safeFullName(scriptObject),
            class = scriptObject.ClassName,
            sourceType = sourceType,
            hit = hit,
        })
        addLog("[" .. hit.severity .. "] " .. hit.name .. " | " .. safeFullName(scriptObject))
    end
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

-- Lewati UI bawaan Roblox (DevConsole dll) agar laporan tidak penuh noise.
local function isRobloxInternal(obj)
    local ok, name = pcall(function() return obj:GetFullName() end)
    return ok and type(name) == "string" and name:find("CoreGui.RobloxGui", 1, true) == 1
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
            if not seen[root] then
                seen[root] = true
                table.insert(found, root)
            end
        end
    end
    return found
end

local function buildScanReport(readable, unreadable)
    local lines = {
        "PASSIVE SCANNER " .. SCANNER_VERSION .. " - HASIL PEMINDAIAN",
        "Waktu: " .. os.date("%Y-%m-%d %H:%M:%S"),
        "Script terbaca: " .. tostring(readable),
        "Script tidak terbaca: " .. tostring(unreadable),
        "Jumlah temuan: " .. tostring(#Scanner.Results),
        string.rep("=", 55),
    }

    if #Scanner.Results == 0 then
        table.insert(lines, "Tidak ada pola yang cocok pada source yang berhasil dibaca.")
    else
        for index, result in ipairs(Scanner.Results) do
            table.insert(lines, "")
            table.insert(lines, string.format("[%d] [%s] %s", index, result.hit.severity, result.hit.name))
            table.insert(lines, "Script: " .. result.script)
            table.insert(lines, "Class: " .. tostring(result.class))
            table.insert(lines, "Source: " .. tostring(result.sourceType))
            table.insert(lines, "Keterangan: " .. result.hit.explanation)
            table.insert(lines, "Potongan: " .. result.hit.excerpt)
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
    addLog("Objek script ditemukan: " .. #scripts)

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
subtitle.Text = "AUTO-COPY REPORT  •  Kick / Disconnect / Teleport / Interval"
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

local scanButton = makeButton("MULAI SCAN", 12, 112)
local copyButton = makeButton("COPY LOG", 132, 96)
local updateButton = makeButton("REFRESH", 236, 92)
local clearButton = makeButton("CLEAR LOG", 336, 96)
local closeButton = makeButton("TUTUP", 480, 68)

local status = Instance.new("TextLabel")
status.Size = UDim2.new(1, -24, 0, 22)
status.Position = UDim2.fromOffset(12, 114)
status.BackgroundTransparency = 1
status.Font = Enum.Font.Gotham
status.Text = "Status: Siap | " .. SCANNER_VERSION
status.TextColor3 = Color3.fromRGB(120, 205, 150)
status.TextSize = 11
status.TextXAlignment = Enum.TextXAlignment.Left
status.Parent = frame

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

local function saveReportFile(report)
    if type(writefile) == "function" then
        local ok = pcall(writefile, "PassiveScanner_report.txt", report)
        if ok then
            addLog("Laporan lengkap juga disimpan ke file workspace executor: PassiveScanner_report.txt")
        end
    end
end

local function showReportBox(report)
    report = sanitizeText(report)
    saveReportFile(report)
    if #report > BOX_LIMIT then
        report = report:sub(1, BOX_LIMIT) .. "\n\n[... dipotong, laporan lengkap ada di file PassiveScanner_report.txt jika executor mendukung writefile ...]"
    end
    reportBox.Text = report
    reportBox.Visible = true
    addLog("Salin manual: tekan lama di kotak laporan > Select All > Copy. Tekan COPY LOG lagi untuk menutup.")
end

local function refreshLog()
    logText.Text = table.concat(Scanner.Logs, "\n")
    task.defer(function()
        logFrame.CanvasSize = UDim2.fromOffset(0, logText.AbsoluteSize.Y + 14)
        logFrame.CanvasPosition = Vector2.new(0, math.max(0, logFrame.CanvasSize.Y.Offset))
    end)
    status.Text = Scanner.Running and "Status: Memindai..." or
        ("Status: Selesai | Temuan: " .. #Scanner.Results .. " | " .. SCANNER_VERSION)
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

    local report = Scanner.LastReport or buildScanReport(0, 0)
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
pcall(function()
    local GuiService = game:GetService("GuiService")
    table.insert(Scanner.Connections, GuiService.ErrorMessageChanged:Connect(function(message)
        if message and message ~= "" then
            addLog("Sinyal error/disconnect client terdeteksi: " .. tostring(message))
        end
    end))
end)

function Scanner.Cleanup()
    Scanner.Running = false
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
