-- nekohub/setting.lua
-- Modul Setting Terpusat & Ekstensibel:
-- 1) Anti-AFK (Auto /afk <kode> + opsional gerak bolak-balik)
-- 2) Tampilan & Logo (Tema Elegant Monochrome, Custom PNG/JPG dari custom/, Floating Logo, Hotkey PC)
-- 3) Sistem (Auto-Save Config, Reset Default, Update GitHub, Slot Fitur Mendatang)

local ctx = ... or {}
local imgui        = ctx.imgui
local dpi          = ctx.dpi or 1.0
local clamp        = ctx.clamp or function(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end
local shortText    = ctx.shortText or function(s, n) return tostring(s or ""):sub(1, n or 32) end
local stripGtaTags = ctx.stripGtaTags or function(s)
    s = tostring(s or "")
    s = s:gsub("{%x%x%x%x%x%x}", "")
    s = s:gsub("~.-~", "")
    return s
end
local parseBoolStr = ctx.parseBoolStr or function(v, d)
    local s = tostring(v or ""):lower()
    if s == "true" or s == "1" then return true end
    if s == "false" or s == "0" then return false end
    return d
end
local parseIntClamped = ctx.parseIntClamped or function(v, d, lo, hi)
    local n = tonumber(v)
    if not n then return d end
    return clamp(math.floor(n + 0.5), lo, hi)
end

-- Fallback lokal bila dipanggil terpisah tanpa hub baru
local beginAutoCard = ctx.beginAutoCard or function(id, minH)
    return imgui.BeginChild(id, imgui.ImVec2(-1, (minH or 120) * dpi), true)
end
local endAutoCard = ctx.endAutoCard or function()
    imgui.EndChild()
end
local drawSelectButton = ctx.drawSelectButton or function(label, selected, w, h)
    return imgui.Button(label, imgui.ImVec2(w or -1, (h or 32) * dpi))
end

local Setting = {
    activeSubTab = 0, -- 0: AFK, 1: UI & LOGO, 2: SISTEM
}

-- ============================================================
-- 1) SUB-FITUR: ANTI-AFK (AUTO /afk <kode> + OPSIONAL GERAK)
-- ============================================================
local Afk = {
    enabled    = imgui.new.bool(false), -- default OFF saat load
    autoCmd    = imgui.new.bool(true),  -- otomatis kirim /afk <kode>
    autoMove   = imgui.new.bool(false), -- opsional: gerak bolak-balik
    interval   = imgui.new.int(60),     -- detik (gerak bolak-balik)
    duration   = imgui.new.int(300),    -- ms (gerak bolak-balik)
    stepBack   = false,
    nextTick   = 0,
    stepping   = false,
    stepCount  = 0,
    cmdCount   = 0,
    lastCode   = "-",
    lastSentAt = 0,
    sending    = false,
    inAfkMode  = false,
    statusText = "Nonaktif",
}

Setting.afk = Afk

function Setting.isAfkEnabled()
    return Afk.enabled[0]
end

function Setting.getAfkSummary()
    if Afk.enabled[0] then
        return "AFK: " .. tostring(Afk.statusText) .. " | Last: " .. tostring(Afk.lastCode)
    end
    return "Tema, Logo Dev/Custom, Hotkey PC, Update"
end

function Setting.turnOff()
    Afk.enabled[0] = false
    Afk.nextTick = 0
    Afk.stepBack = false
    Afk.sending = false
    Afk.inAfkMode = false
    Afk.statusText = "Nonaktif"
end

function Setting.toggleAfk()
    Afk.enabled[0] = not Afk.enabled[0]
    Afk.nextTick = 0
    Afk.stepBack = false
    Afk.sending = false
    Afk.statusText = Afk.enabled[0] and "Standby menunggu AFK" or "Nonaktif"
    sampAddChatMessage(Afk.enabled[0]
        and "{FFFFFF}[NekoHub]{D8D8DE} Anti-AFK: AKTIF"
        or "{AAAAAA}[NekoHub]{88888F} Anti-AFK: NONAKTIF", -1)
end

function Setting.checkAfkText(text)
    if not Afk.enabled[0] or not Afk.autoCmd[0] then return end
    local clean = stripGtaTags(text):lower()
    if clean == "" then return end

    -- Deteksi format server: "type /afk 6279 to leave afk mode"
    local code = clean:match("/afk%s+(%d+)")
    if not code then return end

    local now = os.clock()
    if Afk.sending then return end
    if code == Afk.lastCode and (now - Afk.lastSentAt) < 5.0 then return end

    Afk.sending = true
    Afk.inAfkMode = true
    Afk.lastCode = code
    Afk.statusText = "Deteksi kode: /afk " .. code

    lua_thread.create(function()
        -- Jeda acak singkat agar tidak terlihat instan
        wait(math.random(1200, 2200))
        if Afk.enabled[0] and Afk.autoCmd[0] then
            sampSendChat("/afk " .. code)
            Afk.lastSentAt = os.clock()
            Afk.cmdCount = Afk.cmdCount + 1
            Afk.statusText = "Terkirim: /afk " .. code
            sampAddChatMessage("{FFFFFF}[NekoHub]{D8D8DE} Auto-AFK kirim: /afk " .. code, -1)
        end
        wait(2000)
        Afk.sending = false
    end)
end

function Setting.onServerMessage(text)
    if not Afk.enabled[0] then return end
    local clean = stripGtaTags(text):lower()
    if clean:find("entering afk mode", 1, true) then
        Afk.inAfkMode = true
        Afk.statusText = "Masuk AFK, menunggu kode..."
    elseif clean:find("leaving from afk mode", 1, true) then
        Afk.inAfkMode = false
        Afk.statusText = "Keluar dari AFK Mode!"
    end
end

local function doAfkStep()
    if Afk.stepping then return end
    if isCharInAnyCar(PLAYER_PED) then
        Afk.statusText = "Skip gerak (di kendaraan)"
        return
    end
    if sampIsChatInputActive() or sampIsDialogActive() then
        Afk.statusText = "Skip gerak (chat/dialog aktif)"
        return
    end

    Afk.stepping = true
    lua_thread.create(function()
        local dir = Afk.stepBack and 128 or -128
        local dur = clamp(Afk.duration[0], 150, 800)
        local endTime = os.clock() + (dur / 1000)

        while os.clock() < endTime and Afk.enabled[0] and Afk.autoMove[0] do
            setGameKeyState(1, dir)
            wait(0)
        end
        setGameKeyState(1, 0)

        Afk.stepBack = not Afk.stepBack
        Afk.stepCount = Afk.stepCount + 1
        Afk.stepping = false
    end)
end

-- ============================================================
-- 2) REGISTRY FITUR MENDATANG (PLUG-IN STYLE)
-- Tambah fitur utilitas baru di tabel ini agar otomatis ikut
-- Config save/load/reset, tick loop, dan tampil di sub-tab SISTEM.
-- ============================================================
Setting.extraFeatures = {
    -- Contoh struktur fitur mendatang:
    -- {
    --     id = "autoreconnect",
    --     title = "AUTO RECONNECT",
    --     desc = "Reconnect otomatis saat disconnect",
    --     tick = function(now) end,
    --     getConfigLines = function() return {} end,
    --     loadConfig = function(parsed) end,
    --     resetConfig = function() end,
    --     draw = function() end,
    -- },
}

-- ============================================================
-- LIFECYCLE: TICK & CONFIG
-- ============================================================
function Setting.tick(now)
    if not Afk.enabled[0] then
        Afk.nextTick = 0
        Afk.stepBack = false
    elseif Afk.autoMove[0] then
        if Afk.nextTick == 0 then
            Afk.nextTick = now + clamp(Afk.interval[0], 15, 300)
        elseif now >= Afk.nextTick then
            doAfkStep()
            Afk.nextTick = now + clamp(Afk.interval[0], 15, 300)
        end
    else
        Afk.nextTick = 0
    end

    for _, feat in ipairs(Setting.extraFeatures) do
        if type(feat.tick) == "function" then
            pcall(feat.tick, now)
        end
    end
end

function Setting.getConfigLines()
    local lines = {
        "antiafk_autocmd = " .. (Afk.autoCmd[0] and "true" or "false"),
        "antiafk_automove = " .. (Afk.autoMove[0] and "true" or "false"),
        "antiafk_interval = " .. tostring(clamp(Afk.interval[0], 15, 300)),
        "antiafk_duration = " .. tostring(clamp(Afk.duration[0], 150, 800)),
    }
    for _, feat in ipairs(Setting.extraFeatures) do
        if type(feat.getConfigLines) == "function" then
            local ok, extra = pcall(feat.getConfigLines)
            if ok and type(extra) == "table" then
                for _, l in ipairs(extra) do table.insert(lines, l) end
            end
        end
    end
    return lines
end

function Setting.loadConfig(parsed)
    if not parsed then return end
    if parsed.antiafk_autocmd ~= nil then
        Afk.autoCmd[0] = parseBoolStr(parsed.antiafk_autocmd, true)
    end
    if parsed.antiafk_automove ~= nil then
        Afk.autoMove[0] = parseBoolStr(parsed.antiafk_automove, false)
    end
    if parsed.antiafk_interval then
        Afk.interval[0] = parseIntClamped(parsed.antiafk_interval, 60, 15, 300)
    end
    if parsed.antiafk_duration then
        Afk.duration[0] = parseIntClamped(parsed.antiafk_duration, 300, 150, 800)
    end
    for _, feat in ipairs(Setting.extraFeatures) do
        if type(feat.loadConfig) == "function" then
            pcall(feat.loadConfig, parsed)
        end
    end
end

function Setting.resetConfig()
    Afk.autoCmd[0] = true
    Afk.autoMove[0] = false
    Afk.interval[0] = 60
    Afk.duration[0] = 300
    for _, feat in ipairs(Setting.extraFeatures) do
        if type(feat.resetConfig) == "function" then
            pcall(feat.resetConfig)
        end
    end
end

-- ============================================================
-- RENDER SUB-TAB 0: ANTI-AFK
-- ============================================================
local function drawSubAfk(t)
    local visible = beginAutoCard("##set_card_afk", 120, 4)
    if visible then
        imgui.TextColored(t.text, "ANTI-AFK (AUTO /afk <kode>)")
        imgui.SameLine()
        imgui.TextColored(Afk.enabled[0] and t.accent or t.textDim, Afk.enabled[0] and "[ON]" or "[OFF]")
        imgui.Separator()

        if drawSelectButton(
            Afk.enabled[0] and "MATIKAN ANTI-AFK##set_afk_toggle" or "NYALAKAN ANTI-AFK##set_afk_toggle",
            Afk.enabled[0], -1, 34
        ) then
            Setting.toggleAfk()
        end

        imgui.Spacing()
        if imgui.Checkbox("Auto kirim /afk <kode>##set_afk_cmd", Afk.autoCmd) and ctx.Config then
            ctx.Config.markDirty()
        end
        if imgui.Checkbox("Gerak bolak-balik (opsional)##set_afk_move", Afk.autoMove) and ctx.Config then
            ctx.Config.markDirty()
        end

        if Afk.autoMove[0] then
            if imgui.SliderInt("Interval (dtk)##set_afk_int", Afk.interval, 15, 300) and ctx.Config then
                ctx.Config.markDirty()
            end
            if imgui.SliderInt("Durasi (ms)##set_afk_dur", Afk.duration, 150, 800) and ctx.Config then
                ctx.Config.markDirty()
            end
        end

        imgui.Spacing()
        imgui.Separator()
        imgui.TextDisabled("Status : " .. tostring(Afk.statusText))
        imgui.TextDisabled(string.format("Kode   : %s | Terkirim: %dx | Step: %dx", tostring(Afk.lastCode), Afk.cmdCount, Afk.stepCount))
    end
    endAutoCard()
end

-- ============================================================
-- RENDER SUB-TAB 1: TEMA MONOKROM, LOGO DEV/CUSTOM & HOTKEY PC
-- ============================================================
local function drawSubUiLogo(t)
    local Theme = ctx.Theme
    local fl = ctx.FloatingLogo
    local hk = ctx.HotKey
    local cfg = ctx.Config

    -- Card A: Tema Elegant Monochrome
    if Theme then
        local visible = beginAutoCard("##set_card_theme", 110, 4)
        if visible then
            imgui.TextColored(t.text, "TEMA ELEGANT MONOCHROME")
            imgui.Separator()
            local sp = imgui.GetStyle().ItemSpacing.x
            local colW = math.max(80, (imgui.GetContentRegionAvail().x - sp) / 2)
            for idx, key in ipairs(Theme.order) do
                local preset = Theme.presets[key]
                if preset then
                    if drawSelectButton(preset.label .. "##th_" .. key, Theme.activeKey == key, colW, 32) then
                        Theme.set(key)
                        if cfg then cfg.markDirty() end
                    end
                    if idx % 2 == 1 and idx < #Theme.order then
                        imgui.SameLine()
                    end
                end
            end
            local cur = Theme.get()
            if cur and cur.desc then
                imgui.TextDisabled(cur.desc)
            end
        end
        endAutoCard()
        imgui.Spacing()
    end

    -- Card B: Floating Logo Dev & Custom Folder
    if fl then
        local visible = beginAutoCard("##set_card_logo", 140, 4)
        if visible then
            imgui.TextColored(t.text, "FLOATING LOGO (MINIMIZE)")
            imgui.Separator()
            imgui.TextDisabled("Aktif: " .. tostring(fl.activeTexStatus or "-"))
            imgui.TextDisabled("Folder custom: nekohub/custom/ (.png/.jpg/.jpeg)")
            imgui.Spacing()

            local sp = imgui.GetStyle().ItemSpacing.x
            local bw = math.max(60, (imgui.GetContentRegionAvail().x - sp) / 2)

            if drawSelectButton("LOGO DEV (DEFAULT)##logo_dev", fl.source == "dev", bw, 32) then
                fl.source = "dev"
                if cfg then cfg.markDirty() end
            end
            imgui.SameLine()
            if imgui.Button("SCAN ULANG##logo_scan", imgui.ImVec2(bw, 32 * dpi)) then
                fl.rescanCustom()
            end

            if fl.customFiles and #fl.customFiles > 0 then
                imgui.Spacing()
                imgui.TextDisabled("Custom ditemukan (" .. tostring(#fl.customFiles) .. "):")
                for _, fname in ipairs(fl.customFiles) do
                    local lbl = shortText(fname, 28) .. "##cimg_" .. fname
                    if drawSelectButton(lbl, fl.source == fname, -1, 30) then
                        fl.source = fname
                        if cfg then cfg.markDirty() end
                    end
                end
            else
                imgui.TextDisabled("Belum ada gambar di nekohub/custom/.")
            end

            imgui.Spacing()
            imgui.Separator()

            if imgui.SliderInt("Ukuran Logo##logo_sz", fl.size, 36, 120) and cfg then
                cfg.markDirty()
            end
            if imgui.SliderInt("Opacity (%)##logo_op", fl.opacity, 30, 100) and cfg then
                cfg.markDirty()
            end

            if drawSelectButton("BULAT##logo_r0", fl.roundMode[0] == 0, bw, 30) then
                fl.roundMode[0] = 0
                if cfg then cfg.markDirty() end
            end
            imgui.SameLine()
            if drawSelectButton("KOTAK HALUS##logo_r1", fl.roundMode[0] == 1, bw, 30) then
                fl.roundMode[0] = 1
                if cfg then cfg.markDirty() end
            end

            if imgui.Checkbox("Ring status tipis##logo_ring", fl.showRing) and cfg then
                cfg.markDirty()
            end
            if imgui.Checkbox("Kunci posisi logo##logo_lock", fl.locked) and cfg then
                cfg.markDirty()
            end

            if imgui.Button("RESET POSISI LOGO##logo_resetpos", imgui.ImVec2(-1, 30 * dpi)) then
                fl.resetPosition()
                if cfg then cfg.markDirty() end
            end
        end
        endAutoCard()
        imgui.Spacing()
    end

    -- Card C: Shortcut Keyboard PC
    if hk then
        local visible = beginAutoCard("##set_card_hotkey", 92, 4)
        if visible then
            imgui.TextColored(t.text, "SHORTCUT KEYBOARD (PC)")
            imgui.Separator()
            local btnText = hk.recording
                and "TEKAN TOMBOL... (ESC batal, BS hapus)##hk_rec"
                or ("HOTKEY: " .. hk.getName(hk.vk) .. "  [UBAH]##hk_rec")
            if drawSelectButton(btnText, hk.recording, -1, 32) then
                hk.recording = not hk.recording
                hk.recordStartedAt = os.clock()
            end
            if imgui.Checkbox("Sembunyikan cursor saat minimize##hk_hcur", hk.hideCursorMin) and cfg then
                cfg.markDirty()
            end
            imgui.TextDisabled("PC: kamera bebas bergerak saat minimize.")
        end
        endAutoCard()
    end
end

-- ============================================================
-- RENDER SUB-TAB 2: SISTEM, CONFIG, UPDATE GITHUB & FITUR BARU
-- ============================================================
local function drawSubSistem(t)
    local cfg = ctx.Config
    local upd = ctx.Updater

    -- Card A: Konfigurasi Otomatis
    if cfg then
        local visible = beginAutoCard("##set_card_cfg", 96, 4)
        if visible then
            imgui.TextColored(t.text, "KONFIGURASI OTOMATIS")
            imgui.Separator()
            if cfg.dirty then
                imgui.TextColored(t.warnText, "Auto-Save: Menyimpan perubahan...")
            elseif cfg.saveOk then
                imgui.TextColored(t.text, "Auto-Save: " .. tostring(cfg.statusText))
            else
                imgui.TextColored(t.errText, "Auto-Save: " .. tostring(cfg.statusText))
            end
            imgui.TextDisabled("File: " .. tostring(cfg.FILE_NAME))

            local nowClk = os.clock()
            local confirmReset = nowClk < (cfg.resetConfirmUntil or 0)
            if drawSelectButton(
                confirmReset and "KLIK LAGI: RESET DEFAULT##set_resetcfg" or "RESET SETTING KE DEFAULT##set_resetcfg",
                confirmReset, -1, 32
            ) then
                if confirmReset then
                    cfg.resetDefaults()
                else
                    cfg.resetConfirmUntil = nowClk + 3.0
                end
            end
        end
        endAutoCard()
        imgui.Spacing()
    end

    -- Card B: Auto-Update GitHub
    if upd then
        local visible = beginAutoCard("##set_card_upd", 96, 4)
        if visible then
            imgui.TextColored(t.text, "UPDATE GITHUB")
            imgui.Separator()
            imgui.TextDisabled("Hub Lokal: " .. ctx.formatVer(ctx.HUB_VERSION) .. " | Remote: " .. shortText(upd.remoteVer, 24))
            if upd.busy then
                imgui.TextColored(t.warnText, "Status: " .. tostring(upd.statusText))
            elseif upd.ok then
                imgui.TextColored(t.text, "Status: " .. tostring(upd.statusText))
            else
                imgui.TextColored(t.errText, "Status: " .. tostring(upd.statusText))
            end
            if imgui.Button(upd.busy and "SEDANG UPDATE...##set_upd_btn" or "CEK & UPDATE GITHUB##set_upd_btn", imgui.ImVec2(-1, 32 * dpi)) then
                upd.checkAndUpdate()
            end
        end
        endAutoCard()
        imgui.Spacing()
    end

    -- Card C: Slot Ekstensi Fitur Mendatang
    if #Setting.extraFeatures > 0 then
        for _, feat in ipairs(Setting.extraFeatures) do
            if type(feat.draw) == "function" then
                local visible = beginAutoCard("##set_feat_" .. tostring(feat.id), 64, 4)
                if visible then
                    imgui.TextColored(t.text, tostring(feat.title or feat.id))
                    imgui.Separator()
                    pcall(feat.draw, t)
                end
                endAutoCard()
                imgui.Spacing()
            end
        end
    else
        local visible = beginAutoCard("##set_card_future", 58, 2)
        if visible then
            imgui.TextColored(t.text, "SLOT FITUR MENDATANG")
            imgui.Separator()
            imgui.TextWrapped("Modul utilitas tambahan berikutnya bisa langsung didaftarkan ke Setting.extraFeatures di nekohub/setting.lua.")
        end
        endAutoCard()
    end
end

-- ============================================================
-- RENDER UTAMA TAB SETTING
-- ============================================================
function Setting.drawTab()
    local t = ctx.Theme and ctx.Theme.get() or {
        text = imgui.ImVec4(0.95, 0.95, 0.96, 1.0),
        accent = imgui.ImVec4(0.92, 0.92, 0.94, 1.0),
        textDim = imgui.ImVec4(0.45, 0.45, 0.48, 1.0),
        warnText = imgui.ImVec4(0.86, 0.82, 0.66, 1.0),
        errText = imgui.ImVec4(0.88, 0.52, 0.52, 1.0),
    }

    imgui.TextColored(t.text, "SETTING & UTILITAS")
    imgui.TextDisabled("AFK, tema monokrom, floating logo, hotkey & sistem.")
    imgui.Spacing()

    -- Sub-tab bar ringkas agar tidak kepanjangan di Android
    local sp = imgui.GetStyle().ItemSpacing.x
    local sw = math.max(58, (imgui.GetContentRegionAvail().x - sp * 2) / 3)
    if drawSelectButton("AFK##set_st0",       Setting.activeSubTab == 0, sw, 32) then Setting.activeSubTab = 0 end
    imgui.SameLine()
    if drawSelectButton("UI & LOGO##set_st1", Setting.activeSubTab == 1, sw, 32) then Setting.activeSubTab = 1 end
    imgui.SameLine()
    if drawSelectButton("SISTEM##set_st2",    Setting.activeSubTab == 2, sw, 32) then Setting.activeSubTab = 2 end
    imgui.Separator()
    imgui.Spacing()

    if Setting.activeSubTab == 0 then
        drawSubAfk(t)
    elseif Setting.activeSubTab == 1 then
        drawSubUiLogo(t)
    else
        drawSubSistem(t)
    end
end

return Setting
