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
        "nekoh
