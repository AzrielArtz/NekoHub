-- ============================================================
-- NEKOHUB MODULAR - Auto Fish Module (v2.1.2)
-- Path: moonloader/nekohub/fish.lua (PC & Android MonetLoader)
-- ============================================================

local Fish = {}

-- Optional modules (safe require)
local okSock, socket = pcall(require, "socket")
local okBit, bitlib = pcall(require, "bit")
if not okBit then okBit, bitlib = pcall(require, "bit32") end
local okImGui, defaultImGui = pcall(require, "mimgui")
if not okImGui then okImGui, defaultImGui = pcall(require, "imgui") end
local okFfi, ffi = pcall(require, "ffi")

-- Konstanta server (Lunar Pride)
local PRIMARY_TD            = 2117
local KNOWN_ALT_TDS         = { 2126, 2127 }
local SCAN_TD_MIN           = 2100
local SCAN_TD_MAX           = 2150

local DLG_FISHING           = 905
local DLG_FISH_LIST         = 95
local DLG_FISH_MENU         = 96

local DELAY_SLIDER_MIN      = 200
local DELAY_SLIDER_MAX      = 1500
local KEY_HOLD_MIN          = 0.065
local KEY_HOLD_MAX          = 0.115

local HIDE_GRACE_SEC        = 2.5   -- tahan curLetter saat TD di-hide sekejap (flicker)
local EMPTY_GRACE_SEC       = 1.8   -- tahan curLetter saat teks TD sempat kosong
local NO_LETTER_TIMEOUT_SEC = 18.0  -- reset jika curLetter kosong terlalu lama
local HARD_SESSION_CAP_SEC  = 50.0  -- safety cap jika server putus tanpa pesan chat
local POLL_TD_INTERVAL      = 0.15  -- interval polling TD (jaga-jaga event SET_STR drop)
local SCAN_TD_INTERVAL      = 0.45  -- interval scan 2100..2150 saat cur=nil
local MAX_LOG_BYTES         = 512 * 1024
local MAX_LOG_MEM           = 400

local VK_MAP = {
    Y = 0x59,
    H = 0x48,
    F = 0x46,
}

-- Bitwise helpers (LuaJIT bit / bit32 / fallback pure Lua)
local function band(a, b)
    a = a or 0
    b = b or 0
    if bitlib and bitlib.band then return bitlib.band(a, b) end
    local res, p = 0, 1
    while a > 0 and b > 0 do
        local ra, rb = a % 2, b % 2
        if ra == 1 and rb == 1 then res = res + p end
        a = (a - ra) / 2
        b = (b - rb) / 2
        p = p * 2
    end
    return res
end

local function bor(a, b)
    a = a or 0
    b = b or 0
    if bitlib and bitlib.bor then return bitlib.bor(a, b) end
    local res, p = 0, 1
    while a > 0 or b > 0 do
        local ra, rb = a % 2, b % 2
        if ra == 1 or rb == 1 then res = res + p end
        a = (a - ra) / 2
        b = (b - rb) / 2
        p = p * 2
    end
    return res
end

-- Real-time monotonic-safe clock (anti wrap 32-bit os.clock di Android)
local _startWall     = os.time()
local _startRawClock = os.clock()
local _lastRawClock  = _startRawClock
local _monoOffset    = 0

local function nowSec()
    if okSock and socket and type(socket.gettime) == "function" then
        return socket.gettime()
    end
    if type(getTickCount) == "function" then
        local ok, tc = pcall(getTickCount)
        if ok and type(tc) == "number" then return tc / 1000.0 end
    end
    local cur = os.clock()
    local diff = cur - _lastRawClock
    if diff < -1000.0 then
        _monoOffset = _monoOffset + 4294.967296
    elseif diff < 0 then
        _monoOffset = _monoOffset - diff
    end
    _lastRawClock = cur
    local estElapsed  = (cur - _startRawClock) + _monoOffset
    local wallElapsed = os.time() - _startWall
    -- Guard jika os.clock() melenceng jauh dari wall clock (multi-thread CPU time)
    if wallElapsed > 10 and math.abs(estElapsed - wallElapsed) > 5 then
        return os.time()
    end
    return _startWall + estElapsed
end

local _bootTime = nowSec()

-- Konteks dari hub.lua & default konfigurasi
local ctxRef = nil
local cfg = {
    fish_cmd           = "/myfish",
    fish_auto_release  = true,
    fish_min_weight    = 18,
    fish_release_delay = 550,
    fish_click_min     = 450,
    fish_click_max     = 950,
}

-- State internal
local state = {
    enabled           = false,
    subTab            = 1, -- 1=MANCING, 2=RELEASE IKAN

    -- Sesi mancing & TextDraw
    inSession         = false,
    sessionStartAt    = 0,
    lastActivityAt    = 0,
    lastServerEventAt = 0,
    activeTd          = PRIMARY_TD,
    altTd             = nil,
    altLetter         = "-",
    curLetter         = nil,
    lastCurReason     = "-",
    tdLetters         = {},  -- [id] = "Y"/"H"/"F"
    tdLastRaw         = {},  -- [id] = string (dedup log)
    tdHiddenAt        = nil,
    tdEmptyAt         = nil,
    lastPollAt        = 0,
    lastScanAt        = 0,

    -- Pengiriman input / sync paket 207
    lastPkt207        = nil, -- table[1..69], unsigned 0..255
    pkt207Count       = 0,
    pkt207Len         = 0,
    syncOk            = false,
    sentCount         = 0,
    lastDelayMs       = 0,
    lastSendStatus    = "-",
    nextClickAt       = 0,
    pendingRelease    = nil, -- { mode="pkt"|"vk", letter="Y", releaseAt=num }

    -- Release queue & dialog polling
    relState          = "IDLE", -- IDLE | WAIT_LIST_REFRESH | WAIT_LIST_FOR_RELEASE | WAIT_FISH_MENU
    relDeadline       = 0,
    relTargetIdx      = nil,
    relReleasedCount  = 0,
    relIsManual       = false,
    relCmdSentAt      = 0,
    autoReleaseAt     = nil,
    lastPolledDlgSig  = "",
    lastDlgPollAt     = 0,
    pendingDlgQueue   = {}, -- { id, button, listitem, input, runAt }

    -- Log buffer
    logLines          = {},
    lastDiagLine      = "-",
}

-- ============================================================
-- LOGGING HELPERS
-- ============================================================
local function getLogPath()
    if ctxRef and type(ctxRef.logPath) == "string" and ctxRef.logPath ~= "" then
        return ctxRef.logPath
    end
    if type(getWorkingDirectory) == "function" then
        return getWorkingDirectory() .. "/nekohub/autofish_debug.log"
    end
    return "moonloader/nekohub/autofish_debug.log"
end

local function sanitizeLog(msg)
    -- Perbaikan bug lama: pakai [\r\n]+ bukan [rn]
    return tostring(msg or ""):gsub("[\r\n]+", " "):gsub("%s+", " ")
end

local function ensureLogDir(path)
    local dir = path:match("^(.*)[/\\][^/\\]+$")
    if dir and type(createDirectory) == "function" then
        pcall(createDirectory, dir)
    end
end

local _inCtxLog = false

local function writeLog(level, msg)
    if msg == nil then
        msg = level
        level = "INFO"
    end
    local lvl = tostring(level or "INFO")
    local clean = sanitizeLog(msg)
    local elapsed = nowSec() - _bootTime
    local okDate, ts = pcall(os.date, "%Y-%m-%d %H:%M:%S")
    local line = string.format(
        "[%s | %.2fs] [%s] %s",
        okDate and ts or tostring(os.time()),
        elapsed,
        lvl,
        clean
    )

    state.logLines[#state.logLines + 1] = line
    if #state.logLines > MAX_LOG_MEM then
        table.remove(state.logLines, 1)
    end
    if lvl == "DIAG" then
        state.lastDiagLine = clean
    end

    if not _inCtxLog and ctxRef and type(ctxRef.writeLog) == "function" and ctxRef.writeLog ~= Fish.writeLog then
        _inCtxLog = true
        pcall(ctxRef.writeLog, "FISH", line)
        _inCtxLog = false
    end

    pcall(function()
        local path = getLogPath()
        ensureLogDir(path)
        local f = io.open(path, "r")
        if f then
            local sz = f:seek("end") or 0
            f:close()
            if sz > MAX_LOG_BYTES then
                local wf = io.open(path, "w")
                if wf then
                    wf:write(line .. "\n")
                    wf:close()
                end
                return
            end
        end
        local af = io.open(path, "a")
        if af then
            af:write(line .. "\n")
            af:close()
        end
    end)
    return line
end

-- Exported log function (dibutuhkan oleh hub.lua)
function Fish.writeLog(level, msg)
    return writeLog(level, msg)
end

function Fish.snapshot(tag)
    local line = string.format(
        "SNAPSHOT[%s] en=%s rel=%s sess=%s td=%s alt=%s sync=%s pkt207=%d len=%d cur=%s reason=%s sent=%d sendSt=%s delay=%d-%dms",
        tostring(tag or "MANUAL"),
        tostring(state.enabled),
        tostring(state.relState),
        tostring(state.inSession),
        tostring(state.activeTd or "-"),
        tostring(state.altTd or "-"),
        state.syncOk and "OK" or "WAIT",
        state.pkt207Count,
        state.pkt207Len,
        tostring(state.curLetter or "-"),
        tostring(state.lastCurReason or "-"),
        state.sentCount,
        tostring(state.lastSendStatus or "-"),
        cfg.fish_click_min,
        cfg.fish_click_max
    )
    writeLog("DIAG", line)
    return line
end

function Fish.saveLog()
    Fish.snapshot("SAVE")
    pcall(function()
        local path = getLogPath()
        ensureLogDir(path)
        local wf = io.open(path, "w")
        if wf then
            for i = 1, #state.logLines do
                wf:write(state.logLines[i] .. "\n")
            end
            wf:close()
        end
    end)
end

function Fish.clearLog()
    state.logLines = {}
    state.lastDiagLine = "-"
    pcall(function()
        local path = getLogPath()
        ensureLogDir(path)
        local wf = io.open(path, "w")
        if wf then
            wf:close()
        end
    end)
end

-- ============================================================
-- IMGUI COMPAT SHIM (mimgui Android + legacy MoonLoader imgui)
-- ============================================================
local function getImGui()
    return (ctxRef and ctxRef.imgui) or defaultImGui
end

local ui = {
    initialized = false,
    isMimgui    = false,
    cmdBuf      = nil,
    cmdSize     = 64,
    autoRel     = nil,
    minWeight   = nil,
    relDelay    = nil,
    clickMin    = nil,
    clickMax    = nil,
}

local function syncUiFromCfg()
    if not ui.initialized then return end
    if ui.isMimgui then
        if ui.autoRel then ui.autoRel[0] = cfg.fish_auto_release end
        if ui.minWeight then ui.minWeight[0] = cfg.fish_min_weight end
        if ui.relDelay then ui.relDelay[0] = cfg.fish_release_delay end
        if ui.clickMin then ui.clickMin[0] = cfg.fish_click_min end
        if ui.clickMax then ui.clickMax[0] = cfg.fish_click_max end
        if ui.cmdBuf and okFfi then
            ffi.fill(ui.cmdBuf, ui.cmdSize, 0)
            local s = tostring(cfg.fish_cmd or "/myfish"):sub(1, ui.cmdSize - 1)
            ffi.copy(ui.cmdBuf, s, #s)
        end
    else
        if ui.autoRel then ui.autoRel.v = cfg.fish_auto_release end
        if ui.minWeight then ui.minWeight.v = cfg.fish_min_weight end
        if ui.relDelay then ui.relDelay.v = cfg.fish_release_delay end
        if ui.clickMin then ui.clickMin.v = cfg.fish_click_min end
        if ui.clickMax then ui.clickMax.v = cfg.fish_click_max end
        if ui.cmdBuf then ui.cmdBuf.v = tostring(cfg.fish_cmd or "/myfish") end
    end
end

local function initUiBuffers()
    local ig = getImGui()
    if not ig or ui.initialized then return end
    ui.isMimgui = (type(ig.new) == "table" or type(ig.new) == "userdata")
    if ui.isMimgui then
        ui.autoRel   = ig.new.bool(cfg.fish_auto_release)
        ui.minWeight = ig.new.int(cfg.fish_min_weight)
        ui.relDelay  = ig.new.int(cfg.fish_release_delay)
        ui.clickMin  = ig.new.int(cfg.fish_click_min)
        ui.clickMax  = ig.new.int(cfg.fish_click_max)
        ui.cmdBuf    = ig.new.char[ui.cmdSize](cfg.fish_cmd)
    else
        ui.autoRel   = ig.ImBool(cfg.fish_auto_release)
        ui.minWeight = ig.ImInt(cfg.fish_min_weight)
        ui.relDelay  = ig.ImInt(cfg.fish_release_delay)
        ui.clickMin  = ig.ImInt(cfg.fish_click_min)
        ui.clickMax  = ig.ImInt(cfg.fish_click_max)
        ui.cmdBuf    = ig.ImBuffer(tostring(cfg.fish_cmd), ui.cmdSize)
    end
    ui.initialized = true
end

local function saveCfgNotify()
    if ctxRef and type(ctxRef.saveConfig) == "function" then
        pcall(ctxRef.saveConfig)
    end
end

-- ============================================================
-- HELPER TEXT & PARSING
-- ============================================================
local function stripSampTags(raw)
    if type(raw) ~= "string" then return "" end
    local s = raw
    s = s:gsub("{%x%x%x%x%x%x}", "")
    s = s:gsub("~n~", " ")
    s = s:gsub("~k~~[^~]+~", " ")
    s = s:gsub("~[a-zA-Z]~", "")
    s = s:gsub("^%s+", ""):gsub("%s+$", "")
    return s
end

local function isKnownTd(id)
    if id == PRIMARY_TD then return true end
    for i = 1, #KNOWN_ALT_TDS do
        if KNOWN_ALT_TDS[i] == id then return true end
    end
    return false
end

local function parseFishLetter(raw)
    local plain = stripSampTags(raw)
    if plain == "" then return nil end
    local up = plain:upper()

    -- Tier 1: huruf tunggal persis Y / H / F
    if up == "Y" or up == "H" or up == "F" then
        return up
    end

    -- Tier 2: format dibungkus tanda baca / simbol seperti "[Y]", "(H)", "> F <"
    local wrapped = up:match("^[^%a]*([YHF])[^%a]*$")
    if wrapped then return wrapped end

    -- Tier 3: prompt berlabel kata kunci
    if up:find("PRESS", 1, true) or up:find("TEKAN", 1, true)
       or up:find("KEY", 1, true) or up:find("BUTTON", 1, true)
       or up:find("TOMBOL", 1, true) then
        local kw = up:match("%f[%a]([YHF])%f[%A]")
        if kw then return kw end
    end

    return nil
end

local function setCurLetter(newLetter, sourceId, reason)
    local prev = state.curLetter
    local now  = nowSec()
    if prev ~= newLetter then
        writeLog("INFO", string.format(
            "CUR_CHG: %s -> %s [td=%s] (%s)",
            tostring(prev or "-"),
            tostring(newLetter or "-"),
            tostring(sourceId or "-"),
            tostring(reason or "-")
        ))
    end
    state.curLetter = newLetter
    state.lastCurReason = tostring(reason or "-")
    if newLetter then
        state.lastActivityAt = now
        state.tdHiddenAt = nil
        state.tdEmptyAt = nil
    end
end

local function endSession(reason)
    if state.inSession or state.curLetter ~= nil then
        writeLog("INFO", string.format(
            "SESSION_END: reason=%s td=%s lastCur=%s",
            tostring(reason),
            tostring(state.activeTd or "-"),
            tostring(state.curLetter or "-")
        ))
    end
    state.inSession = false
    state.tdHiddenAt = nil
    state.tdEmptyAt = nil
    state.pendingRelease = nil
    setCurLetter(nil, state.activeTd, reason)
end

-- ============================================================
-- PENGIRIMAN INPUT (PAKET 207 69B + FALLBACK VK PC)
-- ============================================================
local function sendPacket207(letter, pressed)
    if not state.lastPkt207 or #state.lastPkt207 ~= 69 then return false, "NO_SYNC" end
    if type(raknetNewBitStream) ~= "function"
       or type(raknetBitStreamWriteInt8) ~= "function"
       or type(raknetSendBitStream) ~= "function" then
        return false, "NO_RAKNET"
    end

    local pkt = {}
    for i = 1, 69 do pkt[i] = state.lastPkt207[i] end

    -- Offset 0-based: 0=ID(207), 5..6=sKeys(uint16 LE), 37=weapon(0..5)|specialKey(6..7)
    local keysVal  = pkt[6] + pkt[7] * 256
    local baseKeys = band(keysVal, 0xFFEF) -- bersihkan KEY_SECONDARY_ATTACK (0x10)
    local baseWeap = band(pkt[38], 0x3F)   -- bersihkan bit specialKey (0xC0)

    if pressed then
        if letter == "F" then
            keysVal = bor(baseKeys, 0x10)
            pkt[38] = baseWeap
        elseif letter == "Y" then
            keysVal = baseKeys
            pkt[38] = bor(baseWeap, 0x40)
        elseif letter == "H" then
            keysVal = baseKeys
            pkt[38] = bor(baseWeap, 0xC0)
        end
    else
        keysVal = baseKeys
        pkt[38] = baseWeap
    end

    pkt[6] = band(keysVal, 0xFF)
    pkt[7] = band(math.floor(keysVal / 256), 0xFF)

    local ok, err = pcall(function()
        local bs = raknetNewBitStream()
        for i = 1, 69 do
            -- Konversi ke signed int8 (-128..127) agar aman di semua versi MoonLoader/MonetLoader
            local v = pkt[i]
            if v > 127 then v = v - 256 end
            raknetBitStreamWriteInt8(bs, v)
        end
        raknetSendBitStream(bs)
        if type(raknetDeleteBitStream) == "function" then
            raknetDeleteBitStream(bs)
        end
    end)

    if not ok then return false, tostring(err) end
    return true, "OK"
end

local function releasePendingInput()
    local pr = state.pendingRelease
    if not pr then return end
    state.pendingRelease = nil

    if pr.mode == "pkt" then
        sendPacket207(pr.letter, false)
    elseif pr.mode == "vk" then
        local vk = VK_MAP[pr.letter]
        if vk and type(setVirtualKeyDown) == "function" then
            pcall(setVirtualKeyDown, vk, false)
        end
    end
end

local function sendFishingKey(letter)
    if not letter or not VK_MAP[letter] then return false end
    local now = nowSec()

    -- Pastikan tombol sebelumnya sudah dilepas (clean rising edge)
    if state.pendingRelease then
        releasePendingInput()
    end

    local holdSec = KEY_HOLD_MIN + math.random() * (KEY_HOLD_MAX - KEY_HOLD_MIN)
    local sentOk, sendMode, sendErr = false, nil, "NO_METHOD"

    if state.syncOk and state.lastPkt207 then
        sentOk, sendErr = sendPacket207(letter, true)
        if sentOk then sendMode = "pkt" end
    end

    if not sentOk and type(setVirtualKeyDown) == "function" then
        local vk = VK_MAP[letter]
        local okVk, errVk = pcall(setVirtualKeyDown, vk, true)
        if okVk then
            sentOk = true
            sendMode = "vk"
            sendErr = "OK"
        else
            sendErr = tostring(errVk)
        end
    end

    local lo = math.max(DELAY_SLIDER_MIN, math.min(cfg.fish_click_min, cfg.fish_click_max))
    local hi = math.max(lo, math.min(DELAY_SLIDER_MAX, math.max(cfg.fish_click_min, cfg.fish_click_max)))
    local dMs = math.random(lo, hi)

    state.lastDelayMs = dMs
    state.nextClickAt = now + (dMs / 1000.0)

    if sentOk then
        state.sentCount = state.sentCount + 1
        state.lastSendStatus = "OK"
        state.pendingRelease = {
            mode      = sendMode,
            letter    = letter,
            releaseAt = now + holdSec,
        }
        return true
    else
        state.lastSendStatus = "ERR"
        writeLog("WARN", string.format("SEND_FAIL: letter=%s err=%s", letter, tostring(sendErr)))
        return false
    end
end

-- ============================================================
-- TEXTDRAW PROCESSING & FALLBACK POLLING
-- ============================================================
local function processTextDraw(id, rawText, source)
    if type(id) ~= "number" then return end
    local rawStr = tostring(rawText or "")
    local known = isKnownTd(id)
    local inScanRange = (id >= SCAN_TD_MIN and id <= SCAN_TD_MAX)

    if not known and not (state.inSession and inScanRange) then
        return
    end

    local now = nowSec()

    -- Log teks mentah ter-dedup saat sesi aktif untuk diagnosa
    if state.inSession and state.tdLastRaw[id] ~= rawStr then
        state.tdLastRaw[id] = rawStr
        writeLog("DIAG", string.format("TD_RAW[%d] (%s): '%s'", id, tostring(source), rawStr))
    end

    local ch = parseFishLetter(rawStr)
    if ch then
        state.tdLetters[id] = ch

        -- Kalau DLG 905 sempat terlewat oleh SAMP Addon, auto-arm dari TD dikenal
        if not state.inSession and state.enabled and state.relState == "IDLE" and known then
            state.inSession = true
            state.sessionStartAt = now
            state.lastActivityAt = now
            state.lastServerEventAt = now
            writeLog("INFO", string.format("SESSION_AUTOARM: td=%d ch=%s (%s)", id, ch, tostring(source)))
        end

        if state.inSession then
            state.lastServerEventAt = now
            state.lastActivityAt = now
            if id ~= PRIMARY_TD and state.altTd ~= id then
                writeLog("WARN", string.format("ALT_TD: %d (%s)", id, ch))
            end
            if id ~= PRIMARY_TD then
                state.altTd = id
                state.altLetter = ch
            end
            -- Selalu terima ID aktif baru (JANGAN kunci ke 1 TD saja!)
            state.activeTd = id
            setCurLetter(ch, id, source)
        end
    else
        -- Parse gagal: jangan langsung nil-kan curLetter jika baru flicker kosong
        if state.inSession then
            if stripSampTags(rawStr) ~= "" then
                writeLog("WARN", string.format("TD_PARSE_MISS[%d] (%s): '%s'", id, tostring(source), rawStr))
            end
            if id == state.activeTd and not state.tdEmptyAt then
                state.tdEmptyAt = now
            end
        end
    end
end

local function readTdLetter(cid)
    if not cid then return nil, false end
    if type(sampTextdrawIsExists) ~= "function" or type(sampTextdrawGetString) ~= "function" then
        return nil, false
    end
    local okEx, exists = pcall(sampTextdrawIsExists, cid)
    if not okEx or not exists then return nil, false end
    local okStr, raw = pcall(sampTextdrawGetString, cid)
    if not okStr or raw == nil then return nil, true end
    local rawStr = tostring(raw)
    if state.inSession and state.tdLastRaw[cid] ~= rawStr then
        state.tdLastRaw[cid] = rawStr
        writeLog("DIAG", string.format("TD_RAW[%d] (POLL): '%s'", cid, rawStr))
    end
    return parseFishLetter(rawStr), true
end

local function pollFallbackTextdraw(now)
    if not state.enabled or not state.inSession then return end
    if now - state.lastPollAt < POLL_TD_INTERVAL then return end
    state.lastPollAt = now

    -- 1. Cek TD aktif terlebih dulu (tangkap update SET_STR yang sempat drop)
    if state.activeTd then
        local chActive, existsActive = readTdLetter(state.activeTd)
        if chActive then
            state.tdLetters[state.activeTd] = chActive
            state.lastActivityAt = now
            if state.activeTd ~= PRIMARY_TD then
                state.altTd = state.activeTd
                state.altLetter = chActive
            end
            if state.curLetter ~= chActive then
                setCurLetter(chActive, state.activeTd, "POLL_SYNC")
            elseif state.tdHiddenAt then
                state.tdHiddenAt = nil
            end
            return
        elseif not existsActive and state.curLetter ~= nil and not state.tdHiddenAt then
            state.tdHiddenAt = now
        end
    end

    -- 2. Jika TD aktif tidak ada / kosong / sempat di-hide, cek kandidat dikenal (2117, 2126, 2127)
    local needSwitch = (state.curLetter == nil) or (state.tdHiddenAt ~= nil) or (state.tdEmptyAt ~= nil)
    if not needSwitch then return end

    local candidates = {}
    if PRIMARY_TD ~= state.activeTd then candidates[#candidates + 1] = PRIMARY_TD end
    for i = 1, #KNOWN_ALT_TDS do
        local id = KNOWN_ALT_TDS[i]
        if id ~= state.activeTd then candidates[#candidates + 1] = id end
    end

    for i = 1, #candidates do
        local cid = candidates[i]
        local ch = readTdLetter(cid)
        if ch then
            state.tdLetters[cid] = ch
            if cid ~= PRIMARY_TD then
                state.altTd = cid
                state.altLetter = ch
            end
            writeLog("WARN", string.format("ALT_TD_POLL: %s -> %d (%s)", tostring(state.activeTd or "-"), cid, ch))
            state.activeTd = cid
            state.lastServerEventAt = now
            setCurLetter(ch, cid, "POLL_SWITCH")
            return
        end
    end

    -- 3. Jika curLetter masih kosong, scan rentang 2100..2150
    if state.curLetter == nil and (now - state.lastScanAt >= SCAN_TD_INTERVAL) then
        state.lastScanAt = now
        for id = SCAN_TD_MIN, SCAN_TD_MAX do
            if id ~= state.activeTd and not isKnownTd(id) then
                local ch = readTdLetter(id)
                if ch then
                    state.tdLetters[id] = ch
                    state.altTd = id
                    state.altLetter = ch
                    writeLog("WARN", string.format("ALT_TD_SCAN: %s -> %d (%s)", tostring(state.activeTd or "-"), id, ch))
                    state.activeTd = id
                    state.lastServerEventAt = now
                    setCurLetter(ch, id, "POLL_SCAN")
                    return
                end
            end
        end
    end
end

-- ============================================================
-- DIALOG & RELEASE IKAN QUEUE
-- ============================================================
function Fish.queueDialogResponse(id, button, listitem, input, delayMs)
    local dSec = (delayMs or 250) / 1000.0
    state.pendingDlgQueue[#state.pendingDlgQueue + 1] = {
        id       = id,
        button   = button or 1,
        listitem = listitem or 0,
        input    = tostring(input or ""),
        runAt    = nowSec() + dSec,
    }
end

local function processDialogQueue(now)
    local i = 1
    while i <= #state.pendingDlgQueue do
        local q = state.pendingDlgQueue[i]
        if now >= q.runAt then
            table.remove(state.pendingDlgQueue, i)
            if type(sampSendDialogResponse) == "function" then
                pcall(sampSendDialogResponse, q.id, q.button, q.listitem, q.input)
            end
            if type(sampIsDialogActive) == "function"
               and type(sampGetCurrentDialogId) == "function"
               and type(sampCloseCurrentDialogWithButton) == "function" then
                local okA, active = pcall(sampIsDialogActive)
                local okId, curId = pcall(sampGetCurrentDialogId)
                if okA and active and okId and curId == q.id then
                    pcall(sampCloseCurrentDialogWithButton, q.button)
                end
            end
        else
            i = i + 1
        end
    end
end

local function parseFishListAndFindTarget(style, bodyText)
    if type(bodyText) ~= "string" then return 0, nil end
    local lines = {}
    for ln in (bodyText .. "\n"):gmatch("([^\r\n]*)\r?\n") do
        if ln ~= "" then
            lines[#lines + 1] = ln
        end
    end
    local startIdx = (style == 5) and 2 or 1
    local totalFish = 0
    local firstBelowIdx = nil

    for i = startIdx, #lines do
        local plain = stripSampTags(lines[i])
        local wStr = plain:match("(%d+%.?%d*)%s*[kK][gG]")
        if wStr then
            totalFish = totalFish + 1
            local w = tonumber(wStr) or 999
            if firstBelowIdx == nil and w < cfg.fish_min_weight then
                firstBelowIdx = i - startIdx -- 0-based listitem SA-MP
            end
        end
    end
    return totalFish, firstBelowIdx
end

local function findReleaseMenuItem(bodyText)
    if type(bodyText) ~= "string" then return 0 end
    local idx = 0
    for ln in (bodyText .. "\n"):gmatch("([^\r\n]*)\r?\n") do
        local low = stripSampTags(ln):lower()
        if low ~= "" then
            if low:find("release", 1, true) or low:find("buang", 1, true)
               or low:find("lepas", 1, true) or low:find("drop", 1, true) then
                return idx
            end
            idx = idx + 1
        end
    end
    return 0
end

local function finishRelease(msg)
    writeLog("INFO", "RELEASE_END: " .. tostring(msg))
    state.relState = "IDLE"
    state.relTargetIdx = nil
    state.relDeadline = 0
    state.relIsManual = false
    state.autoReleaseAt = nil
end

function Fish.startRelease(isManual)
    if state.relState ~= "IDLE" then return end
    state.autoReleaseAt = nil
    state.relReleasedCount = 0
    state.relIsManual = (isManual == true)
    state.relState = "WAIT_LIST_REFRESH"
    state.relDeadline = nowSec() + 6.0
    state.relCmdSentAt = nowSec()
    local cmd = tostring(cfg.fish_cmd or "/myfish")
    writeLog("INFO", string.format(
        "RELEASE_START: %s cmd=%s",
        isManual and "refresh" or ("below<" .. cfg.fish_min_weight .. "kg auto=true"),
        cmd
    ))
    if type(sampSendChat) == "function" then
        pcall(sampSendChat, cmd)
    end
end

function Fish.cancelRelease()
    if state.relState ~= "IDLE" then
        finishRelease("Dibatalkan manual")
    end
end

-- ============================================================
-- EXPORTED HOOKS & CONTRACT (dipanggil oleh hub.lua)
-- ============================================================
function Fish.init(ctx)
    ctxRef = ctx
    initUiBuffers()
    writeLog("INFO", "=== NEKOHUB MODULAR v2.1.2 LOADED ===")
end

function Fish.toggle(forceState)
    local nextState = (forceState ~= nil) and (forceState == true) or (not state.enabled)
    state.enabled = nextState
    if nextState then
        state.sentCount = 0
        state.lastSendStatus = "-"
        state.nextClickAt = 0
        state.pendingRelease = nil
        state.autoReleaseAt = nil
        state.lastActivityAt = nowSec()
        state.lastServerEventAt = nowSec()
        writeLog("INFO", "=== FISH TURN ON ===")
        Fish.snapshot("TURN_ON")
    else
        releasePendingInput()
        state.inSession = false
        state.curLetter = nil
        state.lastCurReason = "OFF"
        state.tdHiddenAt = nil
        state.tdEmptyAt = nil
        state.autoReleaseAt = nil
        if state.relState ~= "IDLE" then
            finishRelease("Script dimatikan")
        end
        writeLog("INFO", "=== FISH TURN OFF ===")
    end
    return state.enabled
end

function Fish.isEnabled()
    return state.enabled
end

function Fish.onSendPacket(id, bs)
    if id ~= 207 or not bs then return end
    if type(raknetBitStreamGetNumberOfBytesUsed) ~= "function"
       or type(raknetBitStreamReadInt8) ~= "function"
       or type(raknetBitStreamGetReadOffset) ~= "function"
       or type(raknetBitStreamSetReadOffset) ~= "function" then
        return
    end

    local okLen, len = pcall(raknetBitStreamGetNumberOfBytesUsed, bs)
    if not okLen or (len ~= 69 and len ~= 68) then return end

    local okOff, prevOff = pcall(raknetBitStreamGetReadOffset, bs)
    if not okOff then return end

    local buf = {}
    local okRead = pcall(function()
        raknetBitStreamSetReadOffset(bs, 0)
        if len == 68 then
            buf[1] = 207
            for i = 1, 68 do
                local v = raknetBitStreamReadInt8(bs)
                if v < 0 then v = v + 256 end
                buf[i + 1] = v
            end
        else
            for i = 1, 69 do
                local v = raknetBitStreamReadInt8(bs)
                if v < 0 then v = v + 256 end
                buf[i] = v
            end
        end
        raknetBitStreamSetReadOffset(bs, prevOff)
    end)

    if okRead and #buf == 69 and buf[1] == 207 then
        local firstSync = not state.syncOk
        state.lastPkt207 = buf
        state.pkt207Len = 69
        state.pkt207Count = state.pkt207Count + 1
        state.syncOk = true
        if firstSync then
            writeLog("INFO", "SYNC_OK: paket 207 (69B)")
        end
    end
end

function Fish.onShowTextDraw(id, data)
    local txt = type(data) == "table" and data.text or data
    processTextDraw(id, txt, "SHOW_TD")
end

function Fish.onTextDrawSetString(id, text)
    processTextDraw(id, text, "SET_STR")
end

function Fish.onTextDrawHide(id)
    if type(id) ~= "number" then return end
    if state.inSession and (id == state.activeTd or isKnownTd(id)) then
        writeLog("WARN", string.format(
            "TD_HIDE: id=%d active=%s cur=%s",
            id,
            tostring(state.activeTd or "-"),
            tostring(state.curLetter or "-")
        ))
        if id == state.activeTd and not state.tdHiddenAt then
            state.tdHiddenAt = nowSec()
        end
    end
end

-- Alias kompatibilitas penuh dengan hub.lua & v2.0
function Fish.turnOff(reason)
    if reason and reason ~= "" then
        writeLog("INFO", "TURN_OFF_REASON: " .. tostring(reason))
    end
    return Fish.toggle(false)
end

function Fish.startFishing()
    return Fish.toggle(true)
end

function Fish.sendKey(letter)
    return sendFishingKey(letter)
end

function Fish.captureSyncPacket(id, bs)
    if bs == nil and type(id) ~= "number" then
        bs = id
        id = 207
    end
    return Fish.onSendPacket(id, bs)
end

function Fish.parseFishListDialog(style, bodyText)
    if bodyText == nil then
        bodyText = style
        style = 5
    end
    return parseFishListAndFindTarget(style, bodyText)
end

function Fish.findReleaseMenuItem(bodyText)
    return findReleaseMenuItem(bodyText)
end

function Fish.detectLetter(id, rawText)
    if rawText == nil then rawText = id; id = PRIMARY_TD end
    processTextDraw(id, rawText, "DETECT")
end

function Fish.checkAltTd(id, rawText)
    processTextDraw(id, rawText, "CHECK_ALT")
end

function Fish.handleShowDialog(id, style, title, b1, b2, text)
    local cleanTitle = stripSampTags(title)
    writeLog("INFO", string.format("DLG id=%s style=%s title='%s'", tostring(id), tostring(style), cleanTitle))

    local lowTitle = cleanTitle:lower()
    local isFishingDlg = (id == DLG_FISHING) or lowTitle:find("fishing", 1, true)
    local isListDlg    = (id == DLG_FISH_LIST) or (lowTitle:find("loaded", 1, true) and lowTitle:find("fishes", 1, true))
    local isMenuDlg    = (id == DLG_FISH_MENU) or lowTitle:find("fish menu", 1, true)

    -- Mulai minigame pancing
    if isFishingDlg then
        local now = nowSec()
        state.tdLastRaw = {}
        state.tdHiddenAt = nil
        state.tdEmptyAt = nil
        state.autoReleaseAt = nil
        state.inSession = true
        state.sessionStartAt = now
        state.lastActivityAt = now
        state.lastServerEventAt = now
        if state.relState ~= "IDLE" then
            finishRelease("Masuk sesi mancing baru")
        end
        return
    end

    -- Daftar ikan (/myfish atau otomatis setelah dapat ikan)
    if isListDlg then
        state.autoReleaseAt = nil
        if state.inSession then
            endSession("DLG_FISH_LIST")
        end
        local totalFish, targetIdx = parseFishListAndFindTarget(style, text)
        if state.relState == "WAIT_LIST_REFRESH" or state.relState == "WAIT_LIST_FOR_RELEASE" then
            if state.relIsManual and targetIdx == nil then
                finishRelease("Terbaca " .. tostring(totalFish) .. " ikan (tidak ada <" .. cfg.fish_min_weight .. "kg)")
                return
            end
            if targetIdx ~= nil then
                state.relTargetIdx = targetIdx
                state.relState = "WAIT_FISH_MENU"
                state.relDeadline = nowSec() + 4.5
                Fish.queueDialogResponse(id, 1, targetIdx, "", cfg.fish_release_delay)
            else
                finishRelease(string.format("Selesai! Released: %d (Habis)", state.relReleasedCount))
            end
        elseif state.enabled and cfg.fish_auto_release and targetIdx ~= nil then
            -- Auto-trigger release jika daftar ikan muncul langsung setelah tangkapan
            state.relReleasedCount = 0
            state.relIsManual = false
            state.relTargetIdx = targetIdx
            state.relState = "WAIT_FISH_MENU"
            state.relDeadline = nowSec() + 4.5
            writeLog("INFO", string.format("RELEASE_START: below<%dkg auto=true cmd=%s", cfg.fish_min_weight, tostring(cfg.fish_cmd)))
            Fish.queueDialogResponse(id, 1, targetIdx, "", cfg.fish_release_delay)
        end
        return
    end

    -- Menu aksi ikan -> klik Release
    if isMenuDlg and state.relState == "WAIT_FISH_MENU" then
        local relItem = findReleaseMenuItem(text)
        state.relReleasedCount = state.relReleasedCount + 1
        state.relState = "WAIT_LIST_FOR_RELEASE"
        state.relDeadline = nowSec() + 5.0
        Fish.queueDialogResponse(id, 1, relItem, "", cfg.fish_release_delay)
        return
    end
end

function Fish.onServerMessage(color, text)
    local plain = stripSampTags(text)
    local low = plain:lower()

    -- Pesan akhir/gagal mancing -> reset sesi agar tidak nyangkut sess=true
    local isFailMsg = low:find("terputus", 1, true)
        or low:find("gagal mendapatkan", 1, true)
        or low:find("failed to", 1, true)
        or low:find("cancel your fishing", 1, true)
    local isCatchMsg = low:find("anda mendapatkan", 1, true)
        or low:find("you caught", 1, true)
        or low:find("berhasil menangkap", 1, true)

    if (isFailMsg or isCatchMsg) and not low:find("by typing", 1, true) then
        writeLog("INFO", "CHAT_FISH_END: " .. plain)
        releasePendingInput()
        endSession("CHAT_END")

        -- Auto-trigger release jika ikan tertangkap di bawah berat minimum
        if isCatchMsg and not isFailMsg and state.enabled and cfg.fish_auto_release and state.relState == "IDLE" then
            local wStr = plain:match("(%d+%.?%d*)%s*[kK][gG]")
            if wStr then
                local w = tonumber(wStr)
                if w and w < cfg.fish_min_weight then
                    state.autoReleaseAt = nowSec() + 0.9
                end
            end
        end
    end

    if state.relState ~= "IDLE" and low:find("didn't have any fish", 1, true) then
        finishRelease("Tidak ada ikan")
    end
end

local function pollDialogFallback(now)
    if now - state.lastDlgPollAt < 0.25 then return end
    state.lastDlgPollAt = now
    if type(sampIsDialogActive) ~= "function" or type(sampGetCurrentDialogId) ~= "function" then
        return
    end
    local okA, active = pcall(sampIsDialogActive)
    if not okA or not active then
        state.lastPolledDlgSig = ""
        return
    end
    local okId, id = pcall(sampGetCurrentDialogId)
    if not okId then return end
    local cap = (type(sampGetDialogCaption) == "function") and select(2, pcall(sampGetDialogCaption)) or ""
    local body = (type(sampGetDialogText) == "function") and select(2, pcall(sampGetDialogText)) or ""
    local sig = tostring(id) .. "|" .. tostring(cap) .. "|" .. tostring(#tostring(body))
    if sig ~= state.lastPolledDlgSig then
        state.lastPolledDlgSig = sig
        if id == DLG_FISHING or id == DLG_FISH_LIST or id == DLG_FISH_MENU then
            local style = (id == DLG_FISH_LIST) and 5 or ((id == DLG_FISH_MENU) and 2 or 0)
            Fish.handleShowDialog(id, style, cap, "OK", "Cancel", body)
        end
    end
end

function Fish.tick()
    local now = nowSec()

    -- 1. Lepas tombol yang sedang ditekan
    if state.pendingRelease and now >= state.pendingRelease.releaseAt then
        releasePendingInput()
    end

    -- 2. Eksekusi antrian dialog response
    processDialogQueue(now)

    -- 3. Polling dialog fallback (untuk SAMP Addon)
    if state.enabled or state.relState ~= "IDLE" then
        pollDialogFallback(now)
    end

    -- 4. Cek timeout release queue
    if state.relState ~= "IDLE" and state.relDeadline > 0 and now >= state.relDeadline then
        writeLog("WARN", "RELEASE_TIMEOUT state=" .. tostring(state.relState))
        finishRelease("Timeout dialog (cek CMD list ikan)")
    end

    if not state.enabled then return end

    -- 5. Jalankan auto-release terjadwal jika DLG 95 belum keburu muncul otomatis
    if state.autoReleaseAt and now >= state.autoReleaseAt then
        state.autoReleaseAt = nil
        if state.relState == "IDLE" and not state.inSession then
            Fish.startRelease(false)
        end
    end

    -- 6. Grace period TD_HIDE & teks kosong + fallback polling (aktif juga untuk catch dropped SET_STR)
    if state.inSession then
        pollFallbackTextdraw(now)

        if state.tdHiddenAt and (now - state.tdHiddenAt) >= HIDE_GRACE_SEC then
            if state.curLetter ~= nil then
                setCurLetter(nil, state.activeTd, "TD_HIDE_GRACE_EXPIRED")
            end
            state.tdHiddenAt = nil
        end

        if state.tdEmptyAt and (now - state.tdEmptyAt) >= EMPTY_GRACE_SEC then
            if state.curLetter ~= nil then
                setCurLetter(nil, state.activeTd, "TD_EMPTY_EXPIRED")
            end
            state.tdEmptyAt = nil
        end

        if state.curLetter == nil and (now - state.lastActivityAt) >= NO_LETTER_TIMEOUT_SEC then
            endSession("NO_LETTER_TIMEOUT")
        elseif state.lastServerEventAt > 0 and (now - state.lastServerEventAt) >= HARD_SESSION_CAP_SEC then
            endSession("SESSION_HARD_CAP")
        end
    end

    -- 7. Kirim tombol sesuai curLetter (jangan diblokir oleh DLG 905!)
    if state.inSession and state.relState == "IDLE" and state.curLetter ~= nil then
        local blockByDlg = false
        if type(sampIsDialogActive) == "function" and type(sampGetCurrentDialogId) == "function" then
            local okA, active = pcall(sampIsDialogActive)
            local okId, dId = pcall(sampGetCurrentDialogId)
            if okA and active and okId and dId ~= DLG_FISHING then
                blockByDlg = true
            end
        end
        if not blockByDlg and now >= state.nextClickAt then
            sendFishingKey(state.curLetter)
        end
    end
end

-- ============================================================
-- CONFIG EXPORT / IMPORT
-- ============================================================
function Fish.loadConfig(k, v)
    local function applyPair(key, val)
        if key == "fish_cmd" then
            cfg.fish_cmd = tostring(val ~= "" and val or "/myfish")
        elseif key == "fish_auto_release" then
            cfg.fish_auto_release = (val == true or tostring(val) == "true" or tostring(val) == "1")
        elseif key == "fish_min_weight" then
            cfg.fish_min_weight = math.max(1, math.floor(tonumber(val) or 18))
        elseif key == "fish_release_delay" then
            cfg.fish_release_delay = math.max(100, math.min(3000, math.floor(tonumber(val) or 550)))
        elseif key == "fish_click_min" then
            cfg.fish_click_min = math.max(DELAY_SLIDER_MIN, math.min(DELAY_SLIDER_MAX, math.floor(tonumber(val) or 450)))
        elseif key == "fish_click_max" then
            cfg.fish_click_max = math.max(DELAY_SLIDER_MIN, math.min(DELAY_SLIDER_MAX, math.floor(tonumber(val) or 950)))
        end
    end

    if type(k) == "table" then
        for tk, tv in pairs(k) do applyPair(tk, tv) end
    elseif type(k) == "string" then
        applyPair(k, v)
    end
    if cfg.fish_click_max < cfg.fish_click_min then
        cfg.fish_click_max = cfg.fish_click_min
    end
    syncUiFromCfg()
end

function Fish.resetConfig()
    cfg.fish_cmd           = "/myfish"
    cfg.fish_auto_release  = true
    cfg.fish_min_weight    = 18
    cfg.fish_release_delay = 550
    cfg.fish_click_min     = 450
    cfg.fish_click_max     = 950
    syncUiFromCfg()
    saveCfgNotify()
end

function Fish.getConfigLines()
    return {
        "fish_cmd=" .. tostring(cfg.fish_cmd),
        "fish_auto_release=" .. tostring(cfg.fish_auto_release),
        "fish_min_weight=" .. tostring(cfg.fish_min_weight),
        "fish_release_delay=" .. tostring(cfg.fish_release_delay),
        "fish_click_min=" .. tostring(cfg.fish_click_min),
        "fish_click_max=" .. tostring(cfg.fish_click_max),
    }
end

-- ============================================================
-- IMGUI TAB RENDER (touch target mobile-friendly)
-- ============================================================
function Fish.drawTab()
    local ig = getImGui()
    if not ig then return end
    if not ui.initialized then initUiBuffers() end

    local availW = ig.GetContentRegionAvail().x
    local halfW  = math.max(60, (availW - 8) * 0.5)
    local btnH   = math.max(36, math.floor(ig.GetFontSize() * 2.1))

    -- Subtab bar: MANCING | RELEASE IKAN
    if ig.Button("MANCING", ig.ImVec2(halfW, btnH)) then state.subTab = 1 end
    ig.SameLine()
    if ig.Button("RELEASE IKAN", ig.ImVec2(halfW, btnH)) then state.subTab = 2 end
    ig.Separator()

    if state.subTab == 1 then
        ig.Text("STATUS")
        if state.enabled then
            ig.TextColored(ig.ImVec4(0.35, 0.95, 0.45, 1.0), "AUTO FISH ACTIVE")
        else
            ig.TextColored(ig.ImVec4(0.85, 0.45, 0.45, 1.0), "AUTO FISH OFF")
        end

        if ig.Button(state.enabled and "TURN OFF" or "TURN ON", ig.ImVec2(availW, btnH + 4)) then
            Fish.toggle()
        end

        ig.Spacing()
        ig.Text(string.format("Delay Klik Random (%d - %d ms):", DELAY_SLIDER_MIN, DELAY_SLIDER_MAX))
        if ig.SliderInt("##fish_delay_min", ui.clickMin, DELAY_SLIDER_MIN, DELAY_SLIDER_MAX) then
            local v = ui.isMimgui and ui.clickMin[0] or ui.clickMin.v
            cfg.fish_click_min = v
            if cfg.fish_click_max < v then
                cfg.fish_click_max = v
                if ui.isMimgui then ui.clickMax[0] = v else ui.clickMax.v = v end
            end
            saveCfgNotify()
        end
        if ig.SliderInt("##fish_delay_max", ui.clickMax, DELAY_SLIDER_MIN, DELAY_SLIDER_MAX) then
            local v = ui.isMimgui and ui.clickMax[0] or ui.clickMax.v
            cfg.fish_click_max = v
            if cfg.fish_click_min > v then
                cfg.fish_click_min = v
                if ui.isMimgui then ui.clickMin[0] = v else ui.clickMin.v = v end
            end
            saveCfgNotify()
        end

        ig.Separator()
        ig.Text(string.format("Current Letter: %s (%s)", tostring(state.curLetter or "-"), tostring(state.lastCurReason or "-")))
        ig.Text(string.format(
            "Sent: %d | Last: %dms | Sync: %s | Send: %s",
            state.sentCount,
            state.lastDelayMs,
            state.syncOk and "OK" or "WAIT",
            tostring(state.lastSendStatus or "-")
        ))
        ig.Text(string.format(
            "TD %s: %s | Alt: %s (%s) | Sess: %s",
            tostring(state.activeTd or "-"),
            tostring(state.tdLetters[state.activeTd] or "-"),
            tostring(state.altTd or "-"),
            tostring(state.altLetter or "-"),
            tostring(state.inSession)
        ))
        ig.TextWrapped("[DIAG] " .. tostring(state.lastDiagLine or "-"))

        ig.Spacing()
        if ig.Button("SIMPAN LOG", ig.ImVec2(halfW, btnH)) then Fish.saveLog() end
        ig.SameLine()
        if ig.Button("HAPUS LOG", ig.ImVec2(halfW, btnH)) then Fish.clearLog() end
    else
        ig.Text("PENGATURAN AUTO RELEASE")
        if ig.Checkbox("Auto Release Ikan", ui.autoRel) then
            cfg.fish_auto_release = ui.isMimgui and ui.autoRel[0] or ui.autoRel.v
            saveCfgNotify()
        end

        ig.Text("Command List Ikan:")
        local changedCmd
        if ui.isMimgui then
            changedCmd = ig.InputText("##fish_cmd", ui.cmdBuf, ui.cmdSize)
        else
            changedCmd = ig.InputText("##fish_cmd", ui.cmdBuf)
        end
        if changedCmd then
            local raw = ui.isMimgui and (okFfi and ffi.string(ui.cmdBuf) or "") or ui.cmdBuf.v
            cfg.fish_cmd = raw ~= "" and raw or "/myfish"
            saveCfgNotify()
        end

        ig.Text("Berat Minimum Simpan (kg):")
        if ig.SliderInt("##fish_min_w", ui.minWeight, 1, 100) then
            cfg.fish_min_weight = ui.isMimgui and ui.minWeight[0] or ui.minWeight.v
            saveCfgNotify()
        end

        ig.Text("Delay Response Dialog (ms):")
        if ig.SliderInt("##fish_rel_delay", ui.relDelay, 150, 2000) then
            cfg.fish_release_delay = ui.isMimgui and ui.relDelay[0] or ui.relDelay.v
            saveCfgNotify()
        end

        ig.Separator()
        ig.Text(string.format("State: %s | Released: %d", tostring(state.relState), state.relReleasedCount))
        if state.relState == "IDLE" then
            if ig.Button("RELEASE SEKARANG", ig.ImVec2(availW, btnH)) then
                Fish.startRelease(true)
            end
        else
            if ig.Button("BATAL RELEASE", ig.ImVec2(availW, btnH)) then
                Fish.cancelRelease()
            end
        end
    end
end

return Fish
