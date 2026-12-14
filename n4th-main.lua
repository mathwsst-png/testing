-- n4th Surgery v5 (perbaikan besar dari v4)
-- Detektor + Auto Surgery Surg-E. Aturan dari Growtopia Wiki (Guide:Surgery).
-- Aman secara default: mode DRY-RUN menyala (hanya menampilkan keputusan, tidak menekan apa pun).
-- Engine keputusan dipisah supaya bisa diuji (lihat bagian ENGINE).

local G = (getgenv and getgenv()) or _G

-- =====================================================================
-- ENGINE: murni (tanpa Roblox). Input: st (hasil baca layar) + mem (ingatan sesi).
-- =====================================================================
local Engine = {}

-- cuts = jumlah insisi menurut wiki; fix = ada tombol Fix it; us = perlu Ultrasound;
-- lab = perlu Lab Kit (antibiotik); sep = perlu Antiseptic
Engine.DIAG = {
    { key = "brokenarm",  names = { "broken arm" },                    cuts = 0, fix = false, us = true },
    { key = "brokenleg",  names = { "broken leg" },                    cuts = 1, fix = false, us = true },
    { key = "flu",        names = { "%f[%a]flu%f[%A]" },               cuts = 0, fix = false, us = false, lab = true },
    { key = "nose",       names = { "nose job", "self%-esteem" },      cuts = 1, fix = false, us = false },
    { key = "lung",       names = { "lung tumor" },                    cuts = 1, fix = true,  us = true },
    { key = "heart",      names = { "heart attack" },                  cuts = 2, fix = true,  us = true },
    { key = "brain",      names = { "brain tumor" },                   cuts = 5, fix = true,  us = true },
    { key = "liver",      names = { "liver infection" },               cuts = 2, fix = true,  us = true, lab = true },
    { key = "kidney",     names = { "kidney" },                        cuts = 1, fix = true,  us = true, lab = true },
    { key = "appendix",   names = { "appendicitis" },                  cuts = 3, fix = true,  us = true, lab = true, sep = true },
    { key = "worldlock",  names = { "world lock" },                    cuts = 2, fix = true,  us = true, lab = true },
    { key = "herniated",  names = { "herniated", "spine" },            cuts = 3, fix = true,  us = true, sep = true },
    { key = "everything", names = { "broken everything", "truck" },    cuts = 2, fix = false, us = true, lab = true },
    { key = "headinjury", names = { "head injury" },                   cuts = 1, fix = true,  us = true },
    { key = "trauma",     names = { "punctured lung", "serious trauma" }, cuts = 2, fix = false, us = true, sep = true },
    { key = "massive",    names = { "massive trauma" },                cuts = 3, fix = false, us = true },
}
-- malady: perilakunya acak; auto berhenti dan minta dikerjakan manual
Engine.MALADY = { "lupus", "brainworms", "moldy guts", "ecto%-bones", "fatty liver", "chaos infection",
    "broken heart", "grumbleteeth", "chicken feet", "gem cuts", "torn punching muscle", "love struck" }

function Engine.detect(blob)
    for _, m in ipairs(Engine.MALADY) do
        if blob:find(m) then return nil, m end
    end
    for _, d in ipairs(Engine.DIAG) do
        for _, n in ipairs(d.names) do
            if blob:find(n) then return d, nil end
        end
    end
    return nil, nil
end

-- Mengembalikan: kode tool (defib sponge anes stitch scalp us septic lab abx trans splint pins clamp fix)
-- atau "done" atau nil + alasan (berhenti, minta bantuan).
function Engine.decide(st, mem)
    local d = st.diag
    local aw, pu, vi, si, bl = st.status, st.pulse, st.vis or "ok", st.site, st.bleed or "none"
    local te = st.temp
    local inc, brk, sht = st.inc, st.broken or 0, st.shattered or 0
    local made = mem.scalp or 0
    local tempBad = te ~= nil and te > 100.4

    if st.malady then return nil, "malady terdeteksi (" .. st.malady .. "): kerjakan manual" end
    if vi == "blind" then return "sponge", "tidak terlihat: hanya Sponge yang bisa dipakai" end
    if not aw then return nil, "status pasien tidak terbaca" end
    if inc == nil then return nil, "jumlah insisi tidak terbaca (jalankan Dump Surgery)" end

    -- jumlah insisi yang harus dibuat
    local target
    if d then target = d.cuts
    elseif sht > 0 then target = 1
    elseif brk > 0 then target = 0
    else target = 99 end
    local capped = made >= 5
    local needCuts = (not st.fixBtn) and (not mem.fixed) and made < target and not capped

    -- 1) darurat
    if aw == "heart" then
        if vi == "hard" then return "sponge", "jantung berhenti + sulit melihat: Sponge dulu, lalu Defibrillator" end
        return "defib", "jantung berhenti: wajib dalam 2 move"
    end
    if aw == "awake" and inc > 0 then return "anes", "pasien Awake dengan insisi terbuka" end
    if te and te >= 107 then
        if mem.lab then return "abx", "suhu kritis" end
        return "lab", "suhu kritis: Lab Kit membuka Antibiotics"
    end
    if pu == "xweak" or (pu == "weak" and bl ~= "none") then return "trans", "pulse melemah" end
    if aw == "coming" and (inc > 0 or needCuts or (sht > 0 and mem.us)) then
        return "anes", "pasien akan bangun dalam 2 move"
    end
    if bl == "quick" or bl == "mid" then
        if inc == 0 then return "stitch", "hentikan darah" end
        if needCuts then return "clamp", "Clamp menahan darah tanpa menutup insisi" end
        return "stitch", "tutup insisi untuk hentikan darah"
    end
    if vi == "hard" then return "sponge", "visibilitas rendah melipatgandakan skill fail" end

    -- 2) diagnosis
    if not mem.us and (d == nil or d.us) then return "us", "diagnosis dan membuka Splint/Pins" end
    if (tempBad or (d and d.lab)) and not mem.lab then return "lab", "Lab Kit membuka Antibiotics" end

    -- 3) keadaan bersih sebelum memotong
    if inc == 0 and made == 0 and not mem.fixed then
        if si == "unclean" or si == "unsan" or (si == "notsan" and d and d.sep) then
            return "septic", "bersihkan situs sebelum memotong (sumber infeksi)"
        end
        if tempBad and mem.lab then return "abx", "suhu harus normal sebelum memotong" end
    end

    -- 4) hanya tulang patah biasa
    if d and d.cuts == 0 and not d.fix and brk > 0 and mem.us then return "splint", "perbaiki tulang broken" end

    -- 5) buat insisi (bius dulu)
    if needCuts then
        if aw == "awake" or aw == "coming" then return "anes", "bius sebelum Scalpel" end
        return "scalp", ("insisi %d dari %s"):format(made + 1, target == 99 and "sampai Fix it muncul" or tostring(target))
    end

    -- 6) Fix it
    if st.fixBtn and not mem.fixed then return "fix", "tombol Fix it muncul: jangan Scalpel lagi" end
    if d and d.fix and not mem.fixed and not st.fixBtn and made >= d.cuts and d.cuts > 0 and inc > 0 then
        return nil, "insisi sudah cukup tapi tombol Fix it belum muncul: cek manual"
    end

    -- 7) tulang
    if sht > 0 and mem.us then
        if inc > 1 then return "stitch", "jahit sampai tersisa 1 insisi" end
        if inc == 1 then return "pins", "perbaiki tulang shattered" end
        if aw == "awake" or aw == "coming" then return "anes", "perlu insisi untuk Pins: bius dulu" end
        return "scalp", "perlu 1 insisi untuk Pins"
    end

    -- 8) penutupan
    if inc > 0 then return "stitch", "tutup insisi sampai 0" end
    if brk > 0 and mem.us then return "splint", "perbaiki tulang broken" end
    if bl ~= "none" then return "stitch", "hentikan sisa pendarahan" end
    if tempBad and mem.lab then return "abx", "suhu harus 100.4 atau kurang" end
    return "done", "semua syarat selesai terpenuhi"
end

if G.__N4TH_SURGERY_TEST then return Engine end

-- =====================================================================
-- Roblox: state, log
-- =====================================================================
if G.__n4thSurgery and G.__n4thSurgery.Cleanup then pcall(G.__n4thSurgery.Cleanup) end

local S = { Version = "v5", Build = "2026-12-15-surgery-v5", Wide = false, Conns = {}, Log = {}, Alive = true,
    Start = os.clock(), PressN = 0, Texts = {}, Active = false, LastPress = -99, Alerts = {} }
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
    if t == "string" then return ('"%s"'):format(#v > 60 and v:sub(1, 60) .. "..." or v) end
    if t == "table" then
        if d >= 2 then return "{...}" end
        local out, n = {}, 0
        for k, x in pairs(v) do
            n = n + 1
            if n > 8 then out[#out + 1] = "..." break end
            out[#out + 1] = tostring(k) .. "=" .. ser(x, d + 1)
        end
        return "{" .. table.concat(out, ", ") .. "}"
    end
    if t == "Instance" then return "<" .. v.ClassName .. " " .. v.Name .. ">" end
    if t == "buffer" then
        local ok, str = pcall(function() return buffer.tostring(v) end)
        if ok then
            local hex = str:sub(1, 48):gsub(".", function(c) return ("%02x"):format(c:byte()) end)
            return ("buf[%d]=%s%s"):format(#str, hex, #str > 48 and "..." or "")
        end
    end
    return tostring(v)
end

-- =====================================================================
-- Teks layar
-- =====================================================================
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

local function path(o)
    local p, cur, n = {}, o, 0
    while cur and cur ~= game and n < 6 do p[#p + 1] = cur.Name cur = cur.Parent n = n + 1 end
    return table.concat(p, "<")
end

local function norm(t) return (t:lower():gsub("\226\128\153", "'"):gsub("\226\128\152", "'")) end

-- Pesan skill fail / batas / gagal dari wiki. act: efek pada auto.
local MSG = {
    { "contaminated the sample", "SKILL FAIL Lab Kit", "lab" },
    { "scanned the nurse", "SKILL FAIL Ultrasound", "us" },
    { "screwed it up", "SKILL FAIL Fix it", nil },
    { "eat the sponge", "SKILL FAIL Sponge" },
    { "inhaling all the anesthetic", "SKILL FAIL Anesthetic" },
    { "tied yourself up in stitches", "SKILL FAIL Stitches" },
    { "nasty scar", "SKILL FAIL Scalpel (darah lebih banyak)" },
    { "spilled antiseptic", "SKILL FAIL Antiseptic" },
    { "wrong medication", "SKILL FAIL Antibiotics (suhu naik)" },
    { "spilled blood everywhere", "SKILL FAIL Transfusion" },
    { "somehow cut the patient", "SKILL FAIL Splint" },
    { "jabbed the pin", "SKILL FAIL Pins" },
    { "electrocuted yourself", "SKILL FAIL Defibrillator" },
    { "clamp fell out", "SKILL FAIL Clamp" },
    { "clamped your nose", "SKILL FAIL Clamp" },
    { "stabbed the patient in a vital organ", "FATAL: Scalpel setelah Fix it / insisi cukup", "stop" },
    { "stabbed someone who was fully awake", "GAGAL: Scalpel saat pasien Awake", "stop" },
    { "medical license is revoked", "GAGAL: lisensi dicabut (Malpractice)", "stop" },
    { "permanently", "GAGAL: pasien koma permanen", "stop" },
    { "wasted a sponge", "tool terbuang: Sponge" },
    { "mouth shut", "tool terbuang: Stitches" },
    { "pin%-juggling", "tool terbuang: Pins" },
    { "slap patients with splints", "tool terbuang: Splint" },
    { "didn't find any abnormal masses", "tool terbuang: Ultrasound" },
}

local function checkMessages(now)
    for o, t in pairs(now) do
        if not S.SeenMsg then S.SeenMsg = {} end
        local l = norm(t)
        for _, m in ipairs(MSG) do
            if l:find(m[1]) and S.SeenMsg[o] ~= l then
                S.SeenMsg[o] = l
                add("PESAN: " .. m[2] .. "  <- \"" .. t:sub(1, 70) .. "\"")
                S.Alerts[#S.Alerts + 1] = { at = os.clock(), act = m[3], text = m[2] }
            end
        end
    end
end

-- Layar surgery asli: harus ada "pulse" dan ("operation site" atau "incision"). Nama alat saja TIDAK cukup
-- (inventory juga menampilkan "Surgical Sponge" dll).
local function isRealSurgery(now)
    local blob = ""
    for _, t in pairs(now) do blob = blob .. " " .. norm(t) end
    return blob:find("pulse", 1, true) and (blob:find("operation site", 1, true) or blob:find("incision", 1, true)) and true or false
end

local function scan()
    local pg = LP:FindFirstChildOfClass("PlayerGui")
    if not pg then return end
    local now = {}
    for _, o in ipairs(pg:GetDescendants()) do
        local t = textOf(o)
        if t and visible(o) then now[o] = t end
    end
    S.Real = isRealSurgery(now)
    local any = S.Real or S.Wide
    if any ~= S.Active then
        S.Active = any
        add(any and "=== LAYAR SURGERY TERDETEKSI ===" or "=== layar surgery hilang ===")
        if any then S.Texts = {} S.Chg = {} S.SeenMsg = {} end
    end
    if not S.Active then return end
    S.Chg = S.Chg or {}
    for o, t in pairs(now) do
        if S.Texts[o] ~= t and (S.Chg[o] or 0) < 4 then
            S.Chg[o] = (S.Chg[o] or 0) + 1
            add(("TEKS %s: %s%s"):format(path(o), S.Texts[o] and ('"' .. S.Texts[o] .. '" -> ') or "baru ", '"' .. t .. '"'))
        end
    end
    checkMessages(now)
    S.Texts = now
end

-- =====================================================================
-- Pembacaan state (tahan banting: label bergandeng "Pulse: Weak" atau dua label terpisah)
-- =====================================================================
local function screenTexts()
    local pg = LP:FindFirstChildOfClass("PlayerGui")
    local out = {}
    if not pg then return out end
    for _, o in ipairs(pg:GetDescendants()) do
        local t = textOf(o)
        if t and visible(o) then out[#out + 1] = { o = o, t = t, l = norm(t) } end
    end
    return out
end

local function field(texts, ...)
    for _, key in ipairs({ ... }) do
        for i, e in ipairs(texts) do
            local rest = e.l:match("^%s*" .. key .. "%s*[:%-]%s*(.+)$")
            if rest then return rest end
            if e.l:gsub("%s+$", "") == key and texts[i + 1] then return texts[i + 1].l end
        end
    end
end

local function readState(texts)
    local st = {}
    local parts = {}
    for _, e in ipairs(texts) do parts[#parts + 1] = e.l end
    local blob = table.concat(parts, " | ")
    st.blob = blob

    -- status
    local s = field(texts, "status") or ""
    if blob:find("heart stopped", 1, true) or s:find("heart") then st.status = "heart"
    elseif s:find("coming") then st.status = "coming"
    elseif s:find("coma") then st.status = "coma"
    elseif s:find("unconscious") or s:find("asleep") then st.status = "uncon"
    elseif s:find("awake") then st.status = "awake" end

    -- pulse
    local p = field(texts, "pulse") or ""
    if p:find("extremely") or p:find("very weak") then st.pulse = "xweak"
    elseif p:find("weak") then st.pulse = "weak"
    elseif p:find("steady") then st.pulse = "steady"
    elseif p:find("strong") then st.pulse = "strong" end

    -- suhu
    local t = field(texts, "temp", "temperature")
    st.temp = t and tonumber(t:match("%d+%.?%d*")) or nil

    -- visibilitas
    if blob:find("can't see", 1, true) or blob:find("cannot see", 1, true) or blob:find("can not see", 1, true) then st.vis = "blind"
    elseif blob:find("hard to see", 1, true) or blob:find("harder to see", 1, true) then st.vis = "hard"
    else st.vis = "ok" end

    -- situs operasi
    local site = field(texts, "operation site", "site") or ""
    if site:find("unsanitary") then st.site = "unsan"
    elseif site:find("unclean") then st.site = "unclean"
    elseif site:find("not sanitized") then st.site = "notsan"
    elseif site:find("clean") then st.site = "clean" end

    -- pendarahan
    if blob:find("losing blood quickly", 1, true) then st.bleed = "quick"
    elseif blob:find("losing blood slowly", 1, true) then st.bleed = "slow"
    elseif blob:find("losing blood", 1, true) then st.bleed = "mid"
    else st.bleed = "none" end

    -- insisi dan tulang (angka, bukan kata)
    local inc = field(texts, "incisions", "incision")
    st.inc = inc and tonumber(inc:match("%d+")) or tonumber(blob:match("incisions?%s*[:%-]?%s*(%d+)")) or tonumber(blob:match("(%d+)%s*incisions?"))
    st.broken = tonumber(blob:match("(%d+)%s*broken"))
    st.shattered = tonumber(blob:match("(%d+)%s*shattered"))

    -- tombol Fix it
    for _, e in ipairs(texts) do
        if e.l == "fix it" or e.l == "fix it!" then st.fixBtn = e.o end
    end
    st.diag, st.malady = Engine.detect(blob)
    return st
end

-- tanda tangan state: dipakai untuk memastikan satu tekanan sudah diproses sebelum menekan lagi
local function signature(st, counts)
    local c = {}
    for k, v in pairs(counts or {}) do c[#c + 1] = k .. v end
    table.sort(c)
    return table.concat({ tostring(st.status), tostring(st.pulse), tostring(st.temp), st.vis, tostring(st.site), st.bleed,
        tostring(st.inc), tostring(st.broken), tostring(st.shattered), st.fixBtn and "F" or "-", table.concat(c, ",") }, "|")
end

-- =====================================================================
-- Alat: cari tombol dan jumlah (dari slot yang SAMA, bukan tool lain)
-- =====================================================================
local TOOLKEY = {
    us = "ultrasound", lab = "lab kit", scalp = "scalpel", anes = "anesthetic", stitch = "stitches", clamp = "clamp",
    sponge = "sponge", septic = "antiseptic", abx = "antibiotic", trans = "transfusion", pins = "pins",
    splint = "splint", defib = "defibrillator",
}
local TOOLNAME = { us = "Ultrasound", lab = "Lab Kit", scalp = "Scalpel", anes = "Anesthetic", stitch = "Stitches",
    clamp = "Clamp", sponge = "Sponge", septic = "Antiseptic", abx = "Antibiotics", trans = "Transfusion", pins = "Pins",
    splint = "Splint", defib = "Defibrillator", fix = "Fix it" }

local function countIn(root)
    for _, o in ipairs(root:GetDescendants()) do
        local t = textOf(o)
        if t then
            local n = norm(t):match("^x%s*(%d+)$") or norm(t):match("^(%d+)%s*x$")
            if n then return tonumber(n) end
        end
    end
    local t = textOf(root)
    if t then return tonumber(norm(t):match("x%s*(%d+)")) end
end

local function otherToolInside(root, own)
    for _, o in ipairs(root:GetDescendants()) do
        local t = textOf(o)
        if t then
            local l = norm(t)
            for k, kw in pairs(TOOLKEY) do
                if kw ~= own and #l < 40 and l:find(kw, 1, true) then return true end
            end
        end
    end
    return false
end

-- Mengembalikan tombol dan jumlah. Jumlah hanya dibaca dari ancestor yang tidak memuat tool lain.
local function findTool(texts, key)
    local kw = TOOLKEY[key]
    for _, e in ipairs(texts) do
        if #e.l < 40 and e.l:find(kw, 1, true) and not e.l:find("are you sure", 1, true) then
            local btn, cur = nil, e.o
            for _ = 1, 5 do
                if cur and cur:IsA("GuiButton") then btn = cur break end
                cur = cur and cur.Parent
                if not (cur and cur:IsA("GuiObject")) then break end
            end
            btn = btn or e.o
            local count
            local scope = btn
            for _ = 1, 3 do
                if otherToolInside(scope, kw) then break end
                count = countIn(scope) or count
                if count then break end
                if scope.Parent and scope.Parent:IsA("GuiObject") then scope = scope.Parent else break end
            end
            return btn, count
        end
    end
end

local function findFix(texts)
    for _, e in ipairs(texts) do
        if e.l == "fix it" or e.l == "fix it!" then
            local cur = e.o
            for _ = 1, 3 do
                if cur:IsA("GuiButton") then break end
                cur = (cur.Parent and cur.Parent:IsA("GuiObject")) and cur.Parent or cur
            end
            return cur
        end
    end
end

-- =====================================================================
-- Klik aman: uji tutup-menutupi, lalu VIM, cadangan getconnections
-- =====================================================================
local VIM
pcall(function() VIM = game:GetService("VirtualInputManager") end)

local function inTree(o, root)
    return o == root or o:IsDescendantOf(root) or root:IsDescendantOf(o)
end

-- true kalau tombol di titik tengahnya memang yang paling atas (tidak tertutup tombol/elemen lain)
local function notCovered(btn)
    local pg = LP:FindFirstChildOfClass("PlayerGui")
    if not pg then return true end
    local pos, size = btn.AbsolutePosition, btn.AbsoluteSize
    local ok, objs = pcall(function() return pg:GetGuiObjectsAtPosition(pos.X + size.X / 2, pos.Y + size.Y / 2) end)
    if not ok or type(objs) ~= "table" or #objs == 0 then return true, "uji tutup tidak tersedia" end
    for _, o in ipairs(objs) do
        if inTree(o, btn) then return true end
        if o:IsA("GuiButton") then return false, "tertutup " .. path(o) end
    end
    return true
end

local function clickObj(o)
    if not o or not o.Parent then return false, "tombol hilang" end
    local okc, why = notCovered(o)
    if not okc then return false, why end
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
        for _, sig in ipairs({ "Activated", "MouseButton1Click" }) do
            local ok, cs = pcall(function() return getconnections(o[sig]) end)
            if ok and cs then
                for _, c in ipairs(cs) do if pcall(function() c:Fire() end) then return true end end
            end
        end
    end
    return false, "tidak ada metode klik"
end

-- =====================================================================
-- Auto Surgery
-- =====================================================================
local Auto = { On = false, Dry = true, Delay = 0.8, Done = 0, Step = 0, Why = "mati", MaxPress = 150 }
S.Auto = Auto

local function counts(texts)
    local c = {}
    for k in pairs(TOOLKEY) do
        local b, n = findTool(texts, k)
        if b and n then c[k] = n end
    end
    return c
end

local function stopAuto(reason)
    Auto.On = false
    Auto.Why = reason
    add("AUTO berhenti: " .. reason)
    if Auto.Toggle then pcall(function() Auto.Toggle:Set(false) end) end
    if S.Notify then S.Notify("Auto Surgery berhenti", reason) end
end

local function describe(st)
    return ("status=%s pulse=%s suhu=%s vis=%s site=%s bleed=%s inc=%s broken=%s shattered=%s fix=%s diag=%s"):format(
        tostring(st.status), tostring(st.pulse), tostring(st.temp), tostring(st.vis), tostring(st.site), tostring(st.bleed),
        tostring(st.inc), tostring(st.broken), tostring(st.shattered), st.fixBtn and "ya" or "tidak",
        st.malady or (st.diag and st.diag.key) or "?")
end

local function waitChange(before, timeout)
    local t0 = os.clock()
    while os.clock() - t0 < timeout do
        task.wait(0.15)
        local texts = screenTexts()
        local st = readState(texts)
        if signature(st, counts(texts)) ~= before then return true, st, texts end
    end
    return false
end

local function consumeAlerts(sinceT)
    local stop, last
    for i = #S.Alerts, 1, -1 do
        local a = S.Alerts[i]
        if a.at >= sinceT then
            if a.act == "stop" then stop = a.text end
            last = a
        end
    end
    return stop, last
end

function Auto.peek()
    local texts = screenTexts()
    local st = readState(texts)
    local mem = Auto.lastMem or { scalp = 0 }
    local tool, why = Engine.decide(st, mem)
    local txt = ("%s\n-> %s (%s)"):format(describe(st), tostring(tool), tostring(why))
    add("PEEK " .. txt:gsub("\n", " "))
    return txt
end

function Auto.step(mem)
    local texts = screenTexts()
    local st = readState(texts)
    mem.us = mem.us or false
    local desc = describe(st)
    local tool, why = Engine.decide(st, mem)

    if tool == "done" then
        Auto.Why = "selesai"
        return "done"
    end
    if not tool then
        Auto.Why = why
        if mem.lastWhy ~= why then add("AUTO tidak ada aksi: " .. tostring(why) .. " | " .. desc) mem.lastWhy = why end
        mem.idle = (mem.idle or 0) + 1
        return mem.idle >= 6 and "halt" or "idle"
    end
    mem.idle = 0

    -- pagar tambahan Scalpel
    if tool == "scalp" and (st.status ~= "uncon" and st.status ~= "coma") then
        Auto.Why = "Scalpel ditahan: pasien belum tertidur"
        return "idle"
    end

    local btn, count
    if tool == "fix" then btn = findFix(texts) else btn, count = findTool(texts, tool) end
    if not btn then
        Auto.Why = "tombol " .. TOOLNAME[tool] .. " tidak ditemukan / terkunci"
        add("AUTO tombol tidak ketemu: " .. TOOLNAME[tool] .. " (" .. why .. ") | " .. desc)
        return "halt"
    end
    if count and count <= 0 then
        Auto.Why = "alat " .. TOOLNAME[tool] .. " habis"
        return "halt"
    end

    Auto.Why = ("%s (%s)"):format(TOOLNAME[tool], why)
    if Auto.Dry then
        local key = tool .. "|" .. desc
        if mem.lastDry ~= key then
            mem.lastDry = key
            add(("DRY-RUN akan menekan %s: %s | %s"):format(TOOLNAME[tool], why, desc))
        end
        return "dry"
    end

    mem.presses = (mem.presses or 0) + 1
    if mem.presses > Auto.MaxPress then return "limit" end

    local c0 = counts(texts)
    local before = signature(st, c0)
    local incBefore = st.inc
    Auto.Step = Auto.Step + 1
    local tstart = os.clock()
    add(("AUTO #%d %s: %s | %s"):format(Auto.Step, TOOLNAME[tool], why, desc))
    local ok, err = clickObj(btn)
    if not ok then
        add("AUTO klik dibatalkan: " .. tostring(err))
        mem.fails = (mem.fails or 0) + 1
        return mem.fails >= 3 and "halt" or "idle"
    end

    local changed, st2 = waitChange(before, 3)
    task.wait(0.2)
    local stopMsg = consumeAlerts(tstart)
    if stopMsg then Auto.Why = stopMsg return "halt" end
    if not changed then
        mem.noop = (mem.noop or 0) + 1
        add("AUTO tidak ada perubahan setelah menekan " .. TOOLNAME[tool])
        return mem.noop >= 3 and "halt" or "idle"
    end
    mem.noop = 0
    mem.fails = 0

    -- perbarui ingatan hanya jika terkonfirmasi
    local failMsg = false
    for i = #S.Alerts, 1, -1 do
        local a = S.Alerts[i]
        if a.at >= tstart then
            if a.act == tool then failMsg = true end
        end
    end
    if tool == "us" and not failMsg then mem.us = true end
    if tool == "lab" and not failMsg then mem.lab = true end
    if tool == "scalp" then
        if st2 and incBefore and st2.inc and st2.inc > incBefore then
            mem.scalp = (mem.scalp or 0) + 1
        else
            Auto.Why = "Scalpel tidak menambah insisi (kemungkinan salah sasaran)"
            return "halt"
        end
    end
    if tool == "fix" then
        if st2 and not st2.fixBtn then mem.fixed = true end
    end
    Auto.Stats[tool] = (Auto.Stats[tool] or 0) + 1
    return "ok"
end

Auto.Stats = {}

task.spawn(function()
    local mem
    while S.Alive do
        task.wait(0.1)
        if Auto.On then
            if not S.Real then
                if mem then
                    Auto.Done = Auto.Done + 1
                    local parts = {}
                    for k, v in pairs(Auto.Stats) do parts[#parts + 1] = TOOLNAME[k] .. "=" .. v end
                    add(("AUTO layar surgery selesai (ke-%d) | alat: %s"):format(Auto.Done, table.concat(parts, ", ")))
                    Auto.Stats = {}
                end
                mem = nil
                Auto.Why = "menunggu layar surgery (buka Surg-E)"
                task.wait(0.5)
            else
                if not mem then mem = { scalp = 0, us = false, lab = false, fixed = false } Auto.lastMem = mem end
                local ok, res = pcall(Auto.step, mem)
                if not ok then
                    add("AUTO ERROR: " .. tostring(res))
                    stopAuto("error: " .. tostring(res))
                elseif res == "halt" or res == "limit" then
                    stopAuto(res == "limit" and "batas tekan tercapai" or tostring(Auto.Why))
                elseif res == "done" then
                    task.wait(1)
                elseif res == "idle" or res == "dry" then
                    task.wait(1.0)
                else
                    task.wait(Auto.Delay)
                end
            end
        end
    end
end)

-- =====================================================================
-- Pencatatan (detektor): tekan, remote, dump
-- =====================================================================
local function onPress(input)
    if input.UserInputType ~= Enum.UserInputType.MouseButton1 and input.UserInputType ~= Enum.UserInputType.Touch then return end
    if not S.Active then return end
    local pg = LP:FindFirstChildOfClass("PlayerGui")
    if not pg then return end
    local pos = input.Position
    local ok, objs = pcall(function() return pg:GetGuiObjectsAtPosition(pos.X, pos.Y) end)
    if not ok then return end
    S.PressN = S.PressN + 1
    S.LastPress = os.clock()
    S.LastPressId = S.PressN
    local parts = {}
    for i, o in ipairs(objs) do
        if i > 4 then break end
        local acc = {}
        local slot = o
        for _ = 1, 2 do if slot.Parent and slot.Parent:IsA("GuiObject") then slot = slot.Parent end end
        for _, c in ipairs(slot:GetDescendants()) do
            local t = textOf(c)
            if t then acc[#acc + 1] = t if #acc >= 6 then break end end
        end
        parts[#parts + 1] = ("%s(%s) teks=[%s]"):format(path(o), o.ClassName, table.concat(acc, " | "))
    end
    add(("TEKAN #%d pos=(%d,%d): %s"):format(S.PressN, pos.X, pos.Y, #parts > 0 and table.concat(parts, " ;; ") or "(tidak ada GUI)"))
end
conn(UIS.InputBegan:Connect(onPress))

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
    r.n = r.n + 1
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
            add(("REMOTE IN %s(%s)%s"):format(r:GetFullName(), table.concat(parts, ", "), tag()))
        end))
    end
end
for _, r in ipairs(RS:GetDescendants()) do watchRemote(r) end
conn(RS.DescendantAdded:Connect(watchRemote))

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
    local base = #root:GetFullName():gsub("[^%.]", "")
    for _, o in ipairs(root:GetDescendants()) do
        if o:IsA("GuiObject") then
            n = n + 1
            local bits = { o.ClassName, o.Name, o.Visible and "vis" or "hid" }
            local p, sz = o.AbsolutePosition, o.AbsoluteSize
            bits[#bits + 1] = ("pos=%d,%d size=%dx%d"):format(p.X, p.Y, sz.X, sz.Y)
            if o:IsA("TextLabel") or o:IsA("TextButton") then bits[#bits + 1] = ('text="%s"'):format(o.Text) end
            if o:IsA("ImageLabel") or o:IsA("ImageButton") then bits[#bits + 1] = "img=" .. tostring(o.Image) end
            local at = {}
            for k, v in pairs(o:GetAttributes()) do at[#at + 1] = k .. "=" .. tostring(v) end
            if #at > 0 then bits[#bits + 1] = "attr{" .. table.concat(at, ",") .. "}" end
            local depth = #o:GetFullName():gsub("[^%.]", "") - base
            add((" %s%s"):format((" "):rep(math.max(depth - 1, 0)), table.concat(bits, " | ")))
        end
    end
    add(("--- selesai dump surgery (%d objek) ---"):format(n))
end

task.spawn(function()
    while S.Alive do
        pcall(scan)
        task.wait(0.25)
    end
end)

-- =====================================================================
-- Menu
-- =====================================================================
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
    return ("Versi: %s | Layar surgery asli: %s | Hook remote: %s | Clipboard: %s | Baris log: %d | Tekan: %d"):format(
        S.Version, S.Real and "YA" or "tidak", S.HookOK and "ya" or "TIDAK", clip and "ya" or "TIDAK", #S.Log, S.PressN)
end

if okUI and WindUI then
    S.Notify = function(title, content)
        pcall(function() WindUI:Notify({ Title = title, Content = content, Duration = 5 }) end)
    end
    S.Window = WindUI:CreateWindow({
        Title = "n4th Surgery", Icon = "stethoscope", Author = "Surg-E " .. S.Version,
        Folder = "n4thSurgery", Size = UDim2.fromOffset(520, 340), Theme = "Dark",
        ToggleKey = Enum.KeyCode.Insert,
    })
    pcall(function() S.Window:EditOpenButton({ Title = "Surgery", Icon = "stethoscope", Draggable = true, OnlyMobile = false }) end)

    local atab = S.Window:Tab({ Title = "Auto Surgery", Icon = "heart-pulse" })
    Auto.Info = atab:Paragraph({ Title = "Status Auto", Desc = "mati" })
    atab:Paragraph({ Title = "Cara aman memakai", Desc =
        "1. Buka layar Surg-E (latihan di Train-E dulu).\n2. Biarkan DRY-RUN menyala, tekan 'Lihat keputusan sekarang', cek apakah pembacaan benar.\n3. Kalau pembacaan benar, matikan DRY-RUN lalu nyalakan Auto.\nMalady tidak diotomatiskan." })
    Auto.Toggle = atab:Toggle({
        Title = "Auto Surgery (Surg-E)", Default = false,
        Desc = "Berhenti sendiri kalau ada hal tak terduga (state tidak berubah, alat habis, Scalpel salah sasaran, pesan gagal)",
        Callback = function(v)
            Auto.On = v and true or false
            if Auto.On then Auto.lastMem = nil end
            add(Auto.On and ("AUTO dinyalakan (dry-run=%s)"):format(tostring(Auto.Dry)) or "AUTO dimatikan")
        end,
    })
    atab:Toggle({
        Title = "DRY-RUN (hanya tampilkan, jangan menekan)", Default = true,
        Callback = function(v) Auto.Dry = v and true or false add("DRY-RUN " .. tostring(Auto.Dry)) end,
    })
    atab:Slider({
        Title = "Jeda antar tekan (detik)", Step = 0.1,
        Value = { Min = 0.4, Max = 2, Default = 0.8 },
        Callback = function(v) Auto.Delay = tonumber(v) or 0.8 end,
    })
    atab:Button({
        Title = "Lihat keputusan sekarang", Desc = "Menampilkan pembacaan layar dan alat yang akan dipakai. Tidak menekan apa pun",
        Callback = function()
            local txt = Auto.peek()
            pcall(function() Auto.Info:SetDesc(txt) end)
        end,
    })
    task.spawn(function()
        while S.Alive do
            task.wait(0.5)
            pcall(function()
                if Auto.On then
                    Auto.Info:SetDesc(("%s%s | langkah: %d | selesai: %d | %s"):format(Auto.Dry and "DRY-RUN " or "", "JALAN", Auto.Step, Auto.Done, tostring(Auto.Why)))
                end
            end)
        end
    end)

    local tab = S.Window:Tab({ Title = "Detektor", Icon = "search" })
    S.Status = tab:Paragraph({ Title = "Status", Desc = S.StatusText() })
    local function out(text, label)
        if clip then
            clip(text)
            pcall(function() WindUI:Notify({ Title = "Surgery", Content = label .. " disalin", Duration = 3 }) end)
        elseif writefile then
            pcall(writefile, "n4thSurgery_log.txt", text)
            pcall(function() WindUI:Notify({ Title = "Surgery", Content = "Disimpan ke n4thSurgery_log.txt", Duration = 4 }) end)
        end
    end
    tab:Toggle({ Title = "Mode lebar (catat semua teks UI baru)", Desc = "Hanya untuk pencatatan. Auto tetap memakai deteksi layar asli",
        Default = false, Callback = function(v) S.Wide = v and true or false end })
    tab:Button({ Title = "Salin 60 baris terakhir", Callback = function()
        out(table.concat(S.Log, "\n", math.max(1, #S.Log - 59)), "60 baris")
    end })
    tab:Button({ Title = "Salin semua log", Callback = function() out(table.concat(S.Log, "\n"), "Semua log") end })
    tab:Button({ Title = "Simpan ke file", Callback = function()
        if writefile then pcall(writefile, "n4thSurgery_log.txt", table.concat(S.Log, "\n")) end
    end })
    tab:Button({ Title = "Dump Surgery lengkap", Desc = "Buka layar Surg-E (pasien + alat terlihat), lalu tekan", Callback = dumpSurgery })
    tab:Button({ Title = "Dump struktur GUI", Callback = dumpGui })
    tab:Button({ Title = "Hapus log", Callback = function() S.Log = {} S.PressN = 0 end })
end

add(("n4th Surgery %s (%s) aktif. DRY-RUN menyala."):format(S.Version, S.Build))
print("[n4th Surgery] " .. S.Version .. " aktif; menu: Insert")
