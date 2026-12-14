-- n4th Surgery (dasar baru, dibuat dari nol; tab lama n4th tidak ikut)
-- TAHAP 1: Detektor Surg-E. Hanya MENCATAT, tidak mengirim apa pun ke game.
-- Mencatat: teks layar surgery + perubahannya, alat yang ditekan (dari posisi klik/sentuh),
-- remote keluar (butuh hookmetamethod) & event masuk. Log dikirim ke saya untuk dibuat auto-nya.
local G = (getgenv and getgenv()) or _G
if G.__n4thSurgery and G.__n4thSurgery.Cleanup then pcall(G.__n4thSurgery.Cleanup) end
local S = { Version = "v4", Build = "2026-12-14-dump-surgery", Wide = true, Conns = {}, Log = {}, Alive = true, Start = os.clock(), PressN = 0, Texts = {}, Active = false, LastPress = -99 }
G.__n4thSurgery = S

local Players = game:GetService("Players")
local UIS = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")
local RS = game:GetService("ReplicatedStorage")
local LP = Players.LocalPlayer
local clip = setclipboard or toclipboard or (syn and syn.write_clipboard)

local function add(line)
    local t = ("[%7.2f] %s"):format(os.clock() - S.Start, line)
    S.Log[#S.Log + 1] = t
    if #S.Log > 4000 then table.remove(S.Log, 1) end
    if S.Status then pcall(function() S.Status:SetDesc(S.StatusText()) end) end
end
local function conn(c) S.Conns[#S.Conns + 1] = c return c end
function S.Cleanup()
    S.Alive = false
    for _, c in ipairs(S.Conns) do pcall(function() c:Disconnect() end) end
    if S.Window then pcall(function() S.Window:Destroy() end) end
end

local function ser(v, d)
    d = d or 0
    local t = typeof(v)
    if t == "string" then return ('"%s"'):format(#v > 60 and v:sub(1, 60) .. "…" or v) end
    if t == "table" then
        if d >= 2 then return "{…}" end
        local out, n = {}, 0
        for k, x in pairs(v) do
            n += 1
            if n > 8 then out[#out + 1] = "…" break end
            out[#out + 1] = tostring(k) .. "=" .. ser(x, d + 1)
        end
        return "{" .. table.concat(out, ", ") .. "}"
    end
    if t == "Instance" then return "<" .. v.ClassName .. " " .. v.Name .. ">" end
    if t == "buffer" then
        local ok, str = pcall(function() return buffer.tostring(v) end)
        if ok then
            local hex = str:sub(1, 48):gsub(".", function(c) return ("%02x"):format(c:byte()) end)
            return ("buf[%d]=%s%s"):format(#str, hex, #str > 48 and "…" or "")
        end
    end
    return tostring(v)
end

-- ===== teks layar =====
local function visible(o)
    local cur = o
    while cur and cur:IsA("GuiObject") do
        if not cur.Visible then return false end
        cur = cur.Parent
    end
    local sg = o:FindFirstAncestorWhichIsA("ScreenGui")
    return sg == nil or sg.Enabled
end
local function textOf(o)
    if o:IsA("TextLabel") or o:IsA("TextButton") or o:IsA("TextBox") then
        local t = (o.Text or ""):gsub("<[^>]+>", ""):gsub("%s+", " ")
        if t ~= "" then return t end
    end
end
local KEYS = { "operation site", "pulse", "incision", "are you sure", "surg", "anesthetic", "scalpel", "sponge", "antibiotic", "awake", "unsanitary" }
local function isSurgeryText(t)
    t = t:lower()
    for _, k in ipairs(KEYS) do if t:find(k, 1, true) then return true end end
end
local function path(o)
    local p, cur, n = {}, o, 0
    while cur and cur ~= game and n < 6 do p[#p + 1] = cur.Name cur = cur.Parent n += 1 end
    return table.concat(p, "<")
end

local function scan()
    local pg = LP:FindFirstChildOfClass("PlayerGui")
    if not pg then return end
    local now, any = {}, false
    for _, o in ipairs(pg:GetDescendants()) do
        local t = textOf(o)
        if t and visible(o) then
            if isSurgeryText(t) then any = true end
            now[o] = t
        end
    end
    do -- dari dump: layar ada di PlayerGui.MenuGui.Surgery
        local sf = pg:FindFirstChild("Surgery", true)
        if sf and sf:IsA("GuiObject") and visible(sf) then any = true end
    end
    S.Real = any -- deteksi asli (dipakai Auto); mode lebar hanya untuk pencatatan
    if S.Wide then any = true end
    if any ~= S.Active then
        S.Active = any
        add(any and "=== LAYAR SURGERY TERDETEKSI ===" or "=== layar surgery hilang ===")
        if any then S.Texts = {} end
    end
    if not S.Active then return end
    for o, t in pairs(now) do
        S.Chg = S.Chg or {}
        if S.Texts[o] ~= t and (S.Chg[o] or 0) < 4 then
            S.Chg[o] = (S.Chg[o] or 0) + 1
            add(("TEKS %s: %s%s"):format(path(o), S.Texts[o] and ('"' .. S.Texts[o] .. '" -> ') or "baru ", '"' .. t .. '"'))
        end
    end
    for o, t in pairs(S.Texts) do
        if now[o] == nil and (S.Chg and (S.Chg[o] or 0) < 4) then add(("TEKS hilang %s: \"%s\""):format(path(o), t)) end
    end
    S.Texts = now
end

-- ===== alat yang ditekan =====
local function collectTexts(root, acc, limit)
    for _, o in ipairs(root:GetDescendants()) do
        local t = textOf(o)
        if t then
            acc[#acc + 1] = t
            if #acc >= limit then break end
        end
    end
    local t = textOf(root)
    if t then acc[#acc + 1] = t end
end
local function onPress(input)
    if input.UserInputType ~= Enum.UserInputType.MouseButton1 and input.UserInputType ~= Enum.UserInputType.Touch then return end
    if not S.Active then return end
    local pg = LP:FindFirstChildOfClass("PlayerGui")
    if not pg then return end
    local pos = input.Position
    local inset = GuiService:GetGuiInset()
    local ok, objs = pcall(function() return pg:GetGuiObjectsAtPosition(pos.X, pos.Y) end)
    if not ok then return end
    S.PressN += 1
    S.LastPress = os.clock()
    S.LastPressId = S.PressN
    local parts = {}
    for i, o in ipairs(objs) do
        if i > 4 then break end
        local acc = {}
        -- kumpulkan teks dari objek + tetangga di slot yang sama (naik 2 level)
        local slot = o
        for _ = 1, 2 do if slot.Parent and slot.Parent:IsA("GuiObject") then slot = slot.Parent end end
        collectTexts(slot, acc, 6)
        parts[#parts + 1] = ("%s(%s) teks=[%s]"):format(path(o), o.ClassName, table.concat(acc, " | "))
    end
    add(("TEKAN #%d pos=(%d,%d) inset=%d: %s"):format(S.PressN, pos.X, pos.Y, inset.Y, #parts > 0 and table.concat(parts, " ;; ") or "(tidak ada GUI)"))
end

-- ===== remote =====
local Rate = {}
local function noisy(name)
    local r = Rate[name]
    local now = os.clock()
    if not r then r = { t0 = now, n = 0, muted = false } Rate[name] = r end
    if now - r.t0 > 10 then
        r.muted = r.n > 8
        r.t0, r.n = now, 0
        if r.muted and not r.told then r.told = true add("NOISE diabaikan (>8 panggilan/10 dtk): " .. name) end
    end
    r.n += 1
    return r.muted or (r.n > 8 and now - r.t0 < 10 and r.n > 12)
end
local function tag() return (os.clock() - S.LastPress < 1.5) and (" <-tekan#" .. tostring(S.LastPressId)) or "" end
S.HookOK = false
if type(hookmetamethod) == "function" and type(getnamecallmethod) == "function" then
    pcall(function()
        local old
        old = hookmetamethod(game, "__namecall", function(self, ...)
            local m = getnamecallmethod()
            if S.Alive and (m == "FireServer" or m == "InvokeServer") and typeof(self) == "Instance" then
                local args = table.pack(...)
                task.defer(function()
                    if noisy(self.Name) then return end
                    local parts = {}
                    for i = 1, args.n do parts[i] = ser(args[i]) end
                    add(("REMOTE OUT %s:%s(%s)%s"):format(self:GetFullName(), m, table.concat(parts, ", "), tag()))
                end)
            end
            return old(self, ...)
        end)
        S.HookOK = true
    end)
end
local function watchRemote(r)
    if r:IsA("RemoteEvent") then
        conn(r.OnClientEvent:Connect(function(...)
            if noisy("IN:" .. r.Name) then return end
            local args, parts = table.pack(...), {}
            for i = 1, args.n do parts[i] = ser(args[i]) end
            add(("REMOTE IN  %s(%s)%s"):format(r:GetFullName(), table.concat(parts, ", "), tag()))
        end))
    end
end
for _, r in ipairs(RS:GetDescendants()) do watchRemote(r) end
conn(RS.DescendantAdded:Connect(watchRemote))

-- ===== dump struktur GUI =====
local function dumpGui()
    local pg = LP:FindFirstChildOfClass("PlayerGui")
    add("--- DUMP GUI (yang terlihat) ---")
    for _, o in ipairs(pg:GetDescendants()) do
        if o:IsA("GuiObject") and visible(o) then
            local t = textOf(o)
            if t or o:IsA("ImageButton") or o:IsA("TextButton") then
                add(("GUI %s (%s)%s"):format(path(o), o.ClassName, t and (' "' .. t .. '"') or ""))
            end
        end
    end
    add("--- selesai dump ---")
end

local function dumpSurgery()
    local pg = LP:FindFirstChildOfClass("PlayerGui")
    local root = pg and pg:FindFirstChild("Surgery", true)
    if not root then add("DUMP SURGERY: frame 'Surgery' tidak ditemukan di PlayerGui") return end
    add("--- DUMP SURGERY: " .. root:GetFullName() .. " ---")
    local n = 0
    for _, o in ipairs(root:GetDescendants()) do
        if o:IsA("GuiObject") then
            n += 1
            local bits = { o.ClassName, o.Name, o.Visible and "vis" or "hid" }
            local p, sz = o.AbsolutePosition, o.AbsoluteSize
            bits[#bits + 1] = ("pos=%d,%d size=%dx%d"):format(p.X, p.Y, sz.X, sz.Y)
            if o:IsA("TextLabel") or o:IsA("TextButton") then bits[#bits + 1] = ('text="%s"'):format(o.Text) end
            if o:IsA("ImageLabel") or o:IsA("ImageButton") then bits[#bits + 1] = "img=" .. tostring(o.Image) end
            local at = {}
            for k, v in pairs(o:GetAttributes()) do at[#at + 1] = k .. "=" .. tostring(v) end
            if #at > 0 then bits[#bits + 1] = "attr{" .. table.concat(at, ",") .. "}" end
            local depth = #o:GetFullName():gsub("[^%.]", "") - #root:GetFullName():gsub("[^%.]", "")
            add(("  %s%s"):format(("  "):rep(math.max(depth - 1, 0)), table.concat(bits, " | ")))
        end
    end
    add(("--- selesai dump surgery (%d objek) ---"):format(n))
end

conn(UIS.InputBegan:Connect(onPress))
task.spawn(function()
    while S.Alive do
        pcall(scan)
        task.wait(0.25)
    end
end)


-- ===== AUTO SURGERY (berdasarkan aturan wiki Growtopia; nama UI aslinya masih tebakan -> lihat log) =====
local Auto = { On = false, Delay = 0.7, Done = 0, Step = 0, Why = "mati", Stats = {} }
S.Auto = Auto
local VIM = nil
pcall(function() VIM = game:GetService("VirtualInputManager") end)

local TOOLS = { -- nama yang dicari di teks slot alat
    ultrasound = "ultrasound", lab = "lab kit", scalpel = "scalpel", anesthetic = "anesthetic",
    stitches = "stitches", clamp = "clamp", sponge = "sponge", antiseptic = "antiseptic",
    antibiotics = "antibiotic", transfusion = "transfusion", pins = "pins", splint = "splint",
    defib = "defibrillator",
}

-- Semua teks terlihat, berurutan
local function screenTexts()
    local pg = LP:FindFirstChildOfClass("PlayerGui")
    local out = {}
    if not pg then return out end
    for _, o in ipairs(pg:GetDescendants()) do
        local t = textOf(o)
        if t and visible(o) then out[#out + 1] = { o = o, t = t, l = t:lower() } end
    end
    return out
end

-- Nilai label: "Pulse: Weak" atau "Pulse" + label berikutnya
local function field(texts, key)
    for i, e in ipairs(texts) do
        local rest = e.l:match("^%s*" .. key .. "%s*[:%-]%s*(.+)$")
        if rest then return rest end
        if e.l:gsub("%s+$", "") == key and texts[i + 1] then return texts[i + 1].l end
    end
end
local function readState(texts)
    local st = {}
    st.pulse = field(texts, "pulse")
    st.status = field(texts, "status")
    st.site = field(texts, "operation site") or field(texts, "site")
    local temp = field(texts, "temp") or field(texts, "temperature")
    st.temp = temp and tonumber(temp:match("[%d%.]+")) or nil
    local inc = field(texts, "incisions") or field(texts, "incision")
    st.inc = inc and tonumber(inc:match("%d+")) or nil
    st.vis = field(texts, "visibility")
    st.bleed = field(texts, "bleeding")
    st.all = {}
    for _, e in ipairs(texts) do st.all[#st.all + 1] = e.l end
    st.blob = table.concat(st.all, " | ")
    return st
end

-- Cari slot alat dengan nama tertentu (teks terlihat). Jumlah dibaca dari "x5" di slot yang sama.
local function findTool(texts, name)
    for _, e in ipairs(texts) do
        if e.l:find(name, 1, true) and not e.l:find("are you sure", 1, true) and #e.l < 40 then
            local slot = e.o
            -- naik sampai ketemu tombol (GuiButton)
            local btn, cur = nil, e.o
            for _ = 1, 4 do
                if cur and cur:IsA("GuiButton") then btn = cur break end
                cur = cur and cur.Parent
                if not (cur and cur:IsA("GuiObject")) then break end
            end
            btn = btn or slot
            local count
            local root = btn.Parent or btn
            for _, o in ipairs(root:GetDescendants()) do
                local t = textOf(o)
                local n = t and (t:lower():match("^x%s*(%d+)$") or t:lower():match("x%s*(%d+)"))
                if n then count = tonumber(n) break end
            end
            return btn, count
        end
    end
end

local function clickObj(o)
    if not o or not o.Parent then return false end
    local inset = GuiService:GetGuiInset()
    local sg = o:FindFirstAncestorWhichIsA("ScreenGui")
    local dy = (sg and sg.IgnoreGuiInset) and 0 or inset.Y
    local pos, size = o.AbsolutePosition, o.AbsoluteSize
    local x, y = pos.X + size.X / 2, pos.Y + size.Y / 2 + dy
    if VIM then
        local ok = pcall(function()
            VIM:SendMouseButtonEvent(x, y, 0, true, game, 0)
            task.wait(0.05)
            VIM:SendMouseButtonEvent(x, y, 0, false, game, 0)
        end)
        if ok then return true end
    end
    if type(getconnections) == "function" then
        local fired = false
        for _, sig in ipairs({ "Activated", "MouseButton1Click" }) do
            local ok, cs = pcall(function() return getconnections(o[sig]) end)
            if ok and cs then
                for _, c in ipairs(cs) do if pcall(function() c:Fire() end) then fired = true end end
            end
            if fired then break end
        end
        return fired
    end
    return false
end

local function has(s, ...)
    if not s then return false end
    for _, k in ipairs({ ... }) do if s:find(k, 1, true) then return true end end
    return false
end

-- Satu keputusan. Mengembalikan nama alat / "fix" / nil (tidak ada yang perlu) + alasan.
local function decide(st, texts, mem)
    local awake = has(st.status, "awake", "coming")
    -- 1) darurat
    if has(st.status, "heart stopped", "stopped") or has(st.blob, "heart has stopped", "heart stopped") then return "defib", "jantung berhenti" end
    if has(st.pulse, "extremely weak", "very weak") or has(st.pulse, "weak") then return "transfusion", "nadi lemah" end
    if has(st.vis, "low", "poor", "none", "zero") or has(st.blob, "hard to see", "can't see", "cannot see") then return "sponge", "visibilitas rendah" end
    if st.temp and st.temp >= 100.5 then
        if not mem.lab then mem.lab = true return "lab", "demam: Lab Kit dulu" end
        return "antibiotics", ("suhu %.1f"):format(st.temp)
    end
    if has(st.site, "unsanitary", "unclean", "not sanitized", "dirty") and (st.inc or 0) >= 0 then return "antiseptic", "lokasi kotor" end
    if has(st.bleed, "losing", "heavy", "quick") and (st.inc or 0) > 0 then return "clamp", "pendarahan" end
    -- 2) diagnosis sekali
    if not mem.ultra then mem.ultra = true return "ultrasound", "diagnosis awal" end
    local fixBtn = false
    for _, e in ipairs(texts) do
        if e.l:find("fix it", 1, true) and #e.l < 30 then fixBtn = e.o end
    end
    local inc = st.inc
    -- 3) tulang
    if inc and inc > 0 or mem.scalpels > 0 then
        if has(st.blob, "shattered") then return "pins", "tulang hancur" end
        if has(st.blob, "broken") then return "splint", "tulang patah" end
    end
    -- 4) Fix it hanya setelah semua sayatan tertutup
    if fixBtn then
        if inc and inc > 0 then return "stitches", ("tutup sayatan (%d)"):format(inc) end
        return "fix", "tekan Fix it"
    end
    -- 5) sayatan sampai tombol Fix it muncul
    if awake then return "anesthetic", "pasien masih sadar" end
    if has(st.status, "unconscious") or has(st.status, "near coma") == false then
        if mem.scalpels >= 8 then return nil, "8 sayatan tanpa Fix it muncul; berhenti (cek log)" end
        return "scalpel", "buat sayatan"
    end
    return nil, "status tidak dikenal"
end

function Auto.step(mem)
    local texts = screenTexts()
    local st = readState(texts)
    local tool, why = decide(st, texts, mem)
    local desc = ("pulse=%s status=%s suhu=%s site=%s inc=%s bleed=%s"):format(
        tostring(st.pulse), tostring(st.status), tostring(st.temp), tostring(st.site), tostring(st.inc), tostring(st.bleed))
    if not tool then
        Auto.Why = why
        add("AUTO tidak ada aksi: " .. tostring(why) .. " | " .. desc)
        return false
    end
    -- jaga keamanan: scalpel tidak boleh saat pasien sadar / status tidak terbaca
    if tool == "scalpel" and (not st.status or has(st.status, "awake", "coming")) then
        add("AUTO tahan scalpel: status pasien " .. tostring(st.status))
        Auto.Why = "scalpel ditahan (pasien sadar / status tidak terbaca)"
        return false
    end
    local btn, count
    if tool == "fix" then
        for _, e in ipairs(texts) do
            if e.l:find("fix it", 1, true) and #e.l < 30 then btn = e.o break end
        end
        if btn then
            local cur = btn
            for _ = 1, 3 do if cur:IsA("GuiButton") then break end cur = cur.Parent or cur end
            btn = cur
        end
    else
        btn, count = findTool(texts, TOOLS[tool])
    end
    if not btn then
        Auto.Why = "tombol " .. tool .. " tidak ditemukan"
        add("AUTO tombol tidak ketemu: " .. tool .. " (" .. why .. ")")
        return false
    end
    if count and count <= 0 then
        Auto.Why = "alat " .. tool .. " habis"
        add("AUTO alat habis: " .. tool)
        return false
    end
    -- hentikan kalau alat yang sama ditekan berulang tanpa perubahan state
    local sig = tool .. "|" .. desc
    if mem.lastSig == sig then mem.same = (mem.same or 0) + 1 else mem.same = 0 end
    mem.lastSig = sig
    if mem.same >= 4 then
        Auto.Why = "state tidak berubah setelah 5x " .. tool
        add("AUTO berhenti: " .. tool .. " ditekan 5x tanpa perubahan state | " .. desc)
        return false
    end
    if tool == "scalpel" then mem.scalpels += 1 end
    Auto.Step += 1
    Auto.Why = ("%s (%s)"):format(tool, why)
    add(("AUTO #%d %s: %s | %s"):format(Auto.Step, tool, why, desc))
    clickObj(btn)
    return true
end

local function autoLoop()
    local mem
    while S.Alive do
        task.wait(0.1)
        if Auto.On then
            if not S.Real then
                -- tidak ada layar surgery: tunggu (mulai Surg-E manual)
                if mem then Auto.Done += 1 add("AUTO layar surgery selesai / hilang (selesai ke-" .. Auto.Done .. ")") end
                mem = nil
                Auto.Why = "menunggu layar surgery (buka Surg-E)"
                task.wait(0.5)
            else
                mem = mem or { scalpels = 0 }
                local ok, res = pcall(Auto.step, mem)
                if not ok then
                    add("AUTO ERROR: " .. tostring(res))
                    Auto.On = false
                    if Auto.Toggle then pcall(function() Auto.Toggle:Set(false) end) end
                elseif res == false then
                    task.wait(1.2) -- beri waktu state berubah, lalu coba lagi
                    if (mem.same or 0) >= 4 or Auto.Why:find("habis") then
                        Auto.On = false
                        if Auto.Toggle then pcall(function() Auto.Toggle:Set(false) end) end
                        add("AUTO dimatikan: " .. Auto.Why)
                    end
                else
                    task.wait(Auto.Delay)
                end
            end
        end
    end
end
task.spawn(autoLoop)

-- ===== menu =====
local function loadWindUI()
    for _, url in ipairs({
        "https://raw.githubusercontent.com/Footagesus/WindUI/1.6.66/dist/main.lua",
        "https://github.com/Footagesus/WindUI/releases/download/1.6.66/main.lua",
    }) do
        local ok, src = pcall(function() return game:HttpGet(url) end)
        if ok and type(src) == "string" and #src > 100 then
            local f = loadstring(src)
            if f then return f() end
        end
    end
end
local okUI, WindUI = pcall(loadWindUI)
S.StatusText = function()
    return ("Versi: " .. S.Version .. " | Layar surgery: %s | Hook remote: %s | Clipboard: %s | Baris log: %d | Tekan: %d"):format(
        S.Active and "YA" or "tidak", S.HookOK and "ya" or "TIDAK", clip and "ya" or "TIDAK", #S.Log, S.PressN)
end
if okUI and WindUI then
    S.Window = WindUI:CreateWindow({
        Title = "n4th Surgery", Icon = "stethoscope", Author = "Surg-E " .. S.Version,
        Folder = "n4thSurgery", Size = UDim2.fromOffset(520, 340), Theme = "Dark",
        ToggleKey = Enum.KeyCode.Insert,
    })
    pcall(function() S.Window:EditOpenButton({ Title = "Surgery Spy", Icon = "stethoscope", Draggable = true, OnlyMobile = false }) end)
    local tab = S.Window:Tab({ Title = "Detektor", Icon = "search" })
    S.Status = tab:Paragraph({ Title = "Status", Desc = S.StatusText() })
    local function out(text, label)
        if clip then
            clip(text)
            pcall(function() WindUI:Notify({ Title = "Surgery Spy", Content = label .. " disalin", Duration = 3 }) end)
        elseif writefile then
            pcall(writefile, "n4thSurgery_log.txt", text)
            pcall(function() WindUI:Notify({ Title = "Surgery Spy", Content = "Disimpan ke n4thSurgery_log.txt", Duration = 4 }) end)
        end
    end
    tab:Toggle({ Title = "Mode lebar (catat semua teks UI baru)", Desc = "Nyalakan kalau layar surgery tidak terdeteksi. Matikan setelah ketemu", Default = true,
        Callback = function(v) S.Wide = v and true or false end })
    tab:Button({ Title = "Salin 60 baris terakhir", Callback = function()
        local from = math.max(1, #S.Log - 59)
        out(table.concat(S.Log, "\n", from), "60 baris")
    end })
    tab:Button({ Title = "Salin semua log", Callback = function() out(table.concat(S.Log, "\n"), "Semua log") end })
    tab:Button({ Title = "Simpan ke file", Callback = function()
        if writefile then pcall(writefile, "n4thSurgery_log.txt", table.concat(S.Log, "\n")) end
    end })
    tab:Button({ Title = "Dump Surgery lengkap", Desc = "Buka layar Surg-E (pasien + alat terlihat), lalu tekan. Isi: nama, posisi, gambar, teks tiap slot", Callback = dumpSurgery })
    tab:Button({ Title = "Dump struktur GUI", Desc = "Buka layar Surg-E dulu, lalu tekan ini", Callback = dumpGui })
    tab:Button({ Title = "Hapus log", Callback = function() S.Log = {} S.PressN = 0 end })
    local atab = S.Window:Tab({ Title = "Auto Surgery", Icon = "heart-pulse" })
    Auto.Info = atab:Paragraph({ Title = "Status Auto", Desc = "mati" })
    Auto.Toggle = atab:Toggle({
        Title = "Auto Surgery (Surg-E)",
        Desc = "Buka layar Surg-E dulu, lalu nyalakan. Pembacaan UI masih tebakan: cek log kalau tidak jalan",
        Default = false,
        Callback = function(v)
            Auto.On = v and true or false
            add(Auto.On and "AUTO dinyalakan" or "AUTO dimatikan")
        end,
    })
    atab:Slider({
        Title = "Jeda antar tekan (detik)", Step = 0.1,
        Value = { Min = 0.3, Max = 2, Default = 0.7 },
        Callback = function(v) Auto.Delay = tonumber(v) or 0.7 end,
    })
    task.spawn(function()
        while S.Alive do
            task.wait(0.5)
            pcall(function() Auto.Info:SetDesc(("%s | langkah: %d | selesai: %d | %s"):format(Auto.On and "JALAN" or "mati", Auto.Step, Auto.Done, tostring(Auto.Why))) end)
        end
    end)
end
add(("n4th Surgery %s (%s) aktif. Lakukan Surg-E manual, satu alat satu tekan."):format(S.Version, S.Build))
print("[n4th Surgery] " .. S.Version .. " aktif; menu: Insert")
