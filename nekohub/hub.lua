-- nekohub/hub.lua
-- Core Hub: shared helpers, Config, UI frame, samp.events, module loader, auto-updater, anti-afk (auto /afk), main loop.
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
-- AUTO LOGIN + AUTO SPAWN (LunarPride)
ctx.Login = (function(ctx)
local imgui, ffi = ctx.imgui, ctx.ffi

local FILE = ctx.resolveWorkFilePath("autologin.cfg")
local on = imgui.new.bool(false)
local pass = ffi.new("char[64]")
local server = ""
local status = "Standby"
local pending, lastSent, nextScan = nil, -99, 0
local spawnId, spawnAt, tries = nil, 0, 0

local function address()
    local ok, ip, port = pcall(sampGetCurrentServerAddress)
    if ok and ip then return tostring(ip) .. ":" .. tostring(port) end
    return "?"
end

local function save()
    local f = io.open(FILE, "w")
    if not f then status = "Gagal menyimpan" return end
    f:write(on[0] and "1" or "0", "\n", server, "\n", ffi.string(pass), "\n")
    f:close()
    status = "Tersimpan"
end

do
    local f = io.open(FILE, "r")
    if f then
        on[0] = f:read("*l") == "1"
        server = f:read("*l") or ""
        local p = (f:read("*l") or ""):sub(1, 63)
        ffi.copy(pass, p)
        f:close()
    end
end

local function clean(s)
    s = tostring(s or ""):gsub("{%x%x%x%x%x%x}", ""):gsub("~[^~]-~", "")
    return (s:gsub("_", " "):gsub("%s+", " "):lower())
end

local Login = {}

function Login.onDialog(id, title, text)
    if not on[0] or ffi.string(pass) == "" or pending then return end
    if not id or id < 0 or id == 65535 then return end
    local body = clean(text)
    if not clean(title):find("welcome to lunarpride", 1, true) then return end
    if not body:find("input your password", 1, true) then return end
    if server ~= address() then status = "Server beda, tidak login" return end
    -- Hanya isi saat jatah masih penuh, supaya sandi salah tidak diulang
    if not body:find("3 attempt", 1, true) then status = "Cek sandi (jatah berkurang)" return end
    if os.clock() - lastSent < 10 then return end
    pending = { id = id, at = os.clock() + 1.2 }
    status = "Login..."
end

local function findSpawn()
    for id = 0, 2303 do
        local ok, ex = pcall(sampTextdrawIsExists, id)
        if ok and ex then
            local ok2, txt = pcall(sampTextdrawGetString, id)
            if ok2 and clean(txt):find("spawn character", 1, true) then return id end
        end
    end
end

function Login.tick()
    if not on[0] then pending = nil return end
    local now = os.clock()

    if pending and now >= pending.at then
        local d = pending
        pending = nil
        lastSent = now
        sampSendDialogResponse(d.id, 1, -1, ffi.string(pass))
        if sampIsDialogActive and sampIsDialogActive() and sampCloseCurrentDialogWithButton then
            pcall(sampCloseCurrentDialogWithButton, 0)
        end
        status = "Sandi terkirim"
    end

    if now < nextScan then return end
    nextScan = now + 0.5

    if sampIsDialogActive and sampIsDialogActive() then
        Login.onDialog(sampGetCurrentDialogId(), sampGetDialogCaption(), sampGetDialogText())
    end

    if server ~= address() then return end
    local id = findSpawn()
    if not id then spawnId, tries = nil, 0 return end
    if id ~= spawnId then spawnId, tries, spawnAt = id, 0, now + 1.0 end
    if tries < 3 and now >= spawnAt then
        tries = tries + 1
        spawnAt = now + 2.0
        sampSendClickTextdraw(id)
        status = "Klik Spawn Character (" .. tries .. "x)"
    end
end

function Login.draw()
    imgui.Separator()
    imgui.Text("AUTO LOGIN + SPAWN")
    if imgui.Checkbox("Aktifkan##al_on", on) then save() end
    imgui.InputText("Sandi##al_pw", pass, 64, imgui.InputTextFlags.Password)
    if imgui.Button("SIMPAN UNTUK SERVER INI##al_save", imgui.ImVec2(-1, 30 * (ctx.dpi or 1))) then
        server = address()
        save()
    end
    imgui.TextDisabled("Status: " .. status)
end

return Login
end)(ctx)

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
    imgui.TextColored(imgui.ImVec4(1.0, 0.38, 0.68, 1.0), "DASHBOARD MODUL (MODULAR BETA)")
    imgui.TextDisabled("Pilih modul di bawah atau gunakan tab di atas.")
    imgui.Spacing()

    local function drawCard(name, title, titleCol, mod, pageIdx, line1, line2, idPrefix)
        imgui.BeginChild("##card_" .. idPrefix, imgui.ImVec2(-1, 102 * AL_DPI_SCALE), true)
        imgui.TextColored(titleCol, title)
        imgui.SameLine()
        if mod then
            imgui.TextColored(mod.enabled and imgui.ImVec4(0.35, 1.0, 0.55, 1.0) or imgui.ImVec4(1.0, 0.35, 0.40, 1.0), mod.enabled and "● ACTIVE" or "● OFF")
            imgui.TextDisabled(line1)
            imgui.TextDisabled(line2)
            imgui.Spacing()
            local bw = (imgui.GetContentRegionAvail().x - 6 * AL_DPI_SCALE) / 2
            if imgui.Button(mod.enabled and ("MATIKAN##t_" .. idPrefix) or ("NYALAKAN##t_" .. idPrefix), imgui.ImVec2(bw, 26 * AL_DPI_SCALE)) then
                mod.toggle()
            end
            imgui.SameLine()
            if imgui.Button("BUKA PANEL##o_" .. idPrefix, imgui.ImVec2(bw, 26 * AL_DPI_SCALE)) then
                activePage = pageIdx
            end
        else
            imgui.TextColored(imgui.ImVec4(1.0, 0.4, 0.4, 1.0), "● ERR LOAD")
            imgui.TextDisabled(shortText(modErrors[name] or "Modul tidak ditemukan", 42))
        end
        imgui.EndChild()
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

    if imgui.Button("MATIKAN SEMUA SCRIPT##hub_stopall", imgui.ImVec2(-1, 32 * AL_DPI_SCALE)) then
        if Fish then Fish.turnOff() end
        if Sweep then Sweep.turnOff() end
        if Pilot then Pilot.turnOff("Dihentikan (Matikan Semua)") end
        if Mech then Mech.turnOff() end
        AntiAfk.turnOff()
    end
end

-- ============================================================
-- MENU BARU: SETTING (ANTI-AFK AUTO /afk, CONFIG, UPDATE GITHUB)
-- ============================================================
local function drawSettingTab()
    imgui.TextColored(imgui.ImVec4(1.0, 0.38, 0.68, 1.0), "SETTING & UTILITAS")
    imgui.TextDisabled("Atur Anti-AFK, konfigurasi otomatis, dan update GitHub.")
    imgui.Spacing()

    -- ===== ANTI-AFK =====
    local cardH = (AntiAfk.autoMove[0] and 215 or 158) * AL_DPI_SCALE
    imgui.BeginChild("##card_antiafk", imgui.ImVec2(-1, cardH), true)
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
        if imgui.SliderInt("Interval (dtk)##aafk_int", AntiAfk.interval, 15, 300) then
            Config.markDirty()
        end
        if imgui.SliderInt("Durasi (ms)##aafk_dur", AntiAfk.duration, 150, 800) then
            Config.markDirty()
        end
    end

    imgui.TextDisabled("Status: " .. tostring(AntiAfk.statusText))
    imgui.TextDisabled(string.format("Kode terakhir: %s | Terkirim: %dx", tostring(AntiAfk.lastCode), AntiAfk.cmdCount))
    imgui.EndChild()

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
    imgui.TextDisabled("File: " .. Config.FILE_NAME .. " | Modul: nekohub/*.lua")

    local nowClk = os.clock()
    local confirmReset = nowClk < Config.resetConfirmUntil
    if imgui.Button(confirmReset and "KLIK LAGI: RESET DEFAULT##hub_resetcfg" or "RESET SETTING KE DEFAULT##hub_resetcfg", imgui.ImVec2(-1, 26 * AL_DPI_SCALE)) then
        if confirmReset then Config.resetDefaults() else Config.resetConfirmUntil = nowClk + 3.0 end
    end

    imgui.Spacing()
    imgui.Separator()
    imgui.TextColored(imgui.ImVec4(0.45, 0.90, 1.0, 1.0), "UPDATE GITHUB")
    imgui.TextDisabled("Hub Lokal: " .. formatVer(HUB_VERSION) .. " | Remote: " .. shortText(Updater.remoteVer, 24))
    if Updater.busy then
        imgui.TextColored(imgui.ImVec4(1.0, 0.78, 0.28, 1.0), "Status: " .. tostring(Updater.statusText))
    elseif Updater.ok then
        imgui.TextColored(imgui.ImVec4(0.35, 1.0, 0.55, 1.0), "Status: " .. tostring(Updater.statusText))
    else
        imgui.TextColored(imgui.ImVec4(1.0, 0.40, 0.40, 1.0), "Status: " .. tostring(Updater.statusText))
    end
    if imgui.Button(Updater.busy and "SEDANG UPDATE...##hub_upd" or "CEK & UPDATE GITHUB##hub_upd", imgui.ImVec2(-1, 28 * AL_DPI_SCALE)) then
        Updater.checkAndUpdate()
    end
end

-- ============================================================
-- HOOK SAMP.EVENTS TERPUSAT
-- ============================================================
function sampev.onShowDialog(dialogId, style, title, button1, button2, text)
    if ctx.Login then pcall(ctx.Login.onDialog, dialogId, title, text) end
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
-- UI PANEL UTAMA
-- ============================================================
imgui.OnFrame(
    function() return show[0] end,
    function()
        imgui.SetNextWindowSize(imgui.ImVec2(355 * AL_DPI_SCALE, 0), imgui.Cond.FirstUseEver)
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
        imgui.TextColored(aOn and imgui.ImVec4(0.45, 0.90, 1.0, 1.0) or imgui.ImVec4(0.72, 0.65, 0.70, 1.0), aOn and "●AFK:ON" or "○AFK:OFF")
        imgui.Separator()

        local sp = imgui.GetStyle().ItemSpacing.x
        local navW = (imgui.GetContentRegionAvail().x - sp * 5) / 6
        if drawSelectButton("HOME##hubnav0", activePage == 0, navW, 30) then activePage = 0 end
        imgui.SameLine()
        if drawSelectButton("FISH##hubnav1", activePage == 1, navW, 30) then activePage = 1 end
        imgui.SameLine()
        if drawSelectButton("SWEEP##hubnav2", activePage == 2, navW, 30) then activePage = 2 end
        imgui.SameLine()
        if drawSelectButton("PILOT##hubnav3", activePage == 3, navW, 30) then activePage = 3 end
        imgui.SameLine()
        if drawSelectButton("MECH##hubnav4", activePage == 4, navW, 30) then activePage = 4 end
        imgui.SameLine()
        if drawSelectButton("SET##hubnav5", activePage == 5, navW, 30) then activePage = 5 end
        imgui.Separator()
        imgui.Spacing()

        if activePage == 0 then
            drawHomeTab()
        elseif activePage == 1 then
            if Fish then Fish.drawTab() else imgui.TextColored(imgui.ImVec4(1,0.4,0.4,1), tostring(modErrors.fish or "fish.lua gagal dimuat")) end
        elseif activePage == 2 then
            if Sweep then Sweep.drawTab() else imgui.TextColored(imgui.ImVec4(1,0.4,0.4,1), tostring(modErrors.sweep or "sweep.lua gagal dimuat")) end
        elseif activePage == 3 then
            if Pilot then Pilot.drawTab() else imgui.TextColored(imgui.ImVec4(1,0.4,0.4,1), tostring(modErrors.pilot or "pilot.lua gagal dimuat")) end
        elseif activePage == 4 then
            if Mech then Mech.drawTab() else imgui.TextColored(imgui.ImVec4(1,0.4,0.4,1), tostring(modErrors.mech or "mech.lua gagal dimuat")) end
        else
            drawSettingTab()
            if ctx.Login then ctx.Login.draw() end
        end

        imgui.Spacing()
        imgui.Separator()
        imgui.TextColored(imgui.ImVec4(1.0, 0.38, 0.68, 1.0), "NEKOHUB MODULAR BETA - BY AzrielSulvi")
        imgui.TextDisabled(formatVer(HUB_VERSION) .. " | fish + sweep + pilot + mech + setting")
        imgui.End()
        imgui.PopStyleColor(11)
    end
)

-- ============================================================
-- STARTUP & MAIN LOOP
-- ============================================================
local function openHubPage(page)
    if show[0] and activePage == page then show[0] = false else activePage = page; show[0] = true end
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
sampAddChatMessage("[NekoHub " .. formatVer(HUB_VERSION) .. " Modular] Loaded! CMD: " .. cmdMsg, 0xFF61AD)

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
    if ctx.Login then pcall(ctx.Login.tick) end
    pcall(Config.tick)
end
