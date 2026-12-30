-- nekohub/hub.lua

-- Core Hub: shared helpers, Config, Hotkey PC, Multi-Custom Logo (PNG/JPG/JPEG),

-- UI frame (Monochrome Minimalist + Dynamic Sidebar + Auto-Fit Cards + Responsive Android Fit + Fixed Draggable Floating Logo),

-- samp.events, module loader, auto-updater, anti-afk (auto /afk), main loop.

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



local IS_ANDROID = (MONET_DPI_SCALE ~= nil) or (package.config and package.config:sub(1, 1) == "/")

local CAN_USE_HOTKEY = (not IS_ANDROID) and (type(isKeyDown) == "function")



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

    s = tostring(s or ""):gsub("[\r\n]", " ")

    if #s > maxLen then return s:sub(1, maxLen - 3) .. "..." end

    return s

end



local function normalizeChatCmd(cmd)

    local s = trim(cmd):gsub("[\r\n]", ""):gsub("^/+", "")

    s = s:match("^(%S+)") or ""

    if s == "" then return nil end

    return s

end



local function normalizeServerCmd(cmd, fallback)

    local s = trim(cmd):gsub("[\r\n]", "")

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



local function pushStyleVarFloat(var, val)

    if var == nil then return false end

    if imgui.PushStyleVarFloat then

        imgui.PushStyleVarFloat(var, val)

        return true

    elseif imgui.PushStyleVar then

        imgui.PushStyleVar(var, val)

        return true

    end

    return false

end



local function pushStyleVarVec2(var, val)

    if var == nil then return false end

    if imgui.PushStyleVarVec2 then

        imgui.PushStyleVarVec2(var, val)

        return true

    elseif imgui.PushStyleVar then

        imgui.PushStyleVar(var, val)

        return true

    end

    return false

end



local function colorU32(vec4, fallback)

    if imgui.ColorConvertFloat4ToU32 then

        local ok, c = pcall(imgui.ColorConvertFloat4ToU32, vec4)

        if ok and c then return c end

    end

    return fallback or 0xFFFFFFFF

end



-- Palet Monochrome Minimalis

local COL = {

    bgMain     = imgui.ImVec4(0.065, 0.065, 0.070, 0.97),

    bgCard     = imgui.ImVec4(0.105, 0.105, 0.112, 1.00),

    bgSidebar  = imgui.ImVec4(0.082, 0.082, 0.088, 1.00),

    border     = imgui.ImVec4(0.22,  0.22,  0.24,  1.00),

    text       = imgui.ImVec4(0.93,  0.93,  0.94,  1.00),

    textMuted  = imgui.ImVec4(0.56,  0.56,  0.59,  1.00),

    accent     = imgui.ImVec4(0.90,  0.90,  0.92,  1.00),

    accentText = imgui.ImVec4(0.07,  0.07,  0.08,  1.00),

    btn        = imgui.ImVec4(0.16,  0.16,  0.175, 1.00),

    btnHover   = imgui.ImVec4(0.24,  0.24,  0.26,  1.00),

    btnActive  = imgui.ImVec4(0.32,  0.32,  0.35,  1.00),

    on         = imgui.ImVec4(0.38,  0.92,  0.55,  1.00),

    off        = imgui.ImVec4(0.50,  0.50,  0.54,  1.00),

    warn       = imgui.ImVec4(0.95,  0.76,  0.30,  1.00),

    err        = imgui.ImVec4(0.95,  0.38,  0.38,  1.00),

}



local function drawSelectButton(label, selected, width, height)

    if selected then

        imgui.PushStyleColor(imgui.Col.Button,        imgui.ImVec4(0.88, 0.88, 0.90, 1.0))

        imgui.PushStyleColor(imgui.Col.ButtonHovered, imgui.ImVec4(0.96, 0.96, 0.98, 1.0))

        imgui.PushStyleColor(imgui.Col.ButtonActive,  imgui.ImVec4(0.78, 0.78, 0.82, 1.0))

        imgui.PushStyleColor(imgui.Col.Text,          imgui.ImVec4(0.07, 0.07, 0.08, 1.0))

    else

        imgui.PushStyleColor(imgui.Col.Button,        imgui.ImVec4(0.13, 0.13, 0.145, 1.0))

        imgui.PushStyleColor(imgui.Col.ButtonHovered, imgui.ImVec4(0.20, 0.20, 0.22,  1.0))

        imgui.PushStyleColor(imgui.Col.ButtonActive,  imgui.ImVec4(0.27, 0.27, 0.30,  1.0))

        imgui.PushStyleColor(imgui.Col.Text,          imgui.ImVec4(0.82, 0.82, 0.85,  1.0))

    end

    local clicked = imgui.Button(label, imgui.ImVec2(width, (height or 32) * AL_DPI_SCALE))

    imgui.PopStyleColor(4)

    return clicked

end



-- ============================================================

-- AUTO-FIT CARD (TINGGI SELALU PAS DENGAN ISI, TANPA RUANG KOSONG)

-- ============================================================

local _cardStack = {}



local function beginAutoCard(id)

    local dl = imgui.GetWindowDrawList()

    local pos = imgui.GetCursorScreenPos()

    local w = imgui.GetContentRegionAvail().x

    local pad = 8 * AL_DPI_SCALE



    local useSplit = (dl and dl.ChannelsSplit and dl.ChannelsSetCurrent and dl.ChannelsMerge)

    if useSplit then

        pcall(function()

            dl:ChannelsSplit(2)

            dl:ChannelsSetCurrent(1)

        end)

    end



    imgui.BeginGroup()

    imgui.SetCursorPosX(imgui.GetCursorPosX() + pad)

    imgui.SetCursorPosY(imgui.GetCursorPosY() + pad)

    imgui.PushItemWidth(math.max(60 * AL_DPI_SCALE, w - pad * 2))



    table.insert(_cardStack, { dl = dl, pos = pos, w = w, pad = pad, useSplit = useSplit })

end



local function endAutoCard()

    local c = table.remove(_cardStack)

    if not c then return end



    imgui.PopItemWidth()

    imgui.Dummy(imgui.ImVec2(1, c.pad))

    imgui.EndGroup()



    local endY = imgui.GetCursorScreenPos().y - imgui.GetStyle().ItemSpacing.y

    local p2 = imgui.ImVec2(c.pos.x + c.w, endY)

    local r = 8 * AL_DPI_SCALE



    if c.useSplit then

        pcall(function()

            c.dl:ChannelsSetCurrent(0)

            c.dl:AddRectFilled(c.pos, p2, colorU32(COL.bgCard, 0xFF1B1B1D), r)

            c.dl:AddRect(c.pos, p2, colorU32(COL.border, 0xFF38383D), r)

            c.dl:ChannelsMerge()

        end)

    elseif c.dl and c.dl.AddRect then

        pcall(function()

            c.dl:AddRect(c.pos, p2, colorU32(COL.border, 0xFF38383D), r)

        end)

    end

    imgui.Spacing()

end



-- ============================================================

-- ANTI-AFK (AUTO CMD /afk <kode> + OPSIONAL BOLAK-BALIK)

-- ============================================================

local AntiAfk = {

    enabled     = imgui.new.bool(false),

    autoCmd     = imgui.new.bool(true),

    autoMove    = imgui.new.bool(false),

    interval    = imgui.new.int(60),

    duration    = imgui.new.int(300),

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

-- HELPER MATEMATIKA & KENDARAAN BERSAMA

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

-- CONTEXT BERSAMA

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

local minimized = imgui.new.bool(false)

local activePage = 0

local hubWantTextInput = false



-- Tracking touch/drag akurat untuk Android & PC pada floating logo

local floatState = {

    initDone  = false,

    savedX    = nil,

    savedY    = nil,

    touchDown = false,

    startX    = 0,

    startY    = 0,

    maxMove   = 0,

}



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



-- ============================================================

-- CUSTOM SHORTCUT PC

-- ============================================================

local okVkLib, vkeysLib = pcall(require, "vkeys")

local VK_NAMES = {

    [0x08] = "Backspace", [0x09] = "Tab",      [0x0D] = "Enter",

    [0x10] = "Shift",     [0x11] = "Ctrl",     [0x12] = "Alt",

    [0x13] = "Pause",     [0x14] = "CapsLock", [0x1B] = "ESC",

    [0x20] = "Space",     [0x21] = "PgUp",     [0x22] = "PgDn",

    [0x23] = "End",       [0x24] = "Home",     [0x25] = "Left",

    [0x26] = "Up",        [0x27] = "Right",    [0x28] = "Down",

    [0x2C] = "PrtScr",    [0x2D] = "Insert",   [0x2E] = "Delete",

    [0x6A] = "Num*",      [0x6B] = "Num+",     [0x6D] = "Num-",

    [0x6E] = "Num.",      [0x6F] = "Num/",

    [0x70] = "F1",  [0x71] = "F2",  [0x72] = "F3",  [0x73] = "F4",

    [0x74] = "F5",  [0x75] = "F6",  [0x76] = "F7",  [0x77] = "F8",

    [0x78] = "F9",  [0x79] = "F10", [0x7A] = "F11", [0x7B] = "F12",

    [0x90] = "NumLock",   [0x91] = "ScrollLock",

    [0xBA] = ";", [0xBB] = "=", [0xBC] = ",", [0xBD] = "-",

    [0xBE] = ".", [0xBF] = "/", [0xC0] = "`", [0xDB] = "[",

    [0xDC] = "\\", [0xDD] = "]", [0xDE] = "'",

}



local Hotkey = {

    DEFAULT_VK = 0x2D,

    vk = 0x2D,

    mode = "close",

    recording = false,

    recordStartAt = 0,

    ignoreUntil = 0,

    lastDown = false,

    recPrevDown = {},

    statusText = "Siap digunakan",

}



function Hotkey.getKeyName(vk)

    vk = tonumber(vk) or 0

    if vk <= 0 then return "Nonaktif" end

    if VK_NAMES[vk] then return VK_NAMES[vk] end

    if vk >= 0x30 and vk <= 0x39 then return string.char(vk) end

    if vk >= 0x41 and vk <= 0x5A then return string.char(vk) end

    if vk >= 0x60 and vk <= 0x69 then return "Num" .. tostring(vk - 0x60) end

    if okVkLib and vkeysLib and vkeysLib.id_to_name then

        local okN, n = pcall(vkeysLib.id_to_name, vk)

        if okN and type(n) == "string" and n ~= "" then return n end

    end

    return string.format("VK_0x%02X", vk)

end



function Hotkey.startRecord()

    if not CAN_USE_HOTKEY then return end

    Hotkey.recording = true

    Hotkey.recordStartAt = os.clock() + 0.25

    Hotkey.recPrevDown = {}

    for code = 8, 254 do

        if code < 0xA0 or code > 0xA5 then

            local ok, d = pcall(isKeyDown, code)

            Hotkey.recPrevDown[code] = (ok and d) and true or false

        end

    end

    Hotkey.statusText = "Tekan tombol keyboard... (ESC batal)"

end



function Hotkey.cancelRecord()

    Hotkey.recording = false

    Hotkey.recPrevDown = {}

    Hotkey.statusText = "Rekam dibatalkan"

end



function Hotkey.clear()

    Hotkey.recording = false

    Hotkey.vk = 0

    Hotkey.lastDown = false

    Hotkey.statusText = "Shortcut dinonaktifkan"

    Config.markDirty()

end



function Hotkey.toggleHub()

    if show[0] then

        show[0] = false

        minimized[0] = (Hotkey.mode == "minimize")

    else

        minimized[0] = false

        show[0] = true

    end

end



function Hotkey.tick(now)

    if not CAN_USE_HOTKEY then return end



    if Hotkey.recording then

        if not show[0] then

            Hotkey.recording = false

            Hotkey.statusText = "Rekam dibatalkan"

            return

        end

        if now < Hotkey.recordStartAt then return end

        for code = 8, 254 do

            if code < 0xA0 or code > 0xA5 then

                local ok, d = pcall(isKeyDown, code)

                local down = (ok and d) and true or false

                local prev = Hotkey.recPrevDown[code]

                Hotkey.recPrevDown[code] = down

                if down and not prev then

                    if code == 0x1B then

                        Hotkey.recording = false

                        Hotkey.ignoreUntil = now + 0.35

                        Hotkey.statusText = "Rekam dibatalkan"

                    else

                        Hotkey.vk = code

                        Hotkey.recording = false

                        Hotkey.lastDown = true

                        Hotkey.ignoreUntil = now + 0.45

                        local kname = Hotkey.getKeyName(code)

                        Hotkey.statusText = "Diatur ke [" .. kname .. "]"

                        Config.markDirty()

                        sampAddChatMessage("[NekoHub] Shortcut PC diatur ke: [" .. kname .. "]", 0xE6E6EB)

                    end

                    return

                end

            end

        end

        return

    end



    if Hotkey.vk <= 0 or now < Hotkey.ignoreUntil then

        Hotkey.lastDown = false

        return

    end



    local ok, d = pcall(isKeyDown, Hotkey.vk)

    local down = (ok and d) and true or false

    if down and not Hotkey.lastDown then

        local blocked = false

        if sampIsChatInputActive and sampIsChatInputActive() then blocked = true end

        if sampIsDialogActive and sampIsDialogActive() then blocked = true end

        if sampIsScoreboardOpen and sampIsScoreboardOpen() then blocked = true end

        if show[0] and hubWantTextInput then blocked = true end

        if not blocked then

            Hotkey.toggleHub()

        end

    end

    Hotkey.lastDown = down

end



-- ============================================================

-- MULTI-CUSTOM LOGO

-- ============================================================

local Logo = {

    customDir    = modDir .. "custom/",

    defaultPath  = modDir .. "resource/logo.png",

    selectedFile = "",

    size         = imgui.new.int(54),

    files        = {},

    texCache     = {},

    failedCache  = {},

    errorCache   = {},

    statusText   = "Belum dipindai",

    lastDebug    = "-",

    lastDrawErr  = "",

    lastScanAt   = 0,

}



local function normalizePathSlash(p)

    return tostring(p or ""):gsub("\\", "/")

end



local function nativePath(p)

    local s = normalizePathSlash(p)

    if package.config and package.config:sub(1, 1) == "\\" then

        return s:gsub("/", "\\")

    end

    return s

end



local function isSupportedImageExt(name)

    local low = tostring(name or ""):lower()

    return low:sub(-4) == ".png"

        or low:sub(-4) == ".jpg"

        or low:sub(-5) == ".jpeg"

end



local function sanitizeFileName(name)

    local s = trim(tostring(name or "")):gsub("[\r\n]", "")

    s = s:gsub("\\", "/")

    s = s:match("([^/]+)$") or ""

    if s == "" or s == "." or s == ".." then return "" end

    if not isSupportedImageExt(s) then return "" end

    return s

end



local function detectImageHeader(path)

    local f = io.open(path, "rb")

    if not f then return "MISSING", 0 end

    local size = f:seek("end") or 0

    f:seek("set", 0)

    local head = f:read(12) or ""

    f:close()

    if size == 0 then return "EMPTY", 0 end

    if head:sub(1, 8) == "\137PNG\r\n\026\n" then return "PNG", size end

    if head:sub(1, 3) == "\255\216\255" then return "JPG", size end

    if head:sub(1, 4) == "RIFF" and head:sub(9, 12) == "WEBP" then return "WEBP", size end

    return "UNKNOWN", size

end



local function isNullTex(tex)

    if tex == nil or tex == false then return true end

    if type(tex) == "number" and tex == 0 then return true end

    if type(tex) == "cdata" and ffi then

        local okPtr, addr = pcall(function()

            return tonumber(ffi.cast("uintptr_t", tex))

        end)

        if okPtr and (addr == nil or addr == 0) then

            return true

        end

    end

    return false

end



local function tryCreateTextureFromMemory(nPath)

    if not imgui.CreateTextureFromFileInMemory then

        return nil, "no_mem_api"

    end

    local f = io.open(nPath, "rb")

    if not f then return nil, "baca_gagal" end

    local data = f:read("*a")

    f:close()

    if not data or #data == 0 then return nil, "bytes_kosong" end

    if not ffi then return nil, "no_ffi" end



    local len = #data

    local okBuf, buf = pcall(function()

        local b = ffi.new("uint8_t[?]", len)

        ffi.copy(b, data, len)

        return b

    end)

    if not okBuf or not buf then return nil, "alloc_gagal" end



    local ok1, tex1 = pcall(imgui.CreateTextureFromFileInMemory, buf, len)

    if ok1 and not isNullTex(tex1) then

        return tex1, nil

    end



    local ok2, tex2 = pcall(function()

        local addr = tonumber(ffi.cast("uintptr_t", buf))

        return imgui.CreateTextureFromFileInMemory(addr, len)

    end)

    if ok2 and not isNullTex(tex2) then

        return tex2, nil

    end



    local e = (not ok1) and shortText(tostring(tex1), 22)

        or ((not ok2) and shortText(tostring(tex2), 22) or "NULL")

    return nil, "mem:" .. e

end



function Logo.scan(clearCache)

    ensureDir(nativePath(Logo.customDir))

    Logo.failedCache = {}

    Logo.errorCache = {}

    Logo.lastDrawErr = ""

    if clearCache then

        Logo.texCache = {}

    end



    local seen, found, rawNames = {}, {}, {}

    local scanMethod = "none"



    local function recordEntry(raw)

        local clean = trim(tostring(raw or "")):gsub("[\r\n]", ""):gsub("\\", "/")

        clean = clean:match("([^/]+)$") or ""

        if clean == "" or clean == "." or clean == ".." then return end

        table.insert(rawNames, clean)

        local fn = sanitizeFileName(clean)

        if fn == "" then return end

        local key = fn:lower()

        if not seen[key] then

            seen[key] = true

            table.insert(found, fn)

        end

    end



    if (not IS_ANDROID) and ffi then

        pcall(function()

            if not _G.__NH_WIN32_FIND_DEF then

                ffi.cdef[[

                    typedef struct _NH_FILETIME { uint32_t dwLowDateTime; uint32_t dwHighDateTime; } NH_FILETIME;

                    typedef struct _NH_WIN32_FIND_DATAA {

                        uint32_t dwFileAttributes;

                        NH_FILETIME ftCreationTime;

                        NH_FILETIME ftLastAccessTime;

                        NH_FILETIME ftLastWriteTime;

                        uint32_t nFileSizeHigh;

                        uint32_t nFileSizeLow;

                        uint32_t dwReserved0;

                        uint32_t dwReserved1;

                        char cFileName[260];

                        char cAlternateFileName[14];

                    } NH_WIN32_FIND_DATAA;

                    void* FindFirstFileA(const char* lpFileName, NH_WIN32_FIND_DATAA* lpFindFileData);

                    int FindNextFileA(void* hFindFile, NH_WIN32_FIND_DATAA* lpFindFileData);

                    int FindClose(void* hFindFile);

                ]]

                _G.__NH_WIN32_FIND_DEF = true

            end

            local data = ffi.new("NH_WIN32_FIND_DATAA")

            local mask = nativePath(Logo.customDir .. "*")

            local invalid = ffi.cast("void*", -1)

            local h = ffi.C.FindFirstFileA(mask, data)

            if h ~= nil and h ~= invalid then

                scanMethod = "win32"

                local guard = 0

                repeat

                    guard = guard + 1

                    if bit and bit.band then

                        if bit.band(tonumber(data.dwFileAttributes) or 0, 0x10) == 0 then

                            recordEntry(ffi.string(data.cFileName))

                        end

                    else

                        recordEntry(ffi.string(data.cFileName))

                    end

                until ffi.C.FindNextFileA(h, data) == 0 or guard >= 256

                ffi.C.FindClose(h)

            end

        end)

    end



    if #found == 0 then

        local okLfs, lfs = pcall(require, "lfs")

        if okLfs and lfs and lfs.dir then

            local cleanDir = Logo.customDir:gsub("[/\\]+$", "")

            local okDir = pcall(function()

                for entry in lfs.dir(cleanDir) do

                    recordEntry(entry)

                end

            end)

            if okDir and #found > 0 then scanMethod = "lfs" end

        end

    end



    if #found == 0 and IS_ANDROID and io.popen then

        local cleanDir = Logo.customDir:gsub("[/\\]+$", "")

        local cmd = 'ls -1 "' .. cleanDir .. '" 2>/dev/null'

        local okP, pipe = pcall(io.popen, cmd)

        if okP and pipe then

            pcall(function()

                for line in pipe:lines() do

                    recordEntry(line)

                end

                pipe:close()

            end)

            if #found > 0 then scanMethod = "ls" end

        end

    end



    table.sort(found, function(a, b) return a:lower() < b:lower() end)

    Logo.files = found

    Logo.lastScanAt = os.clock()

    if #found > 0 then

        Logo.statusText = string.format("Ditemukan %d gambar (%s)", #found, scanMethod)

    elseif #rawNames > 0 then

        local preview = table.concat(rawNames, ", ")

        Logo.statusText = string.format("Ditolak %d (%s): %s", #rawNames, scanMethod, shortText(preview, 28))

    else

        Logo.statusText = "Folder custom kosong (" .. scanMethod .. ")"

    end

end



function Logo.getTextureForPath(path)

    if not path or path == "" then return nil, "path kosong" end

    local key = normalizePathSlash(path)

    if Logo.texCache[key] then return Logo.texCache[key], Logo.errorCache[key] or "OK" end

    if Logo.failedCache[key] then return nil, Logo.errorCache[key] or "gagal sebelumnya" end



    local function fail(reason)

        Logo.failedCache[key] = true

        Logo.errorCache[key] = reason

        return nil, reason

    end



    local nPath = nativePath(key)

    local hdr, size = detectImageHeader(nPath)

    if hdr == "MISSING" then return fail("file tidak ada di disk") end

    if hdr == "EMPTY" then return fail("file 0 byte") end



    local fileErr = "no_file_api"

    if imgui.CreateTextureFromFile then

        local ok, tex = pcall(imgui.CreateTextureFromFile, nPath)

        if ok and not isNullTex(tex) then

            Logo.texCache[key] = tex

            Logo.errorCache[key] = hdr .. " FILE OK (" .. tostring(size) .. "B)"

            return tex, Logo.errorCache[key]

        end

        fileErr = ok and ("NULL(" .. hdr .. "," .. tostring(size) .. "B)")

            or ("err(" .. hdr .. "):" .. shortText(tostring(tex), 24))

    end



    local memTex, memErr = tryCreateTextureFromMemory(nPath)

    if memTex then

        Logo.texCache[key] = memTex

        Logo.errorCache[key] = hdr .. " MEM OK (" .. tostring(size) .. "B)"

        return memTex, Logo.errorCache[key]

    end



    return fail(fileErr .. " | " .. tostring(memErr))

end



function Logo.getActiveLogo()

    if Logo.selectedFile ~= "" then

        local tex, info = Logo.getTextureForPath(Logo.customDir .. Logo.selectedFile)

        if tex then

            Logo.lastDebug = (Logo.lastDrawErr ~= "") and (info .. " | draw:" .. Logo.lastDrawErr) or info

            return tex, "Custom: " .. Logo.selectedFile, "custom"

        end

        local cErr = info

        local dTex, dInfo = Logo.getTextureForPath(Logo.defaultPath)

        if dTex then

            Logo.lastDebug = "Custom gagal: " .. tostring(cErr)

            return dTex, "Default Dev (custom gagal)", "default"

        end

        Logo.lastDebug = "C:" .. tostring(cErr) .. " | D:" .. tostring(dInfo)

        return nil, "Fallback NH (gagal muat)", "text"

    end

    local dTex, dInfo = Logo.getTextureForPath(Logo.defaultPath)

    if dTex then

        Logo.lastDebug = (Logo.lastDrawErr ~= "") and (dInfo .. " | draw:" .. Logo.lastDrawErr) or dInfo

        return dTex, "Default Developer", "default"

    end

    Logo.lastDebug = "Dev: " .. tostring(dInfo)

    return nil, "Fallback Teks (NH)", "text"

end



function Logo.drawTexture(tex, px, py, w, h, rounding)

    if not tex then return false end

    local r = rounding or (6 * AL_DPI_SCALE)

    local colWhite = colorU32(imgui.ImVec4(1, 1, 1, 1), 0xFFFFFFFF)

    local lastErr = ""

    local dl = imgui.GetWindowDrawList and imgui.GetWindowDrawList() or nil

    if dl then

        local p1 = imgui.ImVec2(px, py)

        local p2 = imgui.ImVec2(px + w, py + h)

        local uv0 = imgui.ImVec2(0, 0)

        local uv1 = imgui.ImVec2(1, 1)

        if dl.AddImageRounded and r > 0 then

            local ok, err = pcall(function()

                dl:AddImageRounded(tex, p1, p2, uv0, uv1, colWhite, r)

            end)

            if ok then Logo.lastDrawErr = ""; return true end

            lastErr = shortText(tostring(err), 24)

            local ok2 = pcall(function()

                dl:AddImageRounded(tex, p1, p2, uv0, uv1, colWhite, r, 0xF)

            end)

            if ok2 then Logo.lastDrawErr = ""; return true end

        end

        if dl.AddImage then

            local ok, err = pcall(function()

                dl:AddImage(tex, p1, p2, uv0, uv1, colWhite)

            end)

            if ok then Logo.lastDrawErr = ""; return true end

            lastErr = shortText(tostring(err), 24)

        end

    end

    local okImg, errImg = pcall(function()

        local saveX, saveY = imgui.GetCursorPosX(), imgui.GetCursorPosY()

        imgui.SetCursorScreenPos(imgui.ImVec2(px, py))

        imgui.Image(tex, imgui.ImVec2(w, h))

        imgui.SetCursorPosX(saveX)

        imgui.SetCursorPosY(saveY)

    end)

    if okImg then

        Logo.lastDrawErr = ""

        return true

    end

    Logo.lastDrawErr = (lastErr ~= "") and lastErr or shortText(tostring(errImg), 24)

    return false

end



function Logo.drawPreviewBox(tex, boxSize, rounding)

    local p = imgui.GetCursorScreenPos()

    imgui.Dummy(imgui.ImVec2(boxSize, boxSize))

    local dl = imgui.GetWindowDrawList and imgui.GetWindowDrawList() or nil

    if dl and dl.AddRectFilled then

        pcall(function()

            dl:AddRectFilled(

                p,

                imgui.ImVec2(p.x + boxSize, p.y + boxSize),

                colorU32(imgui.ImVec4(0.14, 0.14, 0.16, 1.0), 0xFF282524),

                rounding or (6 * AL_DPI_SCALE)

            )

            dl:AddRect(

                p,

                imgui.ImVec2(p.x + boxSize, p.y + boxSize),

                colorU32(COL.border, 0xFF3D3838),

                rounding or (6 * AL_DPI_SCALE)

            )

        end)

    end

    if tex then

        local pad = 2 * AL_DPI_SCALE

        Logo.drawTexture(tex, p.x + pad, p.y + pad, boxSize - pad * 2, boxSize - pad * 2, math.max(2, (rounding or 6 * AL_DPI_SCALE) - pad))

    elseif dl and dl.AddText then

        pcall(function()

            dl:AddText(

                imgui.ImVec2(p.x + boxSize * 0.25, p.y + boxSize * 0.30),

                colorU32(COL.text, 0xFFF0EDED),

                "NH"

            )

        end)

    end

end



local ctx = {

    imgui = imgui,

    ffi = ffi,

    dpi = AL_DPI_SCALE,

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

-- AUTO-UPDATER LANGSUNG DARI PANEL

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

        "nekohub/resource/logo.png",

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



    local targetPath = nativePath(destPath)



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

-- KONFIGURASI TERPUSAT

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

        "hub_hotkey_vk = " .. tostring(clamp(tonumber(Hotkey.vk) or Hotkey.DEFAULT_VK, 0, 255)),

        "hub_hotkey_mode = " .. ((Hotkey.mode == "minimize") and "minimize" or "close"),

        "logo_custom_file = " .. tostring(Logo.selectedFile or ""),

        "logo_size = " .. tostring(clamp(Logo.size[0], 44, 96)),

    }

    if floatState.savedX ~= nil and floatState.savedY ~= nil then

        table.insert(lines, "logo_pos_x = " .. tostring(math.floor(floatState.savedX + 0.5)))

        table.insert(lines, "logo_pos_y = " .. tostring(math.floor(floatState.savedY + 0.5)))

    end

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

    if parsed.hub_hotkey_vk ~= nil then

        Hotkey.vk = parseIntClamped(parsed.hub_hotkey_vk, Hotkey.DEFAULT_VK, 0, 255)

    end

    if parsed.hub_hotkey_mode ~= nil then

        local m = parsed.hub_hotkey_mode:lower()

        Hotkey.mode = (m == "minimize") and "minimize" or "close"

    end

    if parsed.logo_custom_file ~= nil then

        Logo.selectedFile = sanitizeFileName(parsed.logo_custom_file)

    end

    if parsed.logo_size ~= nil then

        Logo.size[0] = parseIntClamped(parsed.logo_size, 54, 44, 96)

    end

    if parsed.logo_pos_x ~= nil and parsed.logo_pos_y ~= nil then

        local px = tonumber(parsed.logo_pos_x)

        local py = tonumber(parsed.logo_pos_y)

        if px and py and (px > 10 or py > 10) then

            floatState.savedX = px

            floatState.savedY = py

        end

    end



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

    Hotkey.recording = false

    Hotkey.vk = Hotkey.DEFAULT_VK

    Hotkey.mode = "close"

    Hotkey.statusText = "Direset ke [" .. Hotkey.getKeyName(Hotkey.vk) .. "]"

    Logo.selectedFile = ""

    Logo.size[0] = 54

    floatState.savedX = nil

    floatState.savedY = nil

    floatState.initDone = false

    for _, mod in ipairs({ Fish, Sweep, Pilot, Mech }) do

        if mod and mod.resetConfig then pcall(mod.resetConfig) end

    end

    Config.resetConfirmUntil = 0

    if Config.saveNow(true) then Config.statusText = "Direset ke default" end

end



local function stopAllModules()

    if Fish then Fish.turnOff() end

    if Sweep then Sweep.turnOff() end

    if Pilot then Pilot.turnOff("Dihentikan (Matikan Semua)") end

    if Mech then Mech.turnOff() end

    AntiAfk.turnOff()

end



local function countActiveModules()

    local n = 0

    if Fish and Fish.enabled then n = n + 1 end

    if Sweep and Sweep.enabled then n = n + 1 end

    if Pilot and Pilot.enabled then n = n + 1 end

    if Mech and Mech.enabled then n = n + 1 end

    if AntiAfk.enabled[0] then n = n + 1 end

    return n

end



-- ============================================================

-- DASHBOARD HOME (AUTO-FIT PENUH, TANPA RUANG KOSONG BAWAH)

-- ============================================================

local function drawHomeTab()

    imgui.TextColored(COL.text, "DASHBOARD")

    imgui.TextDisabled("Ringkasan status modul. Pilih dari sidebar kiri.")

    imgui.Spacing()



    local availW = imgui.GetContentRegionAvail().x

    local availH = imgui.GetContentRegionAvail().y

    local gap = 6 * AL_DPI_SCALE

    local cardW = (availW - gap) / 2

    local afkH = math.max(66 * AL_DPI_SCALE, availH * 0.24)

    local cardH = math.max(92 * AL_DPI_SCALE, (availH - afkH - (gap * 2) - 4 * AL_DPI_SCALE) / 2)



    local function drawCard(name, title, mod, pageIdx, line1, line2, idPrefix)

        imgui.PushStyleColor(imgui.Col.ChildBg, COL.bgCard)

        imgui.BeginChild("##card_" .. idPrefix, imgui.ImVec2(cardW, cardH), true, imgui.WindowFlags.NoScrollbar)

        imgui.TextColored(COL.text, title)

        imgui.SameLine()

        if mod then

            imgui.TextColored(mod.enabled and COL.on or COL.off, mod.enabled and "●" or "○")

            imgui.TextDisabled(shortText(line1, 30))

            imgui.TextDisabled(shortText(line2, 30))



            local innerW = imgui.GetContentRegionAvail().x

            local btnH = 28 * AL_DPI_SCALE

            local remY = imgui.GetContentRegionAvail().y - btnH - 2 * AL_DPI_SCALE

            if remY > 2 * AL_DPI_SCALE then

                imgui.Dummy(imgui.ImVec2(1, remY))

            end



            local bw = (innerW - 6 * AL_DPI_SCALE) / 2

            if drawSelectButton(mod.enabled and ("OFF##t_" .. idPrefix) or ("ON##t_" .. idPrefix), mod.enabled, bw, 28) then

                mod.toggle()

            end

            imgui.SameLine(0, 6 * AL_DPI_SCALE)

            if imgui.Button("OPEN##o_" .. idPrefix, imgui.ImVec2(bw, btnH)) then

                activePage = pageIdx

            end

        else

            imgui.TextColored(COL.err, "● ERR")

            imgui.TextDisabled(shortText(modErrors[name] or "Gagal dimuat", 28))

        end

        imgui.EndChild()

        imgui.PopStyleColor(1)

    end



    drawCard("fish", "FISH " .. formatVer(VERSIONS.fish), Fish, 1,

        Fish and ("Huruf: " .. (Fish.currentLetter or "-") .. " | Sent: " .. tostring(Fish.sentCount)) or "-",

        Fish and ("Release: " .. (Fish.autoRelease[0] and ("<" .. tostring(Fish.minWeight[0]) .. "kg") or "OFF")) or "-",

        "f")

    imgui.SameLine(0, gap)

    drawCard("sweep", "SWEEP " .. formatVer(VERSIONS.sweep), Sweep, 2,

        Sweep and ("CP: " .. tostring(Sweep.cpCompleted) .. " | " .. tostring(Sweep.currentSpeedKmh) .. " km/h") or "-",

        Sweep and ("Jarak: " .. string.format("%.1f m", Sweep.currentDist)) or "-",

        "s")



    imgui.Dummy(imgui.ImVec2(1, gap * 0.5))



    drawCard("pilot", "PILOT " .. formatVer(VERSIONS.pilot), Pilot, 3,

        Pilot and ("Target: " .. tostring(Pilot.lastTargetSource)) or "-",

        Pilot and string.format("%.1f m | %d km/h", Pilot.currentDist, Pilot.currentSpeedKmh) or "-",

        "p")

    imgui.SameLine(0, gap)

    drawCard("mech", "MECH " .. formatVer(VERSIONS.mech), Mech, 4,

        Mech and ("Calc: " .. shortText(Mech.lastCalcResult, 18)) or "-",

        Mech and string.format("Log: %d Comp | %d Mat", Mech.totalLoggedComp, Mech.totalLoggedMat) or "-",

        "m")



    imgui.Dummy(imgui.ImVec2(1, gap * 0.5))



    imgui.PushStyleColor(imgui.Col.ChildBg, COL.bgCard)

    imgui.BeginChild("##card_home_afk", imgui.ImVec2(-1, afkH), true, imgui.WindowFlags.NoScrollbar)

    imgui.TextColored(COL.text, "ANTI-AFK")

    imgui.SameLine()

    imgui.TextColored(AntiAfk.enabled[0] and COL.on or COL.off, AntiAfk.enabled[0] and "● ACTIVE" or "○ OFF")

    imgui.SameLine(math.max(160 * AL_DPI_SCALE, imgui.GetWindowWidth() - 144 * AL_DPI_SCALE))

    if drawSelectButton(AntiAfk.enabled[0] and "OFF##h_afk" or "ON##h_afk", AntiAfk.enabled[0], 60 * AL_DPI_SCALE, 28) then

        AntiAfk.enabled[0] = not AntiAfk.enabled[0]

        AntiAfk.statusText = AntiAfk.enabled[0] and "Standby menunggu AFK" or "Nonaktif"

    end

    imgui.SameLine(0, 6 * AL_DPI_SCALE)

    if imgui.Button("SET##h_afk_o", imgui.ImVec2(60 * AL_DPI_SCALE, 28 * AL_DPI_SCALE)) then

        activePage = 5

    end

    imgui.TextDisabled("Status: " .. tostring(AntiAfk.statusText) .. " | Kode: " .. tostring(AntiAfk.lastCode))

    imgui.EndChild()

    imgui.PopStyleColor(1)

end



-- ============================================================

-- MENU SETTING (MENGGUNAKAN AUTO-FIT CARD - ZERO RUANG KOSONG)

-- ============================================================

local function drawSettingTab()

    imgui.TextColored(COL.text, "SETTING & UTILITAS")

    imgui.TextDisabled("Shortcut PC, logo mengambang, Anti-AFK, config, dan update GitHub.")

    imgui.Spacing()



    -- CARD: SHORTCUT PC

    beginAutoCard("hotkey")

    imgui.TextColored(COL.text, "SHORTCUT PC (OPEN / HIDE)")

    if CAN_USE_HOTKEY then

        imgui.SameLine()

        imgui.TextColored(

            Hotkey.recording and COL.warn or ((Hotkey.vk > 0) and COL.on or COL.off),

            Hotkey.recording and "● MEREKAM" or ((Hotkey.vk > 0) and ("[" .. Hotkey.getKeyName(Hotkey.vk) .. "]") or "○ OFF")

        )

        imgui.Separator()



        imgui.TextDisabled(tostring(Hotkey.statusText))

        local bw = (imgui.GetContentRegionAvail().x - 8 * AL_DPI_SCALE) / 2

        if Hotkey.recording then

            if drawSelectButton("BATAL (ESC)##hk_cancel", true, bw, 32) then

                Hotkey.cancelRecord()

            end

        else

            if imgui.Button("REKAM TOMBOL##hk_rec", imgui.ImVec2(bw, 32 * AL_DPI_SCALE)) then

                Hotkey.startRecord()

            end

        end

        imgui.SameLine(0, 8 * AL_DPI_SCALE)

        if imgui.Button("NONAKTIFKAN##hk_off", imgui.ImVec2(bw, 32 * AL_DPI_SCALE)) then

            Hotkey.clear()

        end



        imgui.Spacing()

        imgui.TextDisabled("Saat ditekan ketika panel terbuka:")

        local mw = (imgui.GetContentRegionAvail().x - 8 * AL_DPI_SCALE) / 2

        if drawSelectButton("TUTUP PENUH##hk_mode_c", Hotkey.mode == "close", mw, 30) then

            Hotkey.mode = "close"

            Config.markDirty()

        end

        imgui.SameLine(0, 8 * AL_DPI_SCALE)

        if drawSelectButton("MINIMIZE LOGO##hk_mode_m", Hotkey.mode == "minimize", mw, 30) then

            Hotkey.mode = "minimize"

            Config.markDirty()

        end

        imgui.TextDisabled("Diabaikan saat chat, dialog, scoreboard, atau kolom ketik aktif.")

    else

        imgui.Separator()

        imgui.TextDisabled("Shortcut keyboard khusus untuk PC (MoonLoader).")

        imgui.TextDisabled("Di Android gunakan floating logo atau command /hub.")

    end

    endAutoCard()



    -- CARD: FLOATING LOGO

    beginAutoCard("logo")

    imgui.TextColored(COL.text, "FLOATING LOGO (PNG / JPG CUSTOM)")

    imgui.Separator()



    local activeTex, activeLabel, activeKind = Logo.getActiveLogo()



    Logo.drawPreviewBox(activeTex, 48 * AL_DPI_SCALE, 10 * AL_DPI_SCALE)

    imgui.SameLine(0, 10 * AL_DPI_SCALE)

    imgui.BeginGroup()

    imgui.TextColored(

        (activeKind == "custom") and COL.on or ((activeKind == "default") and COL.text or COL.warn),

        shortText(activeLabel, 34)

    )

    imgui.TextDisabled(tostring(Logo.statusText))

    imgui.TextDisabled("Prioritas: Custom -> Default Dev -> NH")

    imgui.TextDisabled("Debug: " .. shortText(Logo.lastDebug, 52))

    imgui.EndGroup()



    imgui.Spacing()

    if imgui.SliderInt("Ukuran Logo##logo_sz", Logo.size, 44, 96) then

        Config.markDirty()

    end



    local lbw = (imgui.GetContentRegionAvail().x - 8 * AL_DPI_SCALE) / 2

    if imgui.Button("SCAN ULANG##logo_scan", imgui.ImVec2(lbw, 32 * AL_DPI_SCALE)) then

        Logo.scan(true)

        Logo.getActiveLogo()

        sampAddChatMessage("[NekoHub Logo] " .. tostring(Logo.statusText) .. " | " .. tostring(Logo.lastDebug), 0xE6E6EB)

    end

    imgui.SameLine(0, 8 * AL_DPI_SCALE)

    if drawSelectButton("DEFAULT DEV##logo_def", Logo.selectedFile == "", lbw, 32) then

        Logo.selectedFile = ""

        Logo.failedCache = {}

        Logo.errorCache = {}

        Logo.lastDrawErr = ""

        Logo.texCache[normalizePathSlash(Logo.defaultPath)] = nil

        Config.markDirty()

    end



    imgui.Spacing()

    imgui.TextColored(COL.text, string.format("PILIH GAMBAR CUSTOM (%d file):", #Logo.files))



    local listRowH = 42 * AL_DPI_SCALE

    local listBoxH = (#Logo.files == 0)

        and (36 * AL_DPI_SCALE)

        or (math.min(#Logo.files, 4) * listRowH + 10 * AL_DPI_SCALE)

    local cardInnerW = math.max(100 * AL_DPI_SCALE, imgui.GetContentRegionAvail().x - 16 * AL_DPI_SCALE)



    imgui.PushStyleColor(imgui.Col.ChildBg, imgui.ImVec4(0.078, 0.078, 0.084, 1.0))

    imgui.BeginChild("##logo_file_list", imgui.ImVec2(cardInnerW, listBoxH), true)

    if #Logo.files == 0 then

        imgui.TextDisabled("Belum ada file .png/.jpg/.jpeg di folder custom.")

    else

        local thumbSz = 32 * AL_DPI_SCALE

        for idx, fileName in ipairs(Logo.files) do

            local thumbTex = Logo.getTextureForPath(Logo.customDir .. fileName)

            Logo.drawPreviewBox(thumbTex, thumbSz, 6 * AL_DPI_SCALE)

            imgui.SameLine(0, 8 * AL_DPI_SCALE)

            local isSel = (Logo.selectedFile:lower() == fileName:lower())

            local pickW = math.max(80 * AL_DPI_SCALE, imgui.GetContentRegionAvail().x)

            if drawSelectButton(shortText(fileName, 26) .. "##logopick_" .. tostring(idx), isSel, pickW, 32) then

                Logo.selectedFile = fileName

                Logo.failedCache[normalizePathSlash(Logo.customDir .. fileName)] = nil

                Logo.errorCache[normalizePathSlash(Logo.customDir .. fileName)] = nil

                Config.markDirty()

            end

        end

    end

    imgui.EndChild()

    imgui.PopStyleColor(1)



    imgui.Spacing()

    imgui.Separator()

    imgui.TextColored(COL.text, "PANDUAN LOKASI FOLDER")

    imgui.TextDisabled("Path: " .. normalizePathSlash(Logo.customDir))

    imgui.TextDisabled("Taruh file .png/.jpg/.jpeg di folder atas lalu klik SCAN ULANG.")

    endAutoCard()



    -- CARD: ANTI-AFK

    beginAutoCard("antiafk")

    imgui.TextColored(COL.text, "ANTI-AFK (AUTO /afk)")

    imgui.SameLine()

    imgui.TextColored(

        AntiAfk.enabled[0] and COL.on or COL.off,

        AntiAfk.enabled[0] and "● ACTIVE" or "○ OFF"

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

        if imgui.SliderInt("Interval (dtk)##aafk_int", AntiAfk.interval, 15, 300) then

            Config.markDirty()

        end

        if imgui.SliderInt("Durasi (ms)##aafk_dur", AntiAfk.duration, 150, 800) then

            Config.markDirty()

        end

    end



    imgui.TextDisabled("Status: " .. tostring(AntiAfk.statusText))

    imgui.TextDisabled(string.format("Kode terakhir: %s | Terkirim: %dx", tostring(AntiAfk.lastCode), AntiAfk.cmdCount))

    endAutoCard()



    -- CARD: KONFIGURASI OTOMATIS

    beginAutoCard("cfg")

    imgui.TextColored(COL.text, "KONFIGURASI OTOMATIS")

    imgui.Separator()

    if Config.dirty then

        imgui.TextColored(COL.warn, "Menyimpan perubahan...")

    elseif Config.saveOk then

        imgui.TextColored(COL.on, tostring(Config.statusText))

    else

        imgui.TextColored(COL.err, tostring(Config.statusText))

    end

    imgui.TextDisabled("File: " .. Config.FILE_NAME)



    local nowClk = os.clock()

    local confirmReset = nowClk < Config.resetConfirmUntil

    if imgui.Button(confirmReset and "KLIK LAGI: RESET DEFAULT##hub_resetcfg" or "RESET SETTING KE DEFAULT##hub_resetcfg", imgui.ImVec2(-1, 32 * AL_DPI_SCALE)) then

        if confirmReset then Config.resetDefaults() else Config.resetConfirmUntil = nowClk + 3.0 end

    end

    endAutoCard()



    -- CARD: UPDATE GITHUB

    beginAutoCard("upd")

    imgui.TextColored(COL.text, "UPDATE GITHUB")

    imgui.Separator()

    imgui.TextDisabled("Lokal: " .. formatVer(HUB_VERSION) .. " | Remote: " .. shortText(Updater.remoteVer, 24))

    if Updater.busy then

        imgui.TextColored(COL.warn, tostring(Updater.statusText))

    elseif Updater.ok then

        imgui.TextColored(COL.on, tostring(Updater.statusText))

    else

        imgui.TextColored(COL.err, tostring(Updater.statusText))

    end

    if imgui.Button(Updater.busy and "SEDANG UPDATE...##hub_upd" or "CEK & UPDATE GITHUB##hub_upd", imgui.ImVec2(-1, 32 * AL_DPI_SCALE)) then

        Updater.checkAndUpdate()

    end

    endAutoCard()

end



-- ============================================================

-- HOOK SAMP.EVENTS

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

    if Mech then pcall(Mech.onShowTextDraw, id, data) end

    if not Fish or not data or not data.text then return end

    pcall(function()

        if id == 2117 then Fish.detectLetter(data.text) else Fish.checkAltTd(id, data.text) end

    end)

end



function sampev.onTextDrawSetString(id, text)

    if text then

        pcall(AntiAfk.checkText, text)

    end

    if Mech then pcall(Mech.onTextDrawSetString, id, text) end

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

    if Mech then pcall(Mech.onTextDrawHide, id) end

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

-- FLOATING LOGO (FIX ANDROID DRAG: TIDAK BUKA PANEL SAAT LEPAS)

-- ============================================================

imgui.OnFrame(

    function() return minimized[0] and not show[0] end,

    function()

        local io = imgui.GetIO()

        local dispW, dispH = io.DisplaySize.x, io.DisplaySize.y

        if dispW <= 0 or dispH <= 0 then return end



        local btnSize = clamp(Logo.size[0], 44, 96) * AL_DPI_SCALE

        local cornerR = btnSize * 0.25

        local logoTex = Logo.getActiveLogo()

        local maxX = math.max(0, dispW - btnSize)

        local maxY = math.max(0, dispH - btnSize)



        if not floatState.initDone then

            local initX = (floatState.savedX and floatState.savedX > 0) and floatState.savedX or clamp(dispW * 0.22, 160 * AL_DPI_SCALE, maxX)

            local initY = (floatState.savedY and floatState.savedY > 0) and floatState.savedY or clamp(dispH * 0.30, 120 * AL_DPI_SCALE, maxY)

            floatState.savedX = clamp(initX, 0, maxX)

            floatState.savedY = clamp(initY, 0, maxY)

            imgui.SetNextWindowPos(imgui.ImVec2(floatState.savedX, floatState.savedY), imgui.Cond.Always)

            floatState.initDone = true

        end

        imgui.SetNextWindowSize(imgui.ImVec2(btnSize, btnSize), imgui.Cond.Always)



        local varCount = 0

        if pushStyleVarVec2(imgui.StyleVar.WindowPadding, imgui.ImVec2(0, 0)) then varCount = varCount + 1 end

        if pushStyleVarFloat(imgui.StyleVar.WindowRounding, 0) then varCount = varCount + 1 end

        if pushStyleVarFloat(imgui.StyleVar.WindowBorderSize, 0.0) then varCount = varCount + 1 end



        imgui.PushStyleColor(imgui.Col.WindowBg, imgui.ImVec4(0, 0, 0, 0))

        imgui.PushStyleColor(imgui.Col.Border,   imgui.ImVec4(0, 0, 0, 0))



        local flags = imgui.WindowFlags.NoTitleBar

            + imgui.WindowFlags.NoResize

            + imgui.WindowFlags.NoCollapse

            + imgui.WindowFlags.NoScrollbar

            + imgui.WindowFlags.NoScrollWithMouse

            + (imgui.WindowFlags.NoBackground or 0)

            + (imgui.WindowFlags.NoSavedSettings or 0)



        imgui.Begin("##nekohub_float_logo_v2", nil, flags)



        local wp = imgui.GetWindowPos()

        local activeCount = countActiveModules()

        local dl = imgui.GetWindowDrawList()



        if logoTex then

            Logo.drawTexture(logoTex, wp.x, wp.y, btnSize, btnSize, cornerR)

        elseif dl and dl.AddRectFilled then

            pcall(function()

                dl:AddRectFilled(

                    imgui.ImVec2(wp.x, wp.y),

                    imgui.ImVec2(wp.x + btnSize, wp.y + btnSize),

                    colorU32(imgui.ImVec4(0.11, 0.11, 0.12, 0.94), 0xF01C1C1F),

                    cornerR

                )

                local txt = (activeCount > 0) and ("NH " .. tostring(activeCount)) or "NH"

                dl:AddText(

                    imgui.ImVec2(wp.x + btnSize * 0.25, wp.y + btnSize * 0.36),

                    colorU32(COL.text, 0xFFF0F0F2),

                    txt

                )

            end)

        end



        if activeCount > 0 and dl and dl.AddCircleFilled then

            local cx = wp.x + btnSize - 7 * AL_DPI_SCALE

            local cy = wp.y + 7 * AL_DPI_SCALE

            local r = 4.5 * AL_DPI_SCALE

            pcall(function()

                dl:AddCircleFilled(imgui.ImVec2(cx, cy), r + 1.5 * AL_DPI_SCALE, colorU32(COL.bgMain, 0xF7121111))

                dl:AddCircleFilled(imgui.ImVec2(cx, cy), r, colorU32(COL.on, 0xFF8CEB61))

            end)

        end



        -- Lacak pergerakan maksimum selama jari menempel (anti salah deteksi tap/drag)

        local hovered = imgui.IsWindowHovered()

        local down = imgui.IsMouseDown(0)



        if not floatState.touchDown and hovered and down then

            floatState.touchDown = true

            floatState.startX = wp.x

            floatState.startY = wp.y

            floatState.maxMove = 0

        end



        if floatState.touchDown then

            local cx = clamp(wp.x, 0, maxX)

            local cy = clamp(wp.y, 0, maxY)

            local moved = math.abs(cx - floatState.startX) + math.abs(cy - floatState.startY)

            if moved > floatState.maxMove then

                floatState.maxMove = moved

            end



            if down then

                if moved > (4 * AL_DPI_SCALE) then

                    floatState.savedX = cx

                    floatState.savedY = cy

                end

            else

                floatState.touchDown = false

                if floatState.maxMove < (14 * AL_DPI_SCALE) then

                    minimized[0] = false

                    show[0] = true

                else

                    if imgui.SetWindowPosVec2 then

                        imgui.SetWindowPosVec2(imgui.ImVec2(floatState.savedX, floatState.savedY))

                    elseif imgui.SetWindowPos then

                        imgui.SetWindowPos(imgui.ImVec2(floatState.savedX, floatState.savedY))

                    end

                    Config.markDirty()

                end

            end

        end



        imgui.End()

        imgui.PopStyleColor(2)

        if varCount > 0 then imgui.PopStyleVar(varCount) end

    end

)



-- ============================================================

-- UI PANEL UTAMA (DINAMIS SEPERTI WINDOWS, RESIZE BEBAS)

-- ============================================================

imgui.OnFrame(

    function() return show[0] end,

    function()

        local io = imgui.GetIO()

        hubWantTextInput = io.WantTextInput and true or false



        local dispW, dispH = io.DisplaySize.x, io.DisplaySize.y

        if dispW > 0 and dispH > 0 then

            if imgui.SetNextWindowSizeConstraints then

                imgui.SetNextWindowSizeConstraints(

                    imgui.ImVec2(400 * AL_DPI_SCALE, 240 * AL_DPI_SCALE),

                    imgui.ImVec2(dispW - 12 * AL_DPI_SCALE, dispH - 12 * AL_DPI_SCALE)

                )

            end

            if IS_ANDROID then

                local initW = clamp(dispW * 0.62, 500 * AL_DPI_SCALE, dispW - 36 * AL_DPI_SCALE)

                local initH = clamp(dispH * 0.46, 280 * AL_DPI_SCALE, dispH - 40 * AL_DPI_SCALE)

                imgui.SetNextWindowSize(imgui.ImVec2(initW, initH), imgui.Cond.Once)

                imgui.SetNextWindowPos(imgui.ImVec2((dispW - initW) * 0.5, (dispH - initH) * 0.5), imgui.Cond.Once)

            else

                imgui.SetNextWindowSize(imgui.ImVec2(560 * AL_DPI_SCALE, 350 * AL_DPI_SCALE), imgui.Cond.FirstUseEver)

            end

        end



        local varCount = 0

        if pushStyleVarFloat(imgui.StyleVar.WindowRounding, 10 * AL_DPI_SCALE) then varCount = varCount + 1 end

        if pushStyleVarFloat(imgui.StyleVar.ChildRounding, 8 * AL_DPI_SCALE) then varCount = varCount + 1 end

        if pushStyleVarFloat(imgui.StyleVar.FrameRounding, 6 * AL_DPI_SCALE) then varCount = varCount + 1 end

        if pushStyleVarFloat(imgui.StyleVar.ScrollbarRounding, 8 * AL_DPI_SCALE) then varCount = varCount + 1 end

        if pushStyleVarFloat(imgui.StyleVar.GrabRounding, 6 * AL_DPI_SCALE) then varCount = varCount + 1 end

        if pushStyleVarFloat(imgui.StyleVar.ScrollbarSize, 16 * AL_DPI_SCALE) then varCount = varCount + 1 end

        if pushStyleVarFloat(imgui.StyleVar.GrabMinSize, 18 * AL_DPI_SCALE) then varCount = varCount + 1 end

        if pushStyleVarVec2(imgui.StyleVar.FramePadding, imgui.ImVec2(8 * AL_DPI_SCALE, 6 * AL_DPI_SCALE)) then varCount = varCount + 1 end

        if pushStyleVarVec2(imgui.StyleVar.ItemSpacing, imgui.ImVec2(6 * AL_DPI_SCALE, 6 * AL_DPI_SCALE)) then varCount = varCount + 1 end

        if pushStyleVarVec2(imgui.StyleVar.WindowPadding, imgui.ImVec2(9 * AL_DPI_SCALE, 9 * AL_DPI_SCALE)) then varCount = varCount + 1 end

        if pushStyleVarFloat(imgui.StyleVar.WindowBorderSize, 1.0) then varCount = varCount + 1 end

        if pushStyleVarFloat(imgui.StyleVar.ChildBorderSize, 1.0) then varCount = varCount + 1 end



        imgui.PushStyleColor(imgui.Col.WindowBg, COL.bgMain)

        imgui.PushStyleColor(imgui.Col.ChildBg, COL.bgCard)

        imgui.PushStyleColor(imgui.Col.Border, COL.border)

        imgui.PushStyleColor(imgui.Col.Text, COL.text)

        imgui.PushStyleColor(imgui.Col.TextDisabled, COL.textMuted)

        imgui.PushStyleColor(imgui.Col.FrameBg, imgui.ImVec4(0.14, 0.14, 0.155, 1.0))

        imgui.PushStyleColor(imgui.Col.FrameBgHovered, imgui.ImVec4(0.20, 0.20, 0.22, 1.0))

        imgui.PushStyleColor(imgui.Col.FrameBgActive, imgui.ImVec4(0.26, 0.26, 0.29, 1.0))

        imgui.PushStyleColor(imgui.Col.Button, COL.btn)

        imgui.PushStyleColor(imgui.Col.ButtonHovered, COL.btnHover)

        imgui.PushStyleColor(imgui.Col.ButtonActive, COL.btnActive)

        imgui.PushStyleColor(imgui.Col.SliderGrab, imgui.ImVec4(0.84, 0.84, 0.87, 1.0))

        imgui.PushStyleColor(imgui.Col.SliderGrabActive, imgui.ImVec4(0.96, 0.96, 0.98, 1.0))

        imgui.PushStyleColor(imgui.Col.CheckMark, imgui.ImVec4(0.95, 0.95, 0.97, 1.0))

        imgui.PushStyleColor(imgui.Col.ScrollbarBg, imgui.ImVec4(0.08, 0.08, 0.09, 1.0))

        imgui.PushStyleColor(imgui.Col.ScrollbarGrab, imgui.ImVec4(0.32, 0.32, 0.35, 1.0))

        imgui.PushStyleColor(imgui.Col.ScrollbarGrabHovered, imgui.ImVec4(0.45, 0.45, 0.49, 1.0))

        imgui.PushStyleColor(imgui.Col.ScrollbarGrabActive, imgui.ImVec4(0.60, 0.60, 0.64, 1.0))

        imgui.PushStyleColor(imgui.Col.Separator, imgui.ImVec4(0.20, 0.20, 0.22, 1.0))

        imgui.PushStyleColor(imgui.Col.Header, imgui.ImVec4(0.18, 0.18, 0.20, 1.0))

        imgui.PushStyleColor(imgui.Col.HeaderHovered, imgui.ImVec4(0.25, 0.25, 0.28, 1.0))

        imgui.PushStyleColor(imgui.Col.HeaderActive, imgui.ImVec4(0.32, 0.32, 0.36, 1.0))



        local winFlags = imgui.WindowFlags.NoTitleBar + imgui.WindowFlags.NoCollapse

        imgui.Begin("NEKOHUB##main_window", show, winFlags)



        -- ===== HEADER CUSTOM =====

        local ctrlW = 40 * AL_DPI_SCALE

        local ctrlH = 30 * AL_DPI_SCALE

        local activeCount = countActiveModules()



        imgui.BeginGroup()

        imgui.SetCursorPosY(imgui.GetCursorPosY() + 4 * AL_DPI_SCALE)

        imgui.TextColored(COL.text, "NEKOHUB")

        imgui.SameLine()

        local verTag = formatVer(HUB_VERSION) .. "  |  AzrielSulvi"

        if CAN_USE_HOTKEY and Hotkey.vk > 0 then

            verTag = verTag .. "  [" .. Hotkey.getKeyName(Hotkey.vk) .. "]"

        end

        imgui.TextDisabled(verTag)

        if activeCount > 0 then

            imgui.SameLine()

            imgui.TextColored(COL.on, "  ● " .. tostring(activeCount) .. " aktif")

        end

        imgui.EndGroup()



        local ctrlX = imgui.GetWindowWidth() - (ctrlW * 2 + 24 * AL_DPI_SCALE)

        imgui.SameLine(ctrlX)

        imgui.SetCursorPosY(9 * AL_DPI_SCALE)

        if imgui.Button("—##hub_min", imgui.ImVec2(ctrlW, ctrlH)) then

            show[0] = false

            minimized[0] = true

        end

        imgui.SameLine(0, 6 * AL_DPI_SCALE)

        imgui.PushStyleColor(imgui.Col.Button, imgui.ImVec4(0.22, 0.13, 0.13, 1.0))

        imgui.PushStyleColor(imgui.Col.ButtonHovered, imgui.ImVec4(0.45, 0.18, 0.18, 1.0))

        imgui.PushStyleColor(imgui.Col.ButtonActive, imgui.ImVec4(0.62, 0.22, 0.22, 1.0))

        if imgui.Button("X##hub_exit", imgui.ImVec2(ctrlW, ctrlH)) then

            show[0] = false

            minimized[0] = false

        end

        imgui.PopStyleColor(3)



        imgui.Separator()



        -- ===== BODY DINAMIS: SIDEBAR KIRI + KONTEN KANAN (MENYATU) =====

        local avail = imgui.GetContentRegionAvail()

        local bodyH = math.max(120 * AL_DPI_SCALE, avail.y)

        local sideW = clamp(avail.x * 0.19, 95 * AL_DPI_SCALE, 130 * AL_DPI_SCALE)



        imgui.PushStyleColor(imgui.Col.ChildBg, COL.bgSidebar)

        imgui.BeginChild("##hub_sidebar", imgui.ImVec2(sideW, bodyH), true)



        local navItems = {

            { id = 0, label = "HOME",  on = false },

            { id = 1, label = "FISH",  on = (Fish and Fish.enabled) or false },

            { id = 2, label = "SWEEP", on = (Sweep and Sweep.enabled) or false },

            { id = 3, label = "PILOT", on = (Pilot and Pilot.enabled) or false },

            { id = 4, label = "MECH",  on = (Mech and Mech.enabled) or false },

            { id = 5, label = "SET",   on = AntiAfk.enabled[0] },

        }



        local navAvailW = imgui.GetContentRegionAvail().x

        for _, item in ipairs(navItems) do

            local tag = item.on and (item.label .. "  ●") or item.label

            if drawSelectButton(tag .. "##hubnav_" .. item.id, activePage == item.id, navAvailW, 30) then

                activePage = item.id

            end

        end



        local remainY = imgui.GetContentRegionAvail().y - (34 * AL_DPI_SCALE)

        if remainY > 4 * AL_DPI_SCALE then

            imgui.Dummy(imgui.ImVec2(1, remainY))

        end



        imgui.PushStyleColor(imgui.Col.Button, imgui.ImVec4(0.20, 0.12, 0.12, 1.0))

        imgui.PushStyleColor(imgui.Col.ButtonHovered, imgui.ImVec4(0.38, 0.16, 0.16, 1.0))

        imgui.PushStyleColor(imgui.Col.ButtonActive, imgui.ImVec4(0.55, 0.20, 0.20, 1.0))

        if imgui.Button("STOP ALL##hub_stopall", imgui.ImVec2(-1, 30 * AL_DPI_SCALE)) then

            stopAllModules()

        end

        imgui.PopStyleColor(3)



        imgui.EndChild()

        imgui.PopStyleColor(1)



        imgui.SameLine(0, 6 * AL_DPI_SCALE)



        -- Transparan & tanpa border: menyatu dengan window utama saat di-resize

        imgui.PushStyleColor(imgui.Col.ChildBg, imgui.ImVec4(0, 0, 0, 0))

        imgui.BeginChild("##hub_content", imgui.ImVec2(0, bodyH), false)



        if activePage == 0 then

            drawHomeTab()

        elseif activePage == 1 then

            if Fish then Fish.drawTab() else imgui.TextColored(COL.err, tostring(modErrors.fish or "fish.lua gagal dimuat")) end

        elseif activePage == 2 then

            if Sweep then Sweep.drawTab() else imgui.TextColored(COL.err, tostring(modErrors.sweep or "sweep.lua gagal dimuat")) end

        elseif activePage == 3 then

            if Pilot then Pilot.drawTab() else imgui.TextColored(COL.err, tostring(modErrors.pilot or "pilot.lua gagal dimuat")) end

        elseif activePage == 4 then

            if Mech then Mech.drawTab() else imgui.TextColored(COL.err, tostring(modErrors.mech or "mech.lua gagal dimuat")) end

        else

            drawSettingTab()

        end



        imgui.EndChild()

        imgui.PopStyleColor(1)



        imgui.End()

        imgui.PopStyleColor(22)

        if varCount > 0 then imgui.PopStyleVar(varCount) end

    end

)



imgui.OnFrame(

    function() return Mech ~= nil and Mech.hasActiveToast and Mech.hasActiveToast() end,

    function(self)

        self.HideCursor = true

        pcall(Mech.drawToast)

    end

)



-- ============================================================

-- STARTUP & MAIN LOOP

-- ============================================================

local function openHubPage(page)

    if show[0] and activePage == page then

        show[0] = false

        minimized[0] = false

    else

        activePage = page

        minimized[0] = false

        show[0] = true

    end

end



local function toggleMainHub()

    if show[0] then

        show[0] = false

        minimized[0] = false

    else

        minimized[0] = false

        show[0] = true

    end

end



pcall(function()

    math.randomseed((os.time() % 1000000000) + math.floor((os.clock() % 1) * 100000))

    math.random(); math.random()

end)



pcall(Config.load)

pcall(Logo.scan, false)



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



regCmd(HUB_MAIN_CMD, toggleMainHub, true)

regCmd(HUB_ALT_CMD, toggleMainHub, HUB_MAIN_CMD == nil)

regCmd(HUB_FISH_CMD, function() openHubPage(1) end, true)

regCmd(HUB_SWEEP_CMD, function() openHubPage(2) end, true)

regCmd(HUB_PILOT_CMD, function() openHubPage(3) end, true)

regCmd(HUB_MECH_CMD, function() openHubPage(4) end, true)



local cmdMsg = (#cmdListForMsg > 0) and table.concat(cmdListForMsg, " | ") or "/hub"

local hkMsg = (CAN_USE_HOTKEY and Hotkey.vk > 0) and (" | Key: " .. Hotkey.getKeyName(Hotkey.vk)) or ""

sampAddChatMessage("[NekoHub " .. formatVer(HUB_VERSION) .. " Modular] Loaded! CMD: " .. cmdMsg .. hkMsg, 0xE6E6EB)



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

    if not show[0] then hubWantTextInput = false end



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



    pcall(Hotkey.tick, now)

    pcall(AntiAfk.tick, now)

    pcall(Config.tick)

end
