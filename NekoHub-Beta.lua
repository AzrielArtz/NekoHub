script_name("NekoHub")
script_author("AzrielSulvi")
script_version("1.2-beta2")

-- ============================================================
-- KUSTOMISASI COMMAND (EDIT DI SINI - SEMUA COMMAND TERPUSAT)
-- ============================================================
local CUSTOM_COMMANDS = {
    -- Command chat untuk membuka / menutup panel Hub
    HUB_MAIN   = "hub",     -- Buka / tutup NekoHub
    HUB_ALT    = "lphub",   -- Alias alternatif ("" = nonaktif)
    HUB_FISH   = "afish",   -- Langsung buka tab Auto Fish ("" = nonaktif)
    HUB_SWEEP  = "asweep",  -- Langsung buka tab Auto Sweeper ("" = nonaktif)
    HUB_PILOT  = "apilot",  -- Langsung buka tab Auto Pilot Drive ("" = nonaktif)

    -- Command server yang dikirim otomatis oleh bot
    FISH_START = "/fish",   -- Perintah mulai memancing
    FISH_LIST  = "/fishes", -- Default perintah buka daftar ikan
}

-- Tetap pakai nama config lama agar settingan stable & beta tidak hilang
local CONFIG_FILE_NAME = "lunar_pride_hub.cfg"

local imgui = require "mimgui"
local sampev = require "samp.events"
local ffi = require "ffi"

-- ============================================================
-- STATE & UTILITAS BERSAMA HUB
-- ============================================================
local AL_DPI_SCALE = tonumber(MONET_DPI_SCALE) or 1.0
if AL_DPI_SCALE <= 0 then AL_DPI_SCALE = 1.0 end

local show = imgui.new.bool(false)
local activePage = 0 -- 0 = Home, 1 = Auto Fish, 2 = Auto Sweeper, 3 = Auto Pilot

local function stripColors(s)
    return tostring(s or ""):gsub("{%x%x%x%x%x%x}", "")
end

local function trim(s)
    return tostring(s or ""):match("^%s*(.-)%s*$")
end

local function clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

local function normalizeChatCmd(cmd)
    local s = trim(cmd):gsub("[%r%n]", ""):gsub("^/+", "")
    s = s:match("^(%S+)") or ""
    if s == "" then return nil end
    return s
end

local function normalizeServerCmd(cmd, fallback)
    local s = trim(cmd):gsub("[%r%n]", "")
    if s == "" then
        s = trim(fallback or "")
    end
    if s == "" then return "" end
    if s:sub(1, 1) ~= "/" then
        s = "/" .. s
    end
    return s
end

local HUB_MAIN_CMD   = normalizeChatCmd(CUSTOM_COMMANDS.HUB_MAIN)
local HUB_ALT_CMD    = normalizeChatCmd(CUSTOM_COMMANDS.HUB_ALT)
local HUB_FISH_CMD   = normalizeChatCmd(CUSTOM_COMMANDS.HUB_FISH)
local HUB_SWEEP_CMD  = normalizeChatCmd(CUSTOM_COMMANDS.HUB_SWEEP)
local HUB_PILOT_CMD  = normalizeChatCmd(CUSTOM_COMMANDS.HUB_PILOT)
local FISH_START_CMD = normalizeServerCmd(CUSTOM_COMMANDS.FISH_START, "/fish")
local FISH_LIST_CMD  = normalizeServerCmd(CUSTOM_COMMANDS.FISH_LIST, "/fishes")

if not HUB_MAIN_CMD and not HUB_ALT_CMD and not HUB_FISH_CMD and not HUB_SWEEP_CMD and not HUB_PILOT_CMD then
    HUB_MAIN_CMD = "hub"
end

local function resolveWorkFilePath(fileName)
    local dir = ""
    if getWorkingDirectory then
        local ok, d = pcall(getWorkingDirectory)
        if ok and type(d) == "string" and d ~= "" then
            dir = d
        end
    end
    if dir ~= "" then
        if dir:sub(-1) ~= "/" and dir:sub(-1) ~= "\\" then
            dir = dir .. "/"
        end
        return dir .. fileName
    end
    return fileName
end

local function itemEditFinished()
    if imgui.IsItemDeactivatedAfterEdit then
        local ok, done = pcall(imgui.IsItemDeactivatedAfterEdit)
        return ok and done
    end
    return false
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

    local clicked = imgui.Button(label, imgui.ImVec2(width, (height or 28) * AL_DPI_SCALE))
    imgui.PopStyleColor(3)
    return clicked
end

-- Forward declaration agar Sweep & Pilot bisa saling matikan saat aktif
local Pilot

-- ============================================================
-- MODUL 1: AUTO FISH (v1.4)
-- ============================================================
local Fish = {
    DEFAULT_FISH_CMD = FISH_LIST_CMD,
    CLICK_DELAY_MIN_MS = 1000,
    CLICK_DELAY_MAX_MS = 2000,
    LOG_FILE_NAME = "autofish_debug.log",
    LOG_MAX_BYTES = 200 * 1024,

    enabled = false,
    activeTab = 1,

    currentLetter = nil,
    nextInputTime = 0,
    lastClickDelayMs = 0,

    fishScheduled = false,
    fishTime = 0,
    startHandled = false,
    lastDialogHandledTime = 0,
    pendingDialog = nil,
    pendingChatCmd = nil,
    pendingChatTime = 0,

    lastSyncBytes = nil,
    sendingFakeSync = false,

    keyReleasePending = false,
    keyReleaseTime = 0,
    keyReleaseLetter = nil,

    sentCount = 0,
    lastTdText = "-",
    altTdInfo = "-",
    lastSendStatus = "-",
    lastShortLog = "Belum ada log",
    logWriteCount = 0,
    logWriteOk = true,
    logThrottle = {},
    activeLogPath = nil,

    mainTicks = 0,
    lastMainTime = os.time(),
    mainErrCount = 0,
    lastMainErr = "-",
    enabledAtSec = 0,
    lastSentAtSec = 0,
    lastSentChangeSec = 0,
    letterEnteredAtSec = 0,
    noSentDumpCount = 0,
    stoppedDumpCount = 0,
    lastLoggedLetter = nil,
    lastLoggedTdRaw = nil,
    lastLoggedAlt = nil,
    syncFirstCaptured = false,
    pkt207Count = 0,
    lastPkt207Len = 0,
    releaseEnteredAtSec = 0,

    fishCmdBuf = ffi.new("char[32]"),
    autoRelease = imgui.new.bool(false),
    minWeight = ffi.new("int[1]", 10),
    releaseDelay = ffi.new("int[1]", 1200),

    fishList = {},
    fishSummary = "Belum dimuat",
    releaseStatus = "Idle",
    releaseState = "IDLE",
    releaseMode = nil,
    releaseQueue = {},
    targetMaxWeight = 10,
    releasedCount = 0,
    resumeFishingAfterRelease = false,
    releaseStateTimer = 0,
    nextReleaseAt = 0,

    keys = {
        F = {value = 16, offset = 4, size = 2},
        H = {value = 192, offset = 36, size = 1},
        Y = {value = 64, offset = 36, size = 1}
    }
}
ffi.fill(Fish.fishCmdBuf, ffi.sizeof(Fish.fishCmdBuf), 0)
ffi.copy(Fish.fishCmdBuf, Fish.DEFAULT_FISH_CMD:sub(1, ffi.sizeof(Fish.fishCmdBuf) - 1), math.min(#Fish.DEFAULT_FISH_CMD, ffi.sizeof(Fish.fishCmdBuf) - 1))

local Config = {
    FILE_NAME = CONFIG_FILE_NAME,
    SAVE_DEBOUNCE_SEC = 0.25,
    CHECK_INTERVAL_SEC = 0.25,

    activePath = nil,
    lastSavedBody = "",
    lastValidFishCmd = Fish.DEFAULT_FISH_CMD,
    dirty = false,
    dirtyAt = 0,
    lastCheckAt = 0,
    saveCount = 0,
    saveOk = true,
    statusText = "Belum dimuat",
    resetConfirmUntil = 0,
}

function Fish.resolveLogPath()
    if Fish.activeLogPath then return Fish.activeLogPath end
    Fish.activeLogPath = resolveWorkFilePath(Fish.LOG_FILE_NAME)
    return Fish.activeLogPath
end

function Fish.shortText(s, maxLen)
    s = tostring(s or ""):gsub("[%r%n]", " ")
    if #s > maxLen then
        return s:sub(1, maxLen - 3) .. "..."
    end
    return s
end

function Fish.rotateLogIfNeeded(path)
    local ok, f = pcall(io.open, path, "r")
    if not ok or not f then return end
    local okS, sz = pcall(function() return f:seek("end") end)
    pcall(function() f:close() end)
    if okS and type(sz) == "number" and sz > Fish.LOG_MAX_BYTES then
        local oldPath = path .. ".old"
        pcall(os.remove, oldPath)
        pcall(os.rename, path, oldPath)
    end
end

function Fish.writeLog(level, msg)
    local cleanMsg = tostring(msg or ""):gsub("[%r%n]", " ")
    Fish.lastShortLog = Fish.shortText("[" .. tostring(level) .. "] " .. cleanMsg, 44)

    if not io or not io.open then
        Fish.logWriteOk = false
        Fish.lastShortLog = "io.open tidak tersedia"
        return false
    end

    local path = Fish.resolveLogPath()
    Fish.rotateLogIfNeeded(path)

    local okDate, ts = pcall(os.date, "%Y-%m-%d %H:%M:%S")
    if not okDate or not ts then ts = "no-date" end
    local line = string.format("[%s | %.2fs] [%s] %s\n", ts, os.clock(), tostring(level), cleanMsg)

    local okOpen, f = pcall(io.open, path, "a")
    if not okOpen or not f then
        if path ~= Fish.LOG_FILE_NAME then
            okOpen, f = pcall(io.open, Fish.LOG_FILE_NAME, "a")
            if okOpen and f then
                Fish.activeLogPath = Fish.LOG_FILE_NAME
            end
        end
    end

    if not okOpen or not f then
        Fish.logWriteOk = false
        Fish.lastShortLog = "Gagal tulis file log"
        return false
    end

    local okW = pcall(function()
        f:write(line)
        f:flush()
        f:close()
    end)

    if okW then
        Fish.logWriteOk = true
        Fish.logWriteCount = Fish.logWriteCount + 1
        return true
    else
        Fish.logWriteOk = false
        Fish.lastShortLog = "Error flush log"
        return false
    end
end

function Fish.writeLogThrottled(key, intervalSec, level, msg)
    local nowSec = os.time()
    local prev = Fish.logThrottle[key] or 0
    if (nowSec - prev) >= intervalSec then
        Fish.logThrottle[key] = nowSec
        return Fish.writeLog(level, msg)
    end
    return false
end

function Fish.clearDebugLog()
    if not io or not io.open then
        Fish.logWriteOk = false
        Fish.lastShortLog = "io.open tidak tersedia"
        return false
    end
    local path = Fish.resolveLogPath()
    local okOpen, f = pcall(io.open, path, "w")
    if okOpen and f then
        local okDate, ts = pcall(os.date, "%Y-%m-%d %H:%M:%S")
        if not okDate or not ts then ts = "no-date" end
        pcall(function()
            f:write("=== LOG DIBERSIHKAN (" .. ts .. ") ===\n")
            f:flush()
            f:close()
        end)
        Fish.logWriteCount = 0
        Fish.logThrottle = {}
        Fish.logWriteOk = true
        Fish.lastShortLog = "Log dibersihkan"
        return true
    end
    Fish.logWriteOk = false
    Fish.lastShortLog = "Gagal reset file log"
    return false
end

function Fish.dumpSnapshot(tag)
    local onFootStr = "ERR"
    if isCharOnFoot then
        local okF, v = pcall(isCharOnFoot, PLAYER_PED)
        if okF then onFootStr = tostring(v) end
    end

    local sampStr = "ERR"
    if isSampAvailable then
        local okS, v = pcall(isSampAvailable)
        if okS then sampStr = tostring(v) end
    end

    local pendDlgStr = Fish.pendingDialog and (tostring(Fish.pendingDialog.id) .. ":" .. tostring(Fish.pendingDialog.btn)) or "nil"
    local pendCmdStr = Fish.pendingChatCmd or "nil"

    local msg = string.format(
        "SNAPSHOT[%s] en=%s relState=%s mode=%s q=%d fishSched=%s | onFoot=%s samp=%s sync=%s pkt207=%d lastLen=%d | cur=%s td2117='%s' alt='%s' | sent=%d sendSt=%s keyRel=%s startH=%s | pendDlg=%s pendCmd=%s | ticks=%d mainErr=%d lastErr='%s'",
        tostring(tag),
        tostring(Fish.enabled),
        tostring(Fish.releaseState),
        tostring(Fish.releaseMode or "nil"),
        #Fish.releaseQueue,
        tostring(Fish.fishScheduled),
        onFootStr,
        sampStr,
        Fish.lastSyncBytes and "OK" or "NO",
        Fish.pkt207Count,
        Fish.lastPkt207Len,
        tostring(Fish.currentLetter or "-"),
        Fish.shortText(Fish.lastTdText, 30),
        Fish.shortText(Fish.altTdInfo, 25),
        Fish.sentCount,
        tostring(Fish.lastSendStatus),
        tostring(Fish.keyReleasePending),
        tostring(Fish.startHandled),
        pendDlgStr,
        Fish.shortText(pendCmdStr, 20),
        Fish.mainTicks,
        Fish.mainErrCount,
        Fish.shortText(Fish.lastMainErr, 60)
    )
    Fish.writeLog("DIAG", msg)
end

function Fish.getFishCmd()
    local cmd = trim(ffi.string(Fish.fishCmdBuf))
    if cmd == "" then
        return Fish.DEFAULT_FISH_CMD
    end
    if cmd:sub(1, 1) ~= "/" then
        cmd = "/" .. cmd
    end
    return cmd
end

function Fish.queueDialogResponse(id, btn, listitem, input, delaySec)
    Fish.pendingDialog = {
        id = id,
        btn = btn,
        listitem = listitem,
        input = input or "",
        time = os.clock() + (delaySec or 0.10)
    }
end

function Fish.queueChatCmd(cmd, delaySec)
    Fish.pendingChatCmd = cmd
    Fish.pendingChatTime = os.clock() + (delaySec or 0)
end

function Fish.resetInput()
    Fish.currentLetter = nil
    Fish.nextInputTime = 0
    Fish.letterEnteredAtSec = 0
    if Fish.keyReleasePending then
        Fish.keyReleaseTime = 0
    end
end

function Fish.toggle()
    Fish.enabled = not Fish.enabled

    Fish.resetInput()
    Fish.fishScheduled = false
    Fish.startHandled = false
    if Fish.pendingDialog and Fish.pendingDialog.id == 905 then
        Fish.pendingDialog = nil
    end

    if Fish.enabled then
        Fish.sentCount = 0
        Fish.lastClickDelayMs = 0
        Fish.lastTdText = "-"
        Fish.altTdInfo = "-"
        Fish.lastSendStatus = "-"
        Fish.lastLoggedLetter = nil
        Fish.lastLoggedTdRaw = nil
        Fish.lastLoggedAlt = nil
        Fish.lastDialogHandledTime = 0
        Fish.enabledAtSec = os.time()
        Fish.lastSentAtSec = 0
        Fish.lastSentChangeSec = Fish.enabledAtSec
        Fish.letterEnteredAtSec = 0
        Fish.noSentDumpCount = 0
        Fish.stoppedDumpCount = 0
        Fish.fishScheduled = true
        Fish.fishTime = os.clock()
        Fish.writeLog("INFO", "=== FISH TURN ON ===")
        Fish.dumpSnapshot("TURN_ON")
    else
        Fish.resumeFishingAfterRelease = false
        Fish.writeLog("INFO", "=== FISH TURN OFF (sent=" .. tostring(Fish.sentCount) .. ") ===")
    end
end

function Fish.turnOff()
    if Fish.enabled then
        Fish.toggle()
    end
    if Fish.releaseState ~= "IDLE" then
        Fish.finishReleaseSequence("Dihentikan (Matikan Semua)", false)
    end
end

function Fish.startFishing()
    if not Fish.enabled then return end

    Fish.resetInput()
    Fish.fishScheduled = false
    Fish.startHandled = false
    if Fish.pendingDialog and Fish.pendingDialog.id == 905 then
        Fish.pendingDialog = nil
    end
    Fish.altTdInfo = "-"

    Fish.writeLogThrottled("send_fish", 1, "INFO", "Kirim " .. FISH_START_CMD .. " (auto)")
    sampSendChat(FISH_START_CMD)
end

function Fish.finishReleaseSequence(msg, keepResume)
    local shouldResume = Fish.resumeFishingAfterRelease and Fish.enabled
    if keepResume == false then
        shouldResume = false
    end

    Fish.releaseState = "IDLE"
    Fish.releaseEnteredAtSec = 0
    Fish.releaseMode = nil
    Fish.releaseQueue = {}
    Fish.releaseStateTimer = 0
    Fish.resumeFishingAfterRelease = false
    Fish.releaseStatus = msg or "Selesai"
    Fish.writeLog("INFO", "RELEASE_END: " .. tostring(Fish.releaseStatus))

    if shouldResume then
        Fish.fishScheduled = true
        Fish.fishTime = os.clock() + 0.6
    end
end

function Fish.startRefreshFishList()
    if Fish.releaseState ~= "IDLE" then
        Fish.releaseStatus = "Sedang sibuk, tunggu selesai..."
        return
    end
    Fish.resetInput()
    Fish.releasedCount = 0
    Fish.releaseState = "WAIT_LIST_REFRESH"
    Fish.releaseEnteredAtSec = os.time()
    Fish.releaseMode = nil
    Fish.writeLog("INFO", "RELEASE_START: refresh list cmd=" .. Fish.getFishCmd())
    Fish.resumeFishingAfterRelease = false
    Fish.releaseStateTimer = os.clock() + 3.0
    Fish.releaseStatus = "Membuka daftar ikan..."
    Fish.queueChatCmd(Fish.getFishCmd(), 0.05)
end

function Fish.startQueueRelease()
    if Fish.releaseState ~= "IDLE" then
        Fish.releaseStatus = "Proses release masih jalan!"
        return
    end

    local q = {}
    for i = 1, #Fish.fishList do
        local f = Fish.fishList[i]
        if f.selected then
            table.insert(q, {
                name = f.name,
                size = f.size,
                weight = f.weight
            })
            f.selected = false
        end
    end

    if #q == 0 then
        Fish.releaseStatus = "Pilih minimal 1 ikan dulu!"
        return
    end

    Fish.resetInput()
    Fish.fishScheduled = false
    Fish.releaseQueue = q
    Fish.releasedCount = 0
    Fish.releaseMode = "QUEUE"
    Fish.resumeFishingAfterRelease = Fish.enabled
    Fish.releaseState = "WAIT_LIST_FOR_RELEASE"
    Fish.releaseEnteredAtSec = os.time()
    Fish.writeLog("INFO", "RELEASE_START: queue count=" .. tostring(#q))
    Fish.releaseStateTimer = os.clock() + 3.5
    Fish.nextReleaseAt = os.clock()
    Fish.releaseStatus = "Memulai release (" .. tostring(#q) .. " ikan)..."
    Fish.queueChatCmd(Fish.getFishCmd(), 0.05)
end

function Fish.startBelowWeightRelease(fromAutoFish)
    local mw = clamp(tonumber(Fish.minWeight[0]) or 10, 1, 200)
    Fish.minWeight[0] = mw

    if Fish.releaseState ~= "IDLE" and not fromAutoFish then
        Fish.releaseStatus = "Proses release masih jalan!"
        return
    end

    Fish.resetInput()
    Fish.fishScheduled = false
    Fish.releaseQueue = {}
    Fish.releasedCount = 0
    Fish.targetMaxWeight = mw
    Fish.releaseMode = "BELOW_WEIGHT"
    Fish.resumeFishingAfterRelease = fromAutoFish or Fish.enabled
    Fish.nextReleaseAt = os.clock()

    Fish.releaseEnteredAtSec = os.time()
    Fish.writeLog("INFO", "RELEASE_START: below<" .. tostring(mw) .. "kg fromAuto=" .. tostring(fromAutoFish))
    if fromAutoFish then
        Fish.releaseState = "WAIT_LIST_DELAY"
        Fish.releaseStateTimer = os.clock() + 1.0
        Fish.releaseStatus = "Cek ikan < " .. tostring(mw) .. "kg..."
    else
        Fish.releaseState = "WAIT_LIST_FOR_RELEASE"
        Fish.releaseStateTimer = os.clock() + 3.5
        Fish.releaseStatus = "Buang ikan < " .. tostring(mw) .. "kg..."
        Fish.queueChatCmd(Fish.getFishCmd(), 0.05)
    end
end

function Fish.countSelectedFish()
    local c = 0
    for i = 1, #Fish.fishList do
        if Fish.fishList[i].selected then
            c = c + 1
        end
    end
    return c
end

function Fish.isFishListDialog(style, title, text)
    if style ~= 2 and style ~= 4 and style ~= 5 then return false end
    local t = trim(stripColors(title)):lower()
    if t:find("fish menu", 1, true) then return false end
    if t:find("loaded", 1, true) and t:find("fish", 1, true) then
        return true
    end
    local body = stripColors(text):lower()
    if body:find("fish name", 1, true) and body:find("weight", 1, true) then
        return true
    end
    return false
end

function Fish.isFishMenuDialog(style, title)
    if style ~= 2 and style ~= 4 then return false end
    local t = trim(stripColors(title)):lower()
    return t:find("fish menu", 1, true) ~= nil
end

function Fish.isReleaseConfirmDialog(style, title, text)
    if style ~= 0 then return false end
    local combined = (stripColors(title) .. " " .. stripColors(text)):lower()
    local words = {"release", "buang", "yakin", "confirm", "lepaskan"}
    for _, w in ipairs(words) do
        if combined:find(w, 1, true) then
            return true
        end
    end
    return false
end

function Fish.parseFishListDialog(style, title, text)
    local cleanTitle = trim(stripColors(title))
    local summary = cleanTitle:match("Loaded%s+(.-)$") or cleanTitle

    local items = {}
    local lines = {}
    local normalized = stripColors(text):gsub("\r\n", "\n"):gsub("\r", "\n")
    for line in normalized:gmatch("([^\n]+)") do
        local t = trim(line)
        if t ~= "" then
            table.insert(lines, t)
        end
    end

    if #lines == 0 then
        return items, summary
    end

    local startIdx = 1
    local firstLower = lines[1]:lower()
    if style == 5 or (firstLower:find("fish name", 1, true) and firstLower:find("weight", 1, true)) then
        startIdx = 2
    end

    local itemIndex = 0
    for i = startIdx, #lines do
        local cols = {}
        for col in lines[i]:gmatch("([^\t]+)") do
            local c = trim(col)
            if c ~= "" then
                table.insert(cols, c)
            end
        end

        local name = cols[1] or lines[i]
        local size = cols[2] or "-"
        local weightStr = cols[3] or cols[2] or ""
        local weight = tonumber(weightStr:match("(%d+%.?%d*)")) or 0

        if name ~= "" then
            table.insert(items, {
                idx = itemIndex,
                name = name,
                size = size,
                weight = weight,
                selected = false
            })
            itemIndex = itemIndex + 1
        end
    end

    return items, summary
end

function Fish.findReleaseMenuItem(text)
    local normalized = stripColors(text):gsub("\r\n", "\n"):gsub("\r", "\n")
    local idx = 0
    for line in normalized:gmatch("([^\n]+)") do
        local t = trim(line)
        if t ~= "" then
            if t:lower():find("release", 1, true) then
                return idx
            end
            idx = idx + 1
        end
    end
    return nil
end

function Fish.detectLetter(text)
    local raw = tostring(text or ""):gsub("[%r%n]", " ")
    local clean = stripColors(raw):gsub("~[^~]-~", "")
    clean = clean:upper():match("^%s*(.-)%s*$")

    if not Fish.enabled or Fish.releaseState ~= "IDLE" then
        if Fish.keys[clean] and Fish.enabled and Fish.releaseState ~= "IDLE" then
            Fish.writeLogThrottled("td_skip_rel", 3, "WARN", "TD_2117 '" .. clean .. "' diabaikan krn relState=" .. tostring(Fish.releaseState))
        end
        return
    end

    Fish.lastTdText = raw
    if raw ~= Fish.lastLoggedTdRaw then
        Fish.lastLoggedTdRaw = raw
        Fish.writeLogThrottled("td_raw", 1, "INFO", "TD_2117 raw='" .. Fish.shortText(raw, 30) .. "' clean='" .. tostring(clean) .. "' match=" .. tostring(Fish.keys[clean] ~= nil))
    end

    if not Fish.keys[clean] then
        Fish.resetInput()
        return
    end

    if Fish.currentLetter ~= clean then
        Fish.currentLetter = clean
        Fish.nextInputTime = os.clock()
        Fish.letterEnteredAtSec = os.time()
        if clean ~= Fish.lastLoggedLetter then
            Fish.lastLoggedLetter = clean
            Fish.writeLog("INFO", "LETTER_SET: " .. clean)
        end
    end
end

function Fish.captureSyncPacket(bs)
    if not bs or Fish.sendingFakeSync then return end
    local used = raknetBitStreamGetNumberOfBytesUsed(bs)
    Fish.pkt207Count = Fish.pkt207Count + 1
    Fish.lastPkt207Len = tonumber(used) or -1
    if used ~= 69 then
        Fish.writeLogThrottled("pkt207_len", 10, "WARN", "PKT_207_LEN=" .. tostring(used) .. " (bukan 69 byte)")
        return
    end

    local origOffset = raknetBitStreamGetReadOffset(bs)
    raknetBitStreamSetReadOffset(bs, 8)

    local bytes = {}
    for i = 1, 68 do
        bytes[i] = raknetBitStreamReadInt8(bs) % 256
    end

    raknetBitStreamSetReadOffset(bs, origOffset)
    local kCur = bytes[5] + bytes[6] * 256
    if math.floor(kCur / 16) % 2 == 1 then
        kCur = kCur - 16
    end
    bytes[5] = kCur % 256
    bytes[6] = math.floor(kCur / 256)
    bytes[37] = bytes[37] % 64
    Fish.lastSyncBytes = bytes
    if not Fish.syncFirstCaptured then
        Fish.syncFirstCaptured = true
        Fish.writeLog("INFO", "SYNC_OK: paket 207 (69B) pertama tertangkap")
    end
end

function Fish.sendKey(letter, releaseOnly)
    local key = Fish.keys[letter]
    if not key then
        Fish.lastSendStatus = "BAD_KEY"
        Fish.writeLogThrottled("sk_badkey", 3, "WARN", "SEND_BLOCKED: huruf tidak dikenal=" .. tostring(letter))
        return
    end

    if not isCharOnFoot(PLAYER_PED) then
        Fish.lastSendStatus = "NOT_ON_FOOT"
        Fish.writeLogThrottled("sk_notfoot", 3, "WARN", "SEND_BLOCKED: isCharOnFoot=false (huruf=" .. tostring(letter) .. ")")
        return
    end

    if not Fish.lastSyncBytes then
        Fish.lastSendStatus = "NO_SYNC_207"
        Fish.writeLogThrottled("sk_nosync", 3, "WARN", "SEND_BLOCKED: lastSyncBytes nil (pkt207=" .. tostring(Fish.pkt207Count) .. ", lastLen=" .. tostring(Fish.lastPkt207Len) .. ")")
        return
    end

    local copy = {}
    for i = 1, 68 do
        copy[i] = Fish.lastSyncBytes[i]
    end

    local kCur = copy[5] + copy[6] * 256
    if math.floor(kCur / 16) % 2 == 1 then
        kCur = kCur - 16
    end
    copy[5] = kCur % 256
    copy[6] = math.floor(kCur / 256)
    copy[37] = copy[37] % 64

    if not releaseOnly then
        local idx = key.offset + 1
        if key.size == 2 then
            local cur = copy[idx] + copy[idx + 1] * 256
            if math.floor(cur / key.value) % 2 == 0 then
                cur = cur + key.value
            end
            copy[idx] = cur % 256
            copy[idx + 1] = math.floor(cur / 256)
        else
            copy[idx] = (copy[idx] % 64) + key.value
        end
    end

    if not raknetNewBitStream or not raknetSendBitStream or not raknetDeleteBitStream then
        Fish.lastSendStatus = "NO_RAKNET_API"
        Fish.writeLogThrottled("sk_noapi", 5, "ERROR", "SEND_BLOCKED: fungsi raknetBitStream tidak tersedia")
        return
    end

    local bs = raknetNewBitStream()
    if not bs or bs == 0 then
        Fish.lastSendStatus = "BS_FAIL"
        Fish.writeLogThrottled("sk_bsfail", 3, "ERROR", "SEND_BLOCKED: raknetNewBitStream gagal (bs=" .. tostring(bs) .. ")")
        return
    end

    raknetBitStreamWriteInt8(bs, 207)
    for i = 1, 68 do
        raknetBitStreamWriteInt8(bs, copy[i])
    end

    Fish.sendingFakeSync = true
    local ok, err = pcall(raknetSendBitStream, bs)
    Fish.sendingFakeSync = false

    pcall(raknetDeleteBitStream, bs)

    if not ok then
        Fish.lastSendStatus = "SEND_ERR"
        Fish.writeLogThrottled("sk_senderr", 3, "ERROR", "raknetSendBitStream gagal: " .. tostring(err))
        return
    end

    Fish.lastSendStatus = "OK"
    if not releaseOnly then
        Fish.sentCount = Fish.sentCount + 1
        Fish.lastSentAtSec = os.time()
        Fish.lastSentChangeSec = Fish.lastSentAtSec
        Fish.stoppedDumpCount = 0
        if Fish.sentCount <= 3 or (Fish.sentCount % 25) == 0 then
            Fish.writeLog("INFO", "SEND_OK #" .. tostring(Fish.sentCount) .. " huruf=" .. tostring(letter))
        end
    end
end

function Fish.handleShowDialog(dialogId, style, title, button1, button2, text)
    if not dialogId or dialogId < 0 or dialogId == 65535 then return end

    local now = os.clock()

    if Fish.isFishListDialog(style, title, text) then
        local parsed, summary = Fish.parseFishListDialog(style, title, text)
        Fish.fishList = parsed
        Fish.fishSummary = summary

        if Fish.releaseState == "WAIT_LIST_REFRESH" then
            Fish.queueDialogResponse(dialogId, 0, -1, "", 0.08)
            if Fish.releasedCount > 0 then
                Fish.finishReleaseSequence("Selesai! Released: " .. tostring(Fish.releasedCount) .. " ikan")
            else
                Fish.finishReleaseSequence("Terbaca " .. tostring(#parsed) .. " ikan")
            end
            return false
        end

        if Fish.releaseState == "WAIT_LIST_FOR_RELEASE" or Fish.releaseState == "WAIT_AFTER_RELEASE" then
            local targetRow = nil

            if Fish.releaseMode == "QUEUE" then
                while #Fish.releaseQueue > 0 do
                    local want = Fish.releaseQueue[1]
                    for i = 1, #parsed do
                        local f = parsed[i]
                        if f.name == want.name and f.size == want.size and f.weight == want.weight then
                            targetRow = f
                            break
                        end
                    end
                    table.remove(Fish.releaseQueue, 1)
                    if targetRow then break end
                end
            elseif Fish.releaseMode == "BELOW_WEIGHT" then
                for i = 1, #parsed do
                    if parsed[i].weight < Fish.targetMaxWeight then
                        targetRow = parsed[i]
                        break
                    end
                end
            end

            if targetRow then
                local waitTime = Fish.nextReleaseAt - now
                if waitTime < 0.12 then waitTime = 0.12 end

                Fish.queueDialogResponse(dialogId, 1, targetRow.idx, "", waitTime)
                Fish.releaseState = "WAIT_FISH_MENU"
                Fish.releaseStateTimer = now + waitTime + 3.0
                Fish.releaseStatus = "Buang: " .. targetRow.name .. " (" .. tostring(targetRow.weight) .. "kg)"
            else
                Fish.queueDialogResponse(dialogId, 0, -1, "", 0.08)
                Fish.finishReleaseSequence("Selesai! Released: " .. tostring(Fish.releasedCount) .. " ikan")
            end

            return false
        end

        return
    end

    if Fish.isFishMenuDialog(style, title) and Fish.releaseState == "WAIT_FISH_MENU" then
        local relIdx = Fish.findReleaseMenuItem(text)
        if relIdx ~= nil then
            local delaySec = clamp(tonumber(Fish.releaseDelay[0]) or 1200, 500, 3000) / 1000
            Fish.queueDialogResponse(dialogId, 1, relIdx, "", 0.15)
            Fish.releasedCount = Fish.releasedCount + 1
            Fish.nextReleaseAt = now + delaySec
            Fish.releaseState = "WAIT_AFTER_RELEASE"
            Fish.releaseStateTimer = Fish.nextReleaseAt + 0.15
            Fish.releaseStatus = "Released (" .. tostring(Fish.releasedCount) .. "), jeda..."
            Fish.writeLog("INFO", "FISH_MENU release #" .. tostring(Fish.releasedCount) .. " relIdx=" .. tostring(relIdx))
        else
            Fish.queueDialogResponse(dialogId, 0, -1, "", 0.10)
            Fish.finishReleaseSequence("Opsi Release tidak ditemukan!", false)
        end
        return false
    end

    if Fish.releaseState == "WAIT_AFTER_RELEASE" and Fish.isReleaseConfirmDialog(style, title, text) then
        local delaySec = clamp(tonumber(Fish.releaseDelay[0]) or 1200, 500, 3000) / 1000
        Fish.queueDialogResponse(dialogId, 1, -1, "", 0.15)
        Fish.nextReleaseAt = now + delaySec
        Fish.releaseStateTimer = Fish.nextReleaseAt + 0.15
        Fish.releaseStatus = "Konfirmasi release (" .. tostring(Fish.releasedCount) .. ")..."
        return false
    end

    if not Fish.enabled or Fish.releaseState ~= "IDLE" then return end

    if dialogId == 905 and (not Fish.startHandled or (now - Fish.lastDialogHandledTime) > 1.0) then
        Fish.startHandled = true
        Fish.lastDialogHandledTime = now
        Fish.resetInput()

        Fish.writeLog("INFO", "DIALOG_905 tertangkap -> auto accept")
        Fish.queueDialogResponse(dialogId, 1, -1, "", 0.08)
        return false
    end
end

function Fish.checkAltTd(id, text)
    if not Fish.enabled or Fish.releaseState ~= "IDLE" or id == 2117 then return end
    local clean = stripColors(text)
    clean = clean:gsub("~[^~]-~", "")
    clean = clean:upper():match("^%s*(.-)%s*$")
    if Fish.keys[clean] then
        local info = tostring(id) .. " (" .. clean .. ")"
        Fish.altTdInfo = info
        if info ~= Fish.lastLoggedAlt then
            Fish.lastLoggedAlt = info
            Fish.writeLogThrottled("alt_td", 3, "WARN", "ALT_TD terdeteksi: " .. info .. " (bukan 2117)")
        end
    end
end

function Fish.tick()
    local now = os.clock()
    local nowSec = os.time()

    if Fish.pendingChatCmd and now >= Fish.pendingChatTime then
        local cmd = Fish.pendingChatCmd
        Fish.pendingChatCmd = nil
        sampSendChat(cmd)
    end

    if Fish.pendingDialog and now >= Fish.pendingDialog.time then
        local d = Fish.pendingDialog
        Fish.pendingDialog = nil
        sampSendDialogResponse(d.id, d.btn, d.listitem, d.input)
    end

    if Fish.releaseState == "WAIT_LIST_DELAY" and now >= Fish.releaseStateTimer then
        Fish.releaseState = "WAIT_LIST_FOR_RELEASE"
        Fish.releaseStateTimer = now + 3.5
        sampSendChat(Fish.getFishCmd())
    elseif Fish.releaseState == "WAIT_AFTER_RELEASE" and now >= Fish.releaseStateTimer then
        if Fish.releaseMode == "QUEUE" and #Fish.releaseQueue == 0 then
            Fish.releaseState = "WAIT_LIST_REFRESH"
            Fish.releaseStateTimer = now + 2.5
            sampSendChat(Fish.getFishCmd())
        else
            Fish.releaseState = "WAIT_LIST_FOR_RELEASE"
            Fish.releaseStateTimer = now + 3.5
            sampSendChat(Fish.getFishCmd())
        end
    elseif (Fish.releaseState == "WAIT_LIST_REFRESH" or Fish.releaseState == "WAIT_LIST_FOR_RELEASE" or Fish.releaseState == "WAIT_FISH_MENU")
        and Fish.releaseStateTimer > 0 and now >= Fish.releaseStateTimer then
        if Fish.releaseState == "WAIT_LIST_REFRESH" and Fish.releasedCount > 0 then
            Fish.finishReleaseSequence("Selesai! Released: " .. tostring(Fish.releasedCount) .. " ikan")
        else
            Fish.writeLog("WARN", "RELEASE_TIMEOUT state=" .. tostring(Fish.releaseState))
            Fish.finishReleaseSequence("Timeout dialog (cek CMD list ikan)")
        end
    end

    if Fish.keyReleasePending and now >= Fish.keyReleaseTime then
        local relLetter = Fish.keyReleaseLetter
        Fish.keyReleasePending = false
        Fish.keyReleaseLetter = nil
        if relLetter then
            Fish.sendKey(relLetter, true)
        end
    end

    if Fish.enabled and Fish.releaseState == "IDLE" and Fish.currentLetter and not Fish.keyReleasePending then
        if now >= Fish.nextInputTime then
            local delay = math.random(Fish.CLICK_DELAY_MIN_MS, Fish.CLICK_DELAY_MAX_MS)
            local pressDur = clamp((delay / 1000) * 0.4, 0.02, 0.04)
            Fish.lastClickDelayMs = delay

            local letter = Fish.currentLetter
            Fish.sendKey(letter, false)

            Fish.keyReleasePending = true
            Fish.keyReleaseLetter = letter
            Fish.keyReleaseTime = now + pressDur

            Fish.nextInputTime = now + (delay / 1000)
        end
    end

    if Fish.enabled and Fish.releaseState == "IDLE" and Fish.fishScheduled then
        if now >= Fish.fishTime then
            Fish.fishScheduled = false
            Fish.startFishing()
        end
    end

    if Fish.enabled then
        if Fish.sentCount == 0 and Fish.noSentDumpCount < 8 and (nowSec - Fish.enabledAtSec) >= 6 then
            if Fish.writeLogThrottled("wd_nosent", 12, "WARN", "STUCK_NO_SENT: 6 detik+ sejak TURN ON, Sent masih 0") then
                Fish.noSentDumpCount = Fish.noSentDumpCount + 1
                Fish.dumpSnapshot("NO_SENT_" .. tostring(Fish.noSentDumpCount))
            end
        elseif Fish.currentLetter and Fish.letterEnteredAtSec > 0 and (nowSec - Fish.letterEnteredAtSec) >= 5 and (nowSec - Fish.lastSentChangeSec) >= 5 then
            if Fish.writeLogThrottled("wd_cur", 10, "WARN", "STUCK_WITH_LETTER: huruf=" .. tostring(Fish.currentLetter) .. " aktif tapi Sent berhenti") then
                Fish.dumpSnapshot("STUCK_LETTER")
            end
        elseif Fish.sentCount > 0 and Fish.releaseState == "IDLE" and Fish.lastSentAtSec > 0 and (nowSec - Fish.lastSentAtSec) >= 20 and Fish.stoppedDumpCount < 5 then
            if Fish.writeLogThrottled("wd_stop", 20, "WARN", "STUCK_STOPPED_SENDING: 20 detik+ tidak ada paket terkirim") then
                Fish.stoppedDumpCount = Fish.stoppedDumpCount + 1
                Fish.dumpSnapshot("STOPPED_" .. tostring(Fish.stoppedDumpCount))
            end
        end

        if Fish.releaseState ~= "IDLE" and Fish.releaseEnteredAtSec > 0 and (nowSec - Fish.releaseEnteredAtSec) >= 12 then
            if Fish.writeLogThrottled("wd_rel", 10, "WARN", "STUCK_RELEASE_STATE: tertahan di " .. tostring(Fish.releaseState)) then
                Fish.dumpSnapshot("STUCK_REL")
            end
        end
    end
end

function Fish.drawTab()
    local halfW = (imgui.GetContentRegionAvail().x - 6 * AL_DPI_SCALE) / 2
    if drawSelectButton("MANCING##aftab1", Fish.activeTab == 1, halfW, 28) then
        Fish.activeTab = 1
    end
    imgui.SameLine()
    if drawSelectButton("RELEASE IKAN##aftab2", Fish.activeTab == 2, halfW, 28) then
        Fish.activeTab = 2
    end

    imgui.Separator()
    imgui.Spacing()

    if Fish.activeTab == 1 then
        imgui.Text("STATUS")
        if Fish.enabled then
            imgui.TextColored(imgui.ImVec4(0.35, 1.0, 0.55, 1.0), "● AUTO FISH ACTIVE")
        else
            imgui.TextColored(imgui.ImVec4(1.0, 0.35, 0.40, 1.0), "● AUTO FISH DISABLED")
        end

        imgui.Spacing()

        if imgui.Button(
            Fish.enabled and "TURN OFF##aftoggle" or "TURN ON##aftoggle",
            imgui.ImVec2(-1, 40 * AL_DPI_SCALE)
        ) then
            Fish.toggle()
        end

        imgui.Spacing()
        imgui.Separator()

        imgui.TextColored(imgui.ImVec4(1.0, 0.38, 0.68, 1.0), "INPUT SETTINGS")
        imgui.Text("Click Speed: Random " .. tostring(Fish.CLICK_DELAY_MIN_MS) .. " - " .. tostring(Fish.CLICK_DELAY_MAX_MS) .. " ms")
        imgui.Text("Jeda terakhir: " .. (Fish.lastClickDelayMs > 0 and (tostring(Fish.lastClickDelayMs) .. " ms") or "-"))
        imgui.TextDisabled("Mode tetap (acak otomatis tiap klik)")

        imgui.Spacing()
        if Fish.autoRelease[0] then
            imgui.TextColored(
                imgui.ImVec4(1.0, 0.72, 0.30, 1.0),
                "Auto Release: ON (< " .. tostring(Fish.minWeight[0]) .. "kg)"
            )
        else
            imgui.TextDisabled("Auto Release: OFF (atur di tab RELEASE IKAN)")
        end

        if Fish.releaseState ~= "IDLE" then
            imgui.TextColored(imgui.ImVec4(1.0, 0.55, 0.80, 1.0), "Release: " .. Fish.releaseStatus)
        end

        imgui.Spacing()
        imgui.Separator()

        imgui.Text("Current Letter: " .. (Fish.currentLetter or "-"))
        imgui.TextDisabled("TD 2117: " .. tostring(Fish.lastTdText))
        imgui.TextDisabled("Alt TD: " .. tostring(Fish.altTdInfo))
        imgui.TextDisabled(
            "Sent: " .. tostring(Fish.sentCount) ..
            " | Sync: " .. (Fish.lastSyncBytes and "OK" or "NO")
        )

        if Fish.lastSendStatus ~= "OK" and Fish.lastSendStatus ~= "-" then
            imgui.TextColored(
                imgui.ImVec4(1.0, 0.40, 0.40, 1.0),
                "Send: " .. tostring(Fish.lastSendStatus) .. " | Log: " .. tostring(Fish.logWriteCount)
            )
        else
            imgui.TextDisabled(
                "Send: " .. tostring(Fish.lastSendStatus) .. " | Log: " .. tostring(Fish.logWriteCount)
            )
        end

        if Fish.enabled and (os.time() - Fish.lastMainTime) >= 3 then
            imgui.TextColored(imgui.ImVec4(1.0, 0.30, 0.30, 1.0), "MAIN THREAD BERHENTI! Cek log.")
            Fish.writeLogThrottled("main_dead", 5, "ERROR", "MAIN_THREAD_FROZEN >3s (ticks=" .. tostring(Fish.mainTicks) .. ")")
        end

        imgui.TextDisabled(tostring(Fish.lastShortLog))

        local logBtnW = (imgui.GetContentRegionAvail().x - 6 * AL_DPI_SCALE) / 2
        if imgui.Button("SIMPAN LOG##afsavelog", imgui.ImVec2(logBtnW, 26 * AL_DPI_SCALE)) then
            Fish.dumpSnapshot("MANUAL")
        end
        imgui.SameLine()
        if imgui.Button("HAPUS LOG##afclearlog", imgui.ImVec2(logBtnW, 26 * AL_DPI_SCALE)) then
            Fish.clearDebugLog()
        end
        imgui.TextDisabled("File: monetloader/" .. Fish.LOG_FILE_NAME)
    else
        imgui.TextColored(imgui.ImVec4(1.0, 0.38, 0.68, 1.0), "DAFTAR IKAN (MULTI-SELECT)")

        imgui.TextDisabled("CMD List Ikan (sesuaikan jika beda):")
        imgui.PushItemWidth(-1)
        if imgui.InputText("##affishcmd", Fish.fishCmdBuf, ffi.sizeof(Fish.fishCmdBuf)) then
            Config.markDirty()
        end
        if itemEditFinished() then
            Config.saveNow()
        end
        imgui.PopItemWidth()

        if imgui.Button("LOAD / REFRESH LIST##afload", imgui.ImVec2(-1, 32 * AL_DPI_SCALE)) then
            Fish.startRefreshFishList()
        end

        imgui.Text("Isi: " .. tostring(Fish.fishSummary))
        imgui.TextDisabled("Status: " .. tostring(Fish.releaseStatus))

        imgui.BeginChild("##affishlist_box", imgui.ImVec2(-1, 145 * AL_DPI_SCALE), true)
        if #Fish.fishList == 0 then
            imgui.TextDisabled("Belum ada data ikan.")
            imgui.TextDisabled("Klik LOAD atau buka menu ikan manual.")
        else
            local mw = clamp(tonumber(Fish.minWeight[0]) or 10, 1, 200)
            for i = 1, #Fish.fishList do
                local f = Fish.fishList[i]
                local mark = f.selected and "[x] " or "[ ] "
                local line = mark .. f.name .. " | " .. f.size .. " | " .. tostring(f.weight) .. "kg##affrow_" .. tostring(i)

                if f.weight < mw then
                    imgui.PushStyleColor(imgui.Col.Text, imgui.ImVec4(1.0, 0.45, 0.60, 1.0))
                else
                    imgui.PushStyleColor(imgui.Col.Text, imgui.ImVec4(0.92, 0.92, 0.95, 1.0))
                end

                if imgui.Selectable(line, f.selected) then
                    f.selected = not f.selected
                end

                imgui.PopStyleColor(1)
            end
        end
        imgui.EndChild()

        local thirdW = (imgui.GetContentRegionAvail().x - 10 * AL_DPI_SCALE) / 3
        if imgui.Button("Pilih < " .. tostring(Fish.minWeight[0]) .. "kg##afselbelow", imgui.ImVec2(thirdW, 28 * AL_DPI_SCALE)) then
            local mw = clamp(tonumber(Fish.minWeight[0]) or 10, 1, 200)
            for i = 1, #Fish.fishList do
                Fish.fishList[i].selected = (Fish.fishList[i].weight < mw)
            end
        end
        imgui.SameLine()
        if imgui.Button("Pilih Semua##afselall", imgui.ImVec2(thirdW, 28 * AL_DPI_SCALE)) then
            for i = 1, #Fish.fishList do
                Fish.fishList[i].selected = true
            end
        end
        imgui.SameLine()
        if imgui.Button("Reset##afselnone", imgui.ImVec2(thirdW, 28 * AL_DPI_SCALE)) then
            for i = 1, #Fish.fishList do
                Fish.fishList[i].selected = false
            end
        end

        local selCount = Fish.countSelectedFish()
        if Fish.releaseState == "IDLE" then
            if imgui.Button("RELEASE SELECTED (" .. tostring(selCount) .. ")##afrelsel", imgui.ImVec2(-1, 36 * AL_DPI_SCALE)) then
                Fish.startQueueRelease()
            end
        else
            if imgui.Button("STOP RELEASE##afrelstop", imgui.ImVec2(-1, 36 * AL_DPI_SCALE)) then
                Fish.finishReleaseSequence("Dihentikan manual", false)
            end
        end

        imgui.Spacing()
        imgui.Separator()

        imgui.TextColored(imgui.ImVec4(1.0, 0.38, 0.68, 1.0), "AUTO RELEASE & FILTER BERAT")
        if imgui.Checkbox("Auto Release saat mancing##afautorel", Fish.autoRelease) then
            Config.saveNow()
        end

        imgui.Text("Buang ikan di bawah (kg):")
        imgui.PushItemWidth(150 * AL_DPI_SCALE)
        if imgui.InputInt("##afminweight", Fish.minWeight, 1, 5) then
            Fish.minWeight[0] = clamp(tonumber(Fish.minWeight[0]) or 1, 1, 200)
            Config.saveNow()
        end
        imgui.PopItemWidth()
        imgui.SameLine()
        imgui.TextDisabled("(< " .. tostring(Fish.minWeight[0]) .. "kg)")

        if imgui.Button("BUANG SEMUA < " .. tostring(Fish.minWeight[0]) .. "kg##afrelbelow", imgui.ImVec2(-1, 34 * AL_DPI_SCALE)) then
            Fish.startBelowWeightRelease(false)
        end

        imgui.Text("Jeda antar release (ms):")
        imgui.PushItemWidth(-1)
        if imgui.SliderInt("##afreldelay", Fish.releaseDelay, 500, 3000) then
            Fish.releaseDelay[0] = clamp(tonumber(Fish.releaseDelay[0]) or 1200, 500, 3000)
            Config.markDirty()
        end
        if itemEditFinished() then
            Config.saveNow()
        end
        imgui.PopItemWidth()
        imgui.TextDisabled("Jeda: " .. tostring(Fish.releaseDelay[0]) .. " ms (berurutan 1 per 1)")
    end
end

-- ============================================================
-- MODUL 2: AUTO SWEEPER (v1.1)
-- ============================================================
local Sweep = {
    MODEL_ID = 574,

    enabled = false,
    driveMode = 1,
    drivingStyle = 4,

    onlySweeper = imgui.new.bool(true),
    antiStuck = imgui.new.bool(true),
    useMapWaypoint = imgui.new.bool(false),
    autoCornerSpeed = imgui.new.bool(true),
    sharpTurnMode = imgui.new.bool(true),
    rightLane = imgui.new.bool(true),

    speedSlider = ffi.new("int[1]", 14),
    cornerPctSlider = ffi.new("int[1]", 45),
    laneOffsetDm = ffi.new("int[1]", 22),
    glideDist = ffi.new("int[1]", 10),

    activeCP = nil,
    lastCPPos = nil,
    segStartX = nil,
    segStartY = nil,
    segStartVer = -1,
    cpVersion = 0,
    lastDrivenVersion = -1,
    lastTargetSource = "-",

    statusText = "IDLE",
    lastAiLog = "-",
    cpCompleted = 0,
    currentVehModel = 0,
    currentDist = 0,
    currentSpeedKmh = 0,
    activeLimitMs = 14,
    turnStateLabel = "LURUS",
    lastUpcomingAngle = 0,
    lastAppliedLaneOff = 0,

    lastMoveCheckTime = 0,
    lastCheckX = 0,
    lastCheckY = 0,
    lastCheckZ = 0,
    stuckPhase = 0,
    stuckTimer = 0,
    stuckDir = -128,
    stuckCount = 0,
    lastTaskIssueTime = 0,
    isTaskActive = false,

    finalGlideActive = false,
    finalGlideVersion = -1,

    sharpTurnActive = false,
    sharpTurnVersion = -1,
    sharpTurnStartTime = 0,
    sharpTurnCooldownUntil = 0,

    lastYawHeading = nil,
    lastYawTime = 0,
    smoothedYawRate = 0,
    turnHoldUntil = 0,
    lastAppliedCruiseMs = -1,
    lastCruiseApplyTime = 0,

    pendingClearTask = false,
    pendingForceRetask = false,
    pendingResetCP = false,
    pendingBrakeUntil = 0,

    lastTickAt = 0,
    errCount = 0,
    lastErr = "-"
}

function Sweep.dist3d(x1, y1, z1, x2, y2, z2)
    local dx = x2 - x1
    local dy = y2 - y1
    local dz = z2 - z1
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

function Sweep.dist2d(x1, y1, x2, y2)
    local dx = x2 - x1
    local dy = y2 - y1
    return math.sqrt(dx * dx + dy * dy)
end

function Sweep.unitVec2d(x1, y1, x2, y2)
    local dx = x2 - x1
    local dy = y2 - y1
    local d = math.sqrt(dx * dx + dy * dy)
    if d < 0.0001 then
        return 0, 0, 0
    end
    return dx / d, dy / d, d
end

function Sweep.headingToCoord(x1, y1, x2, y2)
    local dx = x2 - x1
    local dy = y2 - y1
    local h = math.deg(math.atan2(-dx, dy))
    if h < 0 then h = h + 360 end
    return h
end

function Sweep.angleDiff(targetDeg, currentDeg)
    return ((targetDeg - currentDeg + 540) % 360) - 180
end

function Sweep.isValidCoord(x, y, z)
    if type(x) ~= "number" or type(y) ~= "number" or type(z) ~= "number" then
        return false
    end
    if x ~= x or y ~= y or z ~= z then return false end
    if math.abs(x) < 0.01 and math.abs(y) < 0.01 and math.abs(z) < 0.01 then
        return false
    end
    return true
end

function Sweep.isClearLOS(x1, y1, z1, x2, y2, z2)
    if not isLineOfSightClear then return true end
    local ok, clear = pcall(
        isLineOfSightClear,
        x1, y1, z1 + 1.0,
        x2, y2, z2 + 1.0,
        true, false, false, true, false
    )
    if ok and type(clear) == "boolean" then
        return clear
    end
    return true
end

function Sweep.releaseDriveKeys()
    if not setGameKeyState then return end
    pcall(setGameKeyState, 0, 0)
    pcall(setGameKeyState, 14, 0)
    pcall(setGameKeyState, 16, 0)
end

function Sweep.safeClearTasks()
    Sweep.releaseDriveKeys()
    if Sweep.isTaskActive and clearCharTasks then
        pcall(clearCharTasks, PLAYER_PED)
    end
    Sweep.isTaskActive = false
end

function Sweep.resetStuckTracker(cx, cy, cz)
    Sweep.lastMoveCheckTime = os.clock()
    Sweep.lastCheckX = cx or 0
    Sweep.lastCheckY = cy or 0
    Sweep.lastCheckZ = cz or 0
    Sweep.stuckPhase = 0
    Sweep.stuckTimer = 0
end

function Sweep.resetGlideState()
    Sweep.finalGlideActive = false
    Sweep.finalGlideVersion = -1
end

function Sweep.resetSharpTurnState()
    Sweep.sharpTurnActive = false
    Sweep.sharpTurnVersion = -1
    Sweep.sharpTurnStartTime = 0
end

function Sweep.resetMotionState()
    Sweep.resetGlideState()
    Sweep.resetSharpTurnState()
    Sweep.sharpTurnCooldownUntil = 0
    Sweep.lastYawHeading = nil
    Sweep.lastYawTime = 0
    Sweep.smoothedYawRate = 0
    Sweep.turnHoldUntil = 0
    Sweep.lastAppliedCruiseMs = -1
    Sweep.lastCruiseApplyTime = 0
    Sweep.turnStateLabel = "LURUS"
    Sweep.lastUpcomingAngle = 0
    Sweep.lastAppliedLaneOff = 0
end

function Sweep.toggle()
    Sweep.enabled = not Sweep.enabled
    Sweep.lastDrivenVersion = -1
    Sweep.resetMotionState()
    if Sweep.enabled then
        if Pilot and Pilot.enabled then
            Pilot.turnOff()
        end
        Sweep.cpCompleted = 0
        Sweep.stuckCount = 0
        Sweep.stuckPhase = 0
        Sweep.pendingForceRetask = true
        Sweep.lastAiLog = "Start autopilot"
    else
        Sweep.pendingClearTask = true
        Sweep.pendingBrakeUntil = os.clock() + 0.4
        Sweep.statusText = "IDLE"
        Sweep.lastAiLog = "Stop manual"
    end
end

function Sweep.turnOff()
    if Sweep.enabled then
        Sweep.toggle()
    end
end

function Sweep.updateYawRate(curHeading, now)
    if Sweep.lastYawHeading == nil or Sweep.lastYawTime == 0 then
        Sweep.lastYawHeading = curHeading
        Sweep.lastYawTime = now
        Sweep.smoothedYawRate = 0
        return 0
    end
    local dt = now - Sweep.lastYawTime
    if dt >= 0.04 then
        if dt <= 0.25 then
            local rawRate = math.abs(Sweep.angleDiff(curHeading, Sweep.lastYawHeading)) / dt
            Sweep.smoothedYawRate = Sweep.smoothedYawRate * 0.65 + rawRate * 0.35
        end
        Sweep.lastYawHeading = curHeading
        Sweep.lastYawTime = now
    end
    return Sweep.smoothedYawRate
end

function Sweep.computeSlipAngle(car, curHeading, curSpeedMs)
    if curSpeedMs < 4.5 or not getCarSpeedVector then return 0 end
    local ok, vx, vy = pcall(getCarSpeedVector, car)
    if not ok or type(vx) ~= "number" or type(vy) ~= "number" then
        return 0
    end
    local spd2d = math.sqrt(vx * vx + vy * vy)
    if spd2d < 3.5 then return 0 end
    local velHeading = math.deg(math.atan2(-vx, vy))
    if velHeading < 0 then velHeading = velHeading + 360 end
    local slip = math.abs(Sweep.angleDiff(velHeading, curHeading))
    if slip > 80 then return 0 end
    return slip
end

function Sweep.computeUpcomingTurn(cx, cy, tx, ty, nx, ny)
    if not nx or not ny then return 0, 0 end
    local f1x, f1y, d1 = Sweep.unitVec2d(cx, cy, tx, ty)
    local f2x, f2y, d2 = Sweep.unitVec2d(tx, ty, nx, ny)
    if d1 < 1.0 or d2 < 1.0 then return 0, 0 end
    local dot = clamp(f1x * f2x + f1y * f2y, -1.0, 1.0)
    local ang = math.deg(math.acos(dot))
    local cross = f1x * f2y - f1y * f2x
    return ang, cross
end

function Sweep.computeTargetSpeed(userSpeedMs, curSpeedMs, d2, cpRad, upAngle, absDiffToCP, yawRate, slipDeg, now)
    local target = userSpeedMs
    local reason = "LURUS"

    if not Sweep.autoCornerSpeed[0] then
        Sweep.activeLimitMs = target
        Sweep.turnStateLabel = "MANUAL"
        return target, reason
    end

    local pct = clamp((tonumber(Sweep.cornerPctSlider[0]) or 45) / 100.0, 0.25, 0.75)
    local minFloor = math.min(userSpeedMs, 5.0)
    local cornerCap = userSpeedMs
    local turningNow = false

    if upAngle >= 25 then
        local cs
        if upAngle < 45 then
            cs = math.max(minFloor, userSpeedMs * math.max(pct, 0.72))
        elseif upAngle < 75 then
            cs = math.max(minFloor, userSpeedMs * math.max(pct, 0.55))
        elseif upAngle < 115 then
            cs = math.max(minFloor, math.min(userSpeedMs * pct, 8.5))
        else
            cs = math.max(minFloor, math.min(userSpeedMs * pct * 0.80, 6.5))
        end
        cs = math.min(cs, userSpeedMs)

        local refV = math.max(curSpeedMs, userSpeedMs * 0.90)
        local stopMargin = (cpRad or 4.0) + 6.0
        local decel = 5.0
        local brakeDist = stopMargin + math.max(4.0, (math.max(0, refV * refV - cs * cs) / (2.0 * decel)))

        if d2 <= stopMargin then
            cornerCap = math.min(cornerCap, cs)
            reason = string.format("TIKUNGAN %d°", math.floor(upAngle + 0.5))
            turningNow = true
        elseif d2 <= brakeDist then
            local t = clamp((d2 - stopMargin) / math.max(1.0, brakeDist - stopMargin), 0.0, 1.0)
            local rampSpd = math.sqrt(cs * cs + (userSpeedMs * userSpeedMs - cs * cs) * t)
            cornerCap = math.min(cornerCap, rampSpd)
            reason = string.format("REM %d°", math.floor(upAngle + 0.5))
            turningNow = true
        end
    end

    local reactDiff = absDiffToCP
    if Sweep.driveMode == 1 and d2 > 34 then
        reactDiff = 0
    end
    if reactDiff >= 65 then
        local cs = math.max(minFloor, math.min(userSpeedMs * pct * 0.85, 6.8))
        if cs < cornerCap then
            cornerCap = cs
            reason = "BELOK TAJAM"
        end
        turningNow = true
    elseif reactDiff >= 35 then
        local cs = math.max(minFloor, math.min(userSpeedMs * pct, 8.5))
        if cs < cornerCap then
            cornerCap = cs
            reason = "BELOK"
        end
        turningNow = true
    elseif reactDiff >= 18 then
        local cs = math.max(minFloor, userSpeedMs * math.max(pct, 0.72))
        if cs < cornerCap then
            cornerCap = cs
            reason = "KURVA"
        end
        turningNow = true
    end

    if yawRate >= 52 then
        local cs = math.max(minFloor, math.min(userSpeedMs * pct, 8.2))
        if cs < cornerCap then
            cornerCap = cs
            reason = "AI BELOK TAJAM"
        end
        turningNow = true
    elseif yawRate >= 28 then
        local cs = math.max(minFloor, userSpeedMs * math.max(pct, 0.58))
        if cs < cornerCap then
            cornerCap = cs
            reason = "AI BELOK"
        end
        turningNow = true
    elseif yawRate >= 15 then
        local cs = math.max(minFloor, userSpeedMs * math.max(pct, 0.78))
        if cs < cornerCap then
            cornerCap = cs
            reason = "AI KURVA"
        end
        turningNow = true
    end

    if slipDeg >= 14 then
        local cs = math.max(minFloor, math.min(userSpeedMs * pct, 7.5))
        if cs < cornerCap then
            cornerCap = cs
            reason = "ANTI-SLIP"
        end
        turningNow = true
    end

    if turningNow then
        Sweep.turnHoldUntil = now + 0.18
        target = cornerCap
    elseif now < Sweep.turnHoldUntil and Sweep.activeLimitMs < userSpeedMs then
        target = math.min(userSpeedMs, Sweep.activeLimitMs + 1.5)
        reason = "TAHAN"
    else
        target = userSpeedMs
        reason = "LURUS"
    end

    target = clamp(target, minFloor, userSpeedMs)
    Sweep.activeLimitMs = target
    Sweep.turnStateLabel = reason
    return target, reason
end

function Sweep.computeRightLaneAim(cx, cy, cz, sx, sy, tx, ty, tz, cpRad, upAngle, upCross, isTurning, curSpeedMs)
    local d2 = Sweep.dist2d(cx, cy, tx, ty)
    local desiredOff = Sweep.rightLane[0] and clamp((tonumber(Sweep.laneOffsetDm[0]) or 22) / 10.0, 0.0, 4.0) or 0.0
    if desiredOff <= 0.05 then
        Sweep.lastAppliedLaneOff = 0
        return tx, ty, 0
    end

    local rad = cpRad or 4.0
    local safeCpOff = math.min(desiredOff, math.max(0, rad * 0.65))
    local keepRightAtCP = (upAngle >= 28 and upCross < 0)
    local minOffAtCP = keepRightAtCP and safeCpOff or math.min(safeCpOff, desiredOff * 0.45)

    local mergeDist = math.max(rad + 4.0, 8.0)
    local targetOff
    if d2 <= rad + 1.0 then
        targetOff = minOffAtCP
    elseif d2 >= mergeDist then
        targetOff = desiredOff
    else
        local t = (d2 - (rad + 1.0)) / math.max(0.5, mergeDist - (rad + 1.0))
        targetOff = minOffAtCP + (desiredOff - minOffAtCP) * t
    end

    local bx, by = tx, ty
    local rx, ry = 0, 0
    local segLen = 0
    local useSeg = false

    if sx and sy then
        local fx, fy
        fx, fy, segLen = Sweep.unitVec2d(sx, sy, tx, ty)
        if segLen >= 5.0 then
            local proj = (cx - sx) * fx + (cy - sy) * fy
            local lat = math.abs((cx - sx) * (-fy) + (cy - sy) * fx)
            if lat <= 10.0 and proj >= -6.0 then
                useSeg = true
                rx, ry = fy, -fx
                local la = isTurning and 6.5 or clamp(curSpeedMs * 0.75, 9.0, 15.0)
                local sLook = clamp(proj + la, 0.0, segLen)
                bx = sx + fx * sLook
                by = sy + fy * sLook
                if sLook >= segLen - 1.0 then
                    targetOff = minOffAtCP
                end
            end
        end
    end

    if not useSeg then
        local fx, fy = Sweep.unitVec2d(cx, cy, tx, ty)
        rx, ry = fy, -fx
        bx, by = tx, ty
    end

    local effOff = targetOff
    local ax = bx + rx * effOff
    local ay = by + ry * effOff

    if effOff > 0.3 and not Sweep.isClearLOS(cx, cy, cz, ax, ay, tz) then
        local halfOff = effOff * 0.45
        local hx = bx + rx * halfOff
        local hy = by + ry * halfOff
        if Sweep.isClearLOS(cx, cy, cz, hx, hy, tz) then
            ax, ay, effOff = hx, hy, halfOff
        else
            ax, ay, effOff = bx, by, 0
        end
    end

    Sweep.lastAppliedLaneOff = effOff
    return ax, ay, effOff
end

function Sweep.issueDriveTask(car, tx, ty, tz, speedMs, style)
    if not car or not doesVehicleExist(car) then return false end

    local model = 0
    if getCarModel then
        local okM, m = pcall(getCarModel, car)
        if okM and m then model = m end
    end

    if taskCarDriveToCoord then
        local ok = pcall(taskCarDriveToCoord, PLAYER_PED, car, tx, ty, tz, speedMs, 0, model, style)
        if ok then
            Sweep.isTaskActive = true
            Sweep.lastTaskIssueTime = os.clock()
            Sweep.lastAppliedCruiseMs = speedMs
            Sweep.lastCruiseApplyTime = Sweep.lastTaskIssueTime
            Sweep.lastAiLog = "AI OK (" .. tostring(math.floor(speedMs + 0.5)) .. " m/s)"
            return true
        end
    end

    if carGotoCoordinates then
        if setCarCruiseSpeed then pcall(setCarCruiseSpeed, car, speedMs) end
        if setCarDrivingStyle then pcall(setCarDrivingStyle, car, style) end
        local ok = pcall(carGotoCoordinates, car, tx, ty, tz)
        if ok then
            Sweep.isTaskActive = true
            Sweep.lastTaskIssueTime = os.clock()
            Sweep.lastAppliedCruiseMs = speedMs
            Sweep.lastCruiseApplyTime = Sweep.lastTaskIssueTime
            Sweep.lastAiLog = "CarGoto OK"
            return true
        end
    end

    Sweep.lastAiLog = "Task gagal"
    return false
end

function Sweep.applyDynamicCruiseSpeed(car, targetMs, now)
    if not setCarCruiseSpeed or not car or not doesVehicleExist(car) then return end
    local delta = math.abs(targetMs - Sweep.lastAppliedCruiseMs)
    if Sweep.lastAppliedCruiseMs < 0 or delta >= 0.35 or (now - Sweep.lastCruiseApplyTime) >= 0.15 then
        pcall(setCarCruiseSpeed, car, targetMs)
        Sweep.lastAppliedCruiseMs = targetMs
        Sweep.lastCruiseApplyTime = now
    end
end

function Sweep.getTargetCoord()
    if Sweep.activeCP and Sweep.isValidCoord(Sweep.activeCP.x, Sweep.activeCP.y, Sweep.activeCP.z) then
        return Sweep.activeCP.x, Sweep.activeCP.y, Sweep.activeCP.z,
               Sweep.activeCP.radius or 4.0, Sweep.activeCP.kind, Sweep.cpVersion,
               Sweep.activeCP.nx, Sweep.activeCP.ny, Sweep.activeCP.nz
    end

    if Sweep.useMapWaypoint[0] and getTargetBlipCoordinates then
        local ok, res, wx, wy, wz = pcall(getTargetBlipCoordinates)
        if ok and res and Sweep.isValidCoord(wx, wy, wz) then
            local gz = wz
            if math.abs(gz) < 0.05 and getGroundZFor3dCoord then
                local okG, zFound = pcall(getGroundZFor3dCoord, wx, wy, 100.0)
                if okG and type(zFound) == "number" and zFound > -100 then
                    gz = zFound
                end
            end
            return wx, wy, gz, 5.0, "WAYPOINT", -10, nil, nil, nil
        end
    end

    return nil
end

function Sweep.applyDirectSteer(car, cx, cy, cz, aimX, aimY, targetSpdMs, curSpeedMs, sharpMode)
    if not setGameKeyState or not getCarHeading then
        Sweep.lastAiLog = "KeyState tidak ada"
        return 0
    end

    local curHeading = getCarHeading(car)
    local targetHeading = Sweep.headingToCoord(cx, cy, aimX, aimY)
    local diff = Sweep.angleDiff(targetHeading, curHeading)
    local absDiff = math.abs(diff)

    local steer = 0
    if sharpMode then
        if absDiff > 2.5 then
            local mag = 128
            if absDiff < 18 then
                mag = clamp(math.floor(38 + (absDiff - 2.5) / 15.5 * 90), 38, 128)
            end
            steer = (diff > 0) and -mag or mag
        end
    else
        if absDiff > 6 then
            local mag = 128
            if absDiff < 20 then
                mag = math.floor(128 * (absDiff / 20))
                if mag < 40 then mag = 40 end
            end
            steer = (diff > 0) and -mag or mag
        end
    end

    local gas = 0
    local brake = 0
    if sharpMode then
        if curSpeedMs > targetSpdMs + 1.8 then
            brake = 255
        elseif curSpeedMs > targetSpdMs + 0.5 then
            brake = 180
        elseif absDiff >= 45 and curSpeedMs > targetSpdMs + 0.2 then
            brake = 255
        elseif curSpeedMs < targetSpdMs then
            gas = 255
        end
    else
        if curSpeedMs > targetSpdMs + 1.5 then
            brake = 200
        elseif curSpeedMs < targetSpdMs then
            gas = 255
        end
    end

    pcall(setGameKeyState, 0, steer)
    pcall(setGameKeyState, 16, gas)
    pcall(setGameKeyState, 14, brake)
    return absDiff
end

function Sweep.handleNewCheckpoint(x, y, z, radius, kind, nx, ny, nz)
    if not Sweep.isValidCoord(x, y, z) then return end

    local validNext = Sweep.isValidCoord(nx, ny, nz) and (Sweep.dist2d(x, y, nx, ny) > 2.0)
    local isDifferent = (not Sweep.activeCP) or (Sweep.dist2d(Sweep.activeCP.x, Sweep.activeCP.y, x, y) > 1.0)

    if isDifferent then
        if Sweep.activeCP then
            Sweep.lastCPPos = { x = Sweep.activeCP.x, y = Sweep.activeCP.y }
            if Sweep.enabled and Sweep.lastDrivenVersion >= 0 then
                Sweep.cpCompleted = Sweep.cpCompleted + 1
            end
        end
        if Sweep.lastCPPos and Sweep.dist2d(Sweep.lastCPPos.x, Sweep.lastCPPos.y, x, y) <= 200.0 then
            Sweep.segStartX, Sweep.segStartY = Sweep.lastCPPos.x, Sweep.lastCPPos.y
        else
            Sweep.segStartX, Sweep.segStartY = nil, nil
        end
    end

    Sweep.activeCP = {
        x = x,
        y = y,
        z = z,
        radius = tonumber(radius) or 4.0,
        kind = kind,
        nx = validNext and nx or nil,
        ny = validNext and ny or nil,
        nz = validNext and nz or nil
    }
    if isDifferent then
        Sweep.cpVersion = Sweep.cpVersion + 1
        Sweep.segStartVer = Sweep.cpVersion
        Sweep.resetGlideState()
        Sweep.resetSharpTurnState()
        Sweep.pendingForceRetask = true
    end
end

function Sweep.tick()
    local now = os.clock()

    if Sweep.pendingResetCP then
        Sweep.pendingResetCP = false
        Sweep.activeCP = nil
        Sweep.lastCPPos = nil
        Sweep.segStartX, Sweep.segStartY = nil, nil
        Sweep.segStartVer = -1
        Sweep.lastDrivenVersion = -1
        Sweep.lastTargetSource = "-"
        Sweep.stuckPhase = 0
        Sweep.resetMotionState()
        Sweep.safeClearTasks()
        Sweep.statusText = "CP direset"
        Sweep.lastAiLog = "Reset manual"
    end

    if Sweep.pendingClearTask then
        Sweep.pendingClearTask = false
        Sweep.safeClearTasks()
    end

    if not Sweep.enabled and Sweep.pendingBrakeUntil > 0 then
        if now < Sweep.pendingBrakeUntil then
            if (not Pilot or not Pilot.enabled) and isCharInAnyCar(PLAYER_PED) and setGameKeyState then
                local car = storeCarCharIsInNoSave(PLAYER_PED)
                if car and doesVehicleExist(car) and getCarSpeed(car) > 1.5 then
                    pcall(setGameKeyState, 14, 255)
                else
                    pcall(setGameKeyState, 14, 0)
                    Sweep.pendingBrakeUntil = 0
                end
            else
                Sweep.pendingBrakeUntil = 0
            end
        else
            if (not Pilot or not Pilot.enabled) and setGameKeyState then
                pcall(setGameKeyState, 14, 0)
            end
            Sweep.pendingBrakeUntil = 0
        end
    end

    local car = nil
    local isDriver = false
    if isCharInAnyCar(PLAYER_PED) then
        local c = storeCarCharIsInNoSave(PLAYER_PED)
        if c and doesVehicleExist(c) and getDriverOfCar(c) == PLAYER_PED then
            car = c
            isDriver = true
            Sweep.currentVehModel = getCarModel(c)
            Sweep.currentSpeedKmh = math.floor(getCarSpeed(c) * 3.6)
        else
            Sweep.currentVehModel = 0
            Sweep.currentSpeedKmh = 0
        end
    else
        Sweep.currentVehModel = 0
        Sweep.currentSpeedKmh = 0
    end

    if not Sweep.enabled then return end

    if not isDriver then
        if Sweep.isTaskActive then Sweep.safeClearTasks() end
        Sweep.resetMotionState()
        Sweep.statusText = "Naik mobil Sweeper dulu"
    elseif Sweep.onlySweeper[0] and Sweep.currentVehModel ~= Sweep.MODEL_ID then
        if Sweep.isTaskActive then Sweep.safeClearTasks() end
        Sweep.resetMotionState()
        Sweep.statusText = "Bukan Sweeper (ID " .. tostring(Sweep.currentVehModel) .. ")"
    else
        local tx, ty, tz, cpRad, srcKind, ver, nx, ny, nz = Sweep.getTargetCoord()
        if not tx then
            if Sweep.isTaskActive then Sweep.safeClearTasks() end
            Sweep.resetMotionState()
            Sweep.lastTargetSource = "-"
            Sweep.currentDist = 0
            Sweep.statusText = "Menunggu CP..."
        else
            Sweep.lastTargetSource = srcKind
            local cx, cy, cz = getCarCoordinates(car)
            local curSpeedMs = getCarSpeed(car)
            local userSpeedMs = clamp(tonumber(Sweep.speedSlider[0]) or 14, 6, 30)
            local d3 = Sweep.dist3d(cx, cy, cz, tx, ty, tz)
            local d2 = Sweep.dist2d(cx, cy, tx, ty)
            Sweep.currentDist = d3

            if Sweep.segStartVer ~= ver then
                if Sweep.lastCPPos and Sweep.dist2d(Sweep.lastCPPos.x, Sweep.lastCPPos.y, tx, ty) <= 200.0 then
                    Sweep.segStartX, Sweep.segStartY = Sweep.lastCPPos.x, Sweep.lastCPPos.y
                else
                    Sweep.segStartX, Sweep.segStartY = cx, cy
                end
                Sweep.segStartVer = ver
            elseif not Sweep.segStartX then
                Sweep.segStartX, Sweep.segStartY = cx, cy
            end

            if srcKind == "WAYPOINT" and d2 <= 5.0 then
                Sweep.safeClearTasks()
                Sweep.resetMotionState()
                Sweep.statusText = "Sampai Waypoint"
            elseif Sweep.stuckPhase == 1 then
                Sweep.statusText = "Anti-Stuck (mundur)..."
                if setGameKeyState then
                    pcall(setGameKeyState, 16, 0)
                    pcall(setGameKeyState, 14, 255)
                    pcall(setGameKeyState, 0, Sweep.stuckDir)
                end
                if now >= Sweep.stuckTimer then
                    Sweep.releaseDriveKeys()
                    Sweep.stuckPhase = 2
                    Sweep.stuckTimer = now + 0.25
                end
            elseif Sweep.stuckPhase == 2 then
                Sweep.statusText = "Anti-Stuck (lanjut)..."
                if now >= Sweep.stuckTimer then
                    Sweep.resetStuckTracker(cx, cy, cz)
                    Sweep.resetGlideState()
                    Sweep.resetSharpTurnState()
                    Sweep.pendingForceRetask = true
                end
            else
                if Sweep.antiStuck[0] and d2 > 5.0 then
                    if Sweep.lastMoveCheckTime == 0 then
                        Sweep.resetStuckTracker(cx, cy, cz)
                    elseif (now - Sweep.lastMoveCheckTime) >= 2.5 then
                        local moved = Sweep.dist2d(cx, cy, Sweep.lastCheckX, Sweep.lastCheckY)
                        if moved < 1.2 and curSpeedMs < 1.8 then
                            Sweep.stuckCount = Sweep.stuckCount + 1
                            Sweep.stuckDir = (Sweep.stuckDir < 0) and 128 or -128
                            Sweep.safeClearTasks()
                            Sweep.resetMotionState()
                            Sweep.stuckPhase = 1
                            Sweep.stuckTimer = now + 0.9
                            Sweep.lastAiLog = "Stuck #" .. tostring(Sweep.stuckCount) .. ", mundur"
                        else
                            Sweep.lastMoveCheckTime = now
                            Sweep.lastCheckX, Sweep.lastCheckY, Sweep.lastCheckZ = cx, cy, cz
                        end
                    end
                end

                if Sweep.stuckPhase == 0 then
                    local curHeading = getCarHeading and getCarHeading(car) or 0
                    local yawRate = Sweep.updateYawRate(curHeading, now)
                    local slipDeg = Sweep.computeSlipAngle(car, curHeading, curSpeedMs)
                    local upAngle, upCross = Sweep.computeUpcomingTurn(cx, cy, tx, ty, nx, ny)
                    Sweep.lastUpcomingAngle = upAngle

                    local directDiff = math.abs(Sweep.angleDiff(Sweep.headingToCoord(cx, cy, tx, ty), curHeading))
                    local targetSpdMs, turnReason = Sweep.computeTargetSpeed(
                        userSpeedMs, curSpeedMs, d2, cpRad, upAngle, directDiff, yawRate, slipDeg, now
                    )

                    if Sweep.driveMode == 1 then
                        local gDist = clamp(tonumber(Sweep.glideDist[0]) or 10, 5, 16)

                        if Sweep.finalGlideActive and (Sweep.finalGlideVersion ~= ver or d2 > gDist + 4.0) then
                            Sweep.resetGlideState()
                        end

                        if Sweep.sharpTurnActive then
                            if Sweep.sharpTurnVersion ~= ver or d2 <= 2.2 or d2 > 28.0 or directDiff <= 15.0 or (now - Sweep.sharpTurnStartTime) > 2.5 then
                                Sweep.resetSharpTurnState()
                                Sweep.sharpTurnCooldownUntil = now + 0.6
                                Sweep.pendingForceRetask = true
                                Sweep.lastAiLog = "Belok selesai -> AI lanjut"
                            end
                        end

                        if not Sweep.finalGlideActive and not Sweep.sharpTurnActive and d2 <= gDist and d2 > 1.5 and curSpeedMs < 2.2 and (now - Sweep.lastTaskIssueTime) > 0.8 then
                            if Sweep.isTaskActive then
                                Sweep.safeClearTasks()
                            end
                            Sweep.finalGlideActive = true
                            Sweep.finalGlideVersion = ver
                        end

                        if not Sweep.finalGlideActive and not Sweep.sharpTurnActive and Sweep.sharpTurnMode[0] and now >= Sweep.sharpTurnCooldownUntil then
                            if d2 <= 22.0 and d2 > 2.2 and directDiff >= 38.0 then
                                if d2 <= 12.0 or Sweep.isClearLOS(cx, cy, cz, tx, ty, tz) then
                                    if Sweep.isTaskActive then
                                        Sweep.safeClearTasks()
                                    end
                                    Sweep.sharpTurnActive = true
                                    Sweep.sharpTurnVersion = ver
                                    Sweep.sharpTurnStartTime = now
                                    Sweep.lastAiLog = "Belok tajam langsung!"
                                end
                            end
                        end

                        if Sweep.finalGlideActive then
                            local aimX, aimY = Sweep.computeRightLaneAim(cx, cy, cz, Sweep.segStartX, Sweep.segStartY, tx, ty, tz, cpRad, upAngle, upCross, true, curSpeedMs)
                            Sweep.applyDirectSteer(car, cx, cy, cz, aimX, aimY, math.min(targetSpdMs, 8.0), curSpeedMs, Sweep.sharpTurnMode[0])
                            Sweep.statusText = "Final Glide ke CP..."
                            Sweep.lastAiLog = "Dorong masuk CP"
                        elseif Sweep.sharpTurnActive then
                            local aimX, aimY = Sweep.computeRightLaneAim(cx, cy, cz, Sweep.segStartX, Sweep.segStartY, tx, ty, tz, cpRad, upAngle, upCross, true, curSpeedMs)
                            Sweep.applyDirectSteer(car, cx, cy, cz, aimX, aimY, targetSpdMs, curSpeedMs, true)
                            Sweep.statusText = "Belok Tajam Langsung!"
                        else
                            Sweep.lastAppliedLaneOff = 0
                            if Sweep.pendingForceRetask or Sweep.lastDrivenVersion ~= ver or (not Sweep.isTaskActive and (now - Sweep.lastTaskIssueTime) > 0.5) then
                                Sweep.pendingForceRetask = false
                                Sweep.lastDrivenVersion = ver
                                Sweep.resetStuckTracker(cx, cy, cz)
                                Sweep.releaseDriveKeys()
                                Sweep.issueDriveTask(car, tx, ty, tz, targetSpdMs, Sweep.drivingStyle)
                            elseif d2 > gDist and (now - Sweep.lastTaskIssueTime) > 6.0 then
                                Sweep.issueDriveTask(car, tx, ty, tz, targetSpdMs, Sweep.drivingStyle)
                            else
                                Sweep.applyDynamicCruiseSpeed(car, targetSpdMs, now)
                            end
                            Sweep.statusText = "AI (" .. tostring(turnReason) .. ")"
                        end
                    else
                        if Sweep.isTaskActive then
                            Sweep.safeClearTasks()
                        end
                        local isTurning = (directDiff >= 20) or (upAngle >= 28 and d2 < 26) or (yawRate >= 22)
                        local aimX, aimY = Sweep.computeRightLaneAim(cx, cy, cz, Sweep.segStartX, Sweep.segStartY, tx, ty, tz, cpRad, upAngle, upCross, isTurning, curSpeedMs)
                        local aimDiff = math.abs(Sweep.angleDiff(Sweep.headingToCoord(cx, cy, aimX, aimY), curHeading))
                        if aimDiff > directDiff then
                            targetSpdMs, turnReason = Sweep.computeTargetSpeed(
                                userSpeedMs, curSpeedMs, d2, cpRad, upAngle, aimDiff, yawRate, slipDeg, now
                            )
                        end
                        Sweep.applyDirectSteer(car, cx, cy, cz, aimX, aimY, targetSpdMs, curSpeedMs, Sweep.sharpTurnMode[0])
                        Sweep.statusText = "Direct (" .. tostring(turnReason) .. ")"
                    end
                end
            end
        end
    end
end

function Sweep.drawTab()
    imgui.Text("STATUS")
    if Sweep.enabled then
        imgui.TextColored(imgui.ImVec4(0.35, 1.0, 0.55, 1.0), "● ACTIVE - " .. Sweep.statusText)
    else
        imgui.TextColored(imgui.ImVec4(1.0, 0.35, 0.40, 1.0), "● DISABLED")
    end

    imgui.Spacing()

    if imgui.Button(
        Sweep.enabled and "TURN OFF##swtoggle" or "TURN ON##swtoggle",
        imgui.ImVec2(-1, 40 * AL_DPI_SCALE)
    ) then
        Sweep.toggle()
    end

    imgui.Spacing()
    imgui.Separator()

    imgui.TextColored(imgui.ImVec4(1.0, 0.38, 0.68, 1.0), "MODE AUTOPILOT")
    local halfW = (imgui.GetContentRegionAvail().x - 6 * AL_DPI_SCALE) / 2
    if drawSelectButton("AI Jalan (Rute)##swm1", Sweep.driveMode == 1, halfW, 28) then
        Sweep.driveMode = 1
        Sweep.resetMotionState()
        Sweep.pendingForceRetask = true
        Config.saveNow()
    end
    imgui.SameLine()
    if drawSelectButton("Direct Steer##swm2", Sweep.driveMode == 2, halfW, 28) then
        Sweep.driveMode = 2
        Sweep.resetMotionState()
        Sweep.pendingClearTask = true
        Config.saveNow()
    end

    if Sweep.driveMode == 1 then
        imgui.TextDisabled("Gaya Mengemudi AI:")
        local thirdW = (imgui.GetContentRegionAvail().x - 10 * AL_DPI_SCALE) / 3
        if drawSelectButton("Hindari##swds4", Sweep.drivingStyle == 4, thirdW, 28) then
            Sweep.drivingStyle = 4
            Sweep.pendingForceRetask = true
            Config.saveNow()
        end
        imgui.SameLine()
        if drawSelectButton("Terobos##swds2", Sweep.drivingStyle == 2, thirdW, 28) then
            Sweep.drivingStyle = 2
            Sweep.pendingForceRetask = true
            Config.saveNow()
        end
        imgui.SameLine()
        if drawSelectButton("Normal##swds0", Sweep.drivingStyle == 0, thirdW, 28) then
            Sweep.drivingStyle = 0
            Sweep.pendingForceRetask = true
            Config.saveNow()
        end
    end

    imgui.Spacing()
    imgui.Text("Kecepatan Lurus / Custom (m/s):")
    imgui.PushItemWidth(-1)
    if imgui.SliderInt("##swspeed", Sweep.speedSlider, 6, 30) then
        Sweep.pendingForceRetask = (Sweep.driveMode == 1)
        Config.markDirty()
    end
    if itemEditFinished() then
        Config.saveNow()
    end
    imgui.PopItemWidth()
    local estKmh = math.floor((tonumber(Sweep.speedSlider[0]) or 14) * 3.6)
    local limKmh = math.floor(Sweep.activeLimitMs * 3.6)
    imgui.TextDisabled("Target: " .. tostring(Sweep.speedSlider[0]) .. " m/s (~" .. tostring(estKmh) .. " km/h) | Aktual: " .. tostring(Sweep.currentSpeedKmh) .. " km/h")
    if Sweep.turnStateLabel == "LURUS" then
        imgui.TextColored(imgui.ImVec4(0.35, 1.0, 0.55, 1.0), string.format("Limit aktif: %.1f m/s (%d km/h) - %s", Sweep.activeLimitMs, limKmh, Sweep.turnStateLabel))
    else
        imgui.TextColored(imgui.ImVec4(1.0, 0.78, 0.28, 1.0), string.format("Limit aktif: %.1f m/s (%d km/h) - %s", Sweep.activeLimitMs, limKmh, Sweep.turnStateLabel))
    end

    imgui.Spacing()
    if imgui.Checkbox("Auto kurangi speed saat belok##swautocorner", Sweep.autoCornerSpeed) then
        Config.saveNow()
    end
    if Sweep.autoCornerSpeed[0] then
        imgui.Text("Batas speed belok tajam (%% target):")
        imgui.PushItemWidth(-1)
        if imgui.SliderInt("##swcornerpct", Sweep.cornerPctSlider, 25, 75) then
            Config.markDirty()
        end
        if itemEditFinished() then
            Config.saveNow()
        end
        imgui.PopItemWidth()
    end

    if imgui.Checkbox("Belok tajam langsung (tanpa ancang-ancang)##swsharpturn", Sweep.sharpTurnMode) then
        Config.saveNow()
    end
    if imgui.Checkbox("Jalan di sisi kanan##swrightlane", Sweep.rightLane) then
        Config.saveNow()
    end
    if Sweep.rightLane[0] then
        imgui.Text(string.format("Offset lajur kanan: %.1f m", (tonumber(Sweep.laneOffsetDm[0]) or 22) / 10.0))
        imgui.PushItemWidth(-1)
        if imgui.SliderInt("##swlaneoff", Sweep.laneOffsetDm, 5, 40) then
            Config.markDirty()
        end
        if itemEditFinished() then
            Config.saveNow()
        end
        imgui.PopItemWidth()
        if Sweep.driveMode == 1 and Sweep.drivingStyle == 2 then
            imgui.TextColored(imgui.ImVec4(1.0, 0.70, 0.30, 1.0), "Info: Terobos bisa memotong jalur; pakai Hindari/Normal.")
        end
    end

    if Sweep.driveMode == 1 then
        imgui.Text("Bantu arah dekat CP (m):")
        imgui.PushItemWidth(-1)
        if imgui.SliderInt("##swglide", Sweep.glideDist, 5, 16) then
            Config.markDirty()
        end
        if itemEditFinished() then
            Config.saveNow()
        end
        imgui.PopItemWidth()
    end

    imgui.Spacing()
    if imgui.Checkbox("Hanya mobil Sweeper (ID 574)##swonly", Sweep.onlySweeper) then
        Config.saveNow()
    end
    if imgui.Checkbox("Anti-Stuck otomatis##swantistuck", Sweep.antiStuck) then
        Config.saveNow()
    end
    if imgui.Checkbox("Fallback Waypoint Map (ungu)##swusewp", Sweep.useMapWaypoint) then
        Config.saveNow()
    end

    if imgui.Button("RESET CP & LEPAS KONTROL##swreset", imgui.ImVec2(-1, 28 * AL_DPI_SCALE)) then
        Sweep.pendingResetCP = true
    end

    imgui.Spacing()
    imgui.Separator()

    local vehInfo = "-"
    if Sweep.currentVehModel > 0 then
        vehInfo = "ID " .. tostring(Sweep.currentVehModel) .. (Sweep.currentVehModel == Sweep.MODEL_ID and " [SWEEPER]" or " [LAIN]")
    else
        vehInfo = "Belum naik mobil (sopir)"
    end
    imgui.TextDisabled("Mobil: " .. vehInfo)
    imgui.TextDisabled("CP Aktif: " .. tostring(Sweep.lastTargetSource) .. " | Jarak: " .. string.format("%.1f m", Sweep.currentDist))
    imgui.TextDisabled(string.format("Tikungan depan: %s | Offset: %.1f m", Sweep.lastUpcomingAngle > 0 and (tostring(math.floor(Sweep.lastUpcomingAngle + 0.5)) .. "°") or "-", Sweep.lastAppliedLaneOff))
    if Sweep.activeCP then
        imgui.TextDisabled(string.format("Koord: %.1f, %.1f, %.1f", Sweep.activeCP.x, Sweep.activeCP.y, Sweep.activeCP.z))
    end
    imgui.TextDisabled("CP Selesai: " .. tostring(Sweep.cpCompleted) .. " | Stuck: " .. tostring(Sweep.stuckCount))
    imgui.TextDisabled("Log: " .. tostring(Sweep.lastAiLog))
    if Sweep.errCount > 0 then
        imgui.TextColored(imgui.ImVec4(1.0, 0.40, 0.40, 1.0), "Err(" .. tostring(Sweep.errCount) .. "): " .. Fish.shortText(Sweep.lastErr, 36))
    end
end

-- ============================================================
-- MODUL 3: AUTO PILOT DRIVE (v1.1-beta - SMOOTH & ANTI-NABRAK)
-- ============================================================
Pilot = {
    enabled = false,
    targetMode = 1,   -- 1 = Auto (CP -> Marker), 2 = Cekpoin Saja, 3 = Marker Map Saja
    drivingStyle = 4, -- 4 = Hindari Mobil (Smooth), 0 = Normal Patuh, 2 = Stabil/Terobos

    speedSlider = ffi.new("int[1]", 18),      -- m/s (~65 km/h)
    cornerPctSlider = ffi.new("int[1]", 45),  -- % speed saat belok tajam
    smoothness = ffi.new("int[1]", 7),        -- 1..10 (makin tinggi makin halus gas/rem)
    brakeDist = ffi.new("int[1]", 14),        -- meter deteksi rintangan depan
    stopRadius = ffi.new("int[1]", 6),        -- meter radius berhenti Marker Map

    autoCorner = imgui.new.bool(true),
    antiCollision = imgui.new.bool(true),
    finalGlide = imgui.new.bool(true),
    antiStuck = imgui.new.bool(true),
    autoStopMarker = imgui.new.bool(true),

    -- Tracking target pasif
    activeCP = nil,
    cpVersion = 0,
    lastMarkerPos = nil,
    markerVersion = 0,
    arrivedMarker = false,

    lastDrivenVersion = -1,
    lastDrivenSource = "-",
    lastTargetSource = "-",
    lastTargetX = nil,
    lastTargetY = nil,
    lastTargetZ = nil,

    -- Status runtime & diagnostik
    statusText = "IDLE",
    lastLog = "-",
    cpCompleted = 0,
    stuckCount = 0,
    currentVehModel = 0,
    currentDist = 0,
    currentSpeedKmh = 0,
    activeLimitMs = 18,
    smoothedTargetMs = 0,
    driveStateLabel = "IDLE",
    obstacleState = "CLEAR",
    lastUpcomingAngle = 0,

    -- Kontrol dinamika & state internal
    isTaskActive = false,
    lastTaskIssueTime = 0,
    lastTaskSpeedMs = 0,
    lastAppliedCruiseMs = -1,
    lastCruiseApplyTime = 0,
    lastTickTime = 0,
    lastTickAt = 0,

    lastYawHeading = nil,
    lastYawTime = 0,
    smoothedYawRate = 0,
    turnHoldUntil = 0,

    brakingForObstacle = false,
    obsHitFrames = 0,
    obsWasBlocking = false,
    finalGlideActive = false,
    finalGlideVersion = -1,

    lastMoveCheckTime = 0,
    lastCheckX = 0,
    lastCheckY = 0,
    stuckPhase = 0,
    stuckTimer = 0,
    stuckDir = -128,

    pendingClearTask = false,
    pendingForceRetask = false,
    pendingReset = false,
    pendingBrakeUntil = 0,

    errCount = 0,
    lastErr = "-"
}

function Pilot.releaseDriveKeys()
    if not setGameKeyState then return end
    pcall(setGameKeyState, 0, 0)
    pcall(setGameKeyState, 14, 0)
    pcall(setGameKeyState, 16, 0)
    Pilot.brakingForObstacle = false
end

function Pilot.safeClearTasks()
    Pilot.releaseDriveKeys()
    if Pilot.isTaskActive and clearCharTasks then
        pcall(clearCharTasks, PLAYER_PED)
    end
    Pilot.isTaskActive = false
end

function Pilot.resetStuckTracker(cx, cy)
    Pilot.lastMoveCheckTime = os.clock()
    Pilot.lastCheckX = cx or 0
    Pilot.lastCheckY = cy or 0
    Pilot.stuckPhase = 0
    Pilot.stuckTimer = 0
end

function Pilot.resetMotionState()
    Pilot.lastYawHeading = nil
    Pilot.lastYawTime = 0
    Pilot.smoothedYawRate = 0
    Pilot.turnHoldUntil = 0
    Pilot.lastAppliedCruiseMs = -1
    Pilot.lastCruiseApplyTime = 0
    Pilot.smoothedTargetMs = 0
    Pilot.activeLimitMs = tonumber(Pilot.speedSlider[0]) or 18
    Pilot.driveStateLabel = "IDLE"
    Pilot.obstacleState = "CLEAR"
    Pilot.lastUpcomingAngle = 0
    Pilot.finalGlideActive = false
    Pilot.finalGlideVersion = -1
    Pilot.brakingForObstacle = false
    Pilot.obsHitFrames = 0
    Pilot.obsWasBlocking = false
    Pilot.lastTaskSpeedMs = 0
end

function Pilot.toggle()
    Pilot.enabled = not Pilot.enabled
    Pilot.lastDrivenVersion = -1
    Pilot.arrivedMarker = false
    Pilot.resetMotionState()
    if Pilot.enabled then
        if Sweep and Sweep.enabled then
            Sweep.turnOff()
        end
        Pilot.pendingBrakeUntil = 0
        Pilot.stuckCount = 0
        Pilot.stuckPhase = 0
        Pilot.lastMoveCheckTime = 0
        Pilot.pendingForceRetask = true
        Pilot.lastLog = "Auto Pilot aktif"
        if isSampAvailable and isSampAvailable() then
            sampAddChatMessage("[NekoHub Pilot] ON - Mode smooth & anti-nabrak aktif.", 0x59FF8C)
        end
    else
        Pilot.pendingClearTask = true
        Pilot.pendingBrakeUntil = os.clock() + 0.6
        Pilot.statusText = "IDLE"
        Pilot.lastLog = "Stop manual"
    end
end

function Pilot.turnOff(silentMsg)
    if Pilot.enabled then
        Pilot.enabled = false
        Pilot.lastDrivenVersion = -1
        Pilot.resetMotionState()
        Pilot.pendingClearTask = true
        Pilot.pendingBrakeUntil = os.clock() + 0.7
        Pilot.statusText = silentMsg or "IDLE"
        Pilot.lastLog = silentMsg or "Dihentikan"
    end
end

function Pilot.handleNewCheckpoint(x, y, z, radius, kind, nx, ny, nz)
    if not Sweep.isValidCoord(x, y, z) then return end
    local validNext = Sweep.isValidCoord(nx, ny, nz) and (Sweep.dist2d(x, y, nx, ny) > 2.0)
    local isDifferent = (not Pilot.activeCP) or (Sweep.dist2d(Pilot.activeCP.x, Pilot.activeCP.y, x, y) > 1.0)

    if isDifferent and Pilot.enabled and Pilot.activeCP and Pilot.lastDrivenSource == "CP" then
        Pilot.cpCompleted = Pilot.cpCompleted + 1
    end

    Pilot.activeCP = {
        x = x, y = y, z = z,
        radius = tonumber(radius) or 4.0,
        kind = kind,
        nx = validNext and nx or nil,
        ny = validNext and ny or nil,
        nz = validNext and nz or nil
    }
    if isDifferent then
        Pilot.cpVersion = Pilot.cpVersion + 1
        Pilot.finalGlideActive = false
        Pilot.pendingForceRetask = true
    end
end

function Pilot.handleDisableCheckpoint(kind)
    if Pilot.activeCP and Pilot.activeCP.kind == kind then
        Pilot.activeCP = nil
        if Pilot.enabled and Pilot.lastDrivenSource == "CP" then
            Pilot.cpCompleted = Pilot.cpCompleted + 1
        end
        Pilot.lastDrivenVersion = -1
        Pilot.finalGlideActive = false
        Pilot.pendingClearTask = true
        Pilot.pendingForceRetask = true
    end
end

function Pilot.getMarkerTarget(cz)
    if not getTargetBlipCoordinates then return nil end
    local ok, res, wx, wy, wz = pcall(getTargetBlipCoordinates)
    if not ok or not res or not Sweep.isValidCoord(wx, wy, wz) then
        Pilot.lastMarkerPos = nil
        Pilot.arrivedMarker = false
        return nil
    end

    local moved = (not Pilot.lastMarkerPos) or (Sweep.dist2d(Pilot.lastMarkerPos.x, Pilot.lastMarkerPos.y, wx, wy) > 4.0)
    local needZRefresh = (not moved) and Pilot.lastMarkerPos and (not Pilot.lastMarkerPos.zResolved)
    local gz = wz
    local zResolved = (math.abs(wz) >= 0.05)

    if (moved or needZRefresh) and math.abs(gz) < 0.05 then
        if getGroundZFor3dCoord then
            local okG, zFound = pcall(getGroundZFor3dCoord, wx, wy, 500.0)
            if okG and type(zFound) == "number" and zFound ~= 0 and zFound > -100 then
                gz = zFound
                zResolved = true
            else
                gz = cz or 0.0
            end
        else
            gz = cz or 0.0
        end
    elseif not moved and Pilot.lastMarkerPos and Pilot.lastMarkerPos.zResolved then
        gz = Pilot.lastMarkerPos.z
        zResolved = true
    end

    if moved then
        Pilot.lastMarkerPos = { x = wx, y = wy, z = gz, zResolved = zResolved }
        Pilot.markerVersion = Pilot.markerVersion + 1
        Pilot.arrivedMarker = false
        Pilot.pendingForceRetask = true
    elseif needZRefresh then
        Pilot.lastMarkerPos.z = gz
        Pilot.lastMarkerPos.zResolved = zResolved
        if zResolved then
            Pilot.pendingForceRetask = true
        end
    end

    if Pilot.arrivedMarker then
        return nil, nil, nil, nil, "ARRIVED_WP", 100000 + Pilot.markerVersion
    end

    local stopRad = clamp(tonumber(Pilot.stopRadius[0]) or 6, 3, 15)
    return wx, wy, gz, stopRad, "WAYPOINT", 100000 + Pilot.markerVersion
end

function Pilot.getTargetCoord(cz)
    local mode = Pilot.targetMode
    if mode == 1 or mode == 2 then
        if Pilot.activeCP and Sweep.isValidCoord(Pilot.activeCP.x, Pilot.activeCP.y, Pilot.activeCP.z) then
            return Pilot.activeCP.x, Pilot.activeCP.y, Pilot.activeCP.z,
                   Pilot.activeCP.radius or 4.0, Pilot.activeCP.kind, Pilot.cpVersion,
                   Pilot.activeCP.nx, Pilot.activeCP.ny, Pilot.activeCP.nz
        end
    end

    if mode == 1 or mode == 3 then
        local wx, wy, wz, rad, kind, ver = Pilot.getMarkerTarget(cz)
        if wx or kind == "ARRIVED_WP" then
            return wx, wy, wz, rad, kind, ver, nil, nil, nil
        end
    end

    return nil
end

function Pilot.updateYawRate(curHeading, now)
    if Pilot.lastYawHeading == nil or Pilot.lastYawTime == 0 then
        Pilot.lastYawHeading = curHeading
        Pilot.lastYawTime = now
        Pilot.smoothedYawRate = 0
        return 0
    end
    local dt = now - Pilot.lastYawTime
    if dt >= 0.04 then
        if dt <= 0.30 then
            local rawRate = math.abs(Sweep.angleDiff(curHeading, Pilot.lastYawHeading)) / dt
            Pilot.smoothedYawRate = Pilot.smoothedYawRate * 0.68 + rawRate * 0.32
        end
        Pilot.lastYawHeading = curHeading
        Pilot.lastYawTime = now
    end
    return Pilot.smoothedYawRate
end

function Pilot.computeForwardVec(car, curHeading, curSpeedMs)
    local hRad = math.rad(curHeading)
    local hfx, hfy = -math.sin(hRad), math.cos(hRad)
    local fx, fy = hfx, hfy

    if curSpeedMs >= 4.0 and getCarSpeedVector then
        local ok, vx, vy = pcall(getCarSpeedVector, car)
        if ok and type(vx) == "number" and type(vy) == "number" then
            local spd2d = math.sqrt(vx * vx + vy * vy)
            if spd2d >= 3.0 then
                local vfx, vfy = vx / spd2d, vy / spd2d
                fx = hfx * 0.45 + vfx * 0.55
                fy = hfy * 0.45 + vfy * 0.55
                local len = math.sqrt(fx * fx + fy * fy)
                if len > 0.001 then
                    fx, fy = fx / len, fy / len
                end
            end
        end
    end
    local rx, ry = fy, -fx
    return fx, fy, rx, ry
end

function Pilot.isClearPath(x1, y1, z1, x2, y2, z2)
    if not isLineOfSightClear then return true end
    local ok, clear = pcall(
        isLineOfSightClear,
        x1, y1, z1 + 1.0,
        x2, y2, z2 + 1.0,
        true, false, false, true, false
    )
    if ok and type(clear) == "boolean" then
        return clear
    end
    return true
end

function Pilot.checkForwardObstacle(car, cx, cy, cz, curHeading, curSpeedMs, model)
    if not Pilot.antiCollision[0] or not isLineOfSightClear then
        return "CLEAR"
    end

    local maxLook = clamp(tonumber(Pilot.brakeDist[0]) or 14, 6, 24)
    local dynLook = clamp(curSpeedMs * 1.15 + 3.0, 5.5, maxLook)
    local nearLook = math.max(3.8, dynLook * 0.45)

    local fx, fy, rx, ry = Pilot.computeForwardVec(car, curHeading, curSpeedMs)
    local frontOff = (model == 431) and 5.8 or 3.5
    local latOffsets = { 0.0, -0.85, 0.85 }

    -- 1. Cek kendaraan / pejalan kaki (objects=false agar tidak rem palsu di objek/prop)
    local zDyn = cz + ((model == 431) and 1.2 or 1.0)
    for i = 1, #latOffsets do
        local lat = latOffsets[i]
        local sx = cx + fx * frontOff + rx * lat
        local sy = cy + fy * frontOff + ry * lat
        local nx = cx + fx * (frontOff + nearLook) + rx * lat
        local ny = cy + fy * (frontOff + nearLook) + ry * lat

        local okN, clearN = pcall(isLineOfSightClear, sx, sy, zDyn, nx, ny, zDyn, false, true, true, false, false)
        if okN and clearN == false then
            return "NEAR"
        end
    end

    for i = 1, #latOffsets do
        local lat = latOffsets[i]
        local sx = cx + fx * (frontOff + nearLook) + rx * lat
        local sy = cy + fy * (frontOff + nearLook) + ry * lat
        local ex = cx + fx * (frontOff + dynLook) + rx * lat
        local ey = cy + fy * (frontOff + dynLook) + ry * lat

        local okF, clearF = pcall(isLineOfSightClear, sx, sy, zDyn, ex, ey, zDyn, false, true, true, false, false)
        if okF and clearF == false then
            return "FAR"
        end
    end

    -- 2. Cek dinding / bangunan jarak dekat (dengan koreksi tinggi tanah)
    local wallLook = math.min(nearLook, 8.0)
    local wsx, wsy = cx + fx * frontOff, cy + fy * frontOff
    local wex, wey = cx + fx * (frontOff + wallLook), cy + fy * (frontOff + wallLook)
    local wzStart = cz + 1.25
    local wzEnd = cz + 1.25
    if getGroundZFor3dCoord then
        local okG, gz = pcall(getGroundZFor3dCoord, wex, wey, cz + 10.0)
        if okG and type(gz) == "number" and gz ~= 0 and math.abs(gz - cz) < 4.0 then
            wzEnd = math.max(cz + 1.25, gz + 1.25)
        end
    end
    local okW, clearW = pcall(isLineOfSightClear, wsx, wsy, wzStart, wex, wey, wzEnd, true, false, false, false, false)
    if okW and clearW == false then
        return "WALL"
    end

    return "CLEAR"
end

function Pilot.computeDesiredSpeed(userSpeedMs, curSpeedMs, d2, cpRad, srcKind, upAngle, directDiff, yawRate, slipDeg, obsState, now)
    local target = userSpeedMs
    local reason = "LURUS"
    local minFloor = math.min(userSpeedMs, 5.0)

    -- 1. Tikungan (proaktif + reaktif)
    if Pilot.autoCorner[0] then
        local pct = clamp((tonumber(Pilot.cornerPctSlider[0]) or 45) / 100.0, 0.25, 0.80)
        local cornerCap = userSpeedMs
        local turningNow = false

        if upAngle >= 22 then
            local cs
            if upAngle < 45 then
                cs = math.max(minFloor, userSpeedMs * math.max(pct, 0.72))
            elseif upAngle < 75 then
                cs = math.max(minFloor, userSpeedMs * math.max(pct, 0.54))
            elseif upAngle < 115 then
                cs = math.max(minFloor, math.min(userSpeedMs * pct, 9.0))
            else
                cs = math.max(minFloor, math.min(userSpeedMs * pct * 0.80, 6.8))
            end
            cs = math.min(cs, userSpeedMs)

            local refV = math.max(curSpeedMs, userSpeedMs * 0.88)
            local stopMargin = (cpRad or 4.0) + 6.0
            local brakeD = stopMargin + math.max(5.0, (math.max(0, refV * refV - cs * cs) / 9.0))

            if d2 <= stopMargin then
                cornerCap = math.min(cornerCap, cs)
                reason = string.format("TIKUNGAN %d°", math.floor(upAngle + 0.5))
                turningNow = true
            elseif d2 <= brakeD then
                local t = clamp((d2 - stopMargin) / math.max(1.0, brakeD - stopMargin), 0.0, 1.0)
                local rampSpd = math.sqrt(cs * cs + (userSpeedMs * userSpeedMs - cs * cs) * t)
                cornerCap = math.min(cornerCap, rampSpd)
                reason = string.format("REM %d°", math.floor(upAngle + 0.5))
                turningNow = true
            end
        end

        if d2 <= 32.0 then
            if directDiff >= 65 then
                cornerCap = math.min(cornerCap, math.max(minFloor, math.min(userSpeedMs * pct * 0.85, 7.0)))
                reason = "BELOK TAJAM"
                turningNow = true
            elseif directDiff >= 35 then
                cornerCap = math.min(cornerCap, math.max(minFloor, math.min(userSpeedMs * pct, 9.0)))
                reason = "BELOK"
                turningNow = true
            elseif directDiff >= 18 then
                cornerCap = math.min(cornerCap, math.max(minFloor, userSpeedMs * math.max(pct, 0.72)))
                reason = "KURVA"
                turningNow = true
            end
        end

        if yawRate >= 48 then
            local cs = math.max(minFloor, math.min(userSpeedMs * pct, 8.0))
            if cs < cornerCap then
                cornerCap = cs
                reason = "BELOK TAJAM"
            end
            turningNow = true
        elseif yawRate >= 26 then
            local cs = math.max(minFloor, userSpeedMs * math.max(pct, 0.58))
            if cs < cornerCap then
                cornerCap = cs
                reason = "BELOK HALUS"
            end
            turningNow = true
        elseif yawRate >= 13 then
            local cs = math.max(minFloor, userSpeedMs * math.max(pct, 0.78))
            if cs < cornerCap then
                cornerCap = cs
                reason = "KURVA HALUS"
            end
            turningNow = true
        end

        if slipDeg >= 12 then
            local cs = math.max(minFloor, math.min(userSpeedMs * pct, 7.5))
            if cs < cornerCap then
                cornerCap = cs
                reason = "ANTI-SLIP"
            end
            turningNow = true
        end

        if turningNow then
            Pilot.turnHoldUntil = now + 0.25
            target = cornerCap
        elseif now < Pilot.turnHoldUntil and Pilot.activeLimitMs < userSpeedMs then
            target = math.min(userSpeedMs, Pilot.activeLimitMs + 1.2)
            reason = "TAHAN BELOK"
        end
    else
        reason = "MANUAL"
    end

    -- 2. Perlambatan mendekati Marker Map (berhenti mulus)
    if srcKind == "WAYPOINT" then
        local stopRad = clamp(tonumber(Pilot.stopRadius[0]) or 6, 3, 15)
        if d2 <= stopRad + 35.0 then
            local remDist = math.max(0.0, d2 - stopRad)
            local arrCap = math.max(2.5, math.sqrt(2.0 * 3.0 * remDist))
            if arrCap < target then
                target = arrCap
                reason = "MENDEKATI MARKER"
            end
        end
    end

    -- 3. Rem anti-nabrak dari raycast depan
    if obsState == "NEAR" or obsState == "WALL" then
        target = 0.0
        reason = (obsState == "WALL") and "REM DINDING" or "ANTI-NABRAK"
    elseif obsState == "FAR" then
        local safeCap = math.min(userSpeedMs * 0.45, 7.5)
        if safeCap < target then
            target = safeCap
            reason = "JAGA JARAK"
        end
    end

    return target, reason
end

function Pilot.rampSpeed(rawTargetMs, dt)
    if rawTargetMs <= 0.01 then
        Pilot.smoothedTargetMs = 0.0
        return 0.0
    end
    local smooth = clamp(tonumber(Pilot.smoothness[0]) or 7, 1, 10)
    local accelRate = 13.0 - (smooth * 0.95) -- 1=12.05, 7=6.35, 10=3.5 m/s^2
    local decelRate = accelRate * 2.1

    if Pilot.smoothedTargetMs <= 0.01 then
        Pilot.smoothedTargetMs = math.min(rawTargetMs, math.max(3.5, accelRate * dt))
    elseif rawTargetMs > Pilot.smoothedTargetMs then
        Pilot.smoothedTargetMs = math.min(rawTargetMs, Pilot.smoothedTargetMs + accelRate * dt)
    else
        Pilot.smoothedTargetMs = math.max(rawTargetMs, Pilot.smoothedTargetMs - decelRate * dt)
    end
    return Pilot.smoothedTargetMs
end

function Pilot.issueDriveTask(car, tx, ty, tz, speedMs, style)
    if not car or not doesVehicleExist(car) then return false end

    local model = 0
    if getCarModel then
        local okM, m = pcall(getCarModel, car)
        if okM and m then model = m end
    end

    local safeSpeed = math.max(tonumber(speedMs) or 10.0, 2.0)
    if taskCarDriveToCoord then
        local ok = pcall(taskCarDriveToCoord, PLAYER_PED, car, tx, ty, tz, safeSpeed, 0, model, style)
        if ok then
            if setCarCruiseSpeed then pcall(setCarCruiseSpeed, car, safeSpeed) end
            Pilot.isTaskActive = true
            Pilot.lastTaskIssueTime = os.clock()
            Pilot.lastTaskSpeedMs = safeSpeed
            Pilot.lastAppliedCruiseMs = safeSpeed
            Pilot.lastCruiseApplyTime = Pilot.lastTaskIssueTime
            Pilot.lastLog = string.format("AI OK (%d km/h | %.1f m/s)", math.floor(safeSpeed * 3.6 + 0.5), safeSpeed)
            return true
        end
    end

    if carGotoCoordinates then
        if setCarDrivingStyle then pcall(setCarDrivingStyle, car, style) end
        if setCarCruiseSpeed then pcall(setCarCruiseSpeed, car, safeSpeed) end
        local ok = pcall(carGotoCoordinates, car, tx, ty, tz)
        if ok then
            Pilot.isTaskActive = true
            Pilot.lastTaskIssueTime = os.clock()
            Pilot.lastTaskSpeedMs = safeSpeed
            Pilot.lastAppliedCruiseMs = safeSpeed
            Pilot.lastCruiseApplyTime = Pilot.lastTaskIssueTime
            Pilot.lastLog = string.format("CarGoto OK (%d km/h)", math.floor(safeSpeed * 3.6 + 0.5))
            return true
        end
    end

    Pilot.lastLog = "Task AI gagal"
    return false
end

function Pilot.applyCruiseSpeed(car, targetMs, now)
    if not setCarCruiseSpeed or not car or not doesVehicleExist(car) then return end
    local delta = math.abs(targetMs - Pilot.lastAppliedCruiseMs)
    if Pilot.lastAppliedCruiseMs < 0 or delta >= 0.25 or (now - Pilot.lastCruiseApplyTime) >= 0.12 then
        pcall(setCarCruiseSpeed, car, math.max(0.0, targetMs))
        Pilot.lastAppliedCruiseMs = targetMs
        Pilot.lastCruiseApplyTime = now
    end
end

function Pilot.applyGentleGlide(car, cx, cy, aimX, aimY, targetSpdMs, curSpeedMs)
    if not setGameKeyState or not getCarHeading then return end
    local curHeading = getCarHeading(car)
    local targetHeading = Sweep.headingToCoord(cx, cy, aimX, aimY)
    local diff = Sweep.angleDiff(targetHeading, curHeading)
    local absDiff = math.abs(diff)

    local steer = 0
    if absDiff > 4.0 then
        local mag = 128
        if absDiff < 22 then
            mag = clamp(math.floor(32 + (absDiff - 4.0) / 18.0 * 96), 32, 128)
        end
        steer = (diff > 0) and -mag or mag
    end

    local gas = 0
    local brake = 0
    if curSpeedMs > targetSpdMs + 1.0 then
        brake = 180
    elseif curSpeedMs < targetSpdMs then
        gas = 220
    end

    pcall(setGameKeyState, 0, steer)
    pcall(setGameKeyState, 16, gas)
    pcall(setGameKeyState, 14, brake)
end

function Pilot.tick()
    local now = os.clock()
    local dt = clamp(now - ((Pilot.lastTickTime > 0) and Pilot.lastTickTime or now), 0.01, 0.25)
    Pilot.lastTickTime = now

    if Pilot.pendingReset then
        Pilot.pendingReset = false
        Pilot.activeCP = nil
        Pilot.lastMarkerPos = nil
        Pilot.arrivedMarker = false
        Pilot.lastDrivenVersion = -1
        Pilot.lastDrivenSource = "-"
        Pilot.lastTargetSource = "-"
        Pilot.lastTargetX, Pilot.lastTargetY, Pilot.lastTargetZ = nil, nil, nil
        Pilot.stuckPhase = 0
        Pilot.resetMotionState()
        Pilot.safeClearTasks()
        Pilot.statusText = "Target direset"
        Pilot.lastLog = "Reset manual"
    end

    if Pilot.pendingClearTask then
        Pilot.pendingClearTask = false
        Pilot.safeClearTasks()
    end

    -- Rem berhenti halus setelah dimatikan / sampai tujuan
    if not Pilot.enabled and Pilot.pendingBrakeUntil > 0 then
        if now < Pilot.pendingBrakeUntil then
            if (not Sweep or not Sweep.enabled) and isCharInAnyCar(PLAYER_PED) and setGameKeyState then
                local car = storeCarCharIsInNoSave(PLAYER_PED)
                if car and doesVehicleExist(car) and getCarSpeed(car) > 1.0 then
                    pcall(setGameKeyState, 14, 220)
                else
                    pcall(setGameKeyState, 14, 0)
                    Pilot.pendingBrakeUntil = 0
                end
            else
                Pilot.pendingBrakeUntil = 0
            end
        else
            if (not Sweep or not Sweep.enabled) and setGameKeyState then
                pcall(setGameKeyState, 14, 0)
            end
            Pilot.pendingBrakeUntil = 0
        end
    end

    local car = nil
    local isDriver = false
    if isCharInAnyCar(PLAYER_PED) then
        local c = storeCarCharIsInNoSave(PLAYER_PED)
        if c and doesVehicleExist(c) and getDriverOfCar(c) == PLAYER_PED then
            car = c
            isDriver = true
            Pilot.currentVehModel = getCarModel(c)
            Pilot.currentSpeedKmh = math.floor(getCarSpeed(c) * 3.6 + 0.5)
        else
            Pilot.currentVehModel = 0
            Pilot.currentSpeedKmh = 0
        end
    else
        Pilot.currentVehModel = 0
        Pilot.currentSpeedKmh = 0
    end

    if not Pilot.enabled then return end

    if not isDriver then
        if Pilot.isTaskActive then Pilot.safeClearTasks() end
        Pilot.resetMotionState()
        Pilot.statusText = "Masuk kursi sopir dulu"
        return
    end

    local cx, cy, cz = getCarCoordinates(car)
    local curSpeedMs = getCarSpeed(car)
    local tx, ty, tz, cpRad, srcKind, ver, nx, ny = Pilot.getTargetCoord(cz)

    if srcKind == "ARRIVED_WP" then
        if Pilot.isTaskActive then Pilot.safeClearTasks() end
        Pilot.resetMotionState()
        Pilot.lastTargetSource = "WAYPOINT"
        Pilot.currentDist = 0
        Pilot.statusText = "Sampai Marker (parkir)"
        Pilot.driveStateLabel = "SAMPAI"
        return
    end

    if not tx then
        if Pilot.isTaskActive then Pilot.safeClearTasks() end
        Pilot.resetMotionState()
        Pilot.lastTargetSource = "-"
        Pilot.currentDist = 0
        Pilot.lastTargetX, Pilot.lastTargetY, Pilot.lastTargetZ = nil, nil, nil
        if Pilot.targetMode == 2 then
            Pilot.statusText = "Menunggu Cekpoin..."
        elseif Pilot.targetMode == 3 then
            Pilot.statusText = "Pasang Marker di Map!"
        else
            Pilot.statusText = "Menunggu CP / Marker..."
        end
        return
    end

    Pilot.lastTargetSource = srcKind
    Pilot.lastTargetX, Pilot.lastTargetY, Pilot.lastTargetZ = tx, ty, tz
    local d2 = Sweep.dist2d(cx, cy, tx, ty)
    local d3 = Sweep.dist3d(cx, cy, cz, tx, ty, tz)
    Pilot.currentDist = d3

    local stopRad = clamp(tonumber(Pilot.stopRadius[0]) or 6, 3, 15)

    -- Cek sampai di Marker Map
    if srcKind == "WAYPOINT" and d2 <= stopRad then
        Pilot.safeClearTasks()
        Pilot.resetMotionState()
        Pilot.arrivedMarker = true
        Pilot.pendingBrakeUntil = now + 0.9
        Pilot.driveStateLabel = "SAMPAI"
        Pilot.lastLog = "Tiba di Marker Map"
        if isSampAvailable and isSampAvailable() then
            sampAddChatMessage("[NekoHub Pilot] Sampai di tujuan Marker Map!", 0x59FF8C)
        end
        if Pilot.autoStopMarker[0] then
            Pilot.turnOff("Sampai Marker (Auto OFF)")
        else
            Pilot.statusText = "Sampai Marker (parkir)"
        end
        return
    end

    -- Fase manuver Anti-Stuck
    if Pilot.stuckPhase == 1 then
        Pilot.statusText = "Anti-Stuck (mundur)..."
        Pilot.driveStateLabel = "MUNDUR"
        if setGameKeyState then
            pcall(setGameKeyState, 16, 0)
            pcall(setGameKeyState, 14, 230)
            pcall(setGameKeyState, 0, Pilot.stuckDir)
        end
        if now >= Pilot.stuckTimer then
            Pilot.releaseDriveKeys()
            Pilot.stuckPhase = 2
            Pilot.stuckTimer = now + 0.25
        end
        return
    elseif Pilot.stuckPhase == 2 then
        Pilot.statusText = "Anti-Stuck (lanjut)..."
        if now >= Pilot.stuckTimer then
            Pilot.resetStuckTracker(cx, cy)
            Pilot.finalGlideActive = false
            Pilot.pendingForceRetask = true
        end
        return
    end

    local curHeading = getCarHeading and getCarHeading(car) or 0
    local yawRate = Pilot.updateYawRate(curHeading, now)
    local slipDeg = Sweep.computeSlipAngle(car, curHeading, curSpeedMs)
    local upAngle = Sweep.computeUpcomingTurn(cx, cy, tx, ty, nx, ny)
    Pilot.lastUpcomingAngle = upAngle
    local directDiff = math.abs(Sweep.angleDiff(Sweep.headingToCoord(cx, cy, tx, ty), curHeading))

    -- Deteksi rintangan depan (debounce 3 frame ~60ms agar tidak glitch 1 frame)
    local rawObs = Pilot.checkForwardObstacle(car, cx, cy, cz, curHeading, curSpeedMs, Pilot.currentVehModel)
    local obsState = rawObs
    if rawObs == "NEAR" or rawObs == "WALL" then
        Pilot.obsHitFrames = Pilot.obsHitFrames + 1
        if Pilot.obsHitFrames < 3 then
            obsState = "CLEAR"
        end
    else
        Pilot.obsHitFrames = 0
    end
    Pilot.obstacleState = obsState

    -- Anti-Stuck cerdas (beri kesempatan 1x retry task di 2.2s sebelum mundur di 4.5s)
    if Pilot.antiStuck[0] and d2 > (stopRad + 2.0) then
        local waitLimit = (obsState == "WALL") and 2.5 or ((obsState ~= "CLEAR") and 6.0 or 4.5)
        if Pilot.lastMoveCheckTime == 0 then
            Pilot.resetStuckTracker(cx, cy)
        elseif (now - Pilot.lastMoveCheckTime) >= waitLimit then
            local moved = Sweep.dist2d(cx, cy, Pilot.lastCheckX, Pilot.lastCheckY)
            if moved < 1.2 and curSpeedMs < 1.5 then
                Pilot.stuckCount = Pilot.stuckCount + 1
                Pilot.stuckDir = (Pilot.stuckDir < 0) and 128 or -128
                Pilot.safeClearTasks()
                Pilot.resetMotionState()
                Pilot.stuckPhase = 1
                Pilot.stuckTimer = now + 1.0
                Pilot.lastLog = "Stuck #" .. tostring(Pilot.stuckCount) .. ", mundur"
                return
            else
                Pilot.lastMoveCheckTime = now
                Pilot.lastCheckX, Pilot.lastCheckY = cx, cy
            end
        end
    end

    local userSpeedMs = clamp(tonumber(Pilot.speedSlider[0]) or 18, 5, 45)
    local rawTargetMs, driveReason = Pilot.computeDesiredSpeed(
        userSpeedMs, curSpeedMs, d2, cpRad, srcKind, upAngle, directDiff, yawRate, slipDeg, obsState, now
    )
    Pilot.driveStateLabel = driveReason

    -- Eksekusi rem darurat / re-task begitu jalur kembali kosong
    if obsState == "NEAR" or obsState == "WALL" then
        if setGameKeyState then
            pcall(setGameKeyState, 16, 0)
            pcall(setGameKeyState, 14, (curSpeedMs > 1.0) and 255 or 120)
            Pilot.brakingForObstacle = true
        end
        Pilot.obsWasBlocking = true
        Pilot.smoothedTargetMs = 0.0
        Pilot.activeLimitMs = 0.0
        Pilot.applyCruiseSpeed(car, 0.0, now)
        Pilot.statusText = driveReason
        return
    elseif Pilot.brakingForObstacle or Pilot.obsWasBlocking then
        if setGameKeyState then
            pcall(setGameKeyState, 14, 0)
        end
        Pilot.brakingForObstacle = false
        Pilot.obsWasBlocking = false
        Pilot.pendingForceRetask = true
    end

    -- Final Glide opsional untuk CP di pinggir jalan (tidak untuk Marker)
    if Pilot.finalGlideActive and (srcKind == "WAYPOINT" or Pilot.finalGlideVersion ~= ver or d2 > 14.0 or obsState ~= "CLEAR") then
        Pilot.finalGlideActive = false
        Pilot.finalGlideVersion = -1
        Pilot.pendingForceRetask = true
    end

    if not Pilot.finalGlideActive and Pilot.finalGlide[0] and srcKind ~= "WAYPOINT" and obsState == "CLEAR" then
        if d2 <= 10.5 and d2 > 1.8 and curSpeedMs < 2.2 and (now - Pilot.lastTaskIssueTime) > 1.0 then
            if Pilot.isClearPath(cx, cy, cz, tx, ty, tz) then
                if Pilot.isTaskActive then Pilot.safeClearTasks() end
                Pilot.finalGlideActive = true
                Pilot.finalGlideVersion = ver
            end
        end
    end

    if Pilot.finalGlideActive then
        Pilot.applyGentleGlide(car, cx, cy, tx, ty, math.min(rawTargetMs, 6.0), curSpeedMs)
        Pilot.activeLimitMs = math.min(rawTargetMs, 6.0)
        Pilot.statusText = "Glide masuk CP..."
        return
    end

    local srcTag = (srcKind == "WAYPOINT") and "WP" or "CP"
    local isNewOrForced = Pilot.pendingForceRetask or (Pilot.lastDrivenVersion ~= ver)
    local isStallRetry = (d2 > 15.0 and curSpeedMs < 1.2 and obsState == "CLEAR" and (now - Pilot.lastTaskIssueTime) > 2.2)
    local isSpeedJump = (obsState == "CLEAR" and Pilot.lastTaskSpeedMs > 0 and math.abs(rawTargetMs - Pilot.lastTaskSpeedMs) >= 3.0 and (now - Pilot.lastTaskIssueTime) > 1.5)

    if isNewOrForced
        or (not Pilot.isTaskActive and (now - Pilot.lastTaskIssueTime) > 0.6)
        or isStallRetry
        or isSpeedJump
    then
        Pilot.pendingForceRetask = false
        Pilot.lastDrivenVersion = ver
        Pilot.lastDrivenSource = srcTag
        if isNewOrForced then
            Pilot.resetStuckTracker(cx, cy)
        end
        Pilot.releaseDriveKeys()
        -- Kirim kecepatan target penuh agar task tidak terkunci di 3.5 m/s
        local taskSpd = (srcKind == "WAYPOINT") and math.max(rawTargetMs, 2.5) or math.max(rawTargetMs, 5.0)
        Pilot.smoothedTargetMs = taskSpd
        Pilot.activeLimitMs = taskSpd
        Pilot.issueDriveTask(car, tx, ty, tz, taskSpd, Pilot.drivingStyle)
    else
        local smoothMs = Pilot.rampSpeed(rawTargetMs, dt)
        Pilot.activeLimitMs = smoothMs
        Pilot.applyCruiseSpeed(car, smoothMs, now)
    end

    Pilot.statusText = (srcKind == "WAYPOINT" and "Ke Marker" or "Ke CP") .. " (" .. tostring(driveReason) .. ")"
end

function Pilot.drawTab()
    imgui.Text("STATUS")
    if Pilot.enabled then
        imgui.TextColored(imgui.ImVec4(0.35, 1.0, 0.55, 1.0), "● ACTIVE - " .. Pilot.statusText)
    else
        imgui.TextColored(imgui.ImVec4(1.0, 0.35, 0.40, 1.0), "● DISABLED (" .. Pilot.statusText .. ")")
    end

    imgui.Spacing()

    if imgui.Button(
        Pilot.enabled and "TURN OFF##pltoggle" or "TURN ON##pltoggle",
        imgui.ImVec2(-1, 40 * AL_DPI_SCALE)
    ) then
        Pilot.toggle()
    end

    imgui.Spacing()
    imgui.Separator()

    imgui.TextColored(imgui.ImVec4(1.0, 0.38, 0.68, 1.0), "TARGET & GAYA MENGEMUDI")
    local sp = imgui.GetStyle().ItemSpacing.x
    local thirdW = (imgui.GetContentRegionAvail().x - sp * 2) / 3

    imgui.TextDisabled("Sumber Target:")
    if drawSelectButton("Auto##pltm1", Pilot.targetMode == 1, thirdW, 28) then
        Pilot.targetMode = 1
        Pilot.arrivedMarker = false
        Pilot.pendingForceRetask = true
        Config.saveNow()
    end
    imgui.SameLine()
    if drawSelectButton("Cekpoin##pltm2", Pilot.targetMode == 2, thirdW, 28) then
        Pilot.targetMode = 2
        Pilot.pendingForceRetask = true
        Config.saveNow()
    end
    imgui.SameLine()
    if drawSelectButton("Marker Map##pltm3", Pilot.targetMode == 3, thirdW, 28) then
        Pilot.targetMode = 3
        Pilot.arrivedMarker = false
        Pilot.pendingForceRetask = true
        Config.saveNow()
    end

    imgui.TextDisabled("Gaya AI Jalan:")
    if drawSelectButton("Hindari (4)##plds4", Pilot.drivingStyle == 4, thirdW, 28) then
        Pilot.drivingStyle = 4
        Pilot.pendingForceRetask = true
        Config.saveNow()
    end
    imgui.SameLine()
    if drawSelectButton("Patuh (0)##plds0", Pilot.drivingStyle == 0, thirdW, 28) then
        Pilot.drivingStyle = 0
        Pilot.pendingForceRetask = true
        Config.saveNow()
    end
    imgui.SameLine()
    if drawSelectButton("Stabil (2)##plds2", Pilot.drivingStyle == 2, thirdW, 28) then
        Pilot.drivingStyle = 2
        Pilot.pendingForceRetask = true
        Config.saveNow()
    end
    imgui.TextDisabled("Rekomendasi: Hindari (4) — paling mulus & anti-nabrak.")

    imgui.Spacing()
    imgui.Separator()

    imgui.TextColored(imgui.ImVec4(1.0, 0.38, 0.68, 1.0), "KECEPATAN & BELOKAN SMOOTH")
    imgui.TextDisabled("Preset Cepat:")
    if drawSelectButton("Santai 40##plpre1", Pilot.speedSlider[0] == 11, thirdW, 26) then
        Pilot.speedSlider[0] = 11
        Pilot.pendingForceRetask = true
        Config.saveNow()
    end
    imgui.SameLine()
    if drawSelectButton("Normal 70##plpre2", Pilot.speedSlider[0] == 19, thirdW, 26) then
        Pilot.speedSlider[0] = 19
        Pilot.pendingForceRetask = true
        Config.saveNow()
    end
    imgui.SameLine()
    if drawSelectButton("Cepat 110##plpre3", Pilot.speedSlider[0] == 31, thirdW, 26) then
        Pilot.speedSlider[0] = 31
        Pilot.pendingForceRetask = true
        Config.saveNow()
    end

    imgui.Text("Kecepatan Lurus Custom (m/s):")
    imgui.PushItemWidth(-1)
    if imgui.SliderInt("##plspeed", Pilot.speedSlider, 5, 45) then
        Config.markDirty()
    end
    if itemEditFinished() then
        Pilot.pendingForceRetask = true
        Config.saveNow()
    end
    imgui.PopItemWidth()

    local estKmh = math.floor((tonumber(Pilot.speedSlider[0]) or 18) * 3.6 + 0.5)
    local limKmh = math.floor(Pilot.activeLimitMs * 3.6 + 0.5)
    imgui.TextDisabled(string.format("Target: %d m/s (~%d km/h) | Aktual: %d km/h", Pilot.speedSlider[0], estKmh, Pilot.currentSpeedKmh))
    if Pilot.driveStateLabel == "LURUS" then
        imgui.TextColored(imgui.ImVec4(0.35, 1.0, 0.55, 1.0), string.format("Limit aktif: %.1f m/s (%d km/h) - %s", Pilot.activeLimitMs, limKmh, Pilot.driveStateLabel))
    elseif Pilot.driveStateLabel == "ANTI-NABRAK" or Pilot.driveStateLabel == "REM DINDING" then
        imgui.TextColored(imgui.ImVec4(1.0, 0.35, 0.35, 1.0), string.format("Limit aktif: %.1f m/s (%d km/h) - %s", Pilot.activeLimitMs, limKmh, Pilot.driveStateLabel))
    else
        imgui.TextColored(imgui.ImVec4(1.0, 0.78, 0.28, 1.0), string.format("Limit aktif: %.1f m/s (%d km/h) - %s", Pilot.activeLimitMs, limKmh, Pilot.driveStateLabel))
    end

    imgui.Text("Kehalusan Gas & Rem (1=responsif, 10=sangat halus):")
    imgui.PushItemWidth(-1)
    if imgui.SliderInt("##plsmooth", Pilot.smoothness, 1, 10) then
        Config.markDirty()
    end
    if itemEditFinished() then
        Config.saveNow()
    end
    imgui.PopItemWidth()

    if imgui.Checkbox("Auto kurangi speed saat belok##plautocorner", Pilot.autoCorner) then
        Config.saveNow()
    end
    if Pilot.autoCorner[0] then
        imgui.Text("Batas speed belok tajam (%% target):")
        imgui.PushItemWidth(-1)
        if imgui.SliderInt("##plcornerpct", Pilot.cornerPctSlider, 25, 80) then
            Config.markDirty()
        end
        if itemEditFinished() then
            Config.saveNow()
        end
        imgui.PopItemWidth()
    end

    imgui.Spacing()
    imgui.Separator()

    imgui.TextColored(imgui.ImVec4(1.0, 0.38, 0.68, 1.0), "KEAMANAN & ANTI-NABRAK")
    if imgui.Checkbox("Rem Anti-Nabrak (Raycast Depan)##planticol", Pilot.antiCollision) then
        Config.saveNow()
    end
    if Pilot.antiCollision[0] then
        imgui.Text("Jarak aman deteksi depan (m):")
        imgui.PushItemWidth(-1)
        if imgui.SliderInt("##plbrakedist", Pilot.brakeDist, 6, 24) then
            Config.markDirty()
        end
        if itemEditFinished() then
            Config.saveNow()
        end
        imgui.PopItemWidth()
    end

    if imgui.Checkbox("Auto OFF saat sampai Marker Map##plautostop", Pilot.autoStopMarker) then
        Config.saveNow()
    end
    imgui.Text("Radius berhenti Marker Map (m):")
    imgui.PushItemWidth(-1)
    if imgui.SliderInt("##plstoprad", Pilot.stopRadius, 3, 15) then
        Config.markDirty()
    end
    if itemEditFinished() then
        Config.saveNow()
    end
    imgui.PopItemWidth()

    if imgui.Checkbox("Bantu masuk CP dekat (Final Glide)##plglide", Pilot.finalGlide) then
        Config.saveNow()
    end
    if imgui.Checkbox("Anti-Stuck otomatis##plantistuck", Pilot.antiStuck) then
        Config.saveNow()
    end

    if imgui.Button("RESET TARGET & LEPAS KONTROL##plreset", imgui.ImVec2(-1, 28 * AL_DPI_SCALE)) then
        Pilot.pendingReset = true
    end

    imgui.Spacing()
    imgui.Separator()

    local vehInfo = (Pilot.currentVehModel > 0) and ("ID " .. tostring(Pilot.currentVehModel) .. " [SOPIR]") or "Belum naik kendaraan"
    imgui.TextDisabled("Mobil: " .. vehInfo)
    imgui.TextDisabled(string.format("Target: %s | Jarak: %.1f m", tostring(Pilot.lastTargetSource), Pilot.currentDist))
    imgui.TextDisabled(string.format("Depan: %s | Tikungan: %s", tostring(Pilot.obstacleState), Pilot.lastUpcomingAngle > 0 and (tostring(math.floor(Pilot.lastUpcomingAngle + 0.5)) .. "°") or "-"))
    if Pilot.lastTargetX then
        imgui.TextDisabled(string.format("Koord: %.1f, %.1f, %.1f", Pilot.lastTargetX, Pilot.lastTargetY, Pilot.lastTargetZ))
    end
    imgui.TextDisabled("CP Selesai: " .. tostring(Pilot.cpCompleted) .. " | Stuck: " .. tostring(Pilot.stuckCount))
    imgui.TextDisabled("Log: " .. tostring(Pilot.lastLog))
    if Pilot.errCount > 0 then
        imgui.TextColored(imgui.ImVec4(1.0, 0.40, 0.40, 1.0), "Err(" .. tostring(Pilot.errCount) .. "): " .. Fish.shortText(Pilot.lastErr, 36))
    end
end

-- ============================================================
-- AUTO-SAVE KONFIGURASI (SETTINGAN SAJA, ON/OFF DEFAULT OFF)
-- ============================================================
local function parseBoolStr(val, defaultVal)
    local s = trim(val):lower()
    if s == "true" or s == "1" then return true end
    if s == "false" or s == "0" then return false end
    return defaultVal
end

local function parseIntClamped(val, defaultVal, lo, hi)
    local n = tonumber(trim(val))
    if not n then return defaultVal end
    n = math.floor(n + 0.5)
    return clamp(n, lo, hi)
end

local function setFishCmdBuffer(cmdStr)
    local clean = normalizeServerCmd(cmdStr, FISH_LIST_CMD)
    local maxLen = ffi.sizeof(Fish.fishCmdBuf) - 1
    if #clean > maxLen then
        clean = clean:sub(1, maxLen)
    end
    ffi.fill(Fish.fishCmdBuf, ffi.sizeof(Fish.fishCmdBuf), 0)
    ffi.copy(Fish.fishCmdBuf, clean, #clean)
    Config.lastValidFishCmd = clean
end

function Config.resolvePath()
    if Config.activePath then return Config.activePath end
    Config.activePath = resolveWorkFilePath(Config.FILE_NAME)
    return Config.activePath
end

function Config.serialize()
    local rawCmd = trim(ffi.string(Fish.fishCmdBuf):gsub("[%r%n]", ""))
    local fishCmdToSave = Config.lastValidFishCmd
    if rawCmd ~= "" then
        fishCmdToSave = normalizeServerCmd(rawCmd, FISH_LIST_CMD)
        local maxLen = ffi.sizeof(Fish.fishCmdBuf) - 1
        if #fishCmdToSave > maxLen then
            fishCmdToSave = fishCmdToSave:sub(1, maxLen)
        end
        Config.lastValidFishCmd = fishCmdToSave
    end

    local dm = (Sweep.driveMode == 2) and 2 or 1
    local ds = Sweep.drivingStyle
    if ds ~= 0 and ds ~= 2 and ds ~= 4 then ds = 4 end

    local pm = Pilot.targetMode
    if pm ~= 1 and pm ~= 2 and pm ~= 3 then pm = 1 end
    local pds = Pilot.drivingStyle
    if pds ~= 0 and pds ~= 2 and pds ~= 4 then pds = 4 end

    local lines = {
        "# NekoHub - Auto-Saved Config",
        "# Catatan: Status ON/OFF bot tidak disimpan (selalu default OFF saat load)",
        "fish_cmd=" .. fishCmdToSave,
        "fish_cmd_default=" .. FISH_LIST_CMD,
        "fish_auto_release=" .. tostring(Fish.autoRelease[0] == true),
        "fish_min_weight=" .. tostring(clamp(math.floor((tonumber(Fish.minWeight[0]) or 10) + 0.5), 1, 200)),
        "fish_release_delay=" .. tostring(clamp(math.floor((tonumber(Fish.releaseDelay[0]) or 1200) + 0.5), 500, 3000)),
        "sweep_drive_mode=" .. tostring(dm),
        "sweep_driving_style=" .. tostring(ds),
        "sweep_only_sweeper=" .. tostring(Sweep.onlySweeper[0] == true),
        "sweep_anti_stuck=" .. tostring(Sweep.antiStuck[0] == true),
        "sweep_use_map_wp=" .. tostring(Sweep.useMapWaypoint[0] == true),
        "sweep_auto_corner=" .. tostring(Sweep.autoCornerSpeed[0] == true),
        "sweep_sharp_turn=" .. tostring(Sweep.sharpTurnMode[0] == true),
        "sweep_right_lane=" .. tostring(Sweep.rightLane[0] == true),
        "sweep_speed=" .. tostring(clamp(math.floor((tonumber(Sweep.speedSlider[0]) or 14) + 0.5), 6, 30)),
        "sweep_corner_pct=" .. tostring(clamp(math.floor((tonumber(Sweep.cornerPctSlider[0]) or 45) + 0.5), 25, 75)),
        "sweep_lane_offset_dm=" .. tostring(clamp(math.floor((tonumber(Sweep.laneOffsetDm[0]) or 22) + 0.5), 5, 40)),
        "sweep_glide_dist=" .. tostring(clamp(math.floor((tonumber(Sweep.glideDist[0]) or 10) + 0.5), 5, 16)),
        "pilot_target_mode=" .. tostring(pm),
        "pilot_driving_style=" .. tostring(pds),
        "pilot_speed=" .. tostring(clamp(math.floor((tonumber(Pilot.speedSlider[0]) or 18) + 0.5), 5, 45)),
        "pilot_corner_pct=" .. tostring(clamp(math.floor((tonumber(Pilot.cornerPctSlider[0]) or 45) + 0.5), 25, 80)),
        "pilot_smoothness=" .. tostring(clamp(math.floor((tonumber(Pilot.smoothness[0]) or 7) + 0.5), 1, 10)),
        "pilot_brake_dist=" .. tostring(clamp(math.floor((tonumber(Pilot.brakeDist[0]) or 14) + 0.5), 6, 24)),
        "pilot_stop_radius=" .. tostring(clamp(math.floor((tonumber(Pilot.stopRadius[0]) or 6) + 0.5), 3, 15)),
        "pilot_auto_corner=" .. tostring(Pilot.autoCorner[0] == true),
        "pilot_anti_collision=" .. tostring(Pilot.antiCollision[0] == true),
        "pilot_final_glide=" .. tostring(Pilot.finalGlide[0] == true),
        "pilot_anti_stuck=" .. tostring(Pilot.antiStuck[0] == true),
        "pilot_auto_stop_marker=" .. tostring(Pilot.autoStopMarker[0] == true),
    }
    return table.concat(lines, "\n") .. "\n"
end

function Config.writeFile(content)
    local path = Config.resolvePath()
    local f, err = io.open(path, "w")
    if not f and path ~= Config.FILE_NAME then
        local f2, err2 = io.open(Config.FILE_NAME, "w")
        if f2 then
            Config.activePath = Config.FILE_NAME
            f = f2
            err = nil
        else
            err = tostring(err) .. " | fb:" .. tostring(err2)
        end
    end
    if not f then
        Config.saveOk = false
        Config.statusText = "Gagal simpan: " .. Fish.shortText(tostring(err or "io err"), 28)
        Fish.writeLogThrottled("cfg_err", 5, "ERROR", "CONFIG_SAVE_FAIL: " .. tostring(err))
        return false
    end

    local okWrite, errWrite = pcall(function()
        f:write(content)
        f:flush()
    end)
    pcall(function() f:close() end)

    if not okWrite then
        Config.saveOk = false
        Config.statusText = "Gagal tulis config"
        Fish.writeLogThrottled("cfg_err", 5, "ERROR", "CONFIG_WRITE_FAIL: " .. tostring(errWrite))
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
        if body ~= Config.lastSavedBody then
            Config.writeFile(body)
        end
    end
end

function Config.load()
    Fish.enabled = false
    Sweep.enabled = false
    Pilot.enabled = false

    local path = Config.resolvePath()
    local f = io.open(path, "r")
    if not f and path ~= Config.FILE_NAME then
        f = io.open(Config.FILE_NAME, "r")
        if f then
            Config.activePath = Config.FILE_NAME
        end
    end

    if not f then
        setFishCmdBuffer(FISH_LIST_CMD)
        Sweep.activeLimitMs = Sweep.speedSlider[0]
        Pilot.activeLimitMs = Pilot.speedSlider[0]
        local ok = Config.saveNow(true)
        if ok then
            Config.statusText = "Default baru dibuat"
        end
        Fish.writeLog("INFO", "CONFIG_INIT path=" .. Config.resolvePath() .. " ok=" .. tostring(ok))
        return
    end

    local parsed = {}
    local okRead = pcall(function()
        for line in f:lines() do
            local clean = tostring(line):gsub("\r$", "")
            local t = trim(clean)
            if t ~= "" and t:sub(1, 1) ~= "#" then
                local k, v = t:match("^([%w_]+)%s*=%s*(.*)$")
                if k then
                    parsed[k] = trim(v)
                end
            end
        end
    end)
    pcall(function() f:close() end)

    if not okRead then
        Config.statusText = "Gagal baca config (pakai default)"
        Config.lastSavedBody = Config.serialize()
        return
    end

    local needResave = false

    -- 1. Auto Fish settings
    local savedDefaultCmd = parsed["fish_cmd_default"]
    local savedFishCmd = parsed["fish_cmd"]
    if savedDefaultCmd ~= nil and savedDefaultCmd ~= FISH_LIST_CMD then
        setFishCmdBuffer(FISH_LIST_CMD)
        needResave = true
    elseif savedFishCmd and savedFishCmd ~= "" then
        setFishCmdBuffer(savedFishCmd)
        if savedDefaultCmd == nil then needResave = true end
    else
        setFishCmdBuffer(FISH_LIST_CMD)
        needResave = true
    end

    if parsed["fish_auto_release"] ~= nil then
        Fish.autoRelease[0] = parseBoolStr(parsed["fish_auto_release"], false)
    end
    if parsed["fish_min_weight"] ~= nil then
        Fish.minWeight[0] = parseIntClamped(parsed["fish_min_weight"], 10, 1, 200)
    end
    if parsed["fish_release_delay"] ~= nil then
        Fish.releaseDelay[0] = parseIntClamped(parsed["fish_release_delay"], 1200, 500, 3000)
    end

    -- 2. Auto Sweeper settings
    if parsed["sweep_drive_mode"] ~= nil then
        local dm = parseIntClamped(parsed["sweep_drive_mode"], 1, 1, 2)
        Sweep.driveMode = (dm == 2) and 2 or 1
    end
    if parsed["sweep_driving_style"] ~= nil then
        local ds = parseIntClamped(parsed["sweep_driving_style"], 4, 0, 4)
        if ds == 0 or ds == 2 or ds == 4 then
            Sweep.drivingStyle = ds
        else
            Sweep.drivingStyle = 4
            needResave = true
        end
    end
    if parsed["sweep_only_sweeper"] ~= nil then
        Sweep.onlySweeper[0] = parseBoolStr(parsed["sweep_only_sweeper"], true)
    end
    if parsed["sweep_anti_stuck"] ~= nil then
        Sweep.antiStuck[0] = parseBoolStr(parsed["sweep_anti_stuck"], true)
    end
    if parsed["sweep_use_map_wp"] ~= nil then
        Sweep.useMapWaypoint[0] = parseBoolStr(parsed["sweep_use_map_wp"], false)
    end
    if parsed["sweep_auto_corner"] ~= nil then
        Sweep.autoCornerSpeed[0] = parseBoolStr(parsed["sweep_auto_corner"], true)
    end
    if parsed["sweep_sharp_turn"] ~= nil then
        Sweep.sharpTurnMode[0] = parseBoolStr(parsed["sweep_sharp_turn"], true)
    end
    if parsed["sweep_right_lane"] ~= nil then
        Sweep.rightLane[0] = parseBoolStr(parsed["sweep_right_lane"], true)
    end
    if parsed["sweep_speed"] ~= nil then
        Sweep.speedSlider[0] = parseIntClamped(parsed["sweep_speed"], 14, 6, 30)
    end
    if parsed["sweep_corner_pct"] ~= nil then
        Sweep.cornerPctSlider[0] = parseIntClamped(parsed["sweep_corner_pct"], 45, 25, 75)
    end
    if parsed["sweep_lane_offset_dm"] ~= nil then
        Sweep.laneOffsetDm[0] = parseIntClamped(parsed["sweep_lane_offset_dm"], 22, 5, 40)
    end
    if parsed["sweep_glide_dist"] ~= nil then
        Sweep.glideDist[0] = parseIntClamped(parsed["sweep_glide_dist"], 10, 5, 16)
    end

    -- 3. Auto Pilot Drive settings
    if parsed["pilot_target_mode"] ~= nil then
        Pilot.targetMode = parseIntClamped(parsed["pilot_target_mode"], 1, 1, 3)
    else
        needResave = true
    end
    if parsed["pilot_driving_style"] ~= nil then
        local pds = parseIntClamped(parsed["pilot_driving_style"], 4, 0, 4)
        Pilot.drivingStyle = (pds == 0 or pds == 2 or pds == 4) and pds or 4
    end
    if parsed["pilot_speed"] ~= nil then
        Pilot.speedSlider[0] = parseIntClamped(parsed["pilot_speed"], 18, 5, 45)
    end
    if parsed["pilot_corner_pct"] ~= nil then
        Pilot.cornerPctSlider[0] = parseIntClamped(parsed["pilot_corner_pct"], 45, 25, 80)
    end
    if parsed["pilot_smoothness"] ~= nil then
        Pilot.smoothness[0] = parseIntClamped(parsed["pilot_smoothness"], 7, 1, 10)
    end
    if parsed["pilot_brake_dist"] ~= nil then
        Pilot.brakeDist[0] = parseIntClamped(parsed["pilot_brake_dist"], 14, 6, 24)
    end
    if parsed["pilot_stop_radius"] ~= nil then
        Pilot.stopRadius[0] = parseIntClamped(parsed["pilot_stop_radius"], 6, 3, 15)
    end
    if parsed["pilot_auto_corner"] ~= nil then
        Pilot.autoCorner[0] = parseBoolStr(parsed["pilot_auto_corner"], true)
    end
    if parsed["pilot_anti_collision"] ~= nil then
        Pilot.antiCollision[0] = parseBoolStr(parsed["pilot_anti_collision"], true)
    end
    if parsed["pilot_final_glide"] ~= nil then
        Pilot.finalGlide[0] = parseBoolStr(parsed["pilot_final_glide"], true)
    end
    if parsed["pilot_anti_stuck"] ~= nil then
        Pilot.antiStuck[0] = parseBoolStr(parsed["pilot_anti_stuck"], true)
    end
    if parsed["pilot_auto_stop_marker"] ~= nil then
        Pilot.autoStopMarker[0] = parseBoolStr(parsed["pilot_auto_stop_marker"], true)
    end

    Sweep.activeLimitMs = Sweep.speedSlider[0]
    Pilot.activeLimitMs = Pilot.speedSlider[0]

    Fish.enabled = false
    Sweep.enabled = false
    Pilot.enabled = false

    local currentBody = Config.serialize()
    if needResave then
        Config.writeFile(currentBody)
    else
        Config.lastSavedBody = currentBody
        Config.saveOk = true
        Config.statusText = "Dimuat dari config"
    end
    Fish.writeLog("INFO", "CONFIG_LOADED path=" .. Config.resolvePath() .. " resave=" .. tostring(needResave))
end

function Config.resetDefaults()
    setFishCmdBuffer(FISH_LIST_CMD)
    Fish.autoRelease[0] = false
    Fish.minWeight[0] = 10
    Fish.releaseDelay[0] = 1200

    Sweep.driveMode = 1
    Sweep.drivingStyle = 4
    Sweep.onlySweeper[0] = true
    Sweep.antiStuck[0] = true
    Sweep.useMapWaypoint[0] = false
    Sweep.autoCornerSpeed[0] = true
    Sweep.sharpTurnMode[0] = true
    Sweep.rightLane[0] = true
    Sweep.speedSlider[0] = 14
    Sweep.cornerPctSlider[0] = 45
    Sweep.laneOffsetDm[0] = 22
    Sweep.glideDist[0] = 10
    Sweep.activeLimitMs = 14

    Pilot.targetMode = 1
    Pilot.drivingStyle = 4
    Pilot.speedSlider[0] = 18
    Pilot.cornerPctSlider[0] = 45
    Pilot.smoothness[0] = 7
    Pilot.brakeDist[0] = 14
    Pilot.stopRadius[0] = 6
    Pilot.autoCorner[0] = true
    Pilot.antiCollision[0] = true
    Pilot.finalGlide[0] = true
    Pilot.antiStuck[0] = true
    Pilot.autoStopMarker[0] = true
    Pilot.activeLimitMs = 18

    if Sweep.enabled then
        Sweep.resetMotionState()
        Sweep.pendingForceRetask = (Sweep.driveMode == 1)
    end
    if Pilot.enabled then
        Pilot.resetMotionState()
        Pilot.pendingForceRetask = true
    end

    Config.resetConfirmUntil = 0
    local ok = Config.saveNow(true)
    if ok then
        Config.statusText = "Direset ke default"
    end
end

-- ============================================================
-- DASHBOARD HOME HUB
-- ============================================================
local function drawHomeTab()
    imgui.TextColored(imgui.ImVec4(1.0, 0.38, 0.68, 1.0), "DASHBOARD MODUL (BETA)")
    imgui.TextDisabled("Pilih modul di bawah atau gunakan tab di atas.")
    imgui.Spacing()

    -- Kartu Auto Fish
    imgui.BeginChild("##hub_card_fish", imgui.ImVec2(-1, 102 * AL_DPI_SCALE), true)
    imgui.TextColored(imgui.ImVec4(1.0, 0.38, 0.68, 1.0), "AUTO FISH v1.4")
    imgui.SameLine()
    imgui.TextColored(Fish.enabled and imgui.ImVec4(0.35, 1.0, 0.55, 1.0) or imgui.ImVec4(1.0, 0.35, 0.40, 1.0), Fish.enabled and "● ACTIVE" or "● OFF")
    imgui.TextDisabled("Huruf: " .. (Fish.currentLetter or "-") .. " | Sent: " .. tostring(Fish.sentCount) .. " | Sync: " .. (Fish.lastSyncBytes and "OK" or "NO"))
    imgui.TextDisabled("Auto Release: " .. (Fish.autoRelease[0] and ("ON (< " .. tostring(Fish.minWeight[0]) .. "kg)") or "OFF") .. " | " .. tostring(Fish.releaseStatus))
    imgui.Spacing()
    local cardBtnW = (imgui.GetContentRegionAvail().x - 6 * AL_DPI_SCALE) / 2
    if imgui.Button(Fish.enabled and "MATIKAN##hubf_tog" or "NYALAKAN##hubf_tog", imgui.ImVec2(cardBtnW, 26 * AL_DPI_SCALE)) then
        Fish.toggle()
    end
    imgui.SameLine()
    if imgui.Button("BUKA PANEL##hubf_open", imgui.ImVec2(cardBtnW, 26 * AL_DPI_SCALE)) then
        activePage = 1
    end
    imgui.EndChild()

    imgui.Spacing()

    -- Kartu Auto Sweeper
    imgui.BeginChild("##hub_card_sweep", imgui.ImVec2(-1, 102 * AL_DPI_SCALE), true)
    imgui.TextColored(imgui.ImVec4(1.0, 0.38, 0.68, 1.0), "AUTO SWEEPER v1.1")
    imgui.SameLine()
    imgui.TextColored(Sweep.enabled and imgui.ImVec4(0.35, 1.0, 0.55, 1.0) or imgui.ImVec4(1.0, 0.35, 0.40, 1.0), Sweep.enabled and "● ACTIVE" or "● OFF")
    imgui.TextDisabled("Status: " .. tostring(Sweep.statusText))
    imgui.TextDisabled(string.format("CP: %d selesai | Jarak: %.1f m | %d km/h", Sweep.cpCompleted, Sweep.currentDist, Sweep.currentSpeedKmh))
    imgui.Spacing()
    local cardBtnW2 = (imgui.GetContentRegionAvail().x - 6 * AL_DPI_SCALE) / 2
    if imgui.Button(Sweep.enabled and "MATIKAN##hubs_tog" or "NYALAKAN##hubs_tog", imgui.ImVec2(cardBtnW2, 26 * AL_DPI_SCALE)) then
        Sweep.toggle()
    end
    imgui.SameLine()
    if imgui.Button("BUKA PANEL##hubs_open", imgui.ImVec2(cardBtnW2, 26 * AL_DPI_SCALE)) then
        activePage = 2
    end
    imgui.EndChild()

    imgui.Spacing()

    -- Kartu Auto Pilot Drive (NEW BETA)
    imgui.BeginChild("##hub_card_pilot", imgui.ImVec2(-1, 102 * AL_DPI_SCALE), true)
    imgui.TextColored(imgui.ImVec4(0.45, 0.90, 1.0, 1.0), "AUTO PILOT DRIVE v1.1-BETA [NEW]")
    imgui.SameLine()
    imgui.TextColored(Pilot.enabled and imgui.ImVec4(0.35, 1.0, 0.55, 1.0) or imgui.ImVec4(1.0, 0.35, 0.40, 1.0), Pilot.enabled and "● ACTIVE" or "● OFF")
    imgui.TextDisabled("Status: " .. tostring(Pilot.statusText) .. " | Depan: " .. tostring(Pilot.obstacleState))
    imgui.TextDisabled(string.format("Target: %s | Jarak: %.1f m | %d km/h", tostring(Pilot.lastTargetSource), Pilot.currentDist, Pilot.currentSpeedKmh))
    imgui.Spacing()
    local cardBtnW3 = (imgui.GetContentRegionAvail().x - 6 * AL_DPI_SCALE) / 2
    if imgui.Button(Pilot.enabled and "MATIKAN##hubp_tog" or "NYALAKAN##hubp_tog", imgui.ImVec2(cardBtnW3, 26 * AL_DPI_SCALE)) then
        Pilot.toggle()
    end
    imgui.SameLine()
    if imgui.Button("BUKA PANEL##hubp_open", imgui.ImVec2(cardBtnW3, 26 * AL_DPI_SCALE)) then
        activePage = 3
    end
    imgui.EndChild()

    if Fish.enabled and (Sweep.enabled or Pilot.enabled) then
        imgui.Spacing()
        imgui.TextColored(imgui.ImVec4(1.0, 0.78, 0.28, 1.0), "Info: Fish aktif jalan kaki, Drive bot aktif saat menyetir.")
    end

    imgui.Spacing()
    if imgui.Button("MATIKAN SEMUA SCRIPT##hub_stopall", imgui.ImVec2(-1, 32 * AL_DPI_SCALE)) then
        Fish.turnOff()
        Sweep.turnOff()
        Pilot.turnOff("Dihentikan (Matikan Semua)")
    end

    imgui.Spacing()
    imgui.Separator()
    imgui.TextColored(imgui.ImVec4(1.0, 0.38, 0.68, 1.0), "KONFIGURASI OTOMATIS")
    if Config.dirty then
        imgui.TextColored(imgui.ImVec4(1.0, 0.78, 0.28, 1.0), "Auto-Save: Menyimpan perubahan...")
    elseif Config.saveOk then
        imgui.TextColored(imgui.ImVec4(0.35, 1.0, 0.55, 1.0), "Auto-Save: " .. tostring(Config.statusText))
    else
        imgui.TextColored(imgui.ImVec4(1.0, 0.40, 0.40, 1.0), "Auto-Save: " .. tostring(Config.statusText))
    end
    imgui.TextDisabled("File: " .. Config.FILE_NAME .. " | ON/OFF selalu default OFF")

    local nowClk = os.clock()
    local confirmReset = nowClk < Config.resetConfirmUntil
    if imgui.Button(
        confirmReset and "KLIK LAGI: RESET SETTING DEFAULT##hub_resetcfg" or "RESET SETTING KE DEFAULT##hub_resetcfg",
        imgui.ImVec2(-1, 26 * AL_DPI_SCALE)
    ) then
        if confirmReset then
            Config.resetDefaults()
        else
            Config.resetConfirmUntil = nowClk + 3.0
        end
    end

    imgui.Spacing()
    imgui.Separator()
    imgui.TextDisabled("Perintah Chat:")
    if HUB_MAIN_CMD and HUB_ALT_CMD and HUB_ALT_CMD ~= HUB_MAIN_CMD then
        imgui.TextDisabled("/" .. HUB_MAIN_CMD .. " atau /" .. HUB_ALT_CMD .. " - Buka / tutup NekoHub")
    elseif HUB_MAIN_CMD then
        imgui.TextDisabled("/" .. HUB_MAIN_CMD .. " - Buka / tutup NekoHub")
    end
    if HUB_FISH_CMD then imgui.TextDisabled("/" .. HUB_FISH_CMD .. " - Auto Fish") end
    if HUB_SWEEP_CMD then imgui.TextDisabled("/" .. HUB_SWEEP_CMD .. " - Auto Sweeper") end
    if HUB_PILOT_CMD then imgui.TextDisabled("/" .. HUB_PILOT_CMD .. " - Auto Pilot Drive") end
    imgui.TextDisabled("Channel Beta -> ketik /nekostable untuk balik ke Stable")
end

-- ============================================================
-- HOOK SAMP.EVENTS (SHARED AMAN ANTAR MODUL)
-- ============================================================
function sampev.onShowDialog(dialogId, style, title, button1, button2, text)
    local ok, res = pcall(Fish.handleShowDialog, dialogId, style, title, button1, button2, text)
    if not ok then
        Fish.writeLogThrottled("err_dlg", 3, "ERROR", "onShowDialog: " .. tostring(res))
        return nil
    end
    return res
end

function sampev.onShowTextDraw(id, data)
    local ok, err = pcall(function()
        if not data or not data.text then return end
        if id == 2117 then
            Fish.detectLetter(data.text)
        else
            Fish.checkAltTd(id, data.text)
        end
    end)
    if not ok then
        Fish.writeLogThrottled("err_showtd", 3, "ERROR", "onShowTextDraw: " .. tostring(err))
    end
end

function sampev.onTextDrawSetString(id, text)
    local ok, err = pcall(function()
        if id == 2117 then
            Fish.detectLetter(text)
        else
            Fish.checkAltTd(id, text)
        end
    end)
    if not ok then
        Fish.writeLogThrottled("err_settd", 3, "ERROR", "onTextDrawSetString: " .. tostring(err))
    end
end

function sampev.onTextDrawHide(id)
    local ok, err = pcall(function()
        if id == 2117 then
            Fish.resetInput()
        end
    end)
    if not ok then
        Fish.writeLogThrottled("err_hidetd", 3, "ERROR", "onTextDrawHide: " .. tostring(err))
    end
end

function sampev.onServerMessage(color, text)
    local ok, err = pcall(function()
        local clean = stripColors(text):lower()

        if Fish.releaseState == "WAIT_LIST_REFRESH" or Fish.releaseState == "WAIT_LIST_FOR_RELEASE" then
            if clean:find("tidak memiliki ikan", 1, true)
                or clean:find("tidak punya ikan", 1, true)
                or clean:find("no fish", 1, true)
                or clean:find("don't have any fish", 1, true)
                or clean:find("tas ikan kosong", 1, true) then
                Fish.fishList = {}
                Fish.fishSummary = "0kg (Kosong)"
                Fish.finishReleaseSequence("Tas ikan kosong")
                return
            end
        end

        if not Fish.enabled then return end

        if clean:find("anda mendapatkan", 1, true) then
            Fish.writeLog("INFO", "CATCH: pesan 'anda mendapatkan' diterima (sent=" .. tostring(Fish.sentCount) .. ")")
            if Fish.autoRelease[0] and Fish.releaseState == "IDLE" then
                Fish.startBelowWeightRelease(true)
            elseif not Fish.fishScheduled and Fish.releaseState == "IDLE" then
                Fish.fishScheduled = true
                Fish.fishTime = os.clock() + 1.0
                Fish.startHandled = false
                Fish.resetInput()
            end
        end
    end)
    if not ok then
        Fish.writeLogThrottled("err_msg", 3, "ERROR", "onServerMessage: " .. tostring(err))
    end
end

function sampev.onSetCheckpoint(position, radius)
    if position then
        pcall(Sweep.handleNewCheckpoint, position.x, position.y, position.z, radius, "NORMAL", nil, nil, nil)
        pcall(Pilot.handleNewCheckpoint, position.x, position.y, position.z, radius, "NORMAL", nil, nil, nil)
    end
end

function sampev.onDisableCheckpoint()
    if Sweep.activeCP and Sweep.activeCP.kind == "NORMAL" then
        Sweep.lastCPPos = { x = Sweep.activeCP.x, y = Sweep.activeCP.y }
        Sweep.activeCP = nil
        if Sweep.enabled then
            Sweep.cpCompleted = Sweep.cpCompleted + 1
        end
        Sweep.lastDrivenVersion = -1
        Sweep.resetMotionState()
        Sweep.pendingClearTask = true
    end
    pcall(Pilot.handleDisableCheckpoint, "NORMAL")
end

function sampev.onSetRaceCheckpoint(cpType, position, nextPosition, size)
    if position then
        local nx, ny, nz = nil, nil, nil
        if nextPosition then
            nx, ny, nz = nextPosition.x, nextPosition.y, nextPosition.z
        end
        pcall(Sweep.handleNewCheckpoint, position.x, position.y, position.z, size, "RACE", nx, ny, nz)
        pcall(Pilot.handleNewCheckpoint, position.x, position.y, position.z, size, "RACE", nx, ny, nz)
    end
end

function sampev.onDisableRaceCheckpoint()
    if Sweep.activeCP and Sweep.activeCP.kind == "RACE" then
        Sweep.lastCPPos = { x = Sweep.activeCP.x, y = Sweep.activeCP.y }
        Sweep.activeCP = nil
        if Sweep.enabled then
            Sweep.cpCompleted = Sweep.cpCompleted + 1
        end
        Sweep.lastDrivenVersion = -1
        Sweep.resetMotionState()
        Sweep.pendingClearTask = true
    end
    pcall(Pilot.handleDisableCheckpoint, "RACE")
end

-- ============================================================
-- PANEL UI UTAMA (NEKOHUB BETA - PINK & BLACK)
-- ============================================================
imgui.OnFrame(
    function()
        return show[0]
    end,
    function()
        imgui.SetNextWindowSize(
            imgui.ImVec2(355 * AL_DPI_SCALE, 0),
            imgui.Cond.FirstUseEver
        )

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

        imgui.Begin("NEKOHUB BETA BY AzrielSulvi", show)

        -- Strip status ringkas ketiga bot
        imgui.TextColored(
            Fish.enabled and imgui.ImVec4(0.35, 1.0, 0.55, 1.0) or imgui.ImVec4(0.72, 0.65, 0.70, 1.0),
            Fish.enabled and "● Fish: ON" or "○ Fish: OFF"
        )
        imgui.SameLine()
        imgui.TextDisabled("|")
        imgui.SameLine()
        imgui.TextColored(
            Sweep.enabled and imgui.ImVec4(0.35, 1.0, 0.55, 1.0) or imgui.ImVec4(0.72, 0.65, 0.70, 1.0),
            Sweep.enabled and "● Sweep: ON" or "○ Sweep: OFF"
        )
        imgui.SameLine()
        imgui.TextDisabled("|")
        imgui.SameLine()
        imgui.TextColored(
            Pilot.enabled and imgui.ImVec4(0.35, 1.0, 0.55, 1.0) or imgui.ImVec4(0.72, 0.65, 0.70, 1.0),
            Pilot.enabled and "● Pilot: ON" or "○ Pilot: OFF"
        )

        imgui.Separator()

        -- Navigasi utama 4 tab Hub
        local sp = imgui.GetStyle().ItemSpacing.x
        local navW = (imgui.GetContentRegionAvail().x - sp * 3) / 4
        if drawSelectButton("HOME##hubnav0", activePage == 0, navW, 30) then
            activePage = 0
        end
        imgui.SameLine()
        if drawSelectButton("FISH##hubnav1", activePage == 1, navW, 30) then
            activePage = 1
        end
        imgui.SameLine()
        if drawSelectButton("SWEEP##hubnav2", activePage == 2, navW, 30) then
            activePage = 2
        end
        imgui.SameLine()
        if drawSelectButton("PILOT##hubnav3", activePage == 3, navW, 30) then
            activePage = 3
        end

        imgui.Separator()
        imgui.Spacing()

        if activePage == 0 then
            drawHomeTab()
        elseif activePage == 1 then
            Fish.drawTab()
        elseif activePage == 2 then
            Sweep.drawTab()
        else
            Pilot.drawTab()
        end

        imgui.Spacing()
        imgui.Separator()
        imgui.TextColored(imgui.ImVec4(1.0, 0.38, 0.68, 1.0), "NEKOHUB BETA - BY AzrielSulvi")
        imgui.TextDisabled("v1.2-beta2  |  Fish v1.4 + Sweep v1.1 + Pilot v1.1b")

        imgui.End()
        imgui.PopStyleColor(11)
    end
)

-- ============================================================
-- THREAD UTAMA HUB
-- ============================================================
local function openHubPage(page)
    if show[0] and activePage == page then
        show[0] = false
    else
        activePage = page
        show[0] = true
    end
end

function main()
    pcall(function()
        math.randomseed((os.time() % 1000000000) + math.floor((os.clock() % 1) * 100000))
        math.random()
        math.random()
    end)

    pcall(Config.load)
    Fish.writeLog("INFO", "=== NEKOHUB v1.2-beta2 LOADED === path=" .. Fish.resolveLogPath())
    Fish.writeLog("INFO", string.format(
        "ENV: io=%s raknetNew=%s raknetSend=%s addEvent=%s onFoot=%s workDir=%s los=%s",
        tostring(io ~= nil),
        tostring(raknetNewBitStream ~= nil),
        tostring(raknetSendBitStream ~= nil),
        tostring(addEventHandler ~= nil),
        tostring(isCharOnFoot ~= nil),
        tostring(getWorkingDirectory ~= nil),
        tostring(isLineOfSightClear ~= nil)
    ))

    while not isSampAvailable() do
        wait(100)
    end
    Fish.writeLog("INFO", "SAMP siap (isSampAvailable=true)")

    local okEvt, errEvt = pcall(addEventHandler, "onSendPacket", function(id, bs)
        if id == 207 then
            local okCap, errCap = pcall(Fish.captureSyncPacket, bs)
            if not okCap then
                Fish.writeLogThrottled("cap_err", 5, "ERROR", "captureSyncPacket: " .. tostring(errCap))
            end
        end
    end)
    if not okEvt then
        Fish.writeLog("ERROR", "addEventHandler onSendPacket gagal: " .. tostring(errEvt))
    else
        Fish.writeLog("INFO", "Hook onSendPacket(207) aktif")
    end

    local registeredCmds = {}
    local cmdListForMsg = {}
    local function regCmd(cmd, fn, showInMsg)
        if not cmd or cmd == "" then return end
        local key = cmd:lower()
        if registeredCmds[key] then return end
        registeredCmds[key] = true
        sampRegisterChatCommand(cmd, fn)
        if showInMsg then
            table.insert(cmdListForMsg, "/" .. cmd)
        end
    end

    regCmd(HUB_MAIN_CMD, function()
        show[0] = not show[0]
    end, true)
    regCmd(HUB_ALT_CMD, function()
        show[0] = not show[0]
    end, HUB_MAIN_CMD == nil)
    regCmd(HUB_FISH_CMD, function()
        openHubPage(1)
    end, true)
    regCmd(HUB_SWEEP_CMD, function()
        openHubPage(2)
    end, true)
    regCmd(HUB_PILOT_CMD, function()
        openHubPage(3)
    end, true)

    local cmdMsg = (#cmdListForMsg > 0) and table.concat(cmdListForMsg, " | ") or "/hub"
    sampAddChatMessage("[NekoHub v1.2-beta2] Loaded! CMD: " .. cmdMsg .. " (Auto Pilot Drive siap)", 0xFF61AD)

    while true do
        wait(10)
        local now = os.clock()

        -- Tick Auto Fish (100 Hz)
        Fish.mainTicks = Fish.mainTicks + 1
        Fish.lastMainTime = os.time()
        local okF, errF = pcall(Fish.tick)
        if not okF then
            Fish.mainErrCount = Fish.mainErrCount + 1
            Fish.lastMainErr = tostring(errF)
            Fish.lastSendStatus = "MAIN_ERR"
            Fish.writeLogThrottled("main_err", 2, "ERROR", "FISH_LOOP_ERR #" .. tostring(Fish.mainErrCount) .. ": " .. Fish.lastMainErr)
        end

        -- Tick Auto Sweeper (50 Hz)
        if (now - Sweep.lastTickAt) >= 0.02 then
            Sweep.lastTickAt = now
            local okS, errS = pcall(Sweep.tick)
            if not okS then
                Sweep.errCount = Sweep.errCount + 1
                Sweep.lastErr = tostring(errS)
                Sweep.lastAiLog = "ERR: " .. Fish.shortText(Sweep.lastErr, 28)
            end
        end

        -- Tick Auto Pilot Drive (50 Hz)
        if (now - Pilot.lastTickAt) >= 0.02 then
            Pilot.lastTickAt = now
            local okP, errP = pcall(Pilot.tick)
            if not okP then
                Pilot.errCount = Pilot.errCount + 1
                Pilot.lastErr = tostring(errP)
                Pilot.lastLog = "ERR: " .. Fish.shortText(Pilot.lastErr, 28)
            end
        end

        pcall(Config.tick)
    end
end

function onScriptTerminate(script, quitGame)
    if (not thisScript) or script == thisScript() then
        pcall(Sweep.releaseDriveKeys)
        pcall(Pilot.releaseDriveKeys)
        pcall(Config.flush)
    end
end
