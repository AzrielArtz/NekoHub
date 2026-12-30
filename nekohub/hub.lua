-- nekohub/hub.lua
-- Core Hub: shared helpers, Config, UI frame, samp.events, module loader, auto-updater,
-- anti-afk (auto /afk), PC shortcut hotkey, mobile-friendly UI scaling & custom resize grip.
local loaderEnv = ... or {}

local imgui  = require "mimgui"
local sampev = require "samp.events"
local ffi    = require "ffi"

local CUSTOM_COMMANDS = {
    HUB_MAIN   = "hub",
    HUB_ALT    = "lphub",
    HUB_FISH   = "afish",
    HUB_SWEEP  = "asweep",
    HUB_PILOT  = "apilot",
    HUB_MECH   = "amech",
    FISH_START = "/fish",
    FISH_LIST  = "/myfish",
}

local CONFIG_FILE_NAME = "lunar_pride_hub.cfg"
local AL_DPI_SCALE = tonumber(MONET_DPI_SCALE) or 1.0
if AL_DPI_SCALE <= 0 then AL_DPI_SCALE = 1.0 end

-- Deteksi platform sederhana (MonetLoader Android vs MoonLoader PC Windows)
local IS_WINDOWS = (package and package.config and package.config:sub(1, 1) == "\\") or false
local IS_ANDROID = (MONET_DPI_SCALE ~= nil) or (not IS_WINDOWS)
local IS_PC      = not IS_ANDROID

-- ============================================================
-- HELPER DASAR
-- ============================================================
local function stripColors(s)
    return tostring(s or ""):gsub("{%x%x%x%x%x%x}", "")
end

local function stripGtaTags(s)
    s = tostring(s or "")
    s = s:gsub("{%x%x%x%x%x%x}", "")
    s = s:gsub("~.-~", "")
    return s
end

local function trim(s)
    return tostring(s or ""):match("^%s*(.-)%s*$")
end

local function clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

local function shortText(s, maxLen)
    s = tostring(s or ""):gsub("[%r%n]", " ")
    if #s > maxLen then return s:sub(1, maxLen - 3) .. "..." end
    return s
end

local function normalizeChatCmd(cmd)
    local s = trim(cmd):gsub("[%r%n]", ""):gsub("^/+", "")
    s = s:match("^(%S+)") or ""
    if s == "" then return nil end
    return s
end

local function normalizeServerCmd(cmd, fallback)
    local s = trim(cmd):gsub("[%r%n]", "")
    if s == "" then s = trim(fallback or "") end
    if s == "" then return "" end
    if s:sub(1, 1) ~= "/" then s = "/" .. s end
    return s
end

local function parseBoolStr(val, defaultVal)
    local s = trim(val):lower()
    if s == "true" or s == "1" then return true end
    if s == "false" or s == "0" then return false end
    return defaultVal
end

local function parseIntClamped(val, defaultVal, lo, hi)
    local n = tonumber(trim(val))
    if not n then return defaultVal end
    return clamp(math.floor(n + 0.5), lo, hi)
end

local function parseFloatClamped(val, defaultVal, lo, hi)
    local n = tonumber(trim(val))
    if not n or n ~= n then return defaultVal end
    return clamp(n, lo, hi)
end

local function resolveWorkFilePath(fileName)
    local dir = loaderEnv.baseDir or ""
    if dir == "" and getWorkingDirectory then
        local ok, d = pcall(getWorkingDirectory)
        if ok and type(d) == "string" and d ~= "" then dir = d end
    end
    if dir ~= "" then
        if dir:sub(-1) ~= "/" and dir:sub(-1) ~= "\\" then dir = dir .. "/" end
        return dir .. fileName
    end
    return fileName
end

local function formatVer(v)
    local s = trim(v or "")
    if s == "" or s == "unknown" then return "v?" end
    if s:sub(1, 1):lower() == "v" then return s end
    return "v" .. s
end

local function readAllVersions()
    local vers = {
        hub   = "unknown",
        fish  = "unknown",
        sweep = "unknown",
        pilot = "unknown",
        mech  = "unknown",
    }
    local path = resolveWorkFilePath("version.txt")
    local f = io.open(path, "r")
    if not f then return vers end
    for line in f:lines() do
        local c = trim(tostring(line):gsub("\r", ""))
        if c ~= "" and c:sub(1, 1) ~= "#" then
            local k, v = c:match("^([%w_]+)%s*=%s*(.*)$")
            if k and v then
                v = trim(v)
                if k == "hub_version"   and v ~= "" then vers.hub   = v end
                if k == "fish_version"  and v ~= "" then vers.fish  = v end
                if k == "sweep_version" and v ~= "" then vers.sweep = v end
                if k == "pilot_version" and v ~= "" then vers.pilot = v end
                if k == "mech_version"  and v ~= "" then vers.mech  = v end
            end
        end
    end
    f:close()
    return vers
end

local VERSIONS    = readAllVersions()
local HUB_VERSION = VERSIONS.hub

local function itemEditFinished()
    if imgui.IsItemDeactivatedAfterEdit then
        local ok, done = pcall(imgui.IsItemDeactivatedAfterEdit)
        return ok and done
    end
    return false
end

-- ============================================================
-- KONFIGURASI UI, SKALA, FONT, SCROLLBAR, RESIZE & TOUCH HP
-- ============================================================
local DEFAULT_UI_CFG = {
    touchMode      = IS_ANDROID,
    uiScale        = IS_ANDROID and 1.15 or 1.00,
    fontScale      = IS_ANDROID and 1.15 or 1.00,
    scrollbarSize  = IS_ANDROID and 24 or 14,
    resizeIconSize = IS_ANDROID and 32 or 20,
    winWDp         = IS_ANDROID and 385 or 395,
    winHDp         = IS_ANDROID and 560 or 540,
}

local UiCfg = {
    touchMode      = imgui.new.bool(DEFAULT_UI_CFG.touchMode),
    uiScale        = imgui.new.float(DEFAULT_UI_CFG.uiScale),
    fontScale      = imgui.new.float(DEFAULT_UI_CFG.fontScale),
    scrollbarSize  = imgui.new.int(DEFAULT_UI_CFG.scrollbarSize),
    resizeIconSize = imgui.new.int(DEFAULT_UI_CFG.resizeIconSize),
    winWDp         = DEFAULT_UI_CFG.winWDp,
    winHDp         = DEFAULT_UI_CFG.winHDp,
}

local ResizeState = {
    active               = false,
    startMouseX          = 0,
    startMouseY          = 0,
    startWinW            = 0,
    startWinH            = 0,
    lockedPosX           = 0,
    lockedPosY           = 0,
    curDragW             = 0,
    curDragH             = 0,
    pendingSize          = nil,
    pendingCenter        = false,
    needsInitialApply    = true,
    lastWinX             = 0,
    lastWinY             = 0,
    lastWinW             = 0,
    lastWinH             = 0,
    lastFooterH          = 0,
    lastDispW            = 1280,
    lastDispH            = 720,
    lastMinW             = 280,
    lastMinH             = 260,
    lastMaxW             = 1254,
    lastMaxH             = 684,
    winExpanded          = false,
    prevMouseDown        = false,
    pendingTouchStart    = false,
    pendingTouchFrames   = 0,
    lastFrameClk         = 0,
    skipNativeSyncFrames = 2,
    nativeDirty          = false,
    sliderDraggingW      = false,
    sliderDraggingH      = false,
    sliderDirtyW         = false,
    sliderDirtyH         = false,
    panelWPctBuf         = imgui.new.int(55),
    panelHPctBuf         = imgui.new.int(78),
}

local function getMousePosXY(io)
    if imgui.GetMousePos then
        local ok, mp = pcall(imgui.GetMousePos)
        if ok and mp and mp.x and mp.y and mp.x > -1e6 and mp.y > -1e6 then
            return mp.x, mp.y
        end
    end
    if io and io.MousePos and io.MousePos.x and io.MousePos.y and io.MousePos.x > -1e6 and io.MousePos.y > -1e6 then
        return io.MousePos.x, io.MousePos.y
    end
    return nil, nil
end

local function isLeftMouseDown(io)
    local down = false
    if imgui.IsMouseDown then
        local ok, r = pcall(imgui.IsMouseDown, 0)
        if ok and r == true then down = true end
    end
    if (not down) and io and io.MouseDown then
        local ok, r = pcall(function() return io.MouseDown[0] end)
        if ok and r == true then down = true end
    end
    return down
end

local function isLeftMouseClicked()
    if imgui.IsMouseClicked then
        local ok, r = pcall(imgui.IsMouseClicked, 0)
        if ok and r == true then return true end
    end
    return false
end

local function getGripMetrics(touch, winW, winH, footerH)
    local baseGrip = clamp(UiCfg.resizeIconSize[0], 18, 48) * AL_DPI_SCALE
    local drawGrip = baseGrip
    if winW and winW > 0 and winH and winH > 0 then
        drawGrip = math.min(baseGrip, winW * 0.40, winH * 0.35)
    end
    local extraInW, extraInH, extraOut, minHitW, minHitH
    if touch then
        extraInW = 16 * AL_DPI_SCALE
        extraInH = 8 * AL_DPI_SCALE
        extraOut = 20 * AL_DPI_SCALE
        minHitW  = 56 * AL_DPI_SCALE
        minHitH  = 48 * AL_DPI_SCALE
    elseif IS_ANDROID then
        extraInW = 10 * AL_DPI_SCALE
        extraInH = 6 * AL_DPI_SCALE
        extraOut = 14 * AL_DPI_SCALE
        minHitW  = 44 * AL_DPI_SCALE
        minHitH  = 40 * AL_DPI_SCALE
    else
        extraInW = 4 * AL_DPI_SCALE
        extraInH = 4 * AL_DPI_SCALE
        extraOut = 6 * AL_DPI_SCALE
        minHitW  = drawGrip
        minHitH  = drawGrip
    end
    local hitInW = math.max(drawGrip + extraInW, minHitW)
    local hitInH = math.max(drawGrip + extraInH, minHitH)
    if footerH and footerH > 0 then
        local padTop = (touch or IS_ANDROID) and (6 * AL_DPI_SCALE) or (2 * AL_DPI_SCALE)
        local maxFooterHit = math.max(drawGrip + padTop, footerH + padTop)
        if hitInH > maxFooterHit then hitInH = maxFooterHit end
    end
    if winW and winW > 0 then hitInW = math.min(hitInW, winW * 0.45) end
    if winH and winH > 0 then hitInH = math.min(hitInH, winH * 0.38) end
    return drawGrip, hitInW, hitInH, extraOut
end

local function isPointInGripRect(mx, my, winX, winY, winW, winH, hitInW, hitInH, extraOut)
    if not (mx and my and winW and winH and winW > 0 and winH > 0) then return false end
    local brX = winX + winW
    local brY = winY + winH
    return (mx >= (brX - hitInW)) and (mx <= (brX + extraOut))
        and (my >= (brY - hitInH)) and (my <= (brY + extraOut))
end

local function resetResizeTransient()
    ResizeState.active               = false
    ResizeState.curDragW             = 0
    ResizeState.curDragH             = 0
    ResizeState.pendingTouchStart    = false
    ResizeState.pendingTouchFrames   = 0
    ResizeState.prevMouseDown        = false
    ResizeState.winExpanded          = false
    ResizeState.nativeDirty          = false
    ResizeState.sliderDraggingW      = false
    ResizeState.sliderDraggingH      = false
    ResizeState.sliderDirtyW         = false
    ResizeState.sliderDirtyH         = false
    ResizeState.skipNativeSyncFrames = 2
end

local function getEffScale()
    return AL_DPI_SCALE * clamp(UiCfg.uiScale[0], 0.85, 1.60)
end

local function getBtnHeight(baseH)
    local S = getEffScale()
    local target = (baseH or 30) * S
    if UiCfg.touchMode[0] then
        local touchMin = math.max(36 * S, (imgui.GetFrameHeight and imgui.GetFrameHeight() or (30 * S)) + (6 * S))
        if target < touchMin then target = touchMin end
    end
    local fontMin = (imgui.GetTextLineHeight and imgui.GetTextLineHeight() or (14 * AL_DPI_SCALE))
        + ((imgui.GetStyle and imgui.GetStyle().FramePadding.y * 2) or (12 * S))
        + (2 * AL_DPI_SCALE)
    if target < fontMin then target = fontMin end
    return target
end

local function applyUiPreset(presetName)
    if presetName == "pc" then
        UiCfg.touchMode[0]      = false
        UiCfg.uiScale[0]        = 1.00
        UiCfg.fontScale[0]      = 1.00
        UiCfg.scrollbarSize[0]  = 14
        UiCfg.resizeIconSize[0] = 20
        UiCfg.winWDp            = 400
        UiCfg.winHDp            = 540
    elseif presetName == "hp_normal" then
        UiCfg.touchMode[0]      = true
        UiCfg.uiScale[0]        = 1.15
        UiCfg.fontScale[0]      = 1.15
        UiCfg.scrollbarSize[0]  = 24
        UiCfg.resizeIconSize[0] = 32
        UiCfg.winWDp            = 385
        UiCfg.winHDp            = 560
    elseif presetName == "hp_big" then
        UiCfg.touchMode[0]      = true
        UiCfg.uiScale[0]        = 1.30
        UiCfg.fontScale[0]      = 1.28
        UiCfg.scrollbarSize[0]  = 30
        UiCfg.resizeIconSize[0] = 40
        UiCfg.winWDp            = 420
        UiCfg.winHDp            = 600
    end
    ResizeState.pendingSize = { w = UiCfg.winWDp * AL_DPI_SCALE, h = UiCfg.winHDp * AL_DPI_SCALE }
    ResizeState.lastWinW = 0
    ResizeState.lastWinH = 0
    resetResizeTransient()
end

local function resetPanelGeometry()
    UiCfg.winWDp = DEFAULT_UI_CFG.winWDp
    UiCfg.winHDp = DEFAULT_UI_CFG.winHDp
    ResizeState.pendingSize = { w = UiCfg.winWDp * AL_DPI_SCALE, h = UiCfg.winHDp * AL_DPI_SCALE }
    ResizeState.pendingCenter = true
    ResizeState.lastWinW = 0
    ResizeState.lastWinH = 0
    resetResizeTransient()
end

local function drawSelectButton(label, selected, width, height)
    if selected then
        imgui.PushStyleColor(imgui.Col.Button, imgui.ImVec4(0.85, 0.20, 0.50, 1.0))
        imgui.PushStyleColor(imgui.Col.ButtonHovered, imgui.ImVec4(0.95, 0.28, 0.58, 1.0))
        imgui.PushStyleColor(imgui.Col.ButtonActive, imgui.ImVec4(1.0, 0.35, 0.65, 1.0))
    else
        imgui.PushStyleColor(imgui.Col.Button, imgui.ImVec4(0.22, 0.08, 0.16, 1.0))
        imgui.PushStyleColor(imgui.Col.ButtonHovered, imgui.ImVec4(0.40, 0.12, 0.26, 1.0))
        imgui.PushStyleColor(imgui.Col.ButtonActive, imgui.ImVec4(0.55, 0.16, 0.36, 1.0))
    end
    local clicked = imgui.Button(label, imgui.ImVec2(width, getBtnHeight(height or 28)))
    imgui.PopStyleColor(3)
    return clicked
end

-- Auto-sizing card agar teks/tombol tidak terpotong saat font & UI diperbesar
local cardHeights = {}
local function beginAutoCard(id, minH)
    local S = getEffScale()
    local h = cardHeights[id] or (minH or (115 * S))
    local flags = (imgui.WindowFlags and imgui.WindowFlags.NoScrollbar or 0)
        + (imgui.WindowFlags and imgui.WindowFlags.NoScrollWithMouse or 0)
    imgui.BeginChild(id, imgui.ImVec2(-1, h), true, flags)
    return imgui.GetCursorPosY()
end

local function endAutoCard(id, startY)
    local endY = imgui.GetCursorPosY()
    local style = imgui.GetStyle()
    local padY = style and style.WindowPadding.y or (8 * AL_DPI_SCALE)
    local spY  = style and style.ItemSpacing.y or (6 * AL_DPI_SCALE)
    local contentH = (endY - startY) + (padY * 2) - (spY * 0.35) + (4 * AL_DPI_SCALE)
    if contentH < 44 * AL_DPI_SCALE then contentH = 44 * AL_DPI_SCALE end
    cardHeights[id] = contentH
    imgui.EndChild()
end

-- ============================================================
-- SHORTCUT BUKA / TUTUP PANEL UNTUK PC (MOONLOADER)
-- ============================================================
local VK_NAMES = {
    [0x09] = "TAB",
    [0x14] = "CAPS",
    [0x20] = "SPACE",
    [0x21] = "PGUP",
    [0x22] = "PGDN",
    [0x23] = "END",
    [0x24] = "HOME",
    [0x2D] = "INS",
    [0x2E] = "DEL",
    [0x60] = "NUM0", [0x61] = "NUM1", [0x62] = "NUM2", [0x63] = "NUM3", [0x64] = "NUM4",
    [0x65] = "NUM5", [0x66] = "NUM6", [0x67] = "NUM7", [0x68] = "NUM8", [0x69] = "NUM9",
    [0x6A] = "NUM*", [0x6B] = "NUM+", [0x6D] = "NUM-", [0x6E] = "NUM.", [0x6F] = "NUM/",
    [0x70] = "F1",  [0x71] = "F2",  [0x72] = "F3",  [0x73] = "F4",
    [0x74] = "F5",  [0x75] = "F6",  [0x76] = "F7",  [0x77] = "F8",
    [0x78] = "F9",  [0x79] = "F10", [0x7A] = "F11", [0x7B] = "F12",
    [0xBA] = ";", [0xBB] = "=", [0xBC] = ",", [0xBD] = "-",
    [0xBE] = ".", [0xBF] = "/", [0xC0] = "~",
    [0xDB] = "[", [0xDC] = "\\", [0xDD] = "]", [0xDE] = "'",
}
for code = 0x30, 0x39 do VK_NAMES[code] = string.char(code) end
for code = 0x41, 0x5A do VK_NAMES[code] = string.char(code) end

local VK_CAPTURE_LIST = {}
for code = 0x70, 0x7B do table.insert(VK_CAPTURE_LIST, code) end -- F1..F12
for _, code in ipairs({ 0x2D, 0x2E, 0x24, 0x23, 0x21, 0x22, 0xC0, 0x09, 0x14, 0x20 }) do
    table.insert(VK_CAPTURE_LIST, code)
end
for code = 0x30, 0x39 do table.insert(VK_CAPTURE_LIST, code) end
for code = 0x41, 0x5A do table.insert(VK_CAPTURE_LIST, code) end
for code = 0x60, 0x6F do
    if VK_NAMES[code] then table.insert(VK_CAPTURE_LIST, code) end
end
for _, code in ipairs({ 0xBA, 0xBB, 0xBC, 0xBD, 0xBE, 0xBF, 0xDB, 0xDC, 0xDD, 0xDE }) do
    table.insert(VK_CAPTURE_LIST, code)
end

local VK_CTRL   = 0x11
local VK_ALT    = 0x12
local VK_SHIFT  = 0x10
local VK_ESCAPE = 0x1B

local PcHotkey = {
    enabled            = imgui.new.bool(true),
    vk                 = 0x71, -- default: F2
    ctrl               = imgui.new.bool(false),
    alt                = imgui.new.bool(false),
    shift              = imgui.new.bool(false),
    capturing          = false,
    captureStartAt     = 0,
    captureWaitRelease = false,
    prevDown           = false,
    statusText         = "Siap",
}

local function getVkName(vk)
    return VK_NAMES[vk] or string.format("VK_%02X", tonumber(vk) or 0)
end

local function getHotkeyLabel()
    local parts = {}
    if PcHotkey.ctrl[0] then table.insert(parts, "Ctrl") end
    if PcHotkey.alt[0] then table.insert(parts, "Alt") end
    if PcHotkey.shift[0] then table.insert(parts, "Shift") end
    table.insert(parts, getVkName(PcHotkey.vk))
    return table.concat(parts, " + ")
end

local function isKeyDownSafe(vk)
    if type(isKeyDown) ~= "function" then return false end
    local ok, down = pcall(isKeyDown, vk)
    return ok and (down == true)
end

local function isInputBlockedForHotkey()
    if sampIsChatInputActive then
        local ok, r = pcall(sampIsChatInputActive)
        if ok and r then return true end
    end
    if sampIsDialogActive then
        local ok, r = pcall(sampIsDialogActive)
        if ok and r then return true end
    end
    if isSampfuncsConsoleActive then
        local ok, r = pcall(isSampfuncsConsoleActive)
        if ok and r then return true end
    end
    if isPauseMenuActive then
        local ok, r = pcall(isPauseMenuActive)
        if ok and r then return true end
    end
    local okIo, wantText = pcall(function() return imgui.GetIO().WantTextInput end)
    if okIo and wantText then return true end
    return false
end

local function resetPcHotkeyDefaults()
    PcHotkey.enabled[0]          = true
    PcHotkey.vk                  = 0x71 -- F2
    PcHotkey.ctrl[0]             = false
    PcHotkey.alt[0]              = false
    PcHotkey.shift[0]            = false
    PcHotkey.capturing           = false
    PcHotkey.captureWaitRelease  = false
    PcHotkey.prevDown            = false
    PcHotkey.statusText          = "Siap"
end

-- ============================================================
-- ANTI-AFK (AUTO CMD /afk <kode> + OPSIONAL BOLAK-BALIK)
-- ============================================================
local AntiAfk = {
    enabled     = imgui.new.bool(false), -- default OFF saat load
    autoCmd     = imgui.new.bool(true),  -- otomatis kirim /afk <kode>
    autoMove    = imgui.new.bool(false), -- opsional: gerak bolak-balik
    interval    = imgui.new.int(60),     -- detik (untuk gerak bolak-balik)
    duration    = imgui.new.int(300),    -- ms (untuk gerak bolak-balik)
    stepBack    = false,
    nextTick    = 0,
    stepping    = false,
    stepCount   = 0,
    cmdCount    = 0,
    lastCode    = "-",
    lastSentAt  = 0,
    sending     = false,
    inAfkMode   = false,
    statusText  = "Nonaktif",
}

function AntiAfk.turnOff()
    AntiAfk.enabled[0] = false
    AntiAfk.nextTick = 0
    AntiAfk.stepBack = false
    AntiAfk.sending = false
    AntiAfk.inAfkMode = false
    AntiAfk.statusText = "Nonaktif"
end

function AntiAfk.checkText(text)
    if not AntiAfk.enabled[0] or not AntiAfk.autoCmd[0] then return end
    local clean = stripGtaTags(text):lower()
    if clean == "" then return end

    -- Deteksi kode: "type /afk 6279 to leave afk mode"
    local code = clean:match("/afk%s+(%d+)")
    if not code then return end

    local now = os.clock()
    if AntiAfk.sending then return end
    if code == AntiAfk.lastCode and (now - AntiAfk.lastSentAt) < 5.0 then return end

    AntiAfk.sending = true
    AntiAfk.inAfkMode = true
    AntiAfk.lastCode = code
    AntiAfk.statusText = "Deteksi kode: /afk " .. code

    lua_thread.create(function()
        -- Jeda acak singkat biar tidak terlihat instan seperti bot
        wait(math.random(1200, 2200))
        if AntiAfk.enabled[0] and AntiAfk.autoCmd[0] then
            sampSendChat("/afk " .. code)
            AntiAfk.lastSentAt = os.clock()
            AntiAfk.cmdCount = AntiAfk.cmdCount + 1
            AntiAfk.statusText = "Terkirim: /afk " .. code
            sampAddChatMessage("{00FF00}[NekoHub]{FFFFFF} Auto-AFK kirim: /afk " .. code, -1)
        end
        wait(2000)
        AntiAfk.sending = false
    end)
end

function AntiAfk.onServerMessage(text)
    if not AntiAfk.enabled[0] then return end
    local clean = stripGtaTags(text):lower()
    if clean:find("entering afk mode", 1, true) then
        AntiAfk.inAfkMode = true
        AntiAfk.statusText = "Masuk AFK, menunggu kode..."
    elseif clean:find("leaving from afk mode", 1, true) then
        AntiAfk.inAfkMode = false
        AntiAfk.statusText = "Keluar dari AFK Mode!"
    end
end

function AntiAfk.doStep()
    if AntiAfk.stepping then return end
    if isCharInAnyCar(PLAYER_PED) then
        AntiAfk.statusText = "Skip gerak (di kendaraan)"
        return
    end
    if sampIsChatInputActive() or sampIsDialogActive() then
        AntiAfk.statusText = "Skip gerak (chat/dialog aktif)"
        return
    end

    AntiAfk.stepping = true
    lua_thread.create(function()
        local dir = AntiAfk.stepBack and 128 or -128
        local dur = clamp(AntiAfk.duration[0], 150, 800)
        local endTime = os.clock() + (dur / 1000)

        while os.clock() < endTime and AntiAfk.enabled[0] and AntiAfk.autoMove[0] do
            setGameKeyState(1, dir)
            wait(0)
        end
        setGameKeyState(1, 0)

        AntiAfk.stepBack = not AntiAfk.stepBack
        AntiAfk.stepCount = AntiAfk.stepCount + 1
        AntiAfk.stepping = false
    end)
end

function AntiAfk.tick(now)
    if not AntiAfk.enabled[0] then
        AntiAfk.nextTick = 0
        AntiAfk.stepBack = false
        return
    end
    if AntiAfk.autoMove[0] then
        if AntiAfk.nextTick == 0 then
            AntiAfk.nextTick = now + clamp(AntiAfk.interval[0], 15, 300)
        elseif now >= AntiAfk.nextTick then
            AntiAfk.doStep()
            AntiAfk.nextTick = now + clamp(AntiAfk.interval[0], 15, 300)
        end
    else
        AntiAfk.nextTick = 0
    end
end

-- ============================================================
-- HELPER MATEMATIKA & KENDARAAN BERSAMA (DIPAKAI SWEEP & PILOT)
-- ============================================================
local Math = {}

function Math.dist3d(x1, y1, z1, x2, y2, z2)
    local dx, dy, dz = x2 - x1, y2 - y1, z2 - z1
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

function Math.dist2d(x1, y1, x2, y2)
    local dx, dy = x2 - x1, y2 - y1
    return math.sqrt(dx * dx + dy * dy)
end

function Math.unitVec2d(x1, y1, x2, y2)
    local dx, dy = x2 - x1, y2 - y1
    local d = math.sqrt(dx * dx + dy * dy)
    if d < 0.0001 then return 0, 0, 0 end
    return dx / d, dy / d, d
end

function Math.headingToCoord(x1, y1, x2, y2)
    local h = math.deg(math.atan2(-(x2 - x1), y2 - y1))
    if h < 0 then h = h + 360 end
    return h
end

function Math.angleDiff(targetDeg, currentDeg)
    return ((targetDeg - currentDeg + 540) % 360) - 180
end

function Math.isValidCoord(x, y, z)
    if type(x) ~= "number" or type(y) ~= "number" or type(z) ~= "number" then return false end
    if x ~= x or y ~= y or z ~= z then return false end
    if math.abs(x) < 0.01 and math.abs(y) < 0.01 and math.abs(z) < 0.01 then return false end
    return true
end

function Math.isClearLOS(x1, y1, z1, x2, y2, z2)
    if not isLineOfSightClear then return true end
    local ok, clear = pcall(
        isLineOfSightClear,
        x1, y1, z1 + 1.0, x2, y2, z2 + 1.0,
        true, false, false, true, false
    )
    if ok and type(clear) == "boolean" then return clear end
    return true
end

function Math.computeSlipAngle(car, curHeading, curSpeedMs)
    if curSpeedMs < 4.5 or not getCarSpeedVector then return 0 end
    local ok, vx, vy = pcall(getCarSpeedVector, car)
    if not ok or type(vx) ~= "number" or type(vy) ~= "number" then return 0 end
    local spd2d = math.sqrt(vx * vx + vy * vy)
    if spd2d < 3.5 then return 0 end
    local velHeading = math.deg(math.atan2(-vx, vy))
    if velHeading < 0 then velHeading = velHeading + 360 end
    local slip = math.abs(Math.angleDiff(velHeading, curHeading))
    if slip > 80 then return 0 end
    return slip
end

function Math.computeUpcomingTurn(cx, cy, tx, ty, nx, ny)
    if not nx or not ny then return 0, 0 end
    local f1x, f1y, d1 = Math.unitVec2d(cx, cy, tx, ty)
    local f2x, f2y, d2 = Math.unitVec2d(tx, ty, nx, ny)
    if d1 < 1.0 or d2 < 1.0 then return 0, 0 end
    local dot = clamp(f1x * f2x + f1y * f2y, -1.0, 1.0)
    local ang = math.deg(math.acos(dot))
    local cross = f1x * f2y - f1y * f2x
    return ang, cross
end

-- ============================================================
-- CONTEXT BERSAMA UNTUK SEMUA MODUL
-- ============================================================
local HUB_MAIN_CMD   = normalizeChatCmd(CUSTOM_COMMANDS.HUB_MAIN)
local HUB_ALT_CMD    = normalizeChatCmd(CUSTOM_COMMANDS.HUB_ALT)
local HUB_FISH_CMD   = normalizeChatCmd(CUSTOM_COMMANDS.HUB_FISH)
local HUB_SWEEP_CMD  = normalizeChatCmd(CUSTOM_COMMANDS.HUB_SWEEP)
local HUB_PILOT_CMD  = normalizeChatCmd(CUSTOM_COMMANDS.HUB_PILOT)
local HUB_MECH_CMD   = normalizeChatCmd(CUSTOM_COMMANDS.HUB_MECH)
local FISH_START_CMD = normalizeServerCmd(CUSTOM_COMMANDS.FISH_START, "/fish")
local FISH_LIST_CMD  = normalizeServerCmd(CUSTOM_COMMANDS.FISH_LIST, "/fishes")

local modDir = loaderEnv.modDir or resolveWorkFilePath("nekohub/")
if modDir:sub(-1) ~= "/" and modDir:sub(-1) ~= "\\" then modDir = modDir .. "/" end

local show = imgui.new.bool(false)
local activePage = 0
local lastActivePage = -1

local Fish, Sweep, Pilot, Mech
local modErrors = {}

local Config = {
    FILE_NAME = CONFIG_FILE_NAME,
    SAVE_DEBOUNCE_SEC = 0.25,
    CHECK_INTERVAL_SEC = 0.25,
    activePath = nil,
    lastSavedBody = "",
    dirty = false,
    dirtyAt = 0,
    lastCheckAt = 0,
    saveCount = 0,
    saveOk = true,
    statusText = "Belum dimuat",
    resetConfirmUntil = 0,
}

local ctx = {
    imgui = imgui,
    ffi = ffi,
    dpi = getEffScale(),
    getUiScale = getEffScale,
    isAndroid = IS_ANDROID,
    isTouchMode = function() return UiCfg.touchMode[0] end,
    beginAutoCard = beginAutoCard,
    endAutoCard = endAutoCard,
    modDir = modDir,
    stripColors = stripColors,
    trim = trim,
    clamp = clamp,
    shortText = shortText,
    parseBoolStr = parseBoolStr,
    parseIntClamped = parseIntClamped,
    normalizeServerCmd = normalizeServerCmd,
    resolveWorkFilePath = resolveWorkFilePath,
    itemEditFinished = itemEditFinished,
    drawSelectButton = drawSelectButton,
    FISH_START_CMD = FISH_START_CMD,
    FISH_LIST_CMD = FISH_LIST_CMD,
    Math = Math,
    Config = Config,
    stopOtherDrive = function(who)
        if who == "pilot" and Sweep and Sweep.enabled then Sweep.turnOff() end
        if who == "sweep" and Pilot and Pilot.enabled then Pilot.turnOff() end
    end,
    isOtherDriveEnabled = function(who)
        if who == "pilot" then return Sweep and Sweep.enabled or false end
        if who == "sweep" then return Pilot and Pilot.enabled or false end
        return false
    end,
    log = function(level, msg)
        if Fish and Fish.writeLogThrottled then
            Fish.writeLogThrottled("hub_" .. tostring(level), 3, level, msg)
        end
    end,
}

local function loadModule(name)
    local path = modDir .. name .. ".lua"
    local chunk, err = loadfile(path)
    if not chunk then
        modErrors[name] = "Load err: " .. tostring(err)
        return nil
    end
    local ok, mod = pcall(chunk, ctx)
    if not ok then
        modErrors[name] = "Init err: " .. tostring(mod)
        return nil
    end
    if type(mod) == "function" then
        local ok2, mod2 = pcall(mod, ctx)
        if not ok2 then
            modErrors[name] = "Init fn err: " .. tostring(mod2)
            return nil
        end
        mod = mod2
    end
    if type(mod) ~= "table" then
        modErrors[name] = "Return bukan table (" .. type(mod) .. ")"
        return nil
    end
    modErrors[name] = nil
    return mod
end

Fish  = loadModule("fish")
Sweep = loadModule("sweep")
Pilot = loadModule("pilot")
Mech  = loadModule("mech")

-- ============================================================
-- AUTO-UPDATER LANGSUNG DARI PANEL (GITHUB - PC & ANDROID)
-- ============================================================
local Updater = {
    REPO_RAW_BASE = (loaderEnv.repoRawBase and loaderEnv.repoRawBase ~= "")
        and loaderEnv.repoRawBase
        or "https://raw.githubusercontent.com/AzrielArtz/NekoHub/main/",
    FILES = {
        "nekohub/hub.lua",
        "nekohub/fish.lua",
        "nekohub/sweep.lua",
        "nekohub/pilot.lua",
        "nekohub/mech.lua",
        "version.txt",
    },
    ASSETS = {
        "nekohub/resource/wheels/access.png",
        "nekohub/resource/wheels/ahab.png",
        "nekohub/resource/wheels/atomic.png",
        "nekohub/resource/wheels/classic.png",
        "nekohub/resource/wheels/cutter.png",
        "nekohub/resource/wheels/dollar.png",
        "nekohub/resource/wheels/grove.png",
        "nekohub/resource/wheels/import.png",
        "nekohub/resource/wheels/mega.png",
        "nekohub/resource/wheels/offroad.png",
        "nekohub/resource/wheels/rimshine.png",
        "nekohub/resource/wheels/shadow.png",
        "nekohub/resource/wheels/switch.png",
        "nekohub/resource/wheels/trance.png",
        "nekohub/resource/wheels/twist.png",
        "nekohub/resource/wheels/virtual.png",
        "nekohub/resource/wheels/wires.png",
        "nekohub/resource/paintjobs/blade_0.png",
        "nekohub/resource/paintjobs/blade_1.png",
        "nekohub/resource/paintjobs/blade_2.png",
        "nekohub/resource/paintjobs/broadway_0.png",
        "nekohub/resource/paintjobs/broadway_1.png",
        "nekohub/resource/paintjobs/camper_van_0.png",
        "nekohub/resource/paintjobs/elegy_0.png",
        "nekohub/resource/paintjobs/elegy_1.png",
        "nekohub/resource/paintjobs/elegy_2.png",
        "nekohub/resource/paintjobs/flash_0.png",
        "nekohub/resource/paintjobs/flash_1.png",
        "nekohub/resource/paintjobs/flash_2.png",
        "nekohub/resource/paintjobs/jester_0.png",
        "nekohub/resource/paintjobs/jester_1.png",
        "nekohub/resource/paintjobs/jester_2.png",
        "nekohub/resource/paintjobs/remington_0.png",
        "nekohub/resource/paintjobs/remington_1.png",
        "nekohub/resource/paintjobs/remington_2.png",
        "nekohub/resource/paintjobs/savanna_0.png",
        "nekohub/resource/paintjobs/savanna_1.png",
        "nekohub/resource/paintjobs/savanna_2.png",
        "nekohub/resource/paintjobs/slamvan_0.png",
        "nekohub/resource/paintjobs/slamvan_1.png",
        "nekohub/resource/paintjobs/slamvan_2.png",
        "nekohub/resource/paintjobs/stratum_0.png",
        "nekohub/resource/paintjobs/stratum_1.png",
        "nekohub/resource/paintjobs/stratum_2.png",
        "nekohub/resource/paintjobs/sultan_0.png",
        "nekohub/resource/paintjobs/sultan_1.png",
        "nekohub/resource/paintjobs/sultan_2.png",
        "nekohub/resource/paintjobs/tornado_0.png",
        "nekohub/resource/paintjobs/tornado_1.png",
        "nekohub/resource/paintjobs/tornado_2.png",
        "nekohub/resource/paintjobs/uranus_0.png",
        "nekohub/resource/paintjobs/uranus_1.png",
        "nekohub/resource/paintjobs/uranus_2.png",
    },
    busy = false,
    statusText = "Siap cek update",
    localVer = "-",
    remoteVer = "-",
    ok = true,
}

if Updater.REPO_RAW_BASE:sub(-1) ~= "/" then
    Updater.REPO_RAW_BASE = Updater.REPO_RAW_BASE .. "/"
end

local function ensureDir(path)
    local clean = tostring(path or ""):gsub("\\", "/"):gsub("/+$", "")
    if clean == "" then return end
    if type(createDirectory) == "function" then
        local ok = pcall(createDirectory, clean)
        if ok then return end
    end
    if package.config and package.config:sub(1, 1) == "\\" then
        pcall(os.execute, 'mkdir "' .. clean:gsub("/", "\\") .. '" >nul 2>nul')
    else
        pcall(os.execute, 'mkdir -p "' .. clean .. '" 2>/dev/null')
    end
end

local function ensureParentDir(filePath)
    local parent = tostring(filePath or ""):gsub("\\", "/"):match("^(.*)/[^/]+$")
    if parent and parent ~= "" then
        ensureDir(parent)
    end
end

local function fileExistsBinary(path)
    local f = io.open(path, "rb")
    if f then f:close(); return true end
    return false
end

local function readTextFile(path)
    local f = io.open(path, "r")
    if not f then return nil end
    local body = f:read("*a")
    f:close()
    if not body then return nil end
    return trim(body:gsub("\r\n", "\n"):gsub("\r", "\n"))
end

local function extractHubVerFromText(text)
    if not text then return "-" end
    local v = text:match("hub_version%s*=%s*([^\r\n]+)")
    if v then return formatVer(trim(v)) end
    return shortText(text, 18)
end

local function safeReplaceFile(tmpPath, targetPath)
    local check = io.open(targetPath, "rb")
    if check then
        check:close()
        pcall(os.remove, targetPath)
    end
    local ok, err = os.rename(tmpPath, targetPath)
    if ok then return true end
    local fin = io.open(tmpPath, "rb")
    if not fin then return false, err end
    local data = fin:read("*a")
    fin:close()
    local fout = io.open(targetPath, "wb")
    if not fout then return false, "gagal tulis file" end
    fout:write(data)
    fout:flush()
    fout:close()
    pcall(os.remove, tmpPath)
    return true
end

local function downloadViaHttpLib(url, destPath)
    local bustUrl = url .. "?t=" .. tostring(os.time()) .. "_" .. tostring(math.random(100, 999))

    local okReq, requests = pcall(require, "requests")
    if okReq and requests and requests.get then
        local okGet, resp = pcall(requests.get, { url = bustUrl, timeout = 12 })
        if okGet and resp and (resp.status_code == 200 or resp.status_code == nil) and resp.text and #resp.text > 0 then
            local f = io.open(destPath, "wb")
            if not f then return false, "gagal tulis file" end
            f:write(resp.text)
            f:flush()
            f:close()
            return true
        end
    end

    local okHttps, https = pcall(require, "ssl.https")
    if okHttps and https and https.request then
        local body, code = https.request(bustUrl)
        if body and #body > 0 and (code == 200 or code == nil) then
            local f = io.open(destPath, "wb")
            if not f then return false, "gagal tulis file" end
            f:write(body)
            f:flush()
            f:close()
            return true
        end
        return false, "https err: " .. tostring(code)
    end

    return false, "no downloader (PC/Android)"
end

local function downloadBlockingInThread(url, destPath, timeoutSec)
    ensureParentDir(destPath)
    pcall(os.remove, destPath)

    if not downloadUrlToFile then
        return downloadViaHttpLib(url, destPath)
    end

    local targetPath = destPath
    if package.config and package.config:sub(1, 1) == "\\" then
        targetPath = destPath:gsub("/", "\\")
    end

    local done, success = false, false
    local bustUrl = url .. "?t=" .. tostring(os.time()) .. "_" .. tostring(math.random(100, 999))
    local okCall = pcall(downloadUrlToFile, bustUrl, targetPath, function(id, status)
        if status == 6 then
            success = true
            done = true
        end
    end)
    if not okCall then
        return downloadViaHttpLib(url, destPath)
    end

    local deadline = os.clock() + (timeoutSec or 15)
    while not done and os.clock() < deadline do
        wait(100)
    end
    if not done then
        return false, "timeout"
    end

    for _ = 1, 8 do
        wait(100)
        local f = io.open(targetPath, "rb")
        if f then
            local size = f:seek("end") or 0
            f:close()
            if size > 0 then
                return success, success and nil or "failed"
            end
        end
    end

    return false, "file tidak terbuat"
end

Updater.localVer = readTextFile(resolveWorkFilePath("version.txt")) or "-"

function Updater.checkAndUpdate()
    if Updater.busy then return end
    Updater.busy = true
    Updater.ok = true
    Updater.statusText = "Mengecek version.txt..."

    lua_thread.create(function()
        Updater.localVer = readTextFile(resolveWorkFilePath("version.txt")) or "-"

        local tmpVer = resolveWorkFilePath("nekohub/_remote_version.tmp")
        local okVer, errVer = downloadBlockingInThread(Updater.REPO_RAW_BASE .. "version.txt", tmpVer, 12)
        if not okVer then
            pcall(os.remove, tmpVer)
            Updater.busy = false
            Updater.ok = false
            Updater.statusText = "Gagal cek: " .. shortText(errVer or "offline", 28)
            return
        end

        local remote = readTextFile(tmpVer)
        pcall(os.remove, tmpVer)
        if not remote or remote == "" then
            Updater.busy = false
            Updater.ok = false
            Updater.statusText = "version.txt kosong/gagal dibaca"
            return
        end

        Updater.remoteVer = extractHubVerFromText(remote)
        local needCodeUpdate = (remote ~= Updater.localVer)

        local queue = {}
        if needCodeUpdate then
            for _, rel in ipairs(Updater.FILES) do
                table.insert(queue, { rel = rel, isAsset = false })
            end
        end

        local missingAssets = 0
        for _, rel in ipairs(Updater.ASSETS) do
            if not fileExistsBinary(resolveWorkFilePath(rel)) then
                table.insert(queue, { rel = rel, isAsset = true })
                missingAssets = missingAssets + 1
            end
        end

        if #queue == 0 then
            Updater.busy = false
            Updater.ok = true
            Updater.statusText = "Sudah terbaru & PNG lengkap!"
            return
        end

        if missingAssets > 0 then
            ensureDir(resolveWorkFilePath("nekohub/resource"))
            ensureDir(resolveWorkFilePath("nekohub/resource/wheels"))
            ensureDir(resolveWorkFilePath("nekohub/resource/paintjobs"))
        end

        wait(350)

        local total = #queue
        for idx, item in ipairs(queue) do
            local rel = item.rel
            Updater.statusText = string.format("Download (%d/%d): %s", idx, total, rel)
            local dest = resolveWorkFilePath(rel)
            local tmpDest = dest .. ".tmp"

            local okF, errF = downloadBlockingInThread(Updater.REPO_RAW_BASE .. rel, tmpDest, 15)
            if not okF then
                pcall(os.remove, tmpDest)
                Updater.busy = false
                Updater.ok = false
                Updater.statusText = "Gagal download " .. rel
                sampAddChatMessage("[NekoHub] Gagal update " .. rel .. ": " .. tostring(errF), 0xFF5555)
                return
            end

            local okRep, errRep = safeReplaceFile(tmpDest, dest)
            if not okRep then
                pcall(os.remove, tmpDest)
                Updater.busy = false
                Updater.ok = false
                Updater.statusText = "Gagal replace " .. rel
                sampAddChatMessage("[NekoHub] Gagal timpa " .. rel .. ": " .. tostring(errRep), 0xFF5555)
                return
            end

            wait(item.isAsset and 100 or 350)
        end

        Updater.busy = false
        Updater.ok = true
        Updater.localVer = remote
        Updater.statusText = "Update selesai! Reloading..."
        if needCodeUpdate and missingAssets > 0 then
            sampAddChatMessage(string.format("[NekoHub] Update & %d PNG selesai! Reloading script...", missingAssets), 0x55FF88)
        elseif missingAssets > 0 then
            sampAddChatMessage(string.format("[NekoHub] %d PNG selesai diunduh! Reloading script...", missingAssets), 0x55FF88)
        else
            sampAddChatMessage("[NekoHub] Update berhasil dari GitHub! Reloading script...", 0x55FF88)
        end
        pcall(Config.flush)
        wait(800)
        if thisScript then
            thisScript():reload()
        end
    end)
end

-- ============================================================
-- KONFIGURASI TERPUSAT (MODUL MENYUMBANG BARIS MASING-MASING)
-- ============================================================
function Config.resolvePath()
    if Config.activePath then return Config.activePath end
    Config.activePath = resolveWorkFilePath(Config.FILE_NAME)
    return Config.activePath
end

function Config.serialize()
    local lines = {
        "# NekoHub Modular - Auto-Saved Config",
        "# Status ON/OFF bot tidak disimpan (default OFF saat load)",
        "antiafk_autocmd = " .. (AntiAfk.autoCmd[0] and "true" or "false"),
        "antiafk_automove = " .. (AntiAfk.autoMove[0] and "true" or "false"),
        "antiafk_interval = " .. tostring(clamp(AntiAfk.interval[0], 15, 300)),
        "antiafk_duration = " .. tostring(clamp(AntiAfk.duration[0], 150, 800)),
        "pc_hotkey_enabled = " .. (PcHotkey.enabled[0] and "true" or "false"),
        "pc_hotkey_vk = " .. tostring(math.floor(PcHotkey.vk)),
        "pc_hotkey_ctrl = " .. (PcHotkey.ctrl[0] and "true" or "false"),
        "pc_hotkey_alt = " .. (PcHotkey.alt[0] and "true" or "false"),
        "pc_hotkey_shift = " .. (PcHotkey.shift[0] and "true" or "false"),
        "ui_touch_mode = " .. (UiCfg.touchMode[0] and "true" or "false"),
        string.format("ui_scale = %.2f", clamp(UiCfg.uiScale[0], 0.85, 1.60)),
        string.format("ui_font_scale = %.2f", clamp(UiCfg.fontScale[0], 0.85, 1.60)),
        "ui_scrollbar_size = " .. tostring(clamp(UiCfg.scrollbarSize[0], 10, 36)),
        "ui_resize_icon_size = " .. tostring(clamp(UiCfg.resizeIconSize[0], 18, 48)),
        "ui_win_w_dp = " .. tostring(math.floor(UiCfg.winWDp + 0.5)),
        "ui_win_h_dp = " .. tostring(math.floor(UiCfg.winHDp + 0.5)),
    }
    for _, mod in ipairs({ Fish, Sweep, Pilot, Mech }) do
        if mod and mod.getConfigLines then
            local ok, ml = pcall(mod.getConfigLines)
            if ok and type(ml) == "table" then
                for _, l in ipairs(ml) do table.insert(lines, l) end
            end
        end
    end
    return table.concat(lines, "\n") .. "\n"
end

function Config.writeFile(content)
    local path = Config.resolvePath()
    local f, err = io.open(path, "w")
    if not f and path ~= Config.FILE_NAME then
        f, err = io.open(Config.FILE_NAME, "w")
        if f then Config.activePath = Config.FILE_NAME end
    end
    if not f then
        Config.saveOk = false
        Config.statusText = "Gagal simpan: " .. shortText(tostring(err or "io err"), 28)
        return false
    end
    local okWrite = pcall(function() f:write(content) f:flush() end)
    pcall(function() f:close() end)
    if not okWrite then
        Config.saveOk = false
        Config.statusText = "Gagal tulis config"
        return false
    end
    Config.lastSavedBody = content
    Config.saveCount = Config.saveCount + 1
    Config.saveOk = true
    Config.dirty = false
    Config.statusText = "Tersimpan (" .. os.date("%H:%M:%S") .. ")"
    return true
end

function Config.markDirty()
    Config.dirty = true
    Config.dirtyAt = os.clock()
end

function Config.saveNow(force)
    local body = Config.serialize()
    if (not force) and body == Config.lastSavedBody then
        Config.dirty = false
        return true
    end
    return Config.writeFile(body)
end

function Config.flush()
    local body = Config.serialize()
    if body ~= Config.lastSavedBody or Config.dirty then
        return Config.writeFile(body)
    end
    return true
end

function Config.tick()
    if ResizeState.active then return end
    local now = os.clock()
    if Config.dirty then
        if (now - Config.dirtyAt) >= Config.SAVE_DEBOUNCE_SEC then
            Config.saveNow(false)
            Config.lastCheckAt = now
        end
        return
    end
    if (now - Config.lastCheckAt) >= Config.CHECK_INTERVAL_SEC then
        Config.lastCheckAt = now
        local body = Config.serialize()
        if body ~= Config.lastSavedBody then Config.writeFile(body) end
    end
end

function Config.load()
    local path = Config.resolvePath()
    local f = io.open(path, "r")
    if not f and path ~= Config.FILE_NAME then
        f = io.open(Config.FILE_NAME, "r")
        if f then Config.activePath = Config.FILE_NAME end
    end
    if not f then
        Config.saveNow(true)
        Config.statusText = "Default baru dibuat"
        return
    end
    local parsed = {}
    pcall(function()
        for line in f:lines() do
            local t = trim(tostring(line):gsub("\r$", ""))
            if t ~= "" and t:sub(1, 1) ~= "#" then
                local k, v = t:match("^([%w_]+)%s*=%s*(.*)$")
                if k then parsed[k] = trim(v) end
            end
        end
    end)
    pcall(function() f:close() end)

    if parsed.antiafk_autocmd ~= nil then
        AntiAfk.autoCmd[0] = parseBoolStr(parsed.antiafk_autocmd, true)
    end
    if parsed.antiafk_automove ~= nil then
        AntiAfk.autoMove[0] = parseBoolStr(parsed.antiafk_automove, false)
    end
    if parsed.antiafk_interval then
        AntiAfk.interval[0] = parseIntClamped(parsed.antiafk_interval, 60, 15, 300)
    end
    if parsed.antiafk_duration then
        AntiAfk.duration[0] = parseIntClamped(parsed.antiafk_duration, 300, 150, 800)
    end

    if parsed.pc_hotkey_enabled ~= nil then
        PcHotkey.enabled[0] = parseBoolStr(parsed.pc_hotkey_enabled, true)
    end
    if parsed.pc_hotkey_vk then
        local loadedVk = parseIntClamped(parsed.pc_hotkey_vk, 0x71, 0x08, 0xFE)
        if VK_NAMES[loadedVk] then
            PcHotkey.vk = loadedVk
        end
    end
    if parsed.pc_hotkey_ctrl ~= nil then
        PcHotkey.ctrl[0] = parseBoolStr(parsed.pc_hotkey_ctrl, false)
    end
    if parsed.pc_hotkey_alt ~= nil then
        PcHotkey.alt[0] = parseBoolStr(parsed.pc_hotkey_alt, false)
    end
    if parsed.pc_hotkey_shift ~= nil then
        PcHotkey.shift[0] = parseBoolStr(parsed.pc_hotkey_shift, false)
    end

    if parsed.ui_touch_mode ~= nil then
        UiCfg.touchMode[0] = parseBoolStr(parsed.ui_touch_mode, DEFAULT_UI_CFG.touchMode)
    end
    if parsed.ui_scale then
        UiCfg.uiScale[0] = parseFloatClamped(parsed.ui_scale, DEFAULT_UI_CFG.uiScale, 0.85, 1.60)
    end
    if parsed.ui_font_scale then
        UiCfg.fontScale[0] = parseFloatClamped(parsed.ui_font_scale, DEFAULT_UI_CFG.fontScale, 0.85, 1.60)
    end
    if parsed.ui_scrollbar_size then
        UiCfg.scrollbarSize[0] = parseIntClamped(parsed.ui_scrollbar_size, DEFAULT_UI_CFG.scrollbarSize, 10, 36)
    end
    if parsed.ui_resize_icon_size then
        UiCfg.resizeIconSize[0] = parseIntClamped(parsed.ui_resize_icon_size, DEFAULT_UI_CFG.resizeIconSize, 18, 48)
    end
    if parsed.ui_win_w_dp then
        UiCfg.winWDp = parseIntClamped(parsed.ui_win_w_dp, DEFAULT_UI_CFG.winWDp, 100, 2000)
    end
    if parsed.ui_win_h_dp then
        UiCfg.winHDp = parseIntClamped(parsed.ui_win_h_dp, DEFAULT_UI_CFG.winHDp, 80, 2000)
    end
    ResizeState.needsInitialApply = true

    for _, mod in ipairs({ Fish, Sweep, Pilot, Mech }) do
        if mod and mod.loadConfig then pcall(mod.loadConfig, parsed) end
    end
    Config.lastSavedBody = Config.serialize()
    Config.saveOk = true
    Config.statusText = "Dimuat dari config"
end

function Config.resetDefaults()
    AntiAfk.autoCmd[0] = true
    AntiAfk.autoMove[0] = false
    AntiAfk.interval[0] = 60
    AntiAfk.duration[0] = 300
    resetPcHotkeyDefaults()
    UiCfg.touchMode[0]      = DEFAULT_UI_CFG.touchMode
    UiCfg.uiScale[0]        = DEFAULT_UI_CFG.uiScale
    UiCfg.fontScale[0]      = DEFAULT_UI_CFG.fontScale
    UiCfg.scrollbarSize[0]  = DEFAULT_UI_CFG.scrollbarSize
    UiCfg.resizeIconSize[0] = DEFAULT_UI_CFG.resizeIconSize
    resetPanelGeometry()
    for _, mod in ipairs({ Fish, Sweep, Pilot, Mech }) do
        if mod and mod.resetConfig then pcall(mod.resetConfig) end
    end
    Config.resetConfirmUntil = 0
    if Config.saveNow(true) then Config.statusText = "Direset ke default" end
end

-- ============================================================
-- DASHBOARD HOME
-- ============================================================
local function drawHomeTab()
    local S = getEffScale()
    imgui.TextColored(imgui.ImVec4(1.0, 0.38, 0.68, 1.0), "DASHBOARD MODUL (MODULAR BETA)")
    imgui.TextDisabled("Pilih modul di bawah atau gunakan tab navigasi.")
    imgui.Spacing()

    local function drawCard(name, title, titleCol, mod, pageIdx, line1, line2, idPrefix)
        local sy = beginAutoCard("##card_" .. idPrefix, 125 * S)
        imgui.TextColored(titleCol, title)
        imgui.SameLine()
        if mod then
            imgui.TextColored(
                mod.enabled and imgui.ImVec4(0.35, 1.0, 0.55, 1.0) or imgui.ImVec4(1.0, 0.35, 0.40, 1.0),
                mod.enabled and "● ACTIVE" or "● OFF"
            )
            imgui.TextWrapped(line1)
            imgui.TextDisabled(line2)
            imgui.Spacing()
            local sp = imgui.GetStyle().ItemSpacing.x
            local bw = (imgui.GetContentRegionAvail().x - sp) / 2
            local bh = getBtnHeight(32)
            if imgui.Button(mod.enabled and ("MATIKAN##t_" .. idPrefix) or ("NYALAKAN##t_" .. idPrefix), imgui.ImVec2(bw, bh)) then
                mod.toggle()
            end
            imgui.SameLine()
            if imgui.Button("BUKA PANEL##o_" .. idPrefix, imgui.ImVec2(bw, bh)) then
                activePage = pageIdx
            end
        else
            imgui.TextColored(imgui.ImVec4(1.0, 0.4, 0.4, 1.0), "● ERR LOAD")
            imgui.TextDisabled(shortText(modErrors[name] or "Modul tidak ditemukan", 42))
        end
        endAutoCard("##card_" .. idPrefix, sy)
        imgui.Spacing()
    end

    drawCard("fish", "AUTO FISH " .. formatVer(VERSIONS.fish), imgui.ImVec4(1.0, 0.38, 0.68, 1.0), Fish, 1,
        Fish and ("Huruf: " .. (Fish.currentLetter or "-") .. " | Sent: " .. tostring(Fish.sentCount) .. " | Sync: " .. (Fish.lastSyncBytes and "OK" or "NO")) or "-",
        Fish and ("Auto Release: " .. (Fish.autoRelease[0] and ("ON (< " .. tostring(Fish.minWeight[0]) .. "kg)") or "OFF") .. " | " .. tostring(Fish.releaseStatus)) or "-",
        "f")

    drawCard("sweep", "AUTO SWEEPER " .. formatVer(VERSIONS.sweep), imgui.ImVec4(1.0, 0.38, 0.68, 1.0), Sweep, 2,
        Sweep and ("Status: " .. tostring(Sweep.statusText)) or "-",
        Sweep and string.format("CP: %d selesai | Jarak: %.1f m | %d km/h", Sweep.cpCompleted, Sweep.currentDist, Sweep.currentSpeedKmh) or "-",
        "s")

    drawCard("pilot", "AUTO PILOT DRIVE " .. formatVer(VERSIONS.pilot), imgui.ImVec4(0.45, 0.90, 1.0, 1.0), Pilot, 3,
        Pilot and ("Status: " .. tostring(Pilot.statusText) .. " | Depan: " .. tostring(Pilot.obstacleState)) or "-",
        Pilot and string.format("Target: %s | Jarak: %.1f m | %d km/h", tostring(Pilot.lastTargetSource), Pilot.currentDist, Pilot.currentSpeedKmh) or "-",
        "p")

    drawCard("mech", "MECHANIC HELPER " .. formatVer(VERSIONS.mech), imgui.ImVec4(1.0, 0.78, 0.28, 1.0), Mech, 4,
        Mech and ("Status: " .. tostring(Mech.statusText) .. " | Calc: " .. shortText(Mech.lastCalcResult, 18)) or "-",
        Mech and string.format("Log: %d Comp | %d Mat", Mech.totalLoggedComp, Mech.totalLoggedMat) or "-",
        "m")

    if imgui.Button("MATIKAN SEMUA SCRIPT##hub_stopall", imgui.ImVec2(-1, getBtnHeight(36))) then
        if Fish then Fish.turnOff() end
        if Sweep then Sweep.turnOff() end
        if Pilot then Pilot.turnOff("Dihentikan (Matikan Semua)") end
        if Mech then Mech.turnOff() end
        AntiAfk.turnOff()
    end
end

-- ============================================================
-- MENU: SETTING (ANTI-AFK, SHORTCUT PC, UI/TOUCH HP, CONFIG, UPDATE)
-- ============================================================
local function drawSettingTab()
    local S = getEffScale()
    local sp = imgui.GetStyle().ItemSpacing.x

    imgui.TextColored(imgui.ImVec4(1.0, 0.38, 0.68, 1.0), "SETTING & UTILITAS")
    imgui.TextDisabled("Atur Anti-AFK, shortcut PC, ukuran UI/sentuh HP, config & update.")
    imgui.Spacing()

    -- ===== ANTI-AFK =====
    local syAfk = beginAutoCard("##card_antiafk", 180 * S)
    imgui.TextColored(imgui.ImVec4(0.45, 0.90, 1.0, 1.0), "ANTI-AFK (AUTO /afk)")
    imgui.SameLine()
    imgui.TextColored(
        AntiAfk.enabled[0] and imgui.ImVec4(0.35, 1.0, 0.55, 1.0) or imgui.ImVec4(1.0, 0.35, 0.40, 1.0),
        AntiAfk.enabled[0] and "● ACTIVE" or "● OFF"
    )
    imgui.Separator()

    if imgui.Checkbox("Aktifkan Anti-AFK##aafk_on", AntiAfk.enabled) then
        AntiAfk.nextTick = 0
        AntiAfk.stepBack = false
        AntiAfk.sending = false
        AntiAfk.statusText = AntiAfk.enabled[0] and "Standby menunggu AFK" or "Nonaktif"
        sampAddChatMessage(AntiAfk.enabled[0]
            and "{00FF00}[NekoHub]{FFFFFF} Anti-AFK: AKTIF"
            or "{FF5555}[NekoHub]{FFFFFF} Anti-AFK: NONAKTIF", -1)
    end

    if imgui.Checkbox("Auto kirim /afk <kode>##aafk_cmd", AntiAfk.autoCmd) then
        Config.markDirty()
    end
    if imgui.Checkbox("Gerak bolak-balik (opsional)##aafk_move", AntiAfk.autoMove) then
        Config.markDirty()
    end

    if AntiAfk.autoMove[0] then
        imgui.Text("Interval gerak (detik)")
        imgui.SetNextItemWidth(-1)
        if imgui.SliderInt("##aafk_int", AntiAfk.interval, 15, 300, "%d dtk") then
            Config.markDirty()
        end
        imgui.Text("Durasi langkah (ms)")
        imgui.SetNextItemWidth(-1)
        if imgui.SliderInt("##aafk_dur", AntiAfk.duration, 150, 800, "%d ms") then
            Config.markDirty()
        end
    end

    imgui.TextDisabled("Status: " .. tostring(AntiAfk.statusText))
    imgui.TextDisabled(string.format("Kode terakhir: %s | Terkirim: %dx", tostring(AntiAfk.lastCode), AntiAfk.cmdCount))
    endAutoCard("##card_antiafk", syAfk)
    imgui.Spacing()

    -- ===== SHORTCUT BUKA PANEL (PC) =====
    local syHk = beginAutoCard("##card_pchotkey", 180 * S)
    imgui.TextColored(imgui.ImVec4(1.0, 0.78, 0.28, 1.0), "SHORTCUT BUKA PANEL (PC)")
    imgui.SameLine()
    imgui.TextColored(
        PcHotkey.enabled[0] and imgui.ImVec4(0.35, 1.0, 0.55, 1.0) or imgui.ImVec4(1.0, 0.35, 0.40, 1.0),
        PcHotkey.enabled[0] and "● ON" or "● OFF"
    )
    imgui.Separator()

    imgui.TextDisabled("Platform: " .. (IS_PC and "PC (MoonLoader)" or "Mobile (Android)"))
    if not IS_PC then
        imgui.TextDisabled("Berfungsi saat dipakai di PC / keyboard fisik.")
    end

    if imgui.Checkbox("Aktifkan Shortcut PC##hk_en", PcHotkey.enabled) then
        PcHotkey.prevDown = false
        Config.markDirty()
    end

    imgui.Text("Tombol aktif:")
    imgui.SameLine()
    imgui.TextColored(imgui.ImVec4(0.45, 0.90, 1.0, 1.0), "[ " .. getHotkeyLabel() .. " ]")

    if imgui.Checkbox("Ctrl##hk_ctrl", PcHotkey.ctrl) then Config.markDirty() end
    imgui.SameLine()
    if imgui.Checkbox("Alt##hk_alt", PcHotkey.alt) then Config.markDirty() end
    imgui.SameLine()
    if imgui.Checkbox("Shift##hk_shift", PcHotkey.shift) then Config.markDirty() end

    local rebindLabel = PcHotkey.capturing
        and "TEKAN TOMBOL BARU... (ESC = Batal)##hk_bind"
        or "UBAH TOMBOL HOTKEY##hk_bind"
    if drawSelectButton(rebindLabel, PcHotkey.capturing, -1, 34) then
        if PcHotkey.capturing then
            PcHotkey.capturing = false
            PcHotkey.statusText = "Dibatalkan"
        else
            PcHotkey.capturing          = true
            PcHotkey.captureStartAt     = os.clock()
            PcHotkey.captureWaitRelease = true
            PcHotkey.statusText         = "Menunggu tombol keyboard..."
        end
    end

    imgui.TextDisabled("Preset cepat:")
    local hkPresets = {
        { label = "F2",   vk = 0x71 },
        { label = "F3",   vk = 0x72 },
        { label = "INS",  vk = 0x2D },
        { label = "HOME", vk = 0x24 },
        { label = "~",    vk = 0xC0 },
    }
    local pBtnW = (imgui.GetContentRegionAvail().x - sp * (#hkPresets - 1)) / #hkPresets
    for idx, p in ipairs(hkPresets) do
        if idx > 1 then imgui.SameLine() end
        if drawSelectButton(p.label .. "##hkp_" .. idx, (PcHotkey.vk == p.vk), pBtnW, 30) then
            PcHotkey.vk = p.vk
            PcHotkey.capturing = false
            PcHotkey.prevDown = false
            PcHotkey.statusText = "Preset: " .. p.label
            Config.markDirty()
        end
    end
    imgui.TextDisabled("Status: " .. tostring(PcHotkey.statusText))
    endAutoCard("##card_pchotkey", syHk)
    imgui.Spacing()

    -- ===== TAMPILAN, UKURAN UI, FONT, SCROLLBAR & SENTUH HP =====
    local syUi = beginAutoCard("##card_uiscale", 405 * S)
    imgui.TextColored(imgui.ImVec4(1.0, 0.38, 0.68, 1.0), "TAMPILAN & SENTUH HP (MOBILE)")
    imgui.Separator()

    imgui.TextDisabled("Preset cepat:")
    local uW = (imgui.GetContentRegionAvail().x - sp * 2) / 3
    if drawSelectButton("PC##uip_pc", (not UiCfg.touchMode[0] and math.abs(UiCfg.uiScale[0] - 1.00) < 0.04), uW, 32) then
        applyUiPreset("pc")
        Config.markDirty()
    end
    imgui.SameLine()
    if drawSelectButton("HP NORMAL##uip_hpn", (UiCfg.touchMode[0] and math.abs(UiCfg.uiScale[0] - 1.15) < 0.05), uW, 32) then
        applyUiPreset("hp_normal")
        Config.markDirty()
    end
    imgui.SameLine()
    if drawSelectButton("HP BESAR##uip_hpb", (UiCfg.touchMode[0] and UiCfg.uiScale[0] >= 1.25), uW, 32) then
        applyUiPreset("hp_big")
        Config.markDirty()
    end

    if imgui.Checkbox("Mode Sentuh HP (Touch Friendly)##ui_touch", UiCfg.touchMode) then
        Config.markDirty()
    end

    imgui.Text("Skala UI & Tombol")
    imgui.SetNextItemWidth(-1)
    if imgui.SliderFloat("##ui_scale", UiCfg.uiScale, 0.85, 1.60, "%.2fx") then
        Config.markDirty()
    end

    imgui.Text("Ukuran Font")
    imgui.SetNextItemWidth(-1)
    if imgui.SliderFloat("##ui_font_scale", UiCfg.fontScale, 0.85, 1.60, "%.2fx") then
        Config.markDirty()
    end

    imgui.Text("Lebar Scrollbar")
    imgui.SetNextItemWidth(-1)
    if imgui.SliderInt("##ui_sb_size", UiCfg.scrollbarSize, 10, 36, "%d px") then
        Config.markDirty()
    end

    imgui.Text("Ukuran Ikon Resize (Pojok Kanan Bawah)")
    imgui.SetNextItemWidth(-1)
    if imgui.SliderInt("##ui_rs_size", UiCfg.resizeIconSize, 18, 48, "%d px") then
        Config.markDirty()
    end

    -- Kontrol ukuran panel langsung (backup mudah & bebas jitter untuk layar sentuh Android)
    local dwUI    = (ResizeState.lastDispW > 0) and ResizeState.lastDispW or 1280
    local dhUI    = (ResizeState.lastDispH > 0) and ResizeState.lastDispH or 720
    local wPctMin = clamp(math.ceil((ResizeState.lastMinW / dwUI) * 100), 15, 95)
    local hPctMin = clamp(math.ceil((ResizeState.lastMinH / dhUI) * 100), 15, 90)
    local curWpx  = (ResizeState.lastWinW > 0) and ResizeState.lastWinW or (UiCfg.winWDp * AL_DPI_SCALE)
    local curHpx  = (ResizeState.lastWinH > 0) and ResizeState.lastWinH or (UiCfg.winHDp * AL_DPI_SCALE)

    if (not ResizeState.sliderDraggingW) and (not ResizeState.sliderDirtyW) then
        ResizeState.panelWPctBuf[0] = clamp(math.floor((curWpx / dwUI) * 100 + 0.5), wPctMin, 98)
    end
    if (not ResizeState.sliderDraggingH) and (not ResizeState.sliderDirtyH) then
        ResizeState.panelHPctBuf[0] = clamp(math.floor((curHpx / dhUI) * 100 + 0.5), hPctMin, 95)
    end

    local previewWpx = math.floor((ResizeState.panelWPctBuf[0] / 100) * dwUI + 0.5)
    imgui.Text(string.format("Lebar Panel: %d%% (~%d px)", ResizeState.panelWPctBuf[0], previewWpx))
    imgui.SetNextItemWidth(-1)
    if imgui.SliderInt("##ui_panel_wpct", ResizeState.panelWPctBuf, wPctMin, 98, "%d%%") then
        ResizeState.sliderDirtyW = true
    end
    local actW = imgui.IsItemActive()
    local endW = itemEditFinished() or (ResizeState.sliderDraggingW and (not actW))
    ResizeState.sliderDraggingW = actW
    if (endW or (not actW)) and ResizeState.sliderDirtyW then
        local nw = clamp((ResizeState.panelWPctBuf[0] / 100) * dwUI, ResizeState.lastMinW, ResizeState.lastMaxW)
        local kh = clamp(curHpx, ResizeState.lastMinH, ResizeState.lastMaxH)
        UiCfg.winWDp = nw / AL_DPI_SCALE
        ResizeState.pendingSize = { w = nw, h = kh }
        ResizeState.skipNativeSyncFrames = 2
        ResizeState.sliderDirtyW = false
        Config.markDirty()
    end

    local previewHpx = math.floor((ResizeState.panelHPctBuf[0] / 100) * dhUI + 0.5)
    imgui.Text(string.format("Tinggi Panel: %d%% (~%d px)", ResizeState.panelHPctBuf[0], previewHpx))
    imgui.SetNextItemWidth(-1)
    if imgui.SliderInt("##ui_panel_hpct", ResizeState.panelHPctBuf, hPctMin, 95, "%d%%") then
        ResizeState.sliderDirtyH = true
    end
    local actH = imgui.IsItemActive()
    local endH = itemEditFinished() or (ResizeState.sliderDraggingH and (not actH))
    ResizeState.sliderDraggingH = actH
    if (endH or (not actH)) and ResizeState.sliderDirtyH then
        local nh = clamp((ResizeState.panelHPctBuf[0] / 100) * dhUI, ResizeState.lastMinH, ResizeState.lastMaxH)
        local kw = clamp(curWpx, ResizeState.lastMinW, ResizeState.lastMaxW)
        UiCfg.winHDp = nh / AL_DPI_SCALE
        ResizeState.pendingSize = { w = kw, h = nh }
        ResizeState.skipNativeSyncFrames = 2
        ResizeState.sliderDirtyH = false
        Config.markDirty()
    end

    local stBtnW = (imgui.GetContentRegionAvail().x - sp * 3) / 4
    if imgui.Button("-5% L##ui_wm", imgui.ImVec2(stBtnW, getBtnHeight(32))) then
        local pct = clamp(math.floor((curWpx / dwUI) * 100 + 0.5) - 5, wPctMin, 98)
        local nw  = clamp((pct / 100) * dwUI, ResizeState.lastMinW, ResizeState.lastMaxW)
        UiCfg.winWDp = nw / AL_DPI_SCALE
        ResizeState.panelWPctBuf[0] = pct
        ResizeState.pendingSize = { w = nw, h = clamp(curHpx, ResizeState.lastMinH, ResizeState.lastMaxH) }
        ResizeState.skipNativeSyncFrames = 2
        Config.markDirty()
    end
    imgui.SameLine()
    if imgui.Button("+5% L##ui_wp", imgui.ImVec2(stBtnW, getBtnHeight(32))) then
        local pct = clamp(math.floor((curWpx / dwUI) * 100 + 0.5) + 5, wPctMin, 98)
        local nw  = clamp((pct / 100) * dwUI, ResizeState.lastMinW, ResizeState.lastMaxW)
        UiCfg.winWDp = nw / AL_DPI_SCALE
        ResizeState.panelWPctBuf[0] = pct
        ResizeState.pendingSize = { w = nw, h = clamp(curHpx, ResizeState.lastMinH, ResizeState.lastMaxH) }
        ResizeState.skipNativeSyncFrames = 2
        Config.markDirty()
    end
    imgui.SameLine()
    if imgui.Button("-5% T##ui_hm", imgui.ImVec2(stBtnW, getBtnHeight(32))) then
        local pct = clamp(math.floor((curHpx / dhUI) * 100 + 0.5) - 5, hPctMin, 95)
        local nh  = clamp((pct / 100) * dhUI, ResizeState.lastMinH, ResizeState.lastMaxH)
        UiCfg.winHDp = nh / AL_DPI_SCALE
        ResizeState.panelHPctBuf[0] = pct
        ResizeState.pendingSize = { w = clamp(curWpx, ResizeState.lastMinW, ResizeState.lastMaxW), h = nh }
        ResizeState.skipNativeSyncFrames = 2
        Config.markDirty()
    end
    imgui.SameLine()
    if imgui.Button("+5% T##ui_hp", imgui.ImVec2(stBtnW, getBtnHeight(32))) then
        local pct = clamp(math.floor((curHpx / dhUI) * 100 + 0.5) + 5, hPctMin, 95)
        local nh  = clamp((pct / 100) * dhUI, ResizeState.lastMinH, ResizeState.lastMaxH)
        UiCfg.winHDp = nh / AL_DPI_SCALE
        ResizeState.panelHPctBuf[0] = pct
        ResizeState.pendingSize = { w = clamp(curWpx, ResizeState.lastMinW, ResizeState.lastMaxW), h = nh }
        ResizeState.skipNativeSyncFrames = 2
        Config.markDirty()
    end

    imgui.Spacing()
    if imgui.Button("RESET UKURAN & POSISI PANEL##ui_reset_geo", imgui.ImVec2(-1, getBtnHeight(34))) then
        resetPanelGeometry()
        Config.markDirty()
    end
    imgui.TextDisabled("Tip: Tarik segitiga kanan bawah, slider % (lepas utk terapkan), atau tombol +/-5%.")
    endAutoCard("##card_uiscale", syUi)
    imgui.Spacing()

    -- ===== KONFIGURASI OTOMATIS =====
    local syCfg = beginAutoCard("##card_cfg", 120 * S)
    imgui.TextColored(imgui.ImVec4(1.0, 0.38, 0.68, 1.0), "KONFIGURASI OTOMATIS")
    imgui.Separator()
    if Config.dirty then
        imgui.TextColored(imgui.ImVec4(1.0, 0.78, 0.28, 1.0), "Auto-Save: Menyimpan perubahan...")
    elseif Config.saveOk then
        imgui.TextColored(imgui.ImVec4(0.35, 1.0, 0.55, 1.0), "Auto-Save: " .. tostring(Config.statusText))
    else
        imgui.TextColored(imgui.ImVec4(1.0, 0.40, 0.40, 1.0), "Auto-Save: " .. tostring(Config.statusText))
    end
    imgui.TextDisabled("File: " .. Config.FILE_NAME .. " | Modul: nekohub/*.lua")

    local nowClk = os.clock()
    local confirmReset = nowClk < Config.resetConfirmUntil
    if imgui.Button(
        confirmReset and "KLIK LAGI: RESET DEFAULT##hub_resetcfg" or "RESET SETTING KE DEFAULT##hub_resetcfg",
        imgui.ImVec2(-1, getBtnHeight(34))
    ) then
        if confirmReset then Config.resetDefaults() else Config.resetConfirmUntil = nowClk + 3.0 end
    end
    endAutoCard("##card_cfg", syCfg)
    imgui.Spacing()

    -- ===== UPDATE GITHUB =====
    local syUpd = beginAutoCard("##card_upd", 120 * S)
    imgui.TextColored(imgui.ImVec4(0.45, 0.90, 1.0, 1.0), "UPDATE GITHUB")
    imgui.Separator()
    imgui.TextDisabled("Hub Lokal: " .. formatVer(HUB_VERSION) .. " | Remote: " .. shortText(Updater.remoteVer, 24))
    if Updater.busy then
        imgui.TextColored(imgui.ImVec4(1.0, 0.78, 0.28, 1.0), "Status: " .. tostring(Updater.statusText))
    elseif Updater.ok then
        imgui.TextColored(imgui.ImVec4(0.35, 1.0, 0.55, 1.0), "Status: " .. tostring(Updater.statusText))
    else
        imgui.TextColored(imgui.ImVec4(1.0, 0.40, 0.40, 1.0), "Status: " .. tostring(Updater.statusText))
    end
    if imgui.Button(
        Updater.busy and "SEDANG UPDATE...##hub_upd" or "CEK & UPDATE GITHUB##hub_upd",
        imgui.ImVec2(-1, getBtnHeight(34))
    ) then
        Updater.checkAndUpdate()
    end
    endAutoCard("##card_upd", syUpd)
end

-- ============================================================
-- HOOK SAMP.EVENTS TERPUSAT
-- ============================================================
function sampev.onShowDialog(dialogId, style, title, button1, button2, text)
    if Fish then
        local ok, res = pcall(Fish.handleShowDialog, dialogId, style, title, button1, button2, text)
        if not ok then
            Fish.writeLogThrottled("err_dlg", 3, "ERROR", "onShowDialog: " .. tostring(res))
        elseif res ~= nil then
            return res
        end
    end
    if Mech then
        pcall(Mech.handleShowDialog, dialogId, style, title, button1, button2, text)
    end
    return nil
end

function sampev.onShowTextDraw(id, data)
    if data and data.text then
        pcall(AntiAfk.checkText, data.text)
    end
    if not Fish or not data or not data.text then return end
    pcall(function()
        if id == 2117 then Fish.detectLetter(data.text) else Fish.checkAltTd(id, data.text) end
    end)
end

function sampev.onTextDrawSetString(id, text)
    if text then
        pcall(AntiAfk.checkText, text)
    end
    if not Fish then return end
    pcall(function()
        if id == 2117 then Fish.detectLetter(text) else Fish.checkAltTd(id, text) end
    end)
end

function sampev.onDisplayGameText(style, time, text)
    if text then
        pcall(AntiAfk.checkText, text)
    end
end

function sampev.onTextDrawHide(id)
    if Fish and id == 2117 then pcall(Fish.resetInput) end
end

function sampev.onServerMessage(color, text)
    if text then
        pcall(AntiAfk.onServerMessage, text)
        pcall(AntiAfk.checkText, text)
    end
    if Fish then pcall(Fish.onServerMessage, color, text) end
    if Mech then pcall(Mech.onServerMessage, color, text) end
end

function sampev.onSendCommand(command)
    if Mech and Mech.enabled then
        local ok, res = pcall(Mech.onSendCommand, command)
        if ok and res == false then return false end
    end
end

function sampev.onSendChat(text)
    if Mech and Mech.enabled then
        local ok, res = pcall(Mech.onSendChat, text)
        if ok and res == false then return false end
    end
end

function sampev.onSetCheckpoint(position, radius)
    if not position then return end
    if Sweep then pcall(Sweep.handleNewCheckpoint, position.x, position.y, position.z, radius, "NORMAL", nil, nil, nil) end
    if Pilot then pcall(Pilot.handleNewCheckpoint, position.x, position.y, position.z, radius, "NORMAL", nil, nil, nil) end
end

function sampev.onDisableCheckpoint()
    if Sweep then pcall(Sweep.handleDisableCheckpoint, "NORMAL") end
    if Pilot then pcall(Pilot.handleDisableCheckpoint, "NORMAL") end
end

function sampev.onSetRaceCheckpoint(cpType, position, nextPosition, size)
    if not position then return end
    local nx, ny, nz = nil, nil, nil
    if nextPosition then nx, ny, nz = nextPosition.x, nextPosition.y, nextPosition.z end
    if Sweep then pcall(Sweep.handleNewCheckpoint, position.x, position.y, position.z, size, "RACE", nx, ny, nz) end
    if Pilot then pcall(Pilot.handleNewCheckpoint, position.x, position.y, position.z, size, "RACE", nx, ny, nz) end
end

function sampev.onDisableRaceCheckpoint()
    if Sweep then pcall(Sweep.handleDisableCheckpoint, "RACE") end
    if Pilot then pcall(Pilot.handleDisableCheckpoint, "RACE") end
end

-- ============================================================
-- UI PANEL UTAMA (FONT, SCROLLBAR, TOUCH PADDING & RESIZE ICON)
-- ============================================================
local NAV_ITEMS = {
    { page = 0, label = "HOME" },
    { page = 1, label = "FISH" },
    { page = 2, label = "SWEEP" },
    { page = 3, label = "PILOT" },
    { page = 4, label = "MECH" },
    { page = 5, label = "SET" },
}

local function snapshotStyle(style)
    return {
        ScrollbarSize     = style.ScrollbarSize,
        ScrollbarRounding = style.ScrollbarRounding,
        GrabMinSize       = style.GrabMinSize,
        GrabRounding      = style.GrabRounding,
        FramePaddingX     = style.FramePadding.x,
        FramePaddingY     = style.FramePadding.y,
        FrameRounding     = style.FrameRounding,
        ItemSpacingX      = style.ItemSpacing.x,
        ItemSpacingY      = style.ItemSpacing.y,
        ItemInnerSpacingX = style.ItemInnerSpacing.x,
        ItemInnerSpacingY = style.ItemInnerSpacing.y,
        WindowPaddingX    = style.WindowPadding.x,
        WindowPaddingY    = style.WindowPadding.y,
        WindowRounding    = style.WindowRounding,
        ChildRounding     = style.ChildRounding,
        TouchExtraX       = style.TouchExtraPadding.x,
        TouchExtraY       = style.TouchExtraPadding.y,
    }
end

local function restoreStyle(style, snap)
    style.ScrollbarSize     = snap.ScrollbarSize
    style.ScrollbarRounding = snap.ScrollbarRounding
    style.GrabMinSize       = snap.GrabMinSize
    style.GrabRounding      = snap.GrabRounding
    style.FramePadding      = imgui.ImVec2(snap.FramePaddingX, snap.FramePaddingY)
    style.FrameRounding     = snap.FrameRounding
    style.ItemSpacing       = imgui.ImVec2(snap.ItemSpacingX, snap.ItemSpacingY)
    style.ItemInnerSpacing  = imgui.ImVec2(snap.ItemInnerSpacingX, snap.ItemInnerSpacingY)
    style.WindowPadding     = imgui.ImVec2(snap.WindowPaddingX, snap.WindowPaddingY)
    style.WindowRounding    = snap.WindowRounding
    style.ChildRounding     = snap.ChildRounding
    style.TouchExtraPadding = imgui.ImVec2(snap.TouchExtraX, snap.TouchExtraY)
end

local function applyTouchScaledStyle(style, S, touch)
    local sbSize = clamp(UiCfg.scrollbarSize[0], 10, 36) * AL_DPI_SCALE
    style.ScrollbarSize     = sbSize
    style.ScrollbarRounding = math.max(6 * AL_DPI_SCALE, sbSize * 0.45)
    style.GrabMinSize       = math.max(touch and (24 * S) or (14 * S), sbSize * 0.85)
    style.GrabRounding      = 6 * AL_DPI_SCALE
    style.FramePadding      = imgui.ImVec2((touch and 11 or 7) * S, (touch and 9 or 5) * S)
    style.FrameRounding     = 6 * AL_DPI_SCALE
    style.ItemSpacing       = imgui.ImVec2((touch and 8 or 6) * S, (touch and 8 or 5) * S)
    style.ItemInnerSpacing  = imgui.ImVec2((touch and 8 or 5) * S, (touch and 6 or 4) * S)
    style.WindowPadding     = imgui.ImVec2((touch and 12 or 9) * S, (touch and 10 or 8) * S)
    style.WindowRounding    = 8 * AL_DPI_SCALE
    style.ChildRounding     = 6 * AL_DPI_SCALE
    style.TouchExtraPadding = touch and imgui.ImVec2(4 * AL_DPI_SCALE, 4 * AL_DPI_SCALE) or imgui.ImVec2(0, 0)
end

imgui.OnFrame(
    function() return show[0] end,
    function()
        local io    = imgui.GetIO()
        local style = imgui.GetStyle()
        local S     = getEffScale()
        local touch = UiCfg.touchMode[0]

        -- Sinkronkan skala dinamis ke ctx untuk modul eksternal
        ctx.dpi = S

        -- Simpan & terapkan skala font + style sentuh secara idempoten (restore di akhir frame)
        local prevFontGlobalScale = io.FontGlobalScale
        local prevStyle = snapshotStyle(style)
        io.FontGlobalScale = prevFontGlobalScale * clamp(UiCfg.fontScale[0], 0.85, 1.60)
        applyTouchScaledStyle(style, S, touch)

        -- Batas aman ukuran window sesuai layar perangkat
        -- (di-cap terhadap % layar agar DPI tinggi HP 720p tetap punya ruang resize lega)
        local dispW = (io.DisplaySize and io.DisplaySize.x and io.DisplaySize.x > 0) and io.DisplaySize.x or 1280
        local dispH = (io.DisplaySize and io.DisplaySize.y and io.DisplaySize.y > 0) and io.DisplaySize.y or 720
        local minW  = clamp(math.min(280 * AL_DPI_SCALE, dispW * 0.45), 220, dispW * 0.90)
        local minH  = clamp(math.min(260 * AL_DPI_SCALE, dispH * 0.42), 200, dispH * 0.85)
        local maxW  = math.max(minW, dispW * 0.98)
        local maxH  = math.max(minH, dispH * 0.95)

        ResizeState.lastDispW = dispW
        ResizeState.lastDispH = dispH
        ResizeState.lastMinW  = minW
        ResizeState.lastMinH  = minH
        ResizeState.lastMaxW  = maxW
        ResizeState.lastMaxH  = maxH

        local curCfgW = clamp(UiCfg.winWDp * AL_DPI_SCALE, minW, maxW)
        local curCfgH = clamp(UiCfg.winHDp * AL_DPI_SCALE, minH, maxH)

        -- Reset state transien jika panel sempat tertutup agar tidak memicu drag hantu
        local nowFrameClk = os.clock()
        if (ResizeState.lastFrameClk > 0) and ((nowFrameClk - ResizeState.lastFrameClk) > 0.25) then
            ResizeState.active             = false
            ResizeState.curDragW           = 0
            ResizeState.curDragH           = 0
            ResizeState.pendingTouchStart  = false
            ResizeState.pendingTouchFrames = 0
            ResizeState.prevMouseDown      = isLeftMouseDown(io)
            ResizeState.winExpanded        = false
            ResizeState.nativeDirty        = false
            ResizeState.sliderDraggingW    = false
            ResizeState.sliderDraggingH    = false
        end
        ResizeState.lastFrameClk = nowFrameClk

        -- Hit-test sentuh/klik pojok kanan bawah SEBELUM imgui.Begin()
        -- Penting untuk Android MonetLoader: tanpa hover sebelum tap, ImGui bisa langsung mengunci MovingWindow!
        local mouseDown   = isLeftMouseDown(io)
        local mx, my      = getMousePosXY(io)
        local justPressed = (mouseDown and (not ResizeState.prevMouseDown)) or (mouseDown and isLeftMouseClicked())
        local _, preHitInW, preHitInH, preExtraOut = getGripMetrics(touch, ResizeState.lastWinW, ResizeState.lastWinH, ResizeState.lastFooterH)

        local canStartPre = (not ResizeState.active) and ResizeState.winExpanded
            and (ResizeState.lastWinW > 0) and (ResizeState.lastWinH > 0)
            and (not ResizeState.pendingSize) and (not ResizeState.needsInitialApply)

        if canStartPre then
            local tryCheck = false
            if justPressed then
                if mx and my then
                    tryCheck = true
                else
                    -- Antisipasi MonetLoader update MousePos terlambat 1-3 frame setelah MouseDown
                    ResizeState.pendingTouchStart  = true
                    ResizeState.pendingTouchFrames = 3
                end
            elseif ResizeState.pendingTouchStart and mouseDown then
                if mx and my then
                    tryCheck = true
                    ResizeState.pendingTouchStart = false
                else
                    ResizeState.pendingTouchFrames = ResizeState.pendingTouchFrames - 1
                    if ResizeState.pendingTouchFrames <= 0 then
                        ResizeState.pendingTouchStart = false
                    end
                end
            elseif not mouseDown then
                ResizeState.pendingTouchStart = false
            end

            if tryCheck and isPointInGripRect(mx, my, ResizeState.lastWinX, ResizeState.lastWinY, ResizeState.lastWinW, ResizeState.lastWinH, preHitInW, preHitInH, preExtraOut) then
                ResizeState.active      = true
                ResizeState.startMouseX = mx
                ResizeState.startMouseY = my
                ResizeState.startWinW   = ResizeState.lastWinW
                ResizeState.startWinH   = ResizeState.lastWinH
                ResizeState.lockedPosX  = ResizeState.lastWinX
                ResizeState.lockedPosY  = ResizeState.lastWinY
                ResizeState.curDragW    = ResizeState.lastWinW
                ResizeState.curDragH    = ResizeState.lastWinH
                ResizeState.nativeDirty = false
            end
        elseif not mouseDown then
            ResizeState.pendingTouchStart = false
        end

        -- Update ukuran saat drag resize aktif SEBELUM imgui.Begin() (tidak bertabrakan dengan Move/Resize native)
        if ResizeState.active then
            if mouseDown then
                local availRight  = math.max(minW, dispW - ResizeState.lockedPosX)
                local availBottom = math.max(minH, dispH - ResizeState.lockedPosY)
                local maxWHere    = clamp(math.max(ResizeState.startWinW, availRight), minW, maxW)
                local maxHHere    = clamp(math.max(ResizeState.startWinH, availBottom), minH, maxH)
                if mx and my then
                    local nw = clamp(ResizeState.startWinW + (mx - ResizeState.startMouseX), minW, maxWHere)
                    local nh = clamp(ResizeState.startWinH + (my - ResizeState.startMouseY), minH, maxHHere)
                    ResizeState.curDragW = nw
                    ResizeState.curDragH = nh
                    UiCfg.winWDp = nw / AL_DPI_SCALE
                    UiCfg.winHDp = nh / AL_DPI_SCALE
                end
                local applyW = clamp(ResizeState.curDragW > 0 and ResizeState.curDragW or curCfgW, minW, maxWHere)
                local applyH = clamp(ResizeState.curDragH > 0 and ResizeState.curDragH or curCfgH, minH, maxHHere)
                if not ResizeState.pendingCenter then
                    imgui.SetNextWindowPos(imgui.ImVec2(ResizeState.lockedPosX, ResizeState.lockedPosY), imgui.Cond.Always)
                end
                imgui.SetNextWindowSize(imgui.ImVec2(applyW, applyH), imgui.Cond.Always)
                ResizeState.pendingSize = nil
                ResizeState.skipNativeSyncFrames = 2
            else
                if ResizeState.curDragW > 0 and ResizeState.curDragH > 0 then
                    ResizeState.pendingSize = { w = ResizeState.curDragW, h = ResizeState.curDragH }
                end
                ResizeState.active = false
                ResizeState.curDragW = 0
                ResizeState.curDragH = 0
                ResizeState.skipNativeSyncFrames = 2
                Config.markDirty()
            end
        end

        if ResizeState.pendingCenter then
            imgui.SetNextWindowPos(imgui.ImVec2(dispW * 0.5, dispH * 0.5), imgui.Cond.Always, imgui.ImVec2(0.5, 0.5))
            ResizeState.pendingCenter = false
            ResizeState.skipNativeSyncFrames = 2
        end

        if imgui.SetNextWindowSizeConstraints then
            pcall(imgui.SetNextWindowSizeConstraints, imgui.ImVec2(minW, minH), imgui.ImVec2(maxW, maxH))
        end

        if not ResizeState.active then
            if ResizeState.pendingSize then
                local pw = clamp(ResizeState.pendingSize.w, minW, maxW)
                local ph = clamp(ResizeState.pendingSize.h, minH, maxH)
                imgui.SetNextWindowSize(imgui.ImVec2(pw, ph), imgui.Cond.Always)
                ResizeState.pendingSize = nil
                ResizeState.skipNativeSyncFrames = 2
            elseif ResizeState.needsInitialApply then
                local initH = math.min(curCfgH, dispH * (IS_ANDROID and 0.82 or 0.90))
                imgui.SetNextWindowSize(imgui.ImVec2(curCfgW, initH), imgui.Cond.Always)
                imgui.SetNextWindowPos(imgui.ImVec2(dispW * 0.5, dispH * 0.5), imgui.Cond.FirstUseEver, imgui.ImVec2(0.5, 0.5))
                ResizeState.needsInitialApply = false
                ResizeState.skipNativeSyncFrames = 2
            else
                imgui.SetNextWindowSize(imgui.ImVec2(curCfgW, curCfgH), imgui.Cond.FirstUseEver)
            end
        end

        -- 19 PushStyleColor <-> PopStyleColor(19)
        imgui.PushStyleColor(imgui.Col.WindowBg, imgui.ImVec4(0.055, 0.035, 0.055, 1.0))
        imgui.PushStyleColor(imgui.Col.TitleBg, imgui.ImVec4(0.20, 0.055, 0.13, 1.0))
        imgui.PushStyleColor(imgui.Col.TitleBgActive, imgui.ImVec4(0.48, 0.08, 0.27, 1.0))
        imgui.PushStyleColor(imgui.Col.FrameBg, imgui.ImVec4(0.16, 0.075, 0.12, 1.0))
        imgui.PushStyleColor(imgui.Col.FrameBgHovered, imgui.ImVec4(0.35, 0.10, 0.22, 1.0))
        imgui.PushStyleColor(imgui.Col.FrameBgActive, imgui.ImVec4(0.50, 0.12, 0.30, 1.0))
        imgui.PushStyleColor(imgui.Col.Button, imgui.ImVec4(0.55, 0.10, 0.32, 1.0))
        imgui.PushStyleColor(imgui.Col.ButtonHovered, imgui.ImVec4(0.75, 0.18, 0.45, 1.0))
        imgui.PushStyleColor(imgui.Col.ButtonActive, imgui.ImVec4(0.90, 0.25, 0.55, 1.0))
        imgui.PushStyleColor(imgui.Col.SliderGrab, imgui.ImVec4(1.0, 0.30, 0.62, 1.0))
        imgui.PushStyleColor(imgui.Col.SliderGrabActive, imgui.ImVec4(1.0, 0.48, 0.72, 1.0))
        imgui.PushStyleColor(imgui.Col.ScrollbarBg, imgui.ImVec4(0.10, 0.04, 0.08, 0.80))
        imgui.PushStyleColor(imgui.Col.ScrollbarGrab, imgui.ImVec4(0.78, 0.20, 0.48, 0.92))
        imgui.PushStyleColor(imgui.Col.ScrollbarGrabHovered, imgui.ImVec4(0.92, 0.30, 0.58, 1.0))
        imgui.PushStyleColor(imgui.Col.ScrollbarGrabActive, imgui.ImVec4(1.0, 0.45, 0.72, 1.0))
        imgui.PushStyleColor(imgui.Col.ResizeGrip, imgui.ImVec4(1.0, 0.38, 0.68, 0.65))
        imgui.PushStyleColor(imgui.Col.ResizeGripHovered, imgui.ImVec4(1.0, 0.50, 0.78, 0.92))
        imgui.PushStyleColor(imgui.Col.ResizeGripActive, imgui.ImVec4(1.0, 0.65, 0.88, 1.0))
        imgui.PushStyleColor(imgui.Col.CheckMark, imgui.ImVec4(1.0, 0.45, 0.74, 1.0))

        local wfNoMove   = (ResizeState.active and imgui.WindowFlags and imgui.WindowFlags.NoMove) or 0
        local wfNoResize = ((ResizeState.active or touch) and imgui.WindowFlags and imgui.WindowFlags.NoResize) or 0
        local winFlags = (imgui.WindowFlags and imgui.WindowFlags.NoScrollbar or 0)
            + (imgui.WindowFlags and imgui.WindowFlags.NoScrollWithMouse or 0)
            + wfNoMove
            + wfNoResize

        local expanded = imgui.Begin("NEKOHUB BETA BY AzrielSulvi", show, winFlags)
        if expanded then

        -- Status bar ringkas
        local fOn = Fish and Fish.enabled or false
        local sOn = Sweep and Sweep.enabled or false
        local pOn = Pilot and Pilot.enabled or false
        local mOn = Mech and Mech.enabled or false
        local aOn = AntiAfk.enabled[0]
        imgui.TextColored(fOn and imgui.ImVec4(0.35, 1.0, 0.55, 1.0) or imgui.ImVec4(0.72, 0.65, 0.70, 1.0), fOn and "●F" or "○F")
        imgui.SameLine() imgui.TextDisabled("|") imgui.SameLine()
        imgui.TextColored(sOn and imgui.ImVec4(0.35, 1.0, 0.55, 1.0) or imgui.ImVec4(0.72, 0.65, 0.70, 1.0), sOn and "●S" or "○S")
        imgui.SameLine() imgui.TextDisabled("|") imgui.SameLine()
        imgui.TextColored(pOn and imgui.ImVec4(0.35, 1.0, 0.55, 1.0) or imgui.ImVec4(0.72, 0.65, 0.70, 1.0), pOn and "●P" or "○P")
        imgui.SameLine() imgui.TextDisabled("|") imgui.SameLine()
        imgui.TextColored(mOn and imgui.ImVec4(0.35, 1.0, 0.55, 1.0) or imgui.ImVec4(0.72, 0.65, 0.70, 1.0), mOn and "●M" or "○M")
        imgui.SameLine() imgui.TextDisabled("|") imgui.SameLine()
        imgui.TextColored(aOn and imgui.ImVec4(0.45, 0.90, 1.0, 1.0) or imgui.ImVec4(0.72, 0.65, 0.70, 1.0), aOn and "●AFK" or "○AFK")
        if IS_PC and PcHotkey.enabled[0] then
            imgui.SameLine()
            imgui.TextDisabled("| [" .. getHotkeyLabel() .. "]")
        end
        imgui.Separator()

        -- Navigasi: 2x3 di Mode Sentuh HP / layar sempit, 1x6 di layar lebar PC
        local spX = style.ItemSpacing.x
        local availNavW = imgui.GetContentRegionAvail().x
        local twoRowNav = touch or (availNavW < (430 * S))
        if twoRowNav then
            local cols = 3
            local navW = (availNavW - spX * (cols - 1)) / cols
            for i, item in ipairs(NAV_ITEMS) do
                if drawSelectButton(item.label .. "##hubnav" .. item.page, activePage == item.page, navW, 38) then
                    activePage = item.page
                end
                if (i % cols) ~= 0 and i < #NAV_ITEMS then
                    imgui.SameLine()
                end
            end
        else
            local navW = (availNavW - spX * (#NAV_ITEMS - 1)) / #NAV_ITEMS
            for i, item in ipairs(NAV_ITEMS) do
                if i > 1 then imgui.SameLine() end
                if drawSelectButton(item.label .. "##hubnav" .. item.page, activePage == item.page, navW, 32) then
                    activePage = item.page
                end
            end
        end
        imgui.Separator()

        -- Area konten utama scrollable (scrollbar besar sesuai Slider)
        local winSzNow = imgui.GetWindowSize()
        local gripSz = getGripMetrics(touch, winSzNow.x, winSzNow.y, 0)
        local footerTextH = (imgui.GetTextLineHeightWithSpacing() * 2) + style.ItemSpacing.y
        local footerH = math.max(footerTextH + (6 * AL_DPI_SCALE), gripSz * 0.90)
        ResizeState.lastFooterH = footerH
        local scrollH = math.max(36, imgui.GetContentRegionAvail().y - footerH - style.ItemSpacing.y)

        imgui.BeginChild("##hub_content_scroll", imgui.ImVec2(-1, scrollH), false)
        if lastActivePage ~= activePage then
            if imgui.SetScrollY then pcall(imgui.SetScrollY, 0) end
            lastActivePage = activePage
        end

        if activePage == 0 then
            drawHomeTab()
        elseif activePage == 1 then
            if Fish then Fish.drawTab() else imgui.TextColored(imgui.ImVec4(1, 0.4, 0.4, 1), tostring(modErrors.fish or "fish.lua gagal dimuat")) end
        elseif activePage == 2 then
            if Sweep then Sweep.drawTab() else imgui.TextColored(imgui.ImVec4(1, 0.4, 0.4, 1), tostring(modErrors.sweep or "sweep.lua gagal dimuat")) end
        elseif activePage == 3 then
            if Pilot then Pilot.drawTab() else imgui.TextColored(imgui.ImVec4(1, 0.4, 0.4, 1), tostring(modErrors.pilot or "pilot.lua gagal dimuat")) end
        elseif activePage == 4 then
            if Mech then Mech.drawTab() else imgui.TextColored(imgui.ImVec4(1, 0.4, 0.4, 1), tostring(modErrors.mech or "mech.lua gagal dimuat")) end
        else
            drawSettingTab()
        end
        imgui.EndChild()

        -- Footer (beri ruang aman di kanan agar tidak bertabrakan dengan ikon resize)
        imgui.Separator()
        local wrapX = imgui.GetCursorPosX() + math.max(60, imgui.GetContentRegionAvail().x - gripSz - (6 * AL_DPI_SCALE))
        if imgui.PushTextWrapPos then imgui.PushTextWrapPos(wrapX) end
        imgui.TextColored(imgui.ImVec4(1.0, 0.38, 0.68, 1.0), "NEKOHUB MODULAR BETA - BY AzrielSulvi")
        imgui.TextDisabled(formatVer(HUB_VERSION) .. " | fish + sweep + pilot + mech + setting")
        if imgui.PopTextWrapPos then imgui.PopTextWrapPos() end

        -- Ikon & area sentuh resize besar di pojok kanan bawah
        local winPos = imgui.GetWindowPos()
        local winSz  = imgui.GetWindowSize()
        local drawGripSz = getGripMetrics(touch, winSz.x, winSz.y, footerH)
        local padOff = math.max(2 * AL_DPI_SCALE, 2)
        local btnSz  = math.min(drawGripSz + padOff, winSz.x * 0.45, winSz.y * 0.35)
        imgui.SetCursorPos(imgui.ImVec2(math.max(0, winSz.x - btnSz - padOff), math.max(0, winSz.y - btnSz - padOff)))
        imgui.InvisibleButton("##nh_resize_grip", imgui.ImVec2(btnSz, btnSz))
        local gripHover  = imgui.IsItemHovered()
        local gripActive = imgui.IsItemActive()

        -- Fallback aktivasi jika input device / build ImGui mengaktifkan item di dalam Begin()
        local fallbackAct = (imgui.IsItemActivated and imgui.IsItemActivated())
            or (gripHover and isLeftMouseClicked())
        if (not ResizeState.active) and fallbackAct and mx and my then
            ResizeState.active      = true
            ResizeState.startMouseX = mx
            ResizeState.startMouseY = my
            ResizeState.startWinW   = winSz.x
            ResizeState.startWinH   = winSz.y
            ResizeState.lockedPosX  = winPos.x
            ResizeState.lockedPosY  = winPos.y
            ResizeState.curDragW    = winSz.x
            ResizeState.curDragH    = winSz.y
            ResizeState.nativeDirty = false
        end

        -- Sinkronkan ukuran jika user resize dari tepi/sudut native ImGui (di PC / mode non-touch)
        if not ResizeState.active then
            if ResizeState.skipNativeSyncFrames > 0 then
                ResizeState.skipNativeSyncFrames = ResizeState.skipNativeSyncFrames - 1
            elseif (not touch) and ResizeState.lastWinW > 0 and ResizeState.lastWinH > 0 then
                local dw = math.abs(winSz.x - ResizeState.lastWinW)
                local dh = math.abs(winSz.y - ResizeState.lastWinH)
                if dw >= 1 or dh >= 1 then
                    UiCfg.winWDp = clamp(winSz.x / AL_DPI_SCALE, 100, 2000)
                    UiCfg.winHDp = clamp(winSz.y / AL_DPI_SCALE, 80, 2000)
                    ResizeState.nativeDirty = true
                elseif ResizeState.nativeDirty and (not mouseDown) then
                    ResizeState.nativeDirty = false
                    Config.markDirty()
                end
            end
        end

        ResizeState.lastWinX    = winPos.x
        ResizeState.lastWinY    = winPos.y
        ResizeState.lastWinW    = winSz.x
        ResizeState.lastWinH    = winSz.y
        ResizeState.winExpanded = true

        local dl = imgui.GetWindowDrawList()
        if dl and imgui.ColorConvertFloat4ToU32 then
            local brX = winPos.x + winSz.x
            local brY = winPos.y + winSz.y
            local pad = clamp(math.max(2.5 * AL_DPI_SCALE, style.WindowRounding * 0.28), 2, drawGripSz * 0.14)
            local hi  = gripActive or ResizeState.active
            local bgCol = (hi and imgui.ImVec4(1.0, 0.35, 0.65, 0.42))
                or (gripHover and imgui.ImVec4(1.0, 0.35, 0.65, 0.26))
                or imgui.ImVec4(1.0, 0.30, 0.60, 0.16)
            local lnCol = (hi and imgui.ImVec4(1.0, 0.78, 0.92, 1.0))
                or (gripHover and imgui.ImVec4(1.0, 0.52, 0.80, 1.0))
                or imgui.ImVec4(1.0, 0.40, 0.70, 0.95)
            local bgU32 = imgui.ColorConvertFloat4ToU32(bgCol)
            local lnU32 = imgui.ColorConvertFloat4ToU32(lnCol)
            dl:AddTriangleFilled(
                imgui.ImVec2(brX - drawGripSz, brY - pad),
                imgui.ImVec2(brX - pad, brY - drawGripSz),
                imgui.ImVec2(brX - pad, brY - pad),
                bgU32
            )
            local thick = math.max(1.8, (touch and 2.8 or 2.0) * AL_DPI_SCALE)
            for i = 1, 3 do
                local off = drawGripSz * (i / 3.4)
                dl:AddLine(
                    imgui.ImVec2(brX - off, brY - pad),
                    imgui.ImVec2(brX - pad, brY - off),
                    lnU32,
                    thick
                )
            end
        end

        else
            ResizeState.winExpanded = false
            if ResizeState.active and (not mouseDown) then
                if ResizeState.curDragW > 0 and ResizeState.curDragH > 0 then
                    ResizeState.pendingSize = { w = ResizeState.curDragW, h = ResizeState.curDragH }
                end
                ResizeState.active = false
                ResizeState.curDragW = 0
                ResizeState.curDragH = 0
                ResizeState.skipNativeSyncFrames = 2
                Config.markDirty()
            end
        end
        ResizeState.prevMouseDown = mouseDown
        imgui.End()
        imgui.PopStyleColor(19)

        -- Restore style & font global scale agar tidak memengaruhi script ImGui lain
        restoreStyle(style, prevStyle)
        io.FontGlobalScale = prevFontGlobalScale
    end
)

-- ============================================================
-- STARTUP & MAIN LOOP
-- ============================================================
local function openHubPage(page)
    if show[0] and activePage == page then show[0] = false else activePage = page; show[0] = true end
end

local function tickPcHotkey(now)
    if type(isKeyDown) ~= "function" then return end

    if PcHotkey.capturing then
        if (now - PcHotkey.captureStartAt) < 0.20 then return end
        if PcHotkey.captureWaitRelease then
            local anyDown = isKeyDownSafe(VK_ESCAPE)
            if not anyDown then
                for _, vk in ipairs(VK_CAPTURE_LIST) do
                    if isKeyDownSafe(vk) then anyDown = true; break end
                end
            end
            if not anyDown then PcHotkey.captureWaitRelease = false end
            return
        end

        if isKeyDownSafe(VK_ESCAPE) then
            PcHotkey.capturing  = false
            PcHotkey.prevDown   = true
            PcHotkey.statusText = "Ubah hotkey dibatalkan"
            sampAddChatMessage("[NekoHub] Ubah hotkey dibatalkan.", 0xFFAA55)
            return
        end

        for _, vk in ipairs(VK_CAPTURE_LIST) do
            if isKeyDownSafe(vk) then
                PcHotkey.vk         = vk
                PcHotkey.capturing  = false
                PcHotkey.prevDown   = true
                PcHotkey.statusText = "Tersimpan: " .. getHotkeyLabel()
                Config.markDirty()
                sampAddChatMessage("[NekoHub] Hotkey panel diubah ke: " .. getHotkeyLabel(), 0x55FF88)
                return
            end
        end
        return
    end

    if not PcHotkey.enabled[0] then
        PcHotkey.prevDown = false
        return
    end

    local down      = isKeyDownSafe(PcHotkey.vk)
    local ctrlDown  = isKeyDownSafe(VK_CTRL)
    local altDown   = isKeyDownSafe(VK_ALT)
    local shiftDown = isKeyDownSafe(VK_SHIFT)
    local modsMatch = (ctrlDown == PcHotkey.ctrl[0]) and (altDown == PcHotkey.alt[0]) and (shiftDown == PcHotkey.shift[0])
    local comboDown = down and modsMatch

    if comboDown and not PcHotkey.prevDown then
        if not isInputBlockedForHotkey() then
            show[0] = not show[0]
        end
    end
    PcHotkey.prevDown = comboDown
end

pcall(function()
    math.randomseed((os.time() % 1000000000) + math.floor((os.clock() % 1) * 100000))
    math.random(); math.random()
end)

pcall(Config.load)

if Fish then
    Fish.writeLog("INFO", "=== NEKOHUB MODULAR " .. formatVer(HUB_VERSION) .. " LOADED ===")
end

local okEvt, errEvt = pcall(addEventHandler, "onSendPacket", function(id, bs)
    if id == 207 and Fish then
        local okCap, errCap = pcall(Fish.captureSyncPacket, bs)
        if not okCap then Fish.writeLogThrottled("cap_err", 5, "ERROR", "captureSyncPacket: " .. tostring(errCap)) end
    end
end)
if not okEvt and Fish then
    Fish.writeLog("ERROR", "addEventHandler onSendPacket gagal: " .. tostring(errEvt))
end

local registeredCmds, cmdListForMsg = {}, {}
local function regCmd(cmd, fn, showInMsg)
    if not cmd or cmd == "" then return end
    local key = cmd:lower()
    if registeredCmds[key] then return end
    registeredCmds[key] = true
    sampRegisterChatCommand(cmd, fn)
    if showInMsg then table.insert(cmdListForMsg, "/" .. cmd) end
end

regCmd(HUB_MAIN_CMD, function() show[0] = not show[0] end, true)
regCmd(HUB_ALT_CMD, function() show[0] = not show[0] end, HUB_MAIN_CMD == nil)
regCmd(HUB_FISH_CMD, function() openHubPage(1) end, true)
regCmd(HUB_SWEEP_CMD, function() openHubPage(2) end, true)
regCmd(HUB_PILOT_CMD, function() openHubPage(3) end, true)
regCmd(HUB_MECH_CMD, function() openHubPage(4) end, true)

local cmdMsg = (#cmdListForMsg > 0) and table.concat(cmdListForMsg, " | ") or "/hub"
local hkMsg = (IS_PC and PcHotkey.enabled[0]) and (" | Hotkey: " .. getHotkeyLabel()) or ""
sampAddChatMessage("[NekoHub " .. formatVer(HUB_VERSION) .. " Modular] Loaded! CMD: " .. cmdMsg .. hkMsg, 0xFF61AD)

pcall(addEventHandler, "onScriptTerminate", function(script)
    if (not thisScript) or script == thisScript() then
        if Sweep then pcall(Sweep.releaseDriveKeys) end
        if Pilot then pcall(Pilot.releaseDriveKeys) end
        if Mech then pcall(Mech.flush) end
        pcall(Config.flush)
    end
end)

while true do
    wait(10)
    local now = os.clock()

    pcall(tickPcHotkey, now)

    if Fish then
        Fish.mainTicks = Fish.mainTicks + 1
        Fish.lastMainTime = os.time()
        local okF, errF = pcall(Fish.tick)
        if not okF then
            Fish.mainErrCount = Fish.mainErrCount + 1
            Fish.lastMainErr = tostring(errF)
            Fish.lastSendStatus = "MAIN_ERR"
            Fish.writeLogThrottled("main_err", 2, "ERROR", "FISH_LOOP_ERR: " .. Fish.lastMainErr)
        end
    end

    if Sweep and (now - Sweep.lastTickAt) >= 0.02 then
        Sweep.lastTickAt = now
        local okS, errS = pcall(Sweep.tick)
        if not okS then
            Sweep.errCount = Sweep.errCount + 1
            Sweep.lastErr = tostring(errS)
            Sweep.lastAiLog = "ERR: " .. shortText(Sweep.lastErr, 28)
        end
    end

    if Pilot and (now - Pilot.lastTickAt) >= 0.02 then
        Pilot.lastTickAt = now
        local okP, errP = pcall(Pilot.tick)
        if not okP then
            Pilot.errCount = Pilot.errCount + 1
            Pilot.lastErr = tostring(errP)
            Pilot.lastLog = "ERR: " .. shortText(Pilot.lastErr, 28)
        end
    end

    if Mech then
        pcall(Mech.tick)
    end

    pcall(AntiAfk.tick, now)
    pcall(Config.tick)
end
