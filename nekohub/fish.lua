-- nekohub/fish.lua
return function(ctx)
    local imgui = ctx.imgui
    local ffi = ctx.ffi
    local AL_DPI_SCALE = ctx.dpi
    local stripColors, trim, clamp, shortText = ctx.stripColors, ctx.trim, ctx.clamp, ctx.shortText
    local itemEditFinished, drawSelectButton = ctx.itemEditFinished, ctx.drawSelectButton
    local Config = ctx.Config
    local FISH_START_CMD, FISH_LIST_CMD = ctx.FISH_START_CMD, ctx.FISH_LIST_CMD

    -- Real-time monotonic clock (bebas overflow negatif os.clock() & akurat di multi-core Android)
    local nowSec
    do
        local okSock, sock = pcall(require, "socket")
        if okSock and type(sock) == "table" and type(sock.gettime) == "function" then
            local okBase, baseT = pcall(sock.gettime)
            if okBase and type(baseT) == "number" then
                nowSec = function()
                    local ok, t = pcall(sock.gettime)
                    if ok and type(t) == "number" then return t - baseT end
                    return os.time()
                end
            end
        end
        if not nowSec then
            local lastSec = os.time()
            local realSecAccum = 0
            local lastRawClock = os.clock()
            local clockAccum = 0
            local secStartAccum = 0
            local cpuRate = 1.0
            nowSec = function()
                local c = os.clock()
                local dc = c - lastRawClock
                if dc < -1000 then
                    dc = dc + 4294.967296
                elseif dc < 0 then
                    dc = 0
                end
                lastRawClock = c
                clockAccum = clockAccum + dc

                local t = os.time()
                if t > lastSec then
                    local elapsedReal = t - lastSec
                    realSecAccum = realSecAccum + elapsedReal
                    local elapsedClk = clockAccum - secStartAccum
                    if elapsedReal >= 1 and elapsedReal <= 5 and elapsedClk > 0.05 then
                        local instRate = elapsedClk / elapsedReal
                        if instRate < 0.25 then instRate = 0.25 end
                        if instRate > 16.0 then instRate = 16.0 end
                        cpuRate = cpuRate * 0.7 + instRate * 0.3
                    end
                    secStartAccum = clockAccum
                    lastSec = t
                elseif t < lastSec then
                    secStartAccum = clockAccum
                    lastSec = t
                end

                local frac = (clockAccum - secStartAccum) / cpuRate
                if frac < 0 then frac = 0 elseif frac > 0.999 then frac = 0.999 end
                return realSecAccum + frac
            end
        end
    end

    -- FIX: jam bisa lompat mundur ~4295 detik (overflow 32-bit), bikin semua timer macet
    do
        local rawNow = nowSec
        local prev, acc = rawNow(), 0
        nowSec = function()
            local t = rawNow()
            local d = t - prev
            prev = t
            if d < 0 then
                d = d + 4294.967296
                if d < 0 or d > 60 then d = 0 end
            end
            acc = acc + d
            return acc
        end
    end

    local function parseTdText(text)
        local raw = tostring(text or ""):gsub("[\r\n]", " ")
        local clean = stripColors(raw):gsub("~[^~]-~", ""):upper():match("^%s*(.-)%s*$") or ""
        return raw, clean
    end

    local Fish = {
        DEFAULT_FISH_CMD = FISH_LIST_CMD,
        PRIMARY_TD_ID = 2117,
        CLICK_DELAY_MIN_MS = 200,
        CLICK_DELAY_MAX_MS = 1500,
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
        lastPollRelAt = 0,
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
        lastValidFishCmd = FISH_LIST_CMD,

        -- Dynamic TextDraw tracking
        activeTdId = nil,
        lastKnownTdId = 2117,
        fishingSessionActive = false,
        fishingSessionAt = 0,
        lastTdUpdateAt = 0,
        lastTdPollAt = 0,
        lastTdScanAt = 0,
        ignoredStaticTds = {},
        tdBaselineText = {},

        fishCmdBuf = ffi.new("char[32]"),
        autoRelease = imgui.new.bool(false),
        minWeight = ffi.new("int[1]", 10),
        releaseDelay = ffi.new("int[1]", 1200),
        clickDelayMin = ffi.new("int[1]", 450),
        clickDelayMax = ffi.new("int[1]", 950),

        fishList = {},
        fishSummary = "Belum dimuat",
        releaseStatus = "Idle",
        releaseState = "IDLE",
        releaseMode = nil,
        releaseQueue = {},
        targetMaxWeight = 10,
        releasedCount = 0,
        resumeFishingAfterRelease = false,
        releaseStateTimer = nil,
        nextReleaseAt = 0,

        keys = {
            F = {value = 16, offset = 4, size = 2},
            H = {value = 192, offset = 36, size = 1},
            Y = {value = 64, offset = 36, size = 1}
        }
    }
    ffi.fill(Fish.fishCmdBuf, ffi.sizeof(Fish.fishCmdBuf), 0)
    ffi.copy(Fish.fishCmdBuf, Fish.DEFAULT_FISH_CMD:sub(1, ffi.sizeof(Fish.fishCmdBuf) - 1), math.min(#Fish.DEFAULT_FISH_CMD, ffi.sizeof(Fish.fishCmdBuf) - 1))

    local function setFishCmdBuffer(cmdStr)
        local clean = ctx.normalizeServerCmd(cmdStr, FISH_LIST_CMD)
        local maxLen = ffi.sizeof(Fish.fishCmdBuf) - 1
        if #clean > maxLen then clean = clean:sub(1, maxLen) end
        ffi.fill(Fish.fishCmdBuf, ffi.sizeof(Fish.fishCmdBuf), 0)
        ffi.copy(Fish.fishCmdBuf, clean, #clean)
        Fish.lastValidFishCmd = clean
    end

    local function getClickRange()
        local dMin = clamp(math.floor((tonumber(Fish.clickDelayMin[0]) or 450) + 0.5), Fish.CLICK_DELAY_MIN_MS, Fish.CLICK_DELAY_MAX_MS)
        local dMax = clamp(math.floor((tonumber(Fish.clickDelayMax[0]) or 950) + 0.5), Fish.CLICK_DELAY_MIN_MS, Fish.CLICK_DELAY_MAX_MS)
        if dMax < dMin then dMax = dMin end
        return dMin, dMax
    end

    function Fish.getConfigLines()
        local rawCmd = trim(ffi.string(Fish.fishCmdBuf):gsub("[\r\n]", ""))
        local cmdSave = Fish.lastValidFishCmd
        if rawCmd ~= "" then
            cmdSave = ctx.normalizeServerCmd(rawCmd, FISH_LIST_CMD)
            Fish.lastValidFishCmd = cmdSave
        end
        local dMin, dMax = getClickRange()
        return {
            "fish_cmd=" .. cmdSave,
            "fish_cmd_default=" .. FISH_LIST_CMD,
            "fish_auto_release=" .. tostring(Fish.autoRelease[0] == true),
            "fish_min_weight=" .. tostring(clamp(math.floor((tonumber(Fish.minWeight[0]) or 10) + 0.5), 1, 200)),
            "fish_release_delay=" .. tostring(clamp(math.floor((tonumber(Fish.releaseDelay[0]) or 1200) + 0.5), 500, 3000)),
            "fish_click_min=" .. tostring(dMin),
            "fish_click_max=" .. tostring(dMax),
        }
    end

    function Fish.loadConfig(parsed)
        Fish.enabled = false
        local savedDef = parsed["fish_cmd_default"]
        local savedCmd = parsed["fish_cmd"]
        if savedDef ~= nil and savedDef ~= FISH_LIST_CMD then
            setFishCmdBuffer(FISH_LIST_CMD)
        elseif savedCmd and savedCmd ~= "" then
            setFishCmdBuffer(savedCmd)
        else
            setFishCmdBuffer(FISH_LIST_CMD)
        end
        if parsed["fish_auto_release"] ~= nil then Fish.autoRelease[0] = ctx.parseBoolStr(parsed["fish_auto_release"], false) end
        if parsed["fish_min_weight"] ~= nil then Fish.minWeight[0] = ctx.parseIntClamped(parsed["fish_min_weight"], 10, 1, 200) end
        if parsed["fish_release_delay"] ~= nil then Fish.releaseDelay[0] = ctx.parseIntClamped(parsed["fish_release_delay"], 1200, 500, 3000) end
        if parsed["fish_click_min"] ~= nil then Fish.clickDelayMin[0] = ctx.parseIntClamped(parsed["fish_click_min"], 450, Fish.CLICK_DELAY_MIN_MS, Fish.CLICK_DELAY_MAX_MS) end
        if parsed["fish_click_max"] ~= nil then Fish.clickDelayMax[0] = ctx.parseIntClamped(parsed["fish_click_max"], 950, Fish.CLICK_DELAY_MIN_MS, Fish.CLICK_DELAY_MAX_MS) end
        if Fish.clickDelayMax[0] < Fish.clickDelayMin[0] then Fish.clickDelayMax[0] = Fish.clickDelayMin[0] end
    end

    function Fish.resetConfig()
        setFishCmdBuffer(FISH_LIST_CMD)
        Fish.autoRelease[0] = false
        Fish.minWeight[0] = 10
        Fish.releaseDelay[0] = 1200
        Fish.clickDelayMin[0] = 450
        Fish.clickDelayMax[0] = 950
    end

    function Fish.resolveLogPath()
        if Fish.activeLogPath then return Fish.activeLogPath end
        Fish.activeLogPath = ctx.resolveWorkFilePath(Fish.LOG_FILE_NAME)
        return Fish.activeLogPath
    end

    function Fish.rotateLogIfNeeded(path)
        local ok, f = pcall(io.open, path, "r")
        if not ok or not f then return end
        local okS, sz = pcall(function() return f:seek("end") end)
        pcall(function() f:close() end)
        if okS and type(sz) == "number" and sz > Fish.LOG_MAX_BYTES then
            pcall(os.remove, path .. ".old")
            pcall(os.rename, path, path .. ".old")
        end
    end

    function Fish.writeLog(level, msg)
        local cleanMsg = tostring(msg or ""):gsub("[\r\n]", " ")
        Fish.lastShortLog = shortText("[" .. tostring(level) .. "] " .. cleanMsg, 44)
        if not io or not io.open then Fish.logWriteOk = false return false end
        local path = Fish.resolveLogPath()
        Fish.rotateLogIfNeeded(path)
        local okDate, ts = pcall(os.date, "%Y-%m-%d %H:%M:%S")
        if not okDate or not ts then ts = "no-date" end
        local line = string.format("[%s | %.2fs] [%s] %s\n", ts, nowSec(), tostring(level), cleanMsg)
        local okOpen, f = pcall(io.open, path, "a")
        if (not okOpen or not f) and path ~= Fish.LOG_FILE_NAME then
            okOpen, f = pcall(io.open, Fish.LOG_FILE_NAME, "a")
            if okOpen and f then Fish.activeLogPath = Fish.LOG_FILE_NAME end
        end
        if not okOpen or not f then Fish.logWriteOk = false return false end
        local okW = pcall(function() f:write(line) f:flush() f:close() end)
        if okW then Fish.logWriteOk = true Fish.logWriteCount = Fish.logWriteCount + 1 return true end
        Fish.logWriteOk = false
        return false
    end

    function Fish.writeLogThrottled(key, intervalSec, level, msg)
        local now = nowSec()
        if (now - (Fish.logThrottle[key] or -9999)) >= intervalSec then
            Fish.logThrottle[key] = now
            return Fish.writeLog(level, msg)
        end
        return false
    end

    function Fish.clearDebugLog()
        if not io or not io.open then return false end
        local okOpen, f = pcall(io.open, Fish.resolveLogPath(), "w")
        if okOpen and f then
            pcall(function() f:write("=== LOG DIBERSIHKAN ===\n") f:flush() f:close() end)
            Fish.logWriteCount = 0
            Fish.logThrottle = {}
            Fish.lastShortLog = "Log dibersihkan"
            return true
        end
        return false
    end

    function Fish.dumpSnapshot(tag)
        local dMin, dMax = getClickRange()
        Fish.writeLog("DIAG", string.format(
            "SNAPSHOT[%s] en=%s rel=%s sess=%s td=%s sync=%s pkt207=%d len=%d cur=%s sent=%d sendSt=%s delay=%d-%dms",
            tostring(tag), tostring(Fish.enabled), tostring(Fish.releaseState),
            tostring(Fish.fishingSessionActive), tostring(Fish.activeTdId or Fish.PRIMARY_TD_ID),
            Fish.lastSyncBytes and "OK" or "NO", Fish.pkt207Count, Fish.lastPkt207Len,
            tostring(Fish.currentLetter or "-"), Fish.sentCount, tostring(Fish.lastSendStatus),
            dMin, dMax
        ))
    end

    function Fish.getFishCmd()
        local cmd = trim(ffi.string(Fish.fishCmdBuf))
        if cmd == "" then return Fish.DEFAULT_FISH_CMD end
        if cmd:sub(1, 1) ~= "/" then cmd = "/" .. cmd end
        return cmd
    end

    function Fish.queueDialogResponse(id, btn, listitem, input, delaySec)
        Fish.pendingDialog = { id = id, btn = btn, listitem = listitem, input = input or "", time = nowSec() + (delaySec or 0.10) }
    end

    function Fish.queueChatCmd(cmd, delaySec)
        Fish.pendingChatCmd = cmd
        Fish.pendingChatTime = nowSec() + (delaySec or 0)
    end

    function Fish.resetInput()
        Fish.currentLetter = nil
        Fish.nextInputTime = 0
        Fish.letterEnteredAtSec = 0
        if Fish.keyReleasePending then Fish.keyReleaseTime = 0 end
    end

    function Fish.snapshotStaticTds()
        Fish.ignoredStaticTds = {}
        Fish.tdBaselineText = {}
        if not sampTextdrawIsExists or not sampTextdrawGetString then return end
        for id = 2048, 2303 do
            if id ~= Fish.PRIMARY_TD_ID then
                local okEx, exists = pcall(sampTextdrawIsExists, id)
                if okEx and exists then
                    local okStr, txt = pcall(sampTextdrawGetString, id)
                    if okStr and txt ~= nil then
                        local _, clean = parseTdText(txt)
                        if Fish.keys[clean] then
                            Fish.ignoredStaticTds[id] = true
                            Fish.tdBaselineText[id] = clean
                        end
                    end
                end
            end
        end
    end

    function Fish.setSessionActive(active)
        if active then
            Fish.fishingSessionActive = true
            Fish.fishingSessionAt = nowSec()
            Fish.activeTdId = nil
            Fish.lastTdUpdateAt = 0
            Fish.lastTdPollAt = 0
            Fish.lastTdScanAt = 0
            Fish.lastLoggedAlt = nil
            Fish.snapshotStaticTds()
        else
            Fish.fishingSessionActive = false
            Fish.fishingSessionAt = 0
            Fish.activeTdId = nil
            Fish.lastTdUpdateAt = 0
            Fish.lastLoggedAlt = nil
            Fish.ignoredStaticTds = {}
            Fish.tdBaselineText = {}
        end
    end

    function Fish.finishReleaseSequence(msg, keepResume, clearPendingDlg)
        local shouldResume = Fish.resumeFishingAfterRelease and Fish.enabled and (keepResume ~= false)
        Fish.releaseState = "IDLE"
        Fish.releaseEnteredAtSec = 0
        Fish.releaseMode = nil
        Fish.releaseQueue = {}
        Fish.releaseStateTimer = nil
        Fish.resumeFishingAfterRelease = false
        Fish.pendingChatCmd = nil
        if clearPendingDlg then
            Fish.pendingDialog = nil
        end
        Fish.releaseStatus = msg or "Selesai"
        Fish.writeLog("INFO", "RELEASE_END: " .. tostring(Fish.releaseStatus))
        if shouldResume then
            Fish.fishScheduled = true
            Fish.fishTime = nowSec() + 0.6
        end
    end

    function Fish.toggle()
        Fish.enabled = not Fish.enabled
        Fish.resetInput()
        Fish.setSessionActive(false)
        Fish.fishScheduled = false
        Fish.startHandled = false
        Fish.pendingDialog = nil
        Fish.pendingChatCmd = nil
        if Fish.releaseState ~= "IDLE" then
            Fish.finishReleaseSequence(Fish.enabled and "Reset (Turn On)" or "Dihentikan (Turn Off)", false, true)
        end
        if Fish.enabled then
            Fish.sentCount = 0
            Fish.lastClickDelayMs = 0
            Fish.lastTdText = "-"
            Fish.altTdInfo = "-"
            Fish.lastSendStatus = "-"
            Fish.enabledAtSec = os.time()
            Fish.lastSentAtSec = 0
            Fish.lastSentChangeSec = Fish.enabledAtSec
            Fish.fishScheduled = true
            Fish.fishTime = nowSec()
            Fish.writeLog("INFO", "=== FISH TURN ON ===")
            Fish.dumpSnapshot("TURN_ON")
        else
            Fish.resumeFishingAfterRelease = false
            Fish.writeLog("INFO", "=== FISH TURN OFF ===")
        end
    end

    function Fish.turnOff()
        if Fish.enabled then
            Fish.toggle()
        elseif Fish.releaseState ~= "IDLE" then
            Fish.finishReleaseSequence("Dihentikan", false, true)
        end
    end

    function Fish.startFishing()
        if not Fish.enabled then return end
        Fish.resetInput()
        Fish.setSessionActive(false)
        Fish.fishScheduled = false
        Fish.startHandled = false
        Fish.altTdInfo = "-"
        sampSendChat(FISH_START_CMD)
    end

    function Fish.startRefreshFishList()
        if Fish.releaseState ~= "IDLE" then Fish.releaseStatus = "Sedang sibuk..." return end
        Fish.resetInput()
        Fish.setSessionActive(false)
        Fish.releasedCount = 0
        Fish.releaseState = "WAIT_LIST_REFRESH"
        Fish.releaseEnteredAtSec = os.time()
        Fish.releaseMode = nil
        Fish.resumeFishingAfterRelease = false
        Fish.releaseStateTimer = nowSec() + 6.0
        Fish.releaseStatus = "Membuka daftar ikan..."
        Fish.writeLog("INFO", "RELEASE_START: refresh cmd=" .. Fish.getFishCmd())
        Fish.queueChatCmd(Fish.getFishCmd(), 0.05)
    end

    function Fish.startQueueRelease()
        if Fish.releaseState ~= "IDLE" then Fish.releaseStatus = "Masih jalan!" return end
        local q = {}
        for i = 1, #Fish.fishList do
            local f = Fish.fishList[i]
            if f.selected then
                table.insert(q, { name = f.name, size = f.size, weight = f.weight })
                f.selected = false
            end
        end
        if #q == 0 then Fish.releaseStatus = "Pilih minimal 1 ikan dulu!" return end
        Fish.resetInput()
        Fish.setSessionActive(false)
        Fish.fishScheduled = false
        Fish.releaseQueue = q
        Fish.releasedCount = 0
        Fish.releaseMode = "QUEUE"
        Fish.resumeFishingAfterRelease = Fish.enabled
        Fish.releaseState = "WAIT_LIST_FOR_RELEASE"
        Fish.releaseEnteredAtSec = os.time()
        Fish.releaseStateTimer = nowSec() + 6.0
        Fish.nextReleaseAt = nowSec()
        Fish.releaseStatus = "Memulai release (" .. tostring(#q) .. " ikan)..."
        Fish.writeLog("INFO", "RELEASE_START: queue(" .. tostring(#q) .. ") cmd=" .. Fish.getFishCmd())
        Fish.queueChatCmd(Fish.getFishCmd(), 0.05)
    end

    function Fish.startBelowWeightRelease(fromAutoFish)
        local mw = clamp(tonumber(Fish.minWeight[0]) or 10, 1, 200)
        Fish.minWeight[0] = mw
        if Fish.releaseState ~= "IDLE" and not fromAutoFish then return end
        Fish.resetInput()
        Fish.setSessionActive(false)
        Fish.fishScheduled = false
        Fish.releaseQueue = {}
        Fish.releasedCount = 0
        Fish.targetMaxWeight = mw
        Fish.releaseMode = "BELOW_WEIGHT"
        Fish.resumeFishingAfterRelease = fromAutoFish or Fish.enabled
        Fish.nextReleaseAt = nowSec()
        Fish.releaseEnteredAtSec = os.time()
        Fish.writeLog("INFO", "RELEASE_START: below<" .. tostring(mw) .. "kg auto=" .. tostring(fromAutoFish == true) .. " cmd=" .. Fish.getFishCmd())
        if fromAutoFish then
            Fish.releaseState = "WAIT_LIST_DELAY"
            Fish.releaseStateTimer = nowSec() + 1.0
            Fish.releaseStatus = "Cek ikan < " .. tostring(mw) .. "kg..."
        else
            Fish.releaseState = "WAIT_LIST_FOR_RELEASE"
            Fish.releaseStateTimer = nowSec() + 6.0
            Fish.releaseStatus = "Buang ikan < " .. tostring(mw) .. "kg..."
            Fish.queueChatCmd(Fish.getFishCmd(), 0.05)
        end
    end

    function Fish.countSelectedFish()
        local c = 0
        for i = 1, #Fish.fishList do if Fish.fishList[i].selected then c = c + 1 end end
        return c
    end

    function Fish.isFishListDialog(style, title, text)
        local t = trim(stripColors(title)):lower()
        if t:find("fish menu", 1, true) then return false end
        if t:find("loaded", 1, true) and t:find("fish", 1, true) then return true end
        local body = stripColors(text):lower()
        if body:find("fish name", 1, true) and body:find("weight", 1, true) then return true end
        return false
    end

    function Fish.isFishMenuDialog(style, title)
        if style ~= 2 and style ~= 4 then return false end
        return trim(stripColors(title)):lower():find("fish menu", 1, true) ~= nil
    end

    function Fish.isReleaseConfirmDialog(style, title, text)
        if style ~= 0 then return false end
        local combined = (stripColors(title) .. " " .. stripColors(text)):lower()
        for _, w in ipairs({"release", "buang", "yakin", "confirm", "lepaskan"}) do
            if combined:find(w, 1, true) then return true end
        end
        return false
    end

    function Fish.parseFishListDialog(style, title, text)
        local cleanTitle = trim(stripColors(title))
        local summary = cleanTitle:match("Loaded%s+(.-)$") or cleanTitle
        local items, lines = {}, {}
        for line in stripColors(text):gsub("\r\n", "\n"):gsub("\r", "\n"):gmatch("([^\n]+)") do
            local t = trim(line)
            if t ~= "" then table.insert(lines, t) end
        end
        if #lines == 0 then return items, summary end
        local firstLow = lines[1]:lower()
        local startIdx = (style == 5 or (firstLow:find("fish name", 1, true) and firstLow:find("weight", 1, true))) and 2 or 1
        local idx = 0
        for i = startIdx, #lines do
            local cols = {}
            for col in lines[i]:gmatch("([^\t]+)") do
                local c = trim(col)
                if c ~= "" then table.insert(cols, c) end
            end
            local name = cols[1] or lines[i]
            local nameLow = name:lower()
            local size = cols[2] or "-"
            local weight = tonumber((cols[3] or ""):match("(%d+%.?%d*)"))
                or tonumber((cols[2] or ""):match("(%d+%.?%d*)"))
                or tonumber(lines[i]:match("(%d+%.?%d*)%s*kg"))
                or 0
            local isNonFish = (weight <= 0)
                or nameLow:find("fish name", 1, true)
                or nameLow:find("total", 1, true)
                or nameLow == "next" or nameLow == "prev"
                or nameLow == "back" or nameLow == "close"
                or nameLow == "kosong" or nameLow == "empty"
            if name ~= "" and not isNonFish then
                table.insert(items, { idx = idx, name = name, size = size, weight = weight, selected = false })
            end
            idx = idx + 1
        end
        return items, summary
    end

    function Fish.findReleaseMenuItem(text)
        local idx = 0
        for line in stripColors(text):gsub("\r\n", "\n"):gsub("\r", "\n"):gmatch("([^\n]+)") do
            local t = trim(line)
            if t ~= "" then
                if t:lower():find("release", 1, true) then return idx end
                idx = idx + 1
            end
        end
        return nil
    end

    function Fish.detectLetter(text, sourceId)
        if not Fish.enabled or Fish.releaseState ~= "IDLE" then return end
        local raw, clean = parseTdText(text)
        local srcId = tonumber(sourceId) or Fish.PRIMARY_TD_ID
        local isValid = (Fish.keys[clean] ~= nil)

        -- Jangan biarkan update kosong/acak dari TD 2117 me-reset huruf saat sesi terkunci di ALT TD
        if not isValid then
            if Fish.activeTdId ~= nil and srcId ~= Fish.activeTdId then
                return
            end
            if srcId == Fish.PRIMARY_TD_ID or srcId == Fish.activeTdId then
                Fish.lastTdText = raw
            end
            Fish.resetInput()
            -- FIX: lepas kunci TD kalau isinya bukan huruf, biar slot lain discan lagi
            if srcId == Fish.activeTdId then Fish.activeTdId = nil end
            return
        end

        local now = nowSec()
        if srcId == Fish.PRIMARY_TD_ID or Fish.activeTdId == nil or Fish.activeTdId == srcId then
            Fish.activeTdId = srcId
            Fish.lastKnownTdId = srcId
            Fish.lastTdUpdateAt = now
            if not Fish.fishingSessionActive then
                Fish.fishingSessionActive = true
                Fish.fishingSessionAt = now
            end
            Fish.lastTdText = raw
            if srcId ~= Fish.PRIMARY_TD_ID then
                Fish.altTdInfo = tostring(srcId) .. " (" .. clean .. ")"
            end
        else
            -- Jika sedang terkunci pada TD lain yang masih aktif update, abaikan sumber berbeda
            if (now - Fish.lastTdUpdateAt) < 1.5 then
                return
            end
            Fish.activeTdId = srcId
            Fish.lastKnownTdId = srcId
            Fish.lastTdUpdateAt = now
            Fish.lastTdText = raw
            if srcId ~= Fish.PRIMARY_TD_ID then
                Fish.altTdInfo = tostring(srcId) .. " (" .. clean .. ")"
            end
        end

        if Fish.currentLetter ~= clean then
            local dMin, dMax = getClickRange()
            Fish.currentLetter = clean
            Fish.letterSetAt = now
            -- Debounce singkat 0.15s saat huruf berganti cepat, tanpa tertahan timer lama melebihi batas slider
            local minReady = now + 0.15
            local maxReady = now + (dMax / 1000)
            if Fish.nextInputTime < minReady then
                Fish.nextInputTime = minReady
            elseif Fish.nextInputTime > maxReady then
                Fish.nextInputTime = now + (math.random(dMin, dMax) / 1000)
            end
            Fish.letterEnteredAtSec = os.time()
            local srcTag = (srcId == Fish.PRIMARY_TD_ID) and "" or (" [TD " .. tostring(srcId) .. "]")
            Fish.writeLog("INFO", "LETTER_SET: " .. clean .. srcTag)
        end
    end

    function Fish.checkAltTd(id, text)
        if not Fish.enabled or Fish.releaseState ~= "IDLE" or id == Fish.PRIMARY_TD_ID then return end
        local raw, clean = parseTdText(text)

        -- Jika ID ini sudah menjadi TD aktif sesi ini, teruskan semua update (termasuk kosong)
        if Fish.activeTdId == id then
            Fish.detectLetter(raw, id)
            return
        end

        if not Fish.keys[clean] then
            if Fish.ignoredStaticTds[id] then
                Fish.ignoredStaticTds[id] = nil
                Fish.tdBaselineText[id] = nil
            end
            return
        end

        local info = tostring(id) .. " (" .. clean .. ")"
        Fish.altTdInfo = info
        if info ~= Fish.lastLoggedAlt then
            Fish.lastLoggedAlt = info
            Fish.writeLogThrottled("alt_td", 1.5, "WARN", "ALT_TD: " .. info)
        end

        -- Jika sebelumnya statis sebelum DLG 905, abaikan selama teksnya belum berubah
        if Fish.ignoredStaticTds[id] then
            if clean == Fish.tdBaselineText[id] then return end
            Fish.ignoredStaticTds[id] = nil
            Fish.tdBaselineText[id] = nil
        end

        -- Auto-lock ke PlayerTextDraw (2048..2303) atau lastKnownTdId saat sesi mancing aktif
        local isCandidate = (id >= 2048 and id <= 2303) or (id == Fish.lastKnownTdId)
        if Fish.fishingSessionActive and isCandidate then
            local now = nowSec()
            local primaryFresh = (Fish.activeTdId == Fish.PRIMARY_TD_ID) and ((now - Fish.lastTdUpdateAt) < 1.5)
            if not primaryFresh then
                Fish.detectLetter(raw, id)
            end
        end
    end

    -- FIX: huruf tidak berubah > 3 detik = kemungkinan TD yang dibaca sudah basi
    function Fish.checkStale()
        if not Fish.enabled or Fish.releaseState ~= "IDLE" or not Fish.currentLetter then return end
        if not sampTextdrawIsExists or not sampTextdrawGetString then return end
        local now = nowSec()
        if now - (Fish.letterSetAt or now) < 3 then return end
        Fish.letterSetAt = now

        local oldId = Fish.activeTdId
        local found, altId, altTxt = {}, nil, nil
        for id = 2048, 2303 do
            local okEx, exists = pcall(sampTextdrawIsExists, id)
            if okEx and exists then
                local okStr, txt = pcall(sampTextdrawGetString, id)
                if okStr and txt then
                    local _, clean = parseTdText(txt)
                    if #clean > 0 and #clean <= 12 then found[#found + 1] = id .. "=" .. clean end
                    if id ~= oldId and Fish.keys[clean] and not Fish.ignoredStaticTds[id] then
                        altId, altTxt = id, txt
                    end
                end
            end
        end
        Fish.writeLog("WARN", "STALE td=" .. tostring(oldId) .. " cur=" .. tostring(Fish.currentLetter)
            .. " send=" .. tostring(Fish.lastSendStatus) .. " | " .. table.concat(found, ", "))

        -- Pindah hanya kalau ada kandidat lain, kalau tidak tetap pencet huruf yang ada
        if altId and oldId then
            Fish.ignoredStaticTds[oldId] = true
            Fish.tdBaselineText[oldId] = Fish.currentLetter
            Fish.activeTdId = nil
            Fish.resetInput()
            Fish.detectLetter(altTxt, altId)
        end
    end

    function Fish.pollActiveTextDraw()
        if not Fish.enabled or Fish.releaseState ~= "IDLE" then return end
        if not sampTextdrawIsExists or not sampTextdrawGetString then return end

        local now = nowSec()
        -- Kedaluwarsa otomatis sesi mancing jika > 65 detik tanpa hasil
        if Fish.fishingSessionActive and Fish.fishingSessionAt > 0 and (now - Fish.fishingSessionAt) > 65 then
            Fish.setSessionActive(false)
        end

        -- 1) Jika TD aktif sudah terkunci, pantau terus tiap 50ms (menangkap onTextDrawSetString tanpa ubah hub.lua)
        if Fish.activeTdId ~= nil then
            if (now - Fish.lastTdPollAt) < 0.05 then return end
            Fish.lastTdPollAt = now
            local okEx, exists = pcall(sampTextdrawIsExists, Fish.activeTdId)
            if not okEx or not exists then
                Fish.activeTdId = nil
                Fish.resetInput()
                return
            end
            local okStr, txt = pcall(sampTextdrawGetString, Fish.activeTdId)
            if okStr and txt ~= nil then
                Fish.detectLetter(txt, Fish.activeTdId)
            end
            return
        end

        -- 2) Jika sesi mancing aktif tapi belum terkunci pada TD mana pun, scan slot tiap 120ms
        if not Fish.fishingSessionActive then return end
        if (now - Fish.lastTdScanAt) < 0.12 then return end
        Fish.lastTdScanAt = now

        local function tryReadTd(id)
            local okEx, exists = pcall(sampTextdrawIsExists, id)
            if not okEx or not exists then
                if Fish.ignoredStaticTds[id] then
                    Fish.ignoredStaticTds[id] = nil
                    Fish.tdBaselineText[id] = nil
                end
                return false
            end
            local okStr, txt = pcall(sampTextdrawGetString, id)
            if not okStr or txt == nil then return false end
            local _, clean = parseTdText(txt)
            if Fish.ignoredStaticTds[id] then
                if clean == Fish.tdBaselineText[id] then return false end
                Fish.ignoredStaticTds[id] = nil
                Fish.tdBaselineText[id] = nil
            end
            if Fish.keys[clean] then
                Fish.detectLetter(txt, id)
                return true
            end
            return false
        end

        if tryReadTd(Fish.PRIMARY_TD_ID) then return end
        if Fish.lastKnownTdId and Fish.lastKnownTdId ~= Fish.PRIMARY_TD_ID then
            if tryReadTd(Fish.lastKnownTdId) then return end
        end
        for id = 2048, 2303 do
            if id ~= Fish.PRIMARY_TD_ID and id ~= Fish.lastKnownTdId then
                if tryReadTd(id) then return end
            end
        end
    end

    function Fish.captureSyncPacket(bs)
        if not bs or Fish.sendingFakeSync then return end
        local used = raknetBitStreamGetNumberOfBytesUsed(bs)
        Fish.pkt207Count = Fish.pkt207Count + 1
        Fish.lastPkt207Len = tonumber(used) or -1
        if used < 69 then return end
        local origOffset = raknetBitStreamGetReadOffset(bs)
        raknetBitStreamSetReadOffset(bs, 8)
        local bytes = {}
        for i = 1, 68 do bytes[i] = raknetBitStreamReadInt8(bs) % 256 end
        raknetBitStreamSetReadOffset(bs, origOffset)
        local kCur = bytes[5] + bytes[6] * 256
        if math.floor(kCur / 16) % 2 == 1 then kCur = kCur - 16 end
        bytes[5] = kCur % 256
        bytes[6] = math.floor(kCur / 256)
        bytes[37] = bytes[37] % 64
        Fish.lastSyncBytes = bytes
        if not Fish.syncFirstCaptured then
            Fish.syncFirstCaptured = true
            Fish.writeLog("INFO", "SYNC_OK: paket 207 (" .. tostring(used) .. "B)")
        end
    end

    function Fish.sendKey(letter, releaseOnly)
        local key = Fish.keys[letter]
        if not key then Fish.lastSendStatus = "BAD_KEY" return end
        if not isCharOnFoot(PLAYER_PED) then Fish.lastSendStatus = "NOT_ON_FOOT" return end

        local vkMap = { F = 0x46, H = 0x48, Y = 0x59 }
        if not Fish.lastSyncBytes and setVirtualKeyDown and vkMap[letter] then
            if pcall(setVirtualKeyDown, vkMap[letter], not releaseOnly) then
                Fish.lastSendStatus = "OK_VK"
                if not releaseOnly then
                    Fish.sentCount = Fish.sentCount + 1
                    Fish.lastSentAtSec = os.time()
                    Fish.lastSentChangeSec = Fish.lastSentAtSec
                end
                return
            end
        end

        if not Fish.lastSyncBytes then Fish.lastSendStatus = "NO_SYNC_207" return end

        local copy = {}
        for i = 1, 68 do copy[i] = Fish.lastSyncBytes[i] end
        local kCur = copy[5] + copy[6] * 256
        if math.floor(kCur / 16) % 2 == 1 then kCur = kCur - 16 end
        copy[5] = kCur % 256
        copy[6] = math.floor(kCur / 256)
        copy[37] = copy[37] % 64

        if not releaseOnly then
            local idx = key.offset + 1
            if key.size == 2 then
                local cur = copy[idx] + copy[idx + 1] * 256
                if math.floor(cur / key.value) % 2 == 0 then cur = cur + key.value end
                copy[idx] = cur % 256
                copy[idx + 1] = math.floor(cur / 256)
            else
                copy[idx] = (copy[idx] % 64) + key.value
            end
        end

        local bs = raknetNewBitStream()
        if not bs or bs == 0 then Fish.lastSendStatus = "BS_FAIL" return end
        raknetBitStreamWriteInt8(bs, 207)
        for i = 1, 68 do raknetBitStreamWriteInt8(bs, copy[i]) end
        Fish.sendingFakeSync = true
        local ok = pcall(raknetSendBitStream, bs)
        Fish.sendingFakeSync = false
        pcall(raknetDeleteBitStream, bs)

        if not ok then Fish.lastSendStatus = "SEND_ERR" return end
        Fish.lastSendStatus = "OK"
        if not releaseOnly then
            Fish.sentCount = Fish.sentCount + 1
            Fish.lastSentAtSec = os.time()
            Fish.lastSentChangeSec = Fish.lastSentAtSec
        end
    end

    function Fish.handleShowDialog(dialogId, style, title, button1, button2, text)
        if not dialogId or dialogId < 0 or dialogId == 65535 then return end
        Fish.writeLogThrottled("dlg_in_" .. tostring(dialogId), 1, "INFO",
            string.format("DLG id=%d style=%d title='%s'", dialogId, style, shortText(stripColors(title), 30)))

        local now = nowSec()
        if Fish.isFishListDialog(style, title, text) then
            local parsed, summary = Fish.parseFishListDialog(style, title, text)
            Fish.fishList = parsed
            Fish.fishSummary = summary
            if Fish.releaseState == "WAIT_LIST_REFRESH" then
                Fish.queueDialogResponse(dialogId, 0, -1, "", 0.08)
                Fish.finishReleaseSequence(Fish.releasedCount > 0 and ("Selesai! Released: " .. tostring(Fish.releasedCount)) or ("Terbaca " .. tostring(#parsed) .. " ikan"), true, false)
                return false
            end
            if Fish.releaseState == "WAIT_LIST_FOR_RELEASE" or Fish.releaseState == "WAIT_AFTER_RELEASE" then
                local targetRow = nil
                if Fish.releaseMode == "QUEUE" then
                    while #Fish.releaseQueue > 0 do
                        local want = Fish.releaseQueue[1]
                        for i = 1, #parsed do
                            local f = parsed[i]
                            if f.name == want.name and f.size == want.size and f.weight == want.weight then targetRow = f break end
                        end
                        table.remove(Fish.releaseQueue, 1)
                        if targetRow then break end
                    end
                elseif Fish.releaseMode == "BELOW_WEIGHT" then
                    for i = 1, #parsed do
                        if parsed[i].weight > 0 and parsed[i].weight < Fish.targetMaxWeight then
                            targetRow = parsed[i]
                            break
                        end
                    end
                end
                if targetRow then
                    local waitTime = math.max(0.12, Fish.nextReleaseAt - now)
                    Fish.queueDialogResponse(dialogId, 1, targetRow.idx, "", waitTime)
                    Fish.releaseState = "WAIT_FISH_MENU"
                    Fish.releaseStateTimer = now + waitTime + 4.0
                    Fish.releaseStatus = "Buang: " .. targetRow.name .. " (" .. tostring(targetRow.weight) .. "kg)"
                else
                    Fish.queueDialogResponse(dialogId, 0, -1, "", 0.08)
                    Fish.finishReleaseSequence("Selesai! Released: " .. tostring(Fish.releasedCount) .. " ikan", true, false)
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
            else
                Fish.queueDialogResponse(dialogId, 0, -1, "", 0.10)
                Fish.finishReleaseSequence("Opsi Release tidak ditemukan!", false, false)
            end
            return false
        end

        if Fish.releaseState == "WAIT_AFTER_RELEASE" and Fish.isReleaseConfirmDialog(style, title, text) then
            local delaySec = clamp(tonumber(Fish.releaseDelay[0]) or 1200, 500, 3000) / 1000
            Fish.queueDialogResponse(dialogId, 1, -1, "", 0.15)
            Fish.nextReleaseAt = now + delaySec
            Fish.releaseStateTimer = Fish.nextReleaseAt + 0.15
            return false
        end

        local cleanTitle = trim(stripColors(title or "")):lower()
        local cleanText  = stripColors(text or ""):lower()
        local cleanBtn1  = trim(stripColors(button1 or "")):lower()
        local isStartFishDlg = (dialogId == 905) or (
            cleanTitle:find("fishing", 1, true)
            and cleanText:find("something trigger your fishing pole", 1, true)
            and cleanBtn1:find("start", 1, true)
        )

        if Fish.enabled and Fish.releaseState == "IDLE" and isStartFishDlg
            and (not Fish.startHandled or (now - Fish.lastDialogHandledTime) > 1.0)
        then
            Fish.startHandled = true
            Fish.lastDialogHandledTime = now
            Fish.resetInput()
            Fish.setSessionActive(true)
            Fish.queueDialogResponse(dialogId, 1, -1, "", 0.15)
            return false
        end
    end

    function Fish.onServerMessage(color, text)
        local clean = stripColors(text):lower()
        if Fish.releaseState ~= "IDLE" then
            local isEmptyMsg = clean:find("didn't have any fish", 1, true)
                or clean:find("don't have any fish", 1, true)
                or clean:find("do not have any fish", 1, true)
                or clean:find("have no fish", 1, true)
                or clean:find("no fish", 1, true)
                or clean:find("tidak memiliki ikan", 1, true)
                or clean:find("tidak punya ikan", 1, true)
                or clean:find("tidak ada ikan", 1, true)
                or clean:find("tas ikan kosong", 1, true)
            if isEmptyMsg then
                Fish.fishList = {}
                Fish.fishSummary = "0kg (Kosong)"
                local msg = Fish.releasedCount > 0
                    and ("Selesai! Released: " .. tostring(Fish.releasedCount) .. " (Habis)")
                    or "Tas ikan kosong"
                Fish.finishReleaseSequence(msg, true, true)
                return
            end
        end
        if Fish.enabled and clean:find("anda mendapatkan", 1, true) then
            Fish.setSessionActive(false)
            if Fish.autoRelease[0] and Fish.releaseState == "IDLE" then
                Fish.startBelowWeightRelease(true)
            elseif not Fish.fishScheduled and Fish.releaseState == "IDLE" then
                Fish.fishScheduled = true
                Fish.fishTime = nowSec() + 1.0
                Fish.startHandled = false
                Fish.resetInput()
            end
        elseif Fish.fishingSessionActive and (
            clean:find("lost the fish", 1, true)
            or clean:find("got away", 1, true)
            or clean:find("nothing bit", 1, true)
            or clean:find("tidak mendapatkan", 1, true)
        ) then
            Fish.setSessionActive(false)
        end
    end

    function Fish.tick()
        local now = nowSec()
        if Fish.pendingChatCmd and now >= Fish.pendingChatTime then
            local cmd = Fish.pendingChatCmd
            Fish.pendingChatCmd = nil
            sampSendChat(cmd)
        end
        if Fish.pendingDialog and now >= Fish.pendingDialog.time then
            local d = Fish.pendingDialog
            Fish.pendingDialog = nil
            sampSendDialogResponse(d.id, d.btn, d.listitem, d.input)
            -- Fallback untuk SAMP Addon jika dialog masih terbuka
            if sampIsDialogActive and sampIsDialogActive() and sampCloseCurrentDialogWithButton then
                pcall(sampCloseCurrentDialogWithButton, d.btn)
            end
        end

        -- Bypass onShowDialog khusus SAMP Addon (polling langsung untuk Start + Release Ikan)
        if sampIsDialogActive and sampIsDialogActive() then
            local dlgId = (sampGetCurrentDialogId and sampGetCurrentDialogId()) or -1
            local style = (sampGetCurrentDialogType and sampGetCurrentDialogType()) or -1
            local cap = (sampGetDialogCaption and sampGetDialogCaption()) or ""
            local txt = (sampGetDialogText and sampGetDialogText()) or ""
            local cleanCap = trim(stripColors(cap)):lower()
            local cleanTxt = stripColors(txt):lower()

            -- 1) Auto-klik tombol Start pada dialog Fishing
            if Fish.enabled and Fish.releaseState == "IDLE" then
                local isFishStart = (dlgId == 905) or (
                    cleanCap:find("fishing", 1, true)
                    and cleanTxt:find("something trigger your fishing pole", 1, true)
                )
                if isFishStart and (not Fish.startHandled or (now - Fish.lastDialogHandledTime) > 1.5) then
                    Fish.startHandled = true
                    Fish.lastDialogHandledTime = now
                    Fish.resetInput()
                    Fish.setSessionActive(true)
                    Fish.writeLog("INFO", "POLL_DLG_START id=" .. tostring(dlgId))
                    pcall(sampSendDialogResponse, dlgId, 1, -1, "")
                    if sampCloseCurrentDialogWithButton then
                        pcall(sampCloseCurrentDialogWithButton, 1)
                    end
                end

            -- 2) Auto-baca & auto-release pada dialog Loaded Fishes / Fish Menu / Konfirmasi
            elseif Fish.releaseState ~= "IDLE" and not Fish.pendingDialog
                and (not Fish.lastPollRelAt or (now - Fish.lastPollRelAt) > 0.45)
            then
                if style < 0 then
                    if cleanCap:find("fish menu", 1, true) then
                        style = 2
                    elseif cleanCap:find("loaded", 1, true) or (cleanTxt:find("fish name", 1, true) and cleanTxt:find("weight", 1, true)) then
                        style = 5
                    end
                end
                Fish.lastPollRelAt = now
                Fish.handleShowDialog(dlgId, style, cap, "", "", txt)
            end
        end

        -- State machine release (semua pakai nowSec() real-time & tanpa syarat > 0)
        if Fish.releaseState == "WAIT_LIST_DELAY" and Fish.releaseStateTimer and now >= Fish.releaseStateTimer then
            Fish.releaseState = "WAIT_LIST_FOR_RELEASE"
            Fish.releaseStateTimer = now + 6.0
            sampSendChat(Fish.getFishCmd())
        elseif Fish.releaseState == "WAIT_AFTER_RELEASE" and Fish.releaseStateTimer and now >= Fish.releaseStateTimer then
            if Fish.releaseMode == "QUEUE" and #Fish.releaseQueue == 0 then
                Fish.releaseState = "WAIT_LIST_REFRESH"
                Fish.releaseStateTimer = now + 5.0
                sampSendChat(Fish.getFishCmd())
            else
                Fish.releaseState = "WAIT_LIST_FOR_RELEASE"
                Fish.releaseStateTimer = now + 6.0
                sampSendChat(Fish.getFishCmd())
            end
        elseif (Fish.releaseState == "WAIT_LIST_REFRESH" or Fish.releaseState == "WAIT_LIST_FOR_RELEASE" or Fish.releaseState == "WAIT_FISH_MENU")
            and Fish.releaseStateTimer and now >= Fish.releaseStateTimer then
            Fish.writeLog("WARN", "RELEASE_TIMEOUT state=" .. tostring(Fish.releaseState))
            Fish.finishReleaseSequence("Timeout dialog (cek CMD list ikan)", true, true)
        end

        -- Polling dinamis TextDraw (2117 / ALT_TD / PlayerTextDraw 2048..2303)
        Fish.pollActiveTextDraw()
        Fish.checkStale()

        if Fish.keyReleasePending and now >= Fish.keyReleaseTime then
            local rel = Fish.keyReleaseLetter
            Fish.keyReleasePending = false
            Fish.keyReleaseLetter = nil
            if rel then Fish.sendKey(rel, true) end
        end
        if Fish.enabled and Fish.releaseState == "IDLE" and Fish.currentLetter and not Fish.keyReleasePending and now >= Fish.nextInputTime then
            local dMin, dMax = getClickRange()
            local delay = math.random(dMin, dMax)
            Fish.lastClickDelayMs = delay
            local letter = Fish.currentLetter
            Fish.sendKey(letter, false)
            Fish.keyReleasePending = true
            Fish.keyReleaseLetter = letter
            -- Durasi tahan tombol 60-90ms agar lebih pasti terbaca server
            Fish.keyReleaseTime = now + clamp((delay / 1000) * 0.25, 0.06, 0.09)
            Fish.nextInputTime = now + (delay / 1000)
        end
        if Fish.enabled and Fish.releaseState == "IDLE" and Fish.fishScheduled and now >= Fish.fishTime then
            Fish.fishScheduled = false
            Fish.startFishing()
        end
    end

    function Fish.drawTab()
        local halfW = (imgui.GetContentRegionAvail().x - 6 * AL_DPI_SCALE) / 2
        if drawSelectButton("MANCING##aftab1", Fish.activeTab == 1, halfW, 28) then Fish.activeTab = 1 end
        imgui.SameLine()
        if drawSelectButton("RELEASE IKAN##aftab2", Fish.activeTab == 2, halfW, 28) then Fish.activeTab = 2 end
        imgui.Separator(); imgui.Spacing()

        if Fish.activeTab == 1 then
            imgui.Text("STATUS")
            imgui.TextColored(Fish.enabled and imgui.ImVec4(0.35,1,0.55,1) or imgui.ImVec4(1,0.35,0.4,1), Fish.enabled and "● AUTO FISH ACTIVE" or "● AUTO FISH DISABLED")
            imgui.Spacing()
            if imgui.Button(Fish.enabled and "TURN OFF##aftoggle" or "TURN ON##aftoggle", imgui.ImVec2(-1, 40 * AL_DPI_SCALE)) then Fish.toggle() end
            imgui.Spacing(); imgui.Separator()
            imgui.TextDisabled("Delay Klik Random (200 - 1500 ms):")
            imgui.PushItemWidth(-1)
            if imgui.SliderInt("Min ms##afclickmin", Fish.clickDelayMin, Fish.CLICK_DELAY_MIN_MS, Fish.CLICK_DELAY_MAX_MS) then
                if Fish.clickDelayMax[0] < Fish.clickDelayMin[0] then Fish.clickDelayMax[0] = Fish.clickDelayMin[0] end
                Config.markDirty()
            end
            if itemEditFinished() then Config.saveNow() end
            if imgui.SliderInt("Max ms##afclickmax", Fish.clickDelayMax, Fish.CLICK_DELAY_MIN_MS, Fish.CLICK_DELAY_MAX_MS) then
                if Fish.clickDelayMin[0] > Fish.clickDelayMax[0] then Fish.clickDelayMin[0] = Fish.clickDelayMax[0] end
                Config.markDirty()
            end
            if itemEditFinished() then Config.saveNow() end
            imgui.PopItemWidth()
            imgui.Spacing(); imgui.Separator()
            imgui.Text("Current Letter: " .. (Fish.currentLetter or "-"))
            local relHint = (Fish.releaseState ~= "IDLE") and (" | Rel: " .. tostring(Fish.releaseState)) or ""
            imgui.TextDisabled("Sent: " .. tostring(Fish.sentCount) .. " | Last: " .. tostring(Fish.lastClickDelayMs) .. "ms | Sync: " .. (Fish.lastSyncBytes and "OK" or "NO") .. " | Send: " .. tostring(Fish.lastSendStatus) .. relHint)
            local tdLabel = "TD " .. tostring(Fish.activeTdId or Fish.PRIMARY_TD_ID)
            imgui.TextDisabled(tdLabel .. ": " .. tostring(Fish.lastTdText) .. " | Alt: " .. tostring(Fish.altTdInfo))
            imgui.TextDisabled(tostring(Fish.lastShortLog))
            local lb = (imgui.GetContentRegionAvail().x - 6 * AL_DPI_SCALE) / 2
            if imgui.Button("SIMPAN LOG##afsavelog", imgui.ImVec2(lb, 26 * AL_DPI_SCALE)) then Fish.dumpSnapshot("MANUAL") end
            imgui.SameLine()
            if imgui.Button("HAPUS LOG##afclearlog", imgui.ImVec2(lb, 26 * AL_DPI_SCALE)) then Fish.clearDebugLog() end
        else
            imgui.TextDisabled("CMD List Ikan:")
            imgui.PushItemWidth(-1)
            if imgui.InputText("##affishcmd", Fish.fishCmdBuf, ffi.sizeof(Fish.fishCmdBuf)) then Config.markDirty() end
            if itemEditFinished() then Config.saveNow() end
            imgui.PopItemWidth()
            if imgui.Button("LOAD / REFRESH LIST##afload", imgui.ImVec2(-1, 32 * AL_DPI_SCALE)) then Fish.startRefreshFishList() end
            imgui.Text("Isi: " .. tostring(Fish.fishSummary))
            imgui.TextDisabled("Status: " .. tostring(Fish.releaseStatus))
            imgui.BeginChild("##affishlist_box", imgui.ImVec2(-1, 145 * AL_DPI_SCALE), true)
            if #Fish.fishList == 0 then
                imgui.TextDisabled("Belum ada data ikan.")
            else
                local mw = clamp(tonumber(Fish.minWeight[0]) or 10, 1, 200)
                for i = 1, #Fish.fishList do
                    local f = Fish.fishList[i]
                    local line = (f.selected and "[x] " or "[ ] ") .. f.name .. " | " .. f.size .. " | " .. tostring(f.weight) .. "kg##affrow_" .. tostring(i)
                    imgui.PushStyleColor(imgui.Col.Text, f.weight < mw and imgui.ImVec4(1,0.45,0.6,1) or imgui.ImVec4(0.92,0.92,0.95,1))
                    if imgui.Selectable(line, f.selected) then f.selected = not f.selected end
                    imgui.PopStyleColor(1)
                end
            end
            imgui.EndChild()
            local tw = (imgui.GetContentRegionAvail().x - 10 * AL_DPI_SCALE) / 3
            if imgui.Button("Pilih < " .. tostring(Fish.minWeight[0]) .. "kg##afselbelow", imgui.ImVec2(tw, 28 * AL_DPI_SCALE)) then
                local mw = clamp(tonumber(Fish.minWeight[0]) or 10, 1, 200)
                for i = 1, #Fish.fishList do Fish.fishList[i].selected = (Fish.fishList[i].weight < mw) end
            end
            imgui.SameLine()
            if imgui.Button("Pilih Semua##afselall", imgui.ImVec2(tw, 28 * AL_DPI_SCALE)) then
                for i = 1, #Fish.fishList do Fish.fishList[i].selected = true end
            end
            imgui.SameLine()
            if imgui.Button("Reset##afselnone", imgui.ImVec2(tw, 28 * AL_DPI_SCALE)) then
                for i = 1, #Fish.fishList do Fish.fishList[i].selected = false end
            end
            if Fish.releaseState == "IDLE" then
                if imgui.Button("RELEASE SELECTED (" .. tostring(Fish.countSelectedFish()) .. ")##afrelsel", imgui.ImVec2(-1, 36 * AL_DPI_SCALE)) then Fish.startQueueRelease() end
            else
                if imgui.Button("STOP RELEASE##afrelstop", imgui.ImVec2(-1, 36 * AL_DPI_SCALE)) then Fish.finishReleaseSequence("Dihentikan", false, true) end
            end
            if imgui.Checkbox("Auto Release saat mancing##afautorel", Fish.autoRelease) then Config.saveNow() end
            imgui.PushItemWidth(140 * AL_DPI_SCALE)
            if imgui.InputInt("Min kg##afminweight", Fish.minWeight, 1, 5) then
                Fish.minWeight[0] = clamp(tonumber(Fish.minWeight[0]) or 1, 1, 200)
                Config.saveNow()
            end
            imgui.PopItemWidth()
            if imgui.Button("BUANG SEMUA < " .. tostring(Fish.minWeight[0]) .. "kg##afrelbelow", imgui.ImVec2(-1, 34 * AL_DPI_SCALE)) then Fish.startBelowWeightRelease(false) end
            imgui.PushItemWidth(-1)
            if imgui.SliderInt("Jeda ms##afreldelay", Fish.releaseDelay, 500, 3000) then Config.markDirty() end
            if itemEditFinished() then Config.saveNow() end
            imgui.PopItemWidth()
        end
    end

    return Fish
end
