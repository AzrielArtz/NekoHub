-- nekohub/hub.lua
-- Core Hub: shared helpers, Config, UI frame, samp.events, module loader, auto-updater, main loop.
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
    -- Jika modul me-return fungsi factory, jalankan sekali
    if type(mod) == "function" then
        local ok2, mod2 = pcall(mod, ctx)
        if not ok2 then
            modErrors[name] = "Init fn err: " .. tostring(mod2)
            return nil
        end
        mod = mod2
    end
    -- Pastikan hasil akhirnya benar-benar table modul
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
-- AUTO-UPDATER LANGSUNG DARI PANEL (GITHUB)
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
    -- Aset gambar PNG untuk modul Mechanic (diunduh otomatis jika belum ada di client)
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

local function downloadBlockingInThread(url, destPath, timeoutSec)
    if not downloadUrlToFile then
        return false, "no downloadUrlToFile"
    end

    ensureParentDir(destPath)
    pcall(os.remove, destPath)

    local targetPath = destPath
    if package.config and package.config:sub(1, 1) == "\\" then
        targetPath = destPath:gsub("/", "\\")
    end

    local done, success = false, false
    local bustUrl = url .. "?t=" .. tostring(os.time()) .. "_" .. tostring(math.random(100, 999))
    local okCall, errCall = pcall(downloadUrlToFile, bustUrl, targetPath, function(id, status)
        -- 6 = STATUS_ENDDOWNLOADDATA (selesai download di MoonLoader / MonetLoader)
        if status == 6 then
            success = true
            done = true
        end
    end)
    if not okCall then
        return false, tostring(errCall)
    end

    local deadline = os.clock() + (timeoutSec or 15)
    while not done and os.clock() < deadline do
        wait(100)
    end
    if not done then
        return false, "timeout"
    end

    -- Tunggu sebentar & retry cek file (fix race condition di Windows/PC)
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

        -- Cek aset PNG yang belum ada di client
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

        -- Pastikan folder aset tersedia sebelum download PNG
        if missingAssets > 0 then
            ensureDir(resolveWorkFilePath("nekohub/resource"))
            ensureDir(resolveWorkFilePath("nekohub/resource/wheels"))
            ensureDir(resolveWorkFilePath("nekohub/resource/paintjobs"))
        end

        -- Jeda agar handle download version.txt dilepas
        wait(350)

        local total = #queue
        for idx, item in ipairs(queue) do
            local rel = item.rel
            Updater.statusText = string.format("Download (%d/%d): %s", idx, total, rel)
            local dest = resolveWorkFilePath(rel)
 
