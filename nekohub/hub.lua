-- nekohub/hub.lua
-- Core Hub: Elegant Monochrome UI (Maximized), Floating Dev Logo (Minimized, Anti-Snap),
-- Dynamic Resize + AutoCard, Left-Nav + Right-Pane, Config, GitHub Updater, Module Loader.
-- Catatan: Modul Anti-AFK, Logo & UI, Shortcut PC, Config, dan Update GitHub ada di nekohub/setting.lua.

local loaderEnv = ... or {}

local imgui  = require "mimgui"
local sampev = require "samp.events"
local ffi    = require "ffi"

-- ============================================================
-- KONFIGURASI COMMAND & KONSTANTA DASAR
-- ============================================================
local CUSTOM_COMMANDS = {
    HUB_MAIN   = "hub",
    HUB_ALT    = "lphub",
    HUB_FISH   = "afish",
    HUB_SWEEP  = "asweep",
    HUB_PILOT  = "apilot",
    HUB_MECH   = "amech",
    HUB_SET    = "aset",
    FISH_START = "/fish",
    FISH_LIST  = "/myfish",
}

local CONFIG_FILE_NAME = "lunar_pride_hub.cfg"
local AL_DPI_SCALE = tonumber(MONET_DPI_SCALE) or 1.0
if AL_DPI_SCALE <= 0 then AL_DPI_SCALE = 1.0 end

-- Deteksi kasar platform (Windows PC vs Android/Linux)
local IS_WINDOWS = (package.config and package.config:sub(1, 1) == "\\") or false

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

local function normalizePathSlash(p)
    return tostring(p or ""):gsub("\\", "/"):gsub("/+", "/")
end

local function ensureDir(path)
    local clean = tostring(path or ""):gsub("\\", "/"):gsub("/+$", "")
    if clean == "" then return end
    if type(createDirectory) == "function" then
        local ok = pcall(createDirectory, clean)
        if ok then return end
    end
    if IS_WINDOWS then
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
    if not path or path == "" then return false end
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

local function formatVer(v)
    local s = trim(v or "")
    if s == "" or s == "unknown" then return "v?" end
    if s:sub(1, 1):lower() == "v" then return s end
    return "v" .. s
end

local function readAllVersions()
    local vers = {
        hub     = "unknown",
        fish    = "unknown",
        sweep   = "unknown",
        pilot   = "unknown",
        mech    = "unknown",
        setting = "unknown",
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
                if k == "hub_version"     and v ~= "" then vers.hub     = v end
                if k == "fish_version"    and v ~= "" then vers.fish    = v end
                if k == "sweep_version"   and v ~= "" then vers.sweep   = v end
                if k == "pilot_version"   and v ~= "" then vers.pilot   = v end
                if k == "mech_version"    and v ~= "" then vers.mech    = v end
                if k == "setting_version" and v ~= "" then vers.setting = v end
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

local function isImageFileName(name)
    local lower = tostring(name or ""):lower()
    return lower:match("%.png$") ~= nil
        or lower:match("%.jpg$") ~= nil
        or lower:match("%.jpeg$") ~= nil
end

-- Scanner folder gambar lintas PC (MoonLoader) & Android (MonetLoader)
local function scanImageFiles(dirPath)
    local seen = {}
    local out = {}
    local cleanDir = tostring(dirPath or ""):gsub("\\", "/"):gsub("/+$", "")
    if cleanDir == "" then return out end

    local function pushName(raw)
        local n = trim(tostring(raw or "")):gsub("[\r\n]", "")
        n = n:match("([^/\\]+)$") or n
        if n == "" or n == "." or n == ".." then return end
        if not isImageFileName(n) then return end
        local key = n:lower()
        if not seen[key] then
            -- pastikan file benar-benar bisa dibuka
            local full = cleanDir .. "/" .. n
            if fileExistsBinary(full) then
                seen[key] = true
                table.insert(out, n)
            end
        end
    end

    -- Metode 1: LuaFileSystem (jika tersedia)
    local okLfs, lfs = pcall(require, "lfs")
    if okLfs and lfs and type(lfs.dir) == "function" then
        local okDir = pcall(function()
            for entry in lfs.dir(cleanDir) do
                pushName(entry)
            end
        end)
        if okDir and #out > 0 then
            table.sort(out, function(a, b) return a:lower() < b:lower() end)
            return out
        end
    end

    -- Metode 2: MoonLoader / MonetLoader native findFirstFile
    if type(findFirstFile) == "function" and type(findNextFile) == "function" then
        local okFind = pcall(function()
            local h, f = findFirstFile(cleanDir .. "/*")
            if h then
                local guard = 0
                while f and guard < 256 do
                    pushName(f)
                    f = findNextFile(h)
                    guard = guard + 1
                end
                if type(findClose) == "function" then
                    pcall(findClose, h)
                end
            end
        end)
        if okFind and #out > 0 then
            table.sort(out, function(a, b) return a:lower() < b:lower() end)
            return out
        end
    end

    -- Metode 3: io.popen fallback (Windows dir / Android ls)
    if io and type(io.popen) == "function" then
        local cmd
        if IS_WINDOWS then
            cmd = 'dir /b /a-d "' .. cleanDir:gsub("/", "\\") .. '" 2>nul'
        else
            cmd = 'ls -1 "' .. cleanDir .. '" 2>/dev/null'
        end
        local okPop, pipe = pcall(io.popen, cmd)
        if okPop and pipe then
            pcall(function()
                for line in pipe:lines() do
                    pushName(line)
                end
            end)
            pcall(function() pipe:close() end)
        end
    end

    table.sort(out, function(a, b) return a:lower() < b:lower() end)
    return out
end

-- ============================================================
-- STYLE HELPER AMAN (MENCEGAH MISMATCH PushStyleVar / Color)
-- ============================================================
local function pushColSafe(colEnum, vec4)
    if colEnum and vec4 then
        imgui.PushStyleColor(colEnum, vec4)
        return 1
    end
    return 0
end

local function pushVarFloatSafe(varEnum, val)
    if varEnum and type(val) == "number" then
        if type(imgui.PushStyleVarFloat) == "function" then
            imgui.PushStyleVarFloat(varEnum, val)
            return 1
        elseif type(imgui.PushStyleVar) == "function" then
            local ok = pcall(imgui.PushStyleVar, varEnum, val)
            return ok and 1 or 0
        end
    end
    return 0
end

local function pushVarVec2Safe(varEnum, x, y)
    if varEnum and type(x) == "number" and type(y) == "number" then
        if type(imgui.PushStyleVarVec2) == "function" then
            imgui.PushStyleVarVec2(varEnum, imgui.ImVec2(x, y))
            return 1
        elseif type(imgui.PushStyleVar) == "function" then
            local ok = pcall(imgui.PushStyleVar, varEnum, imgui.ImVec2(x, y))
            return ok and 1 or 0
        end
    end
    return 0
end

-- ============================================================
-- TEMA ELEGANT MONOCHROME (MAXIMIZED PANEL)
-- ============================================================
local function v4(r, g, b, a)
    return imgui.ImVec4(r, g, b, a or 1.0)
end

local THEME_ORDER = { "obsidian", "graphite", "slate", "oled" }

local THEMES = {
    obsidian = {
        label      = "Obsidian Mono (Default)",
        desc       = "Hitam arang lembut + aksen putih alabaster",
        winBg      = v4(0.055, 0.055, 0.062, 0.96),
        railBg     = v4(0.042, 0.042, 0.048, 0.99),
        childBg    = v4(0.090, 0.090, 0.100, 0.98),
        popupBg    = v4(0.068, 0.068, 0.076, 0.98),
        border     = v4(0.215, 0.215, 0.240, 0.85),
        separator  = v4(0.200, 0.200, 0.225, 0.70),
        frameBg    = v4(0.135, 0.135, 0.150, 1.00),
        frameHov   = v4(0.195, 0.195, 0.215, 1.00),
        frameAct   = v4(0.255, 0.255, 0.280, 1.00),
        btn        = v4(0.140, 0.140, 0.156, 1.00),
        btnHov     = v4(0.225, 0.225, 0.248, 1.00),
        btnAct     = v4(0.300, 0.300, 0.328, 1.00),
        accent     = v4(0.920, 0.920, 0.940, 1.00),
        accentHov  = v4(0.980, 0.980, 1.000, 1.00),
        accentAct  = v4(0.800, 0.800, 0.830, 1.00),
        accentText = v4(0.055, 0.055, 0.065, 1.00),
        text       = v4(0.945, 0.945, 0.958, 1.00),
        textMuted  = v4(0.560, 0.560, 0.605, 1.00),
        textDim    = v4(0.380, 0.380, 0.420, 1.00),
        errText    = v4(0.880, 0.520, 0.520, 1.00),
        warnText   = v4(0.860, 0.820, 0.660, 1.00),
        scrollBg   = v4(0.055, 0.055, 0.062, 0.45),
        scrollGrab = v4(0.280, 0.280, 0.310, 0.85),
        grip       = v4(0.450, 0.450, 0.490, 0.45),
        gripHov    = v4(0.850, 0.850, 0.890, 0.80),
        gripAct    = v4(0.980, 0.980, 1.000, 0.95),
    },
    graphite = {
        label      = "Graphite Studio",
        desc       = "Abu-abu matte kontras sedang, nyaman lama dipakai",
        winBg      = v4(0.098, 0.098, 0.106, 0.97),
        railBg     = v4(0.078, 0.078, 0.086, 0.99),
        childBg    = v4(0.135, 0.135, 0.146, 0.98),
        popupBg    = v4(0.108, 0.108, 0.118, 0.98),
        border     = v4(0.275, 0.275, 0.300, 0.85),
        separator  = v4(0.260, 0.260, 0.285, 0.72),
        frameBg    = v4(0.185, 0.185, 0.200, 1.00),
        frameHov   = v4(0.245, 0.245, 0.265, 1.00),
        frameAct   = v4(0.305, 0.305, 0.330, 1.00),
        btn        = v4(0.195, 0.195, 0.212, 1.00),
        btnHov     = v4(0.280, 0.280, 0.302, 1.00),
        btnAct     = v4(0.355, 0.355, 0.382, 1.00),
        accent     = v4(0.940, 0.940, 0.955, 1.00),
        accentHov  = v4(1.000, 1.000, 1.000, 1.00),
        accentAct  = v4(0.830, 0.830, 0.855, 1.00),
        accentText = v4(0.075, 0.075, 0.082, 1.00),
        text       = v4(0.955, 0.955, 0.968, 1.00),
        textMuted  = v4(0.625, 0.625, 0.665, 1.00),
        textDim    = v4(0.450, 0.450, 0.490, 1.00),
        errText    = v4(0.900, 0.560, 0.560, 1.00),
        warnText   = v4(0.880, 0.840, 0.680, 1.00),
        scrollBg   = v4(0.095, 0.095, 0.104, 0.45),
        scrollGrab = v4(0.340, 0.340, 0.370, 0.88),
        grip       = v4(0.520, 0.520, 0.560, 0.45),
        gripHov    = v4(0.880, 0.880, 0.920, 0.82),
        gripAct    = v4(1.000, 1.000, 1.000, 0.96),
    },
    slate = {
        label      = "Cool Slate",
        desc       = "Monokrom bernuansa perak dingin minimalis",
        winBg      = v4(0.058, 0.066, 0.078, 0.96),
        railBg     = v4(0.044, 0.052, 0.062, 0.99),
        childBg    = v4(0.092, 0.104, 0.122, 0.98),
        popupBg    = v4(0.070, 0.080, 0.094, 0.98),
        border     = v4(0.220, 0.248, 0.285, 0.85),
        separator  = v4(0.205, 0.232, 0.270, 0.72),
        frameBg    = v4(0.135, 0.152, 0.178, 1.00),
        frameHov   = v4(0.190, 0.214, 0.248, 1.00),
        frameAct   = v4(0.245, 0.276, 0.318, 1.00),
        btn        = v4(0.140, 0.158, 0.186, 1.00),
        btnHov     = v4(0.218, 0.245, 0.286, 1.00),
        btnAct     = v4(0.292, 0.326, 0.376, 1.00),
        accent     = v4(0.900, 0.925, 0.960, 1.00),
        accentHov  = v4(0.970, 0.985, 1.000, 1.00),
        accentAct  = v4(0.780, 0.815, 0.865, 1.00),
        accentText = v4(0.050, 0.058, 0.072, 1.00),
        text       = v4(0.935, 0.950, 0.972, 1.00),
        textMuted  = v4(0.555, 0.595, 0.650, 1.00),
        textDim    = v4(0.380, 0.415, 0.468, 1.00),
        errText    = v4(0.880, 0.530, 0.550, 1.00),
        warnText   = v4(0.855, 0.835, 0.700, 1.00),
        scrollBg   = v4(0.058, 0.066, 0.078, 0.45),
        scrollGrab = v4(0.285, 0.318, 0.365, 0.85),
        grip       = v4(0.450, 0.495, 0.555, 0.45),
        gripHov    = v4(0.840, 0.885, 0.945, 0.80),
        gripAct    = v4(0.980, 0.990, 1.000, 0.95),
    },
    oled = {
        label      = "Pure OLED",
        desc       = "Hitam pekat kontras tinggi dengan garis tegas",
        winBg      = v4(0.016, 0.016, 0.018, 0.99),
        railBg     = v4(0.008, 0.008, 0.010, 1.00),
        childBg    = v4(0.042, 0.042, 0.046, 1.00),
        popupBg    = v4(0.024, 0.024, 0.028, 1.00),
        border     = v4(0.380, 0.380, 0.405, 0.90),
        separator  = v4(0.320, 0.320, 0.345, 0.85),
        frameBg    = v4(0.095, 0.095, 0.102, 1.00),
        frameHov   = v4(0.155, 0.155, 0.168, 1.00),
        frameAct   = v4(0.215, 0.215, 0.232, 1.00),
        btn        = v4(0.100, 0.100, 0.108, 1.00),
        btnHov     = v4(0.185, 0.185, 0.200, 1.00),
        btnAct     = v4(0.265, 0.265, 0.286, 1.00),
        accent     = v4(0.980, 0.980, 0.990, 1.00),
        accentHov  = v4(1.000, 1.000, 1.000, 1.00),
        accentAct  = v4(0.840, 0.840, 0.860, 1.00),
        accentText = v4(0.020, 0.020, 0.022, 1.00),
        text       = v4(0.980, 0.980, 0.990, 1.00),
        textMuted  = v4(0.620, 0.620, 0.650, 1.00),
        textDim    = v4(0.420, 0.420, 0.455, 1.00),
        errText    = v4(0.920, 0.500, 0.500, 1.00),
        warnText   = v4(0.900, 0.850, 0.660, 1.00),
        scrollBg   = v4(0.015, 0.015, 0.018, 0.60),
        scrollGrab = v4(0.360, 0.360, 0.390, 0.90),
        grip       = v4(0.620, 0.620, 0.660, 0.55),
        gripHov    = v4(0.940, 0.940, 0.960, 0.88),
        gripAct    = v4(1.000, 1.000, 1.000, 1.00),
    },
}

local Theme = {
    activeKey = "obsidian",
    order = THEME_ORDER,
    presets = THEMES,
}

function Theme.get()
    return THEMES[Theme.activeKey] or THEMES.obsidian
end

function Theme.set(key)
    if THEMES[key] then
        Theme.activeKey = key
        return true
    end
    return false
end

function Theme.pushMainStyle()
    local t = Theme.get()
    local nc, nv = 0, 0

    nc = nc + pushColSafe(imgui.Col.WindowBg,             t.winBg)
    nc = nc + pushColSafe(imgui.Col.ChildBg,              t.childBg)
    nc = nc + pushColSafe(imgui.Col.PopupBg,              t.popupBg)
    nc = nc + pushColSafe(imgui.Col.Border,               t.border)
    nc = nc + pushColSafe(imgui.Col.BorderShadow,         v4(0, 0, 0, 0))
    nc = nc + pushColSafe(imgui.Col.Separator,            t.separator)
    nc = nc + pushColSafe(imgui.Col.TitleBg,              t.railBg)
    nc = nc + pushColSafe(imgui.Col.TitleBgActive,        t.railBg)
    nc = nc + pushColSafe(imgui.Col.FrameBg,              t.frameBg)
    nc = nc + pushColSafe(imgui.Col.FrameBgHovered,       t.frameHov)
    nc = nc + pushColSafe(imgui.Col.FrameBgActive,        t.frameAct)
    nc = nc + pushColSafe(imgui.Col.Button,               t.btn)
    nc = nc + pushColSafe(imgui.Col.ButtonHovered,        t.btnHov)
    nc = nc + pushColSafe(imgui.Col.ButtonActive,         t.btnAct)
    nc = nc + pushColSafe(imgui.Col.Header,               t.btn)
    nc = nc + pushColSafe(imgui.Col.HeaderHovered,        t.btnHov)
    nc = nc + pushColSafe(imgui.Col.HeaderActive,         t.btnAct)
    nc = nc + pushColSafe(imgui.Col.SliderGrab,           t.accent)
    nc = nc + pushColSafe(imgui.Col.SliderGrabActive,     t.accentHov)
    nc = nc + pushColSafe(imgui.Col.CheckMark,            t.accent)
    nc = nc + pushColSafe(imgui.Col.Text,                 t.text)
    nc = nc + pushColSafe(imgui.Col.TextDisabled,         t.textMuted)
    nc = nc + pushColSafe(imgui.Col.ScrollbarBg,          t.scrollBg)
    nc = nc + pushColSafe(imgui.Col.ScrollbarGrab,        t.scrollGrab)
    nc = nc + pushColSafe(imgui.Col.ScrollbarGrabHovered, t.gripHov)
    nc = nc + pushColSafe(imgui.Col.ScrollbarGrabActive,  t.accent)
    nc = nc + pushColSafe(imgui.Col.ResizeGrip,           v4(0, 0, 0, 0))
    nc = nc + pushColSafe(imgui.Col.ResizeGripHovered,    v4(0, 0, 0, 0))
    nc = nc + pushColSafe(imgui.Col.ResizeGripActive,     v4(0, 0, 0, 0))

    nv = nv + pushVarFloatSafe(imgui.StyleVar.WindowRounding,    10 * AL_DPI_SCALE)
    nv = nv + pushVarFloatSafe(imgui.StyleVar.ChildRounding,     8 * AL_DPI_SCALE)
    nv = nv + pushVarFloatSafe(imgui.StyleVar.FrameRounding,     6 * AL_DPI_SCALE)
    nv = nv + pushVarFloatSafe(imgui.StyleVar.PopupRounding,     6 * AL_DPI_SCALE)
    nv = nv + pushVarFloatSafe(imgui.StyleVar.GrabRounding,      6 * AL_DPI_SCALE)
    nv = nv + pushVarFloatSafe(imgui.StyleVar.ScrollbarRounding, 6 * AL_DPI_SCALE)
    nv = nv + pushVarFloatSafe(imgui.StyleVar.WindowBorderSize,  1.0)
    nv = nv + pushVarFloatSafe(imgui.StyleVar.ChildBorderSize,   1.0)
    nv = nv + pushVarFloatSafe(imgui.StyleVar.ScrollbarSize,     10 * AL_DPI_SCALE)
    nv = nv + pushVarVec2Safe(imgui.StyleVar.WindowPadding,      10 * AL_DPI_SCALE, 10 * AL_DPI_SCALE)
    nv = nv + pushVarVec2Safe(imgui.StyleVar.FramePadding,       9 * AL_DPI_SCALE, 6 * AL_DPI_SCALE)
    nv = nv + pushVarVec2Safe(imgui.StyleVar.ItemSpacing,        7 * AL_DPI_SCALE, 6 * AL_DPI_SCALE)

    return nc, nv
end

local function drawSelectButton(label, selected, width, height)
    local t = Theme.get()
    local nc = 0
    if selected then
        nc = nc + pushColSafe(imgui.Col.Button,        t.accent)
        nc = nc + pushColSafe(imgui.Col.ButtonHovered, t.accentHov)
        nc = nc + pushColSafe(imgui.Col.ButtonActive,  t.accentAct)
        nc = nc + pushColSafe(imgui.Col.Text,          t.accentText)
    else
        nc = nc + pushColSafe(imgui.Col.Button,        t.btn)
        nc = nc + pushColSafe(imgui.Col.ButtonHovered, t.btnHov)
        nc = nc + pushColSafe(imgui.Col.ButtonActive,  t.btnAct)
        nc = nc + pushColSafe(imgui.Col.Text,          t.text)
    end
    local clicked = imgui.Button(label, imgui.ImVec2(width or -1, (height or 32) * AL_DPI_SCALE))
    if nc > 0 then imgui.PopStyleColor(nc) end
    return clicked
end

-- ============================================================
-- AUTO-HEIGHT CARD (ANTI RUANG HITAM KOSONG DI SEMUA UKURAN)
-- ============================================================
local autoCardHeights = {}
local autoCardStack = {}

local function beginAutoCard(id, minH, padBottom)
    local st = imgui.GetStyle()
    local padY = st.WindowPadding.y
    local borderSz = st.ChildBorderSize or 1
    local h = autoCardHeights[id] or ((minH or 64) * AL_DPI_SCALE)
    if h < (28 * AL_DPI_SCALE) then h = 28 * AL_DPI_SCALE end

    local flags = imgui.WindowFlags.NoScrollbar + imgui.WindowFlags.NoScrollWithMouse
    local visible = imgui.BeginChild(id, imgui.ImVec2(-1, h), true, flags)
    table.insert(autoCardStack, {
        id        = id,
        visible   = visible,
        padY      = padY,
        borderSz  = borderSz,
        padBottom = (padBottom or 0) * AL_DPI_SCALE,
    })
    if visible then
        imgui.BeginGroup()
    end
    return visible
end

local function endAutoCard()
    local entry = table.remove(autoCardStack)
    if not entry then return end
    if entry.visible then
        imgui.EndGroup()
        local rect = imgui.GetItemRectSize()
        if rect and rect.y and rect.y > 4 then
            local targetH = math.ceil(rect.y + entry.padY * 2 + entry.borderSz * 2 + entry.padBottom + 2)
            local minClamp = 28 * AL_DPI_SCALE
            if targetH < minClamp then targetH = minClamp end
            local prev = autoCardHeights[entry.id]
            -- Ambang 2px mencegah flicker sub-pixel
            if not prev or math.abs(prev - targetH) >= 2 then
                autoCardHeights[entry.id] = targetH
            end
        end
    end
    imgui.EndChild()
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
-- PATH, COMMAND & STATE UTAMA HUB
-- ============================================================
local HUB_MAIN_CMD   = normalizeChatCmd(CUSTOM_COMMANDS.HUB_MAIN)
local HUB_ALT_CMD    = normalizeChatCmd(CUSTOM_COMMANDS.HUB_ALT)
local HUB_FISH_CMD   = normalizeChatCmd(CUSTOM_COMMANDS.HUB_FISH)
local HUB_SWEEP_CMD  = normalizeChatCmd(CUSTOM_COMMANDS.HUB_SWEEP)
local HUB_PILOT_CMD  = normalizeChatCmd(CUSTOM_COMMANDS.HUB_PILOT)
local HUB_MECH_CMD   = normalizeChatCmd(CUSTOM_COMMANDS.HUB_MECH)
local HUB_SET_CMD    = normalizeChatCmd(CUSTOM_COMMANDS.HUB_SET)
local FISH_START_CMD = normalizeServerCmd(CUSTOM_COMMANDS.FISH_START, "/fish")
local FISH_LIST_CMD  = normalizeServerCmd(CUSTOM_COMMANDS.FISH_LIST, "/fishes")

local modDir = loaderEnv.modDir or resolveWorkFilePath("nekohub/")
if modDir:sub(-1) ~= "/" and modDir:sub(-1) ~= "\\" then modDir = modDir .. "/" end

local resourceDir = modDir .. "resource/"
local customDir   = modDir .. "custom/"
ensureDir(resourceDir)
ensureDir(customDir)

local show = imgui.new.bool(false)
local activePage = 0

local Fish, Sweep, Pilot, Mech, Setting
local modErrors = {}

-- State Main Window (Maximized Panel: Resize & Position Sync)
local winState = {
    x = -1,
    y = -1,
    w = math.floor(560 * AL_DPI_SCALE),
    h = math.floor(370 * AL_DPI_SCALE),
    initialized = false,
    forcePosOnce = false,
    forceSizeOnce = false,
    resizing = false,
    resizeStartMx = 0,
    resizeStartMy = 0,
    resizeStartW = 0,
    resizeStartH = 0,
    resizeValidAnchor = false,
}

-- State Floating Dev Logo (Minimized State: Single Source of Truth = ANTI-SNAP!)
local DEV_LOGO_CANDIDATES = {
    "logo_dev.png",
    "dev_logo.png",
    "logo.png",
    "nekohub.png",
    "icon.png",
    "logo_dev.jpg",
    "logo.jpg",
    "logo.jpeg",
}

local FloatingLogo = {
    x = math.floor(24 * AL_DPI_SCALE),
    y = math.floor(140 * AL_DPI_SCALE),
    size = imgui.new.int(math.floor(clamp(54 * AL_DPI_SCALE, 40, 96))),
    opacity = imgui.new.int(95), -- 30..100
    roundMode = imgui.new.int(0), -- 0 = Bulat, 1 = Rounded Square
    showRing = imgui.new.bool(true),
    locked = imgui.new.bool(false),
    source = "dev", -- "dev" atau nama file di nekohub/custom/
    customFiles = {},
    devLogoPath = nil,

    -- Drag/Tap state machine (anti snap & anti auto-open saat release)
    pressed = false,
    validAnchor = false,
    moved = false,
    pressStartTime = 0,
    startMx = 0,
    startMy = 0,
    offsetX = 0,
    offsetY = 0,
    ignoreTapUntil = 0,

    -- Texture cache (lazy load saat ImGui context aktif)
    texCache = {},
    texFailed = {},
    activeTex = nil,
    activeTexPath = "",
    activeTexStatus = "Fallback Monogram (NH)",
}

-- State PC Shortcut Hotkey
local HotKey = {
    vk = 120, -- Default F9 (0 = nonaktif)
    hideCursorMin = imgui.new.bool(true),
    recording = false,
    recordStartedAt = 0,
    lastToggleAt = 0,
}

local VK_NAMES = {
    [0] = "NONE",
    [0x09] = "TAB", [0x13] = "PAUSE", [0x14] = "CAPS", [0x20] = "SPACE",
    [0x21] = "PGUP", [0x22] = "PGDN", [0x23] = "END", [0x24] = "HOME",
    [0x25] = "LEFT", [0x26] = "UP", [0x27] = "RIGHT", [0x28] = "DOWN",
    [0x2D] = "INSERT", [0x2E] = "DELETE",
    [0x60] = "NUM0", [0x61] = "NUM1", [0x62] = "NUM2", [0x63] = "NUM3",
    [0x64] = "NUM4", [0x65] = "NUM5", [0x66] = "NUM6", [0x67] = "NUM7",
    [0x68] = "NUM8", [0x69] = "NUM9",
    [0x70] = "F1", [0x71] = "F2", [0x72] = "F3", [0x73] = "F4",
    [0x74] = "F5", [0x75] = "F6", [0x76] = "F7", [0x77] = "F8",
    [0x78] = "F9", [0x79] = "F10", [0x7A] = "F11", [0x7B] = "F12",
    [0xBA] = ";", [0xBB] = "=", [0xBC] = ",", [0xBD] = "-", [0xBE] = ".",
    [0xBF] = "/", [0xC0] = "`", [0xDB] = "[", [0xDC] = "\\", [0xDD] = "]", [0xDE] = "'",
}

function HotKey.getName(vk)
    local code = tonumber(vk) or 0
    if code == 0 then return "NONAKTIF" end
    if VK_NAMES[code] then return VK_NAMES[code] end
    if (code >= 0x30 and code <= 0x39) or (code >= 0x41 and code <= 0x5A) then
        return string.char(code)
    end
    return string.format("VK_0x%02X", code)
end

function FloatingLogo.findDevLogo()
    for _, fname in ipairs(DEV_LOGO_CANDIDATES) do
        local full = resourceDir .. fname
        if fileExistsBinary(full) then
            FloatingLogo.devLogoPath = full
            return full
        end
    end
    FloatingLogo.devLogoPath = nil
    return nil
end

function FloatingLogo.rescanCustom()
    ensureDir(customDir)
    FloatingLogo.customFiles = scanImageFiles(customDir)
    FloatingLogo.findDevLogo()
    -- Bersihkan flag gagal saat user menekan Rescan
    FloatingLogo.texFailed = {}
    if FloatingLogo.source ~= "dev" then
        local found = false
        for _, f in ipairs(FloatingLogo.customFiles) do
            if f == FloatingLogo.source then found = true; break end
        end
        if not found then
            FloatingLogo.source = "dev"
        end
    end
end

function FloatingLogo.getDesiredPath()
    if FloatingLogo.source ~= "dev" and FloatingLogo.source ~= "" then
        local cp = customDir .. FloatingLogo.source
        if fileExistsBinary(cp) then
            return cp, "Custom: " .. FloatingLogo.source
        end
    end
    if FloatingLogo.devLogoPath and fileExistsBinary(FloatingLogo.devLogoPath) then
        local fname = FloatingLogo.devLogoPath:match("([^/\\]+)$") or "dev_logo"
        return FloatingLogo.devLogoPath, "Dev: " .. fname
    end
    local found = FloatingLogo.findDevLogo()
    if found then
        local fname = found:match("([^/\\]+)$") or "dev_logo"
        return found, "Dev: " .. fname
    end
    return nil, "Fallback Monogram (NH)"
end

function FloatingLogo.resolveTexture()
    local path, label = FloatingLogo.getDesiredPath()
    if not path then
        FloatingLogo.activeTex = nil
        FloatingLogo.activeTexPath = ""
        FloatingLogo.activeTexStatus = label
        return nil
    end
    if FloatingLogo.activeTexPath == path and FloatingLogo.activeTex ~= nil then
        FloatingLogo.activeTexStatus = label
        return FloatingLogo.activeTex
    end
    if FloatingLogo.texCache[path] then
        FloatingLogo.activeTex = FloatingLogo.texCache[path]
        FloatingLogo.activeTexPath = path
        FloatingLogo.activeTexStatus = label
        return FloatingLogo.activeTex
    end
    if FloatingLogo.texFailed[path] then
        FloatingLogo.activeTex = nil
        FloatingLogo.activeTexPath = ""
        FloatingLogo.activeTexStatus = "Gagal load: " .. shortText(label, 26)
        return nil
    end
    if type(imgui.CreateTextureFromFile) ~= "function" then
        FloatingLogo.texFailed[path] = true
        FloatingLogo.activeTex = nil
        FloatingLogo.activeTexStatus = "CreateTextureFromFile N/A"
        return nil
    end
    local ok, tex = pcall(imgui.CreateTextureFromFile, path)
    if ok and tex ~= nil then
        FloatingLogo.texCache[path] = tex
        FloatingLogo.activeTex = tex
        FloatingLogo.activeTexPath = path
        FloatingLogo.activeTexStatus = label
        return tex
    else
        FloatingLogo.texFailed[path] = true
        FloatingLogo.activeTex = nil
        FloatingLogo.activeTexPath = ""
        FloatingLogo.activeTexStatus = "Fallback (gagal decode)"
        return nil
    end
end

function FloatingLogo.releaseTextures()
    if type(imgui.ReleaseTexture) == "function" then
        for _, tex in pairs(FloatingLogo.texCache) do
            pcall(imgui.ReleaseTexture, tex)
        end
    end
    FloatingLogo.texCache = {}
    FloatingLogo.activeTex = nil
    FloatingLogo.activeTexPath = ""
end

function FloatingLogo.resetPosition()
    FloatingLogo.x = math.floor(24 * AL_DPI_SCALE)
    FloatingLogo.y = math.floor(140 * AL_DPI_SCALE)
    winState.forcePosOnce = false
end

local function isAnyModuleActive()
    if Fish and Fish.enabled then return true end
    if Sweep and Sweep.enabled then return true end
    if Pilot and Pilot.enabled then return true end
    if Mech and Mech.enabled then return true end
    if Setting and Setting.isAfkEnabled and Setting.isAfkEnabled() then return true end
    return false
end

local function setHubOpen(val)
    show[0] = (val == true)
    if not show[0] then
        winState.resizing = false
        FloatingLogo.pressed = false
        FloatingLogo.moved = false
        FloatingLogo.validAnchor = false
        FloatingLogo.ignoreTapUntil = os.clock() + 0.15
    end
end

local function toggleHub()
    setHubOpen(not show[0])
end

-- ============================================================
-- KONFIGURASI TERPUSAT
-- ============================================================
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
-- AUTO-UPDATER LANGSUNG DARI PANEL (GITHUB - PC & ANDROID)
-- ============================================================
local Updater = {
    REPO_RAW_BASE = (loaderEnv.repoRawBase and loaderEnv.repoRawBase ~= "")
        and loaderEnv.repoRawBase
        or "https://raw.githubusercontent.com/AzrielArtz/NekoHub/main/",
    FILES = {
        "nekohub/hub.lua",
        "nekohub/setting.lua",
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
    -- Aset opsional (tidak menggagalkan update jika belum di-upload di GitHub)
    OPTIONAL_ASSETS = {
        "nekohub/resource/logo.png",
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
        local okGet, resp = pcall(requests.get, { url = bustUrl, timeout = 15 })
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
    if IS_WINDOWS then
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
        local okVer, errVer = downloadBlockingInThread(Updater.REPO_RAW_BASE .. "version.txt", tmpVer, 15)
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
                table.insert(queue, { rel = rel, isAsset = false, optional = false })
            end
        end

        local missingAssets = 0
        for _, rel in ipairs(Updater.ASSETS) do
            if not fileExistsBinary(resolveWorkFilePath(rel)) then
                table.insert(queue, { rel = rel, isAsset = true, optional = false })
                missingAssets = missingAssets + 1
            end
        end

        for _, rel in ipairs(Updater.OPTIONAL_ASSETS) do
            if not fileExistsBinary(resolveWorkFilePath(rel)) then
                table.insert(queue, { rel = rel, isAsset = true, optional = true })
            end
        end

        if #queue == 0 then
            Updater.busy = false
            Updater.ok = true
            Updater.statusText = "Sudah terbaru & aset lengkap!"
            return
        end

        ensureDir(resolveWorkFilePath("nekohub/resource"))
        if missingAssets > 0 then
            ensureDir(resolveWorkFilePath("nekohub/resource/wheels"))
            ensureDir(resolveWorkFilePath("nekohub/resource/paintjobs"))
        end

        wait(300)

        local total = #queue
        local downloadedCount = 0
        for idx, item in ipairs(queue) do
            local rel = item.rel
            Updater.statusText = string.format("Download (%d/%d): %s", idx, total, rel)
            local dest = resolveWorkFilePath(rel)
            local tmpDest = dest .. ".tmp"

            local okF, errF = downloadBlockingInThread(Updater.REPO_RAW_BASE .. rel, tmpDest, 15)
            if not okF then
                pcall(os.remove, tmpDest)
                if item.optional then
                    -- Lewati aset opsional jika tidak tersedia di repo
                    wait(80)
                else
                    Updater.busy = false
                    Updater.ok = false
                    Updater.statusText = "Gagal download " .. rel
                    sampAddChatMessage("[NekoHub] Gagal update " .. rel .. ": " .. tostring(errF), 0xAAAAAA)
                    return
                end
            else
                local okRep, errRep = safeReplaceFile(tmpDest, dest)
                if not okRep then
                    pcall(os.remove, tmpDest)
                    if not item.optional then
                        Updater.busy = false
                        Updater.ok = false
                        Updater.statusText = "Gagal replace " .. rel
                        sampAddChatMessage("[NekoHub] Gagal timpa " .. rel .. ": " .. tostring(errRep), 0xAAAAAA)
                        return
                    end
                else
                    downloadedCount = downloadedCount + 1
                end
                wait(item.isAsset and 100 or 300)
            end
        end

        Updater.busy = false
        Updater.ok = true
        if needCodeUpdate then
            Updater.localVer = remote
        end
        if downloadedCount == 0 and not needCodeUpdate then
            Updater.statusText = "Sudah terbaru!"
            return
        end

        Updater.statusText = "Update selesai! Reloading..."
        sampAddChatMessage("[NekoHub] Update berhasil (" .. tostring(downloadedCount) .. " file)! Reloading...", 0xE8E8EC)
        pcall(Config.flush)
        wait(750)
        if thisScript then
            thisScript():reload()
        end
    end)
end

-- ============================================================
-- KONTEKS BERSAMA UNTUK SEMUA MODUL
-- ============================================================
local ctx = {
    imgui = imgui,
    ffi = ffi,
    dpi = AL_DPI_SCALE,
    isWindows = IS_WINDOWS,
    modDir = modDir,
    resourceDir = resourceDir,
    customDir = customDir,

    -- Helpers teks & parsing
    stripColors = stripColors,
    stripGtaTags = stripGtaTags,
    trim = trim,
    clamp = clamp,
    shortText = shortText,
    parseBoolStr = parseBoolStr,
    parseIntClamped = parseIntClamped,
    normalizeServerCmd = normalizeServerCmd,
    resolveWorkFilePath = resolveWorkFilePath,
    normalizePathSlash = normalizePathSlash,
    ensureDir = ensureDir,
    ensureParentDir = ensureParentDir,
    fileExistsBinary = fileExistsBinary,
    formatVer = formatVer,
    VERSIONS = VERSIONS,
    HUB_VERSION = HUB_VERSION,

    -- Helpers UI & Layout
    itemEditFinished = itemEditFinished,
    drawSelectButton = drawSelectButton,
    beginAutoCard = beginAutoCard,
    endAutoCard = endAutoCard,
    Theme = Theme,
    FloatingLogo = FloatingLogo,
    HotKey = HotKey,
    Updater = Updater,

    -- Kontrol Hub
    openHub = function() setHubOpen(true) end,
    closeHub = function() setHubOpen(false) end,
    toggleHub = toggleHub,
    isHubOpen = function() return show[0] end,
    setActivePage = function(p) activePage = tonumber(p) or 0 end,

    -- Shared konstanta & math
    FISH_START_CMD = FISH_START_CMD,
    FISH_LIST_CMD = FISH_LIST_CMD,
    Math = Math,
    Config = Config,
    modErrors = modErrors,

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

Fish    = loadModule("fish")
Sweep   = loadModule("sweep")
Pilot   = loadModule("pilot")
Mech    = loadModule("mech")
Setting = loadModule("setting")

-- ============================================================
-- IMPLEMENTASI CONFIG SERIALIZE / LOAD / SAVE / RESET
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
        "ui_theme = " .. tostring(Theme.activeKey),
        "ui_win_w = " .. tostring(math.floor(winState.w)),
        "ui_win_h = " .. tostring(math.floor(winState.h)),
        "ui_win_x = " .. tostring(math.floor(winState.x)),
        "ui_win_y = " .. tostring(math.floor(winState.y)),
        "float_x = " .. tostring(math.floor(FloatingLogo.x)),
        "float_y = " .. tostring(math.floor(FloatingLogo.y)),
        "float_size = " .. tostring(clamp(FloatingLogo.size[0], 36, 120)),
        "float_opacity = " .. tostring(clamp(FloatingLogo.opacity[0], 30, 100)),
        "float_round = " .. tostring(clamp(FloatingLogo.roundMode[0], 0, 1)),
        "float_ring = " .. (FloatingLogo.showRing[0] and "true" or "false"),
        "float_locked = " .. (FloatingLogo.locked[0] and "true" or "false"),
        "float_logo_source = " .. tostring(FloatingLogo.source or "dev"),
        "pc_hotkey_vk = " .. tostring(clamp(HotKey.vk, 0, 255)),
        "pc_hide_cursor_min = " .. (HotKey.hideCursorMin[0] and "true" or "false"),
    }
    for _, mod in ipairs({ Fish, Sweep, Pilot, Mech, Setting }) do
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

    if parsed.ui_theme and THEMES[parsed.ui_theme] then
        Theme.activeKey = parsed.ui_theme
    end
    if parsed.ui_win_w then
        winState.w = parseIntClamped(parsed.ui_win_w, math.floor(560 * AL_DPI_SCALE), 320, 2200)
        winState.forceSizeOnce = true
    end
    if parsed.ui_win_h then
        winState.h = parseIntClamped(parsed.ui_win_h, math.floor(370 * AL_DPI_SCALE), 220, 1400)
        winState.forceSizeOnce = true
    end
    if parsed.ui_win_x then
        winState.x = parseIntClamped(parsed.ui_win_x, -1, -1, 3000)
        if winState.x >= 0 then winState.forcePosOnce = true end
    end
    if parsed.ui_win_y then
        winState.y = parseIntClamped(parsed.ui_win_y, -1, -1, 2000)
        if winState.y >= 0 then winState.forcePosOnce = true end
    end
    if parsed.float_x then
        FloatingLogo.x = parseIntClamped(parsed.float_x, math.floor(24 * AL_DPI_SCALE), 0, 4000)
    end
    if parsed.float_y then
        FloatingLogo.y = parseIntClamped(parsed.float_y, math.floor(140 * AL_DPI_SCALE), 0, 4000)
    end
    if parsed.float_size then
        FloatingLogo.size[0] = parseIntClamped(parsed.float_size, math.floor(clamp(54 * AL_DPI_SCALE, 40, 96)), 36, 120)
    end
    if parsed.float_opacity then
        FloatingLogo.opacity[0] = parseIntClamped(parsed.float_opacity, 95, 30, 100)
    end
    if parsed.float_round then
        FloatingLogo.roundMode[0] = parseIntClamped(parsed.float_round, 0, 0, 1)
    end
    if parsed.float_ring ~= nil then
        FloatingLogo.showRing[0] = parseBoolStr(parsed.float_ring, true)
    end
    if parsed.float_locked ~= nil then
        FloatingLogo.locked[0] = parseBoolStr(parsed.float_locked, false)
    end
    if parsed.float_logo_source and parsed.float_logo_source ~= "" then
        FloatingLogo.source = parsed.float_logo_source
    end
    if parsed.pc_hotkey_vk then
        HotKey.vk = parseIntClamped(parsed.pc_hotkey_vk, 120, 0, 255)
    end
    if parsed.pc_hide_cursor_min ~= nil then
        HotKey.hideCursorMin[0] = parseBoolStr(parsed.pc_hide_cursor_min, true)
    end

    for _, mod in ipairs({ Fish, Sweep, Pilot, Mech, Setting }) do
        if mod and mod.loadConfig then pcall(mod.loadConfig, parsed) end
    end
    Config.lastSavedBody = Config.serialize()
    Config.saveOk = true
    Config.statusText = "Dimuat dari config"
end

function Config.resetDefaults()
    Theme.activeKey = "obsidian"
    winState.w = math.floor(560 * AL_DPI_SCALE)
    winState.h = math.floor(370 * AL_DPI_SCALE)
    winState.x = -1
    winState.y = -1
    winState.forceSizeOnce = true
    winState.forcePosOnce = false

    FloatingLogo.x = math.floor(24 * AL_DPI_SCALE)
    FloatingLogo.y = math.floor(140 * AL_DPI_SCALE)
    FloatingLogo.size[0] = math.floor(clamp(54 * AL_DPI_SCALE, 40, 96))
    FloatingLogo.opacity[0] = 95
    FloatingLogo.roundMode[0] = 0
    FloatingLogo.showRing[0] = true
    FloatingLogo.locked[0] = false
    FloatingLogo.source = "dev"

    HotKey.vk = 120
    HotKey.hideCursorMin[0] = true
    HotKey.recording = false

    autoCardHeights = {}

    for _, mod in ipairs({ Fish, Sweep, Pilot, Mech, Setting }) do
        if mod and mod.resetConfig then pcall(mod.resetConfig) end
    end
    Config.resetConfirmUntil = 0
    if Config.saveNow(true) then Config.statusText = "Direset ke default" end
end

-- ============================================================
-- DASHBOARD HOME (ELEGANT MONOCHROME + AUTOCARD)
-- ============================================================
local function drawHomeTab()
    local t = Theme.get()
    imgui.TextColored(t.text, "OVERVIEW MODUL")
    imgui.TextDisabled("Pilih navigasi kiri atau aktifkan cepat di bawah.")
    imgui.Spacing()

    local function drawCard(name, title, mod, pageIdx, line1, line2, idPrefix)
        local visible = beginAutoCard("##card_" .. idPrefix, 78, 2)
        if visible then
            imgui.TextColored(t.text, title)
            imgui.SameLine()
            if mod then
                imgui.TextColored(mod.enabled and t.accent or t.textDim, mod.enabled and "[ON]" or "[OFF]")
                imgui.TextDisabled(line1)
                if line2 and line2 ~= "" then
                    imgui.TextDisabled(line2)
                end
                imgui.Spacing()
                local sp = imgui.GetStyle().ItemSpacing.x
                local bw = math.max(60, (imgui.GetContentRegionAvail().x - sp) / 2)
                if drawSelectButton(mod.enabled and ("MATIKAN##t_" .. idPrefix) or ("NYALAKAN##t_" .. idPrefix), mod.enabled, bw, 32) then
                    mod.toggle()
                end
                imgui.SameLine()
                if imgui.Button("BUKA##o_" .. idPrefix, imgui.ImVec2(bw, 32 * AL_DPI_SCALE)) then
                    activePage = pageIdx
                end
            else
                imgui.TextColored(t.errText, "[ERR]")
                imgui.TextWrapped(shortText(modErrors[name] or "Modul tidak ditemukan", 72))
            end
        end
        endAutoCard()
        imgui.Spacing()
    end

    drawCard("fish", "AUTO FISH " .. formatVer(VERSIONS.fish), Fish, 1,
        Fish and ("Huruf: " .. (Fish.currentLetter or "-") .. " | Sent: " .. tostring(Fish.sentCount) .. " | Sync: " .. (Fish.lastSyncBytes and "OK" or "NO")) or "-",
        Fish and ("Release: " .. (Fish.autoRelease[0] and ("ON (< " .. tostring(Fish.minWeight[0]) .. "kg)") or "OFF") .. " | " .. tostring(Fish.releaseStatus)) or "-",
        "f")

    drawCard("sweep", "AUTO SWEEPER " .. formatVer(VERSIONS.sweep), Sweep, 2,
        Sweep and ("Status: " .. tostring(Sweep.statusText)) or "-",
        Sweep and string.format("CP: %d | Jarak: %.1f m | %d km/h", Sweep.cpCompleted, Sweep.currentDist, Sweep.currentSpeedKmh) or "-",
        "s")

    drawCard("pilot", "AUTO PILOT DRIVE " .. formatVer(VERSIONS.pilot), Pilot, 3,
        Pilot and ("Status: " .. tostring(Pilot.statusText) .. " | Depan: " .. tostring(Pilot.obstacleState)) or "-",
        Pilot and string.format("Target: %s | Jarak: %.1f m | %d km/h", tostring(Pilot.lastTargetSource), Pilot.currentDist, Pilot.currentSpeedKmh) or "-",
        "p")

    drawCard("mech", "MECHANIC HELPER " .. formatVer(VERSIONS.mech), Mech, 4,
        Mech and ("Status: " .. tostring(Mech.statusText) .. " | Calc: " .. shortText(Mech.lastCalcResult, 22)) or "-",
        Mech and string.format("Log: %d Comp | %d Mat", Mech.totalLoggedComp, Mech.totalLoggedMat) or "-",
        "m")

    -- Card ringkas untuk modul Setting (Anti-AFK, Tema, Logo, Update)
    do
        local visible = beginAutoCard("##card_setting_home", 68, 2)
        if visible then
            local afkOn = Setting and Setting.isAfkEnabled and Setting.isAfkEnabled() or false
            imgui.TextColored(t.text, "SETTING & ANTI-AFK")
            imgui.SameLine()
            if Setting then
                imgui.TextColored(afkOn and t.accent or t.textDim, afkOn and "[AFK:ON]" or "[AFK:OFF]")
                local afkTxt = Setting.getAfkSummary and Setting.getAfkSummary() or "Tema, Logo, Hotkey, Update"
                imgui.TextDisabled(afkTxt)
                imgui.Spacing()
                local sp = imgui.GetStyle().ItemSpacing.x
                local bw = math.max(60, (imgui.GetContentRegionAvail().x - sp) / 2)
                if drawSelectButton(afkOn and "MATIKAN AFK##home_afk" or "NYALAKAN AFK##home_afk", afkOn, bw, 32) then
                    if Setting.toggleAfk then Setting.toggleAfk() end
                end
                imgui.SameLine()
                if imgui.Button("BUKA SET##home_set", imgui.ImVec2(bw, 32 * AL_DPI_SCALE)) then
                    activePage = 5
                end
            else
                imgui.TextColored(t.errText, "[ERR]")
                imgui.TextWrapped(shortText(modErrors.setting or "setting.lua belum ada", 72))
            end
        end
        endAutoCard()
        imgui.Spacing()
    end

    if imgui.Button("MATIKAN SEMUA SCRIPT##hub_stopall", imgui.ImVec2(-1, 34 * AL_DPI_SCALE)) then
        if Fish then Fish.turnOff() end
        if Sweep then Sweep.turnOff() end
        if Pilot then Pilot.turnOff("Dihentikan (Matikan Semua)") end
        if Mech then Mech.turnOff() end
        if Setting and Setting.turnOff then Setting.turnOff() end
    end
end

-- Fallback sederhana jika nekohub/setting.lua belum terpasang
local function drawSettingFallback()
    local t = Theme.get()
    imgui.TextColored(t.errText, "Modul nekohub/setting.lua gagal dimuat.")
    imgui.TextWrapped(tostring(modErrors.setting or "File tidak ditemukan."))
    imgui.Spacing()
    if imgui.Button("CEK & UPDATE GITHUB##hub_upd_fb", imgui.ImVec2(-1, 34 * AL_DPI_SCALE)) then
        Updater.checkAndUpdate()
    end
    imgui.TextDisabled("Status: " .. tostring(Updater.statusText))
end

-- ============================================================
-- HELPER DRAW BADGE LOGO DEV (SATU LOGIC UNTUK FLOAT & HEADER)
-- ============================================================
local function colU32(vec4)
    if type(imgui.ColorConvertFloat4ToU32) == "function" then
        return colU32(vec4)
    end
    local r = clamp(math.floor((vec4.x or 0) * 255 + 0.5), 0, 255)
    local g = clamp(math.floor((vec4.y or 0) * 255 + 0.5), 0, 255)
    local b = clamp(math.floor((vec4.z or 0) * 255 + 0.5), 0, 255)
    local a = clamp(math.floor((vec4.w or 1) * 255 + 0.5), 0, 255)
    return a * 16777216 + b * 65536 + g * 256 + r
end

local function drawDevLogoArtwork(dl, pMinX, pMinY, sz, alphaMul, showRing, roundMode, anyActive)
    local t = Theme.get()
    local tex = FloatingLogo.resolveTexture()
    local alpha = clamp(alphaMul or 1.0, 0.2, 1.0)
    local pMin = imgui.ImVec2(pMinX, pMinY)
    local pMax = imgui.ImVec2(pMinX + sz, pMinY + sz)
    local cx = pMinX + sz * 0.5
    local cy = pMinY + sz * 0.5
    local rounding = (roundMode == 0) and (sz * 0.5) or (sz * 0.24)

    local tintCol = colU32(v4(1.0, 1.0, 1.0, alpha))

    if tex then
        -- Gambar logo dev / custom TANPA border & background kaku
        local okImg = pcall(function()
            if type(dl.AddImageRounded) == "function" then
                dl:AddImageRounded(tex, pMin, pMax, imgui.ImVec2(0, 0), imgui.ImVec2(1, 1), tintCol, rounding)
            else
                dl:AddImage(tex, pMin, pMax, imgui.ImVec2(0, 0), imgui.ImVec2(1, 1), tintCol)
            end
        end)
        if not okImg then
            FloatingLogo.activeTex = nil
            tex = nil
        end
    end

    if not tex then
        -- Fallback monogram monokrom elegan ("NH")
        local bgCol = colU32(v4(0.06, 0.06, 0.07, 0.92 * alpha))
        if roundMode == 0 then
            dl:AddCircleFilled(imgui.ImVec2(cx, cy), sz * 0.48, bgCol, 32)
        else
            dl:AddRectFilled(pMin, pMax, bgCol, rounding)
        end
        local txt = "NH"
        local ts = imgui.CalcTextSize(txt)
        local txtCol = colU32(v4(0.95, 0.95, 0.97, alpha))
        dl:AddText(imgui.ImVec2(cx - ts.x * 0.5, cy - ts.y * 0.5), txtCol, txt)
    end

    if showRing then
        local ringAlpha = anyActive and (0.92 * alpha) or (0.38 * alpha)
        local ringCol = colU32(v4(t.accent.x, t.accent.y, t.accent.z, ringAlpha))
        local thick = anyActive and math.max(1.5, 2.0 * AL_DPI_SCALE) or 1.0
        if roundMode == 0 then
            dl:AddCircle(imgui.ImVec2(cx, cy), sz * 0.49, ringCol, 32, thick)
        else
            dl:AddRect(pMin, pMax, ringCol, rounding, 0, thick)
        end
    end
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
    if Setting and Setting.checkAfkText and data and data.text then
        pcall(Setting.checkAfkText, data.text)
    end
    if not Fish or not data or not data.text then return end
    pcall(function()
        if id == 2117 then Fish.detectLetter(data.text) else Fish.checkAltTd(id, data.text) end
    end)
end

function sampev.onTextDrawSetString(id, text)
    if Setting and Setting.checkAfkText and text then
        pcall(Setting.checkAfkText, text)
    end
    if not Fish then return end
    pcall(function()
        if id == 2117 then Fish.detectLetter(text) else Fish.checkAltTd(id, text) end
    end)
end

function sampev.onDisplayGameText(style, time, text)
    if Setting and Setting.checkAfkText and text then
        pcall(Setting.checkAfkText, text)
    end
end

function sampev.onTextDrawHide(id)
    if Fish and id == 2117 then pcall(Fish.resetInput) end
end

function sampev.onServerMessage(color, text)
    if Setting and text then
        if Setting.onServerMessage then pcall(Setting.onServerMessage, text) end
        if Setting.checkAfkText then pcall(Setting.checkAfkText, text) end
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
-- MINIMIZED STATE: FLOATING LOGO DEV (ANTI-SNAP, NO BOX)
-- ============================================================
local floatSub = imgui.OnFrame(
    function() return not show[0] end,
    function(self)
        -- Di PC, biarkan kamera bebas bergerak saat panel minimized
        pcall(function() self.HideCursor = HotKey.hideCursorMin[0] end)

        local io = imgui.GetIO()
        local dispW = io.DisplaySize and io.DisplaySize.x or 0
        local dispH = io.DisplaySize and io.DisplaySize.y or 0
        local sz = clamp(FloatingLogo.size[0], 36, 120)
        local margin = 4 * AL_DPI_SCALE

        -- Hanya clamp ke layar saat resolusi sudah valid (hindari reset ke 0,0 waktu loading)
        local hasValidDisplay = (dispW >= 200 and dispH >= 150)
        local maxX = hasValidDisplay and math.max(margin, dispW - sz - margin) or 4000
        local maxY = hasValidDisplay and math.max(margin, dispH - sz - margin) or 4000
        if hasValidDisplay then
            FloatingLogo.x = clamp(FloatingLogo.x, margin, maxX)
            FloatingLogo.y = clamp(FloatingLogo.y, margin, maxY)
        end

        -- Single source of truth: NoMove + Cond.Always -> ZERO snap-back / ZERO drift!
        imgui.SetNextWindowPos(imgui.ImVec2(FloatingLogo.x, FloatingLogo.y), imgui.Cond.Always)
        imgui.SetNextWindowSize(imgui.ImVec2(sz, sz), imgui.Cond.Always)

        local flags = imgui.WindowFlags.NoTitleBar
            + imgui.WindowFlags.NoResize
            + imgui.WindowFlags.NoMove
            + imgui.WindowFlags.NoScrollbar
            + imgui.WindowFlags.NoScrollWithMouse
            + imgui.WindowFlags.NoSavedSettings
            + imgui.WindowFlags.NoBackground
            + imgui.WindowFlags.NoFocusOnAppearing

        local nv = 0
        nv = nv + pushVarVec2Safe(imgui.StyleVar.WindowPadding, 0, 0)
        nv = nv + pushVarFloatSafe(imgui.StyleVar.WindowBorderSize, 0)
        nv = nv + pushVarFloatSafe(imgui.StyleVar.WindowRounding, 0)

        local okBegin = imgui.Begin("##nekohub_float_dev_logo", nil, flags)
        if okBegin then
            local wp = imgui.GetWindowPos()
            local dl = imgui.GetWindowDrawList()
            local alphaMul = clamp(FloatingLogo.opacity[0] / 100, 0.30, 1.0)
            local anyActive = isAnyModuleActive()

            -- Hitbox native transparan penuh sebesar logo
            imgui.InvisibleButton("##nh_float_hit", imgui.ImVec2(sz, sz))
            local isActive = imgui.IsItemActive()

            local mx = io.MousePos and io.MousePos.x or -99999
            local my = io.MousePos and io.MousePos.y or -99999
            local validPtr = (type(mx) == "number" and type(my) == "number" and mx > -1000 and my > -1000 and mx < (dispW > 0 and dispW + 400 or 8000) and my < (dispH > 0 and dispH + 400 or 8000))
            local now = os.clock()

            if isActive then
                if not FloatingLogo.pressed then
                    FloatingLogo.pressed = true
                    FloatingLogo.moved = false
                    FloatingLogo.validAnchor = false
                    FloatingLogo.pressStartTime = now
                end

                -- Validasi anchor pertama: abaikan koordinat palsu (-FLT_MAX / 0,0) di frame 1 touch Android
                if not FloatingLogo.validAnchor and validPtr then
                    local nearPad = 24 * AL_DPI_SCALE
                    local nearLogo = (mx >= FloatingLogo.x - nearPad and mx <= FloatingLogo.x + sz + nearPad
                        and my >= FloatingLogo.y - nearPad and my <= FloatingLogo.y + sz + nearPad)
                    if nearLogo then
                        FloatingLogo.validAnchor = true
                        FloatingLogo.startMx = mx
                        FloatingLogo.startMy = my
                        FloatingLogo.offsetX = mx - FloatingLogo.x
                        FloatingLogo.offsetY = my - FloatingLogo.y
                    end
                elseif FloatingLogo.validAnchor and validPtr and not FloatingLogo.locked[0] then
                    local dx = mx - FloatingLogo.startMx
                    local dy = my - FloatingLogo.startMy
                    local deadzone = 10 * AL_DPI_SCALE
                    if (not FloatingLogo.moved) and ((dx * dx + dy * dy) >= (deadzone * deadzone)) then
                        FloatingLogo.moved = true
                    end
                    if FloatingLogo.moved then
                        FloatingLogo.x = clamp(mx - FloatingLogo.offsetX, margin, maxX)
                        FloatingLogo.y = clamp(my - FloatingLogo.offsetY, margin, maxY)
                    end
                end
            elseif FloatingLogo.pressed then
                -- Frame release: tangkap didDrag SEBELUM reset agar panel tidak auto-open setelah drag
                local didDrag = FloatingLogo.moved
                local hadAnchor = FloatingLogo.validAnchor
                local heldSec = now - (FloatingLogo.pressStartTime or now)

                FloatingLogo.pressed = false
                FloatingLogo.moved = false
                FloatingLogo.validAnchor = false

                if didDrag then
                    FloatingLogo.ignoreTapUntil = now + 0.25
                    Config.markDirty()
                elseif hadAnchor and heldSec <= 0.75 and now >= FloatingLogo.ignoreTapUntil then
                    local relPad = 14 * AL_DPI_SCALE
                    local insideRelease = (not validPtr) or (
                        mx >= FloatingLogo.x - relPad and mx <= FloatingLogo.x + sz + relPad
                        and my >= FloatingLogo.y - relPad and my <= FloatingLogo.y + sz + relPad
                    )
                    if insideRelease then
                        setHubOpen(true)
                    end
                end
            end

            -- Gambar visual logo di koordinat window aktual (tampak saat drag!)
            local scaleBoost = (FloatingLogo.pressed and not FloatingLogo.moved) and 0.94 or 1.0
            local drawSz = sz * scaleBoost
            local off = (sz - drawSz) * 0.5
            drawDevLogoArtwork(
                dl,
                wp.x + off,
                wp.y + off,
                drawSz,
                FloatingLogo.moved and math.min(1.0, alphaMul + 0.05) or alphaMul,
                FloatingLogo.showRing[0],
                FloatingLogo.roundMode[0],
                anyActive
            )
        end
        imgui.End()
        if nv > 0 then imgui.PopStyleVar(nv) end
    end
)

-- ============================================================
-- MAXIMIZED STATE: ELEGANT MONOCHROME PANEL (LEFT-NAV + RIGHT-PANE)
-- ============================================================
local mainSub = imgui.OnFrame(
    function() return show[0] end,
    function(self)
        pcall(function() self.HideCursor = false end)

        local io = imgui.GetIO()
        local dispW = io.DisplaySize and io.DisplaySize.x or 1280
        local dispH = io.DisplaySize and io.DisplaySize.y or 720
        local hasValidDisplay = (dispW >= 200 and dispH >= 150)

        local minW = hasValidDisplay and math.min(340 * AL_DPI_SCALE, dispW * 0.92) or (340 * AL_DPI_SCALE)
        local minH = hasValidDisplay and math.min(230 * AL_DPI_SCALE, dispH * 0.85) or (230 * AL_DPI_SCALE)
        local maxW = hasValidDisplay and (dispW * 0.98) or 1600
        local maxH = hasValidDisplay and (dispH * 0.96) or 960

        -- Terapkan ukuran/posisi tersimpan hanya 1 frame (atau saat resize touch aktif)
        if not winState.initialized then
            winState.initialized = true
            winState.w = clamp(winState.w, minW, maxW)
            winState.h = clamp(winState.h, minH, maxH)
            winState.forceSizeOnce = true
            if winState.x >= 0 and winState.y >= 0 and hasValidDisplay then
                winState.x = clamp(winState.x, 0, math.max(0, dispW - winState.w))
                winState.y = clamp(winState.y, 0, math.max(0, dispH - winState.h))
                winState.forcePosOnce = true
            end
        end

        if winState.resizing or winState.forceSizeOnce then
            imgui.SetNextWindowSize(imgui.ImVec2(clamp(winState.w, minW, maxW), clamp(winState.h, minH, maxH)), imgui.Cond.Always)
            winState.forceSizeOnce = false
        else
            imgui.SetNextWindowSize(imgui.ImVec2(clamp(winState.w, minW, maxW), clamp(winState.h, minH, maxH)), imgui.Cond.FirstUseEver)
        end

        if winState.forcePosOnce and winState.x >= 0 and winState.y >= 0 then
            imgui.SetNextWindowPos(imgui.ImVec2(winState.x, winState.y), imgui.Cond.Always)
            winState.forcePosOnce = false
        elseif hasValidDisplay then
            local defX = math.max(10, (dispW - winState.w) * 0.5)
            local defY = math.max(10, (dispH - winState.h) * 0.5)
            imgui.SetNextWindowPos(imgui.ImVec2(defX, defY), imgui.Cond.FirstUseEver)
        end

        imgui.SetNextWindowSizeConstraints(imgui.ImVec2(minW, minH), imgui.ImVec2(maxW, maxH))

        local nc, nv = Theme.pushMainStyle()
        local t = Theme.get()

        local flags = imgui.WindowFlags.NoTitleBar
            + imgui.WindowFlags.NoCollapse
            + imgui.WindowFlags.NoScrollbar
            + imgui.WindowFlags.NoScrollWithMouse
            + imgui.WindowFlags.NoSavedSettings

        local okBegin = imgui.Begin("##nekohub_main_mono", nil, flags)
        if okBegin then
            -- Sinkronkan posisi & ukuran dari drag/resize native PC/Android
            local curSize = imgui.GetWindowSize()
            local curPos  = imgui.GetWindowPos()
            if (not winState.resizing) and curSize and curSize.x >= 200 and curSize.y >= 150 then
                if math.abs(winState.w - curSize.x) >= 2 or math.abs(winState.h - curSize.y) >= 2 then
                    winState.w = curSize.x
                    winState.h = curSize.y
                    Config.markDirty()
                end
            end
            if curPos and hasValidDisplay and curPos.x > -200 and curPos.y > -200 and curPos.x < dispW and curPos.y < dispH then
                if math.abs(winState.x - curPos.x) >= 2 or math.abs(winState.y - curPos.y) >= 2 then
                    winState.x = math.max(0, curPos.x)
                    winState.y = math.max(0, curPos.y)
                    Config.markDirty()
                end
            end

            -- ================= HEADER BAR ELEGANT MONOCHROME =================
            local availX = imgui.GetContentRegionAvail().x
            local headerBtnSz = 28 * AL_DPI_SCALE
            local hdrLogoSz = 22 * AL_DPI_SCALE
            local hdrStartPos = imgui.GetCursorScreenPos()
            local dl = imgui.GetWindowDrawList()

            drawDevLogoArtwork(dl, hdrStartPos.x, hdrStartPos.y + (headerBtnSz - hdrLogoSz) * 0.5, hdrLogoSz, 1.0, false, FloatingLogo.roundMode[0], isAnyModuleActive())
            imgui.Dummy(imgui.ImVec2(hdrLogoSz, headerBtnSz))
            imgui.SameLine()

            imgui.BeginGroup()
            imgui.TextColored(t.text, "NEKOHUB")
            imgui.SameLine()
            imgui.TextDisabled(formatVer(HUB_VERSION))

            local fOn = Fish and Fish.enabled or false
            local sOn = Sweep and Sweep.enabled or false
            local pOn = Pilot and Pilot.enabled or false
            local mOn = Mech and Mech.enabled or false
            local aOn = Setting and Setting.isAfkEnabled and Setting.isAfkEnabled() or false

            -- Status bar ringkas murni ASCII (zero '?')
            imgui.TextColored(fOn and t.accent or t.textDim, fOn and "F:ON" or "F:OFF")
            imgui.SameLine() imgui.TextDisabled("|") imgui.SameLine()
            imgui.TextColored(sOn and t.accent or t.textDim, sOn and "S:ON" or "S:OFF")
            imgui.SameLine() imgui.TextDisabled("|") imgui.SameLine()
            imgui.TextColored(pOn and t.accent or t.textDim, pOn and "P:ON" or "P:OFF")
            imgui.SameLine() imgui.TextDisabled("|") imgui.SameLine()
            imgui.TextColored(mOn and t.accent or t.textDim, mOn and "M:ON" or "M:OFF")
            imgui.SameLine() imgui.TextDisabled("|") imgui.SameLine()
            imgui.TextColored(aOn and t.accent or t.textDim, aOn and "AFK:ON" or "AFK:OFF")
            imgui.EndGroup()
            local hdrGroupMaxY = imgui.GetItemRectMax().y

            -- Tombol kanan atas: Minimize (-) ke Floating Logo Dev
            local rightX = hdrStartPos.x + availX - headerBtnSz
            imgui.SetCursorScreenPos(imgui.ImVec2(rightX, hdrStartPos.y))
            local btnNc = pushColSafe(imgui.Col.Button, t.btn) + pushColSafe(imgui.Col.ButtonHovered, t.btnHov)
            if imgui.Button("-##hub_min_btn", imgui.ImVec2(headerBtnSz, headerBtnSz)) then
                setHubOpen(false)
            end
            if btnNc > 0 then imgui.PopStyleColor(btnNc) end

            local nextHdrY = math.max(hdrStartPos.y + headerBtnSz, hdrGroupMaxY) + 3 * AL_DPI_SCALE
            imgui.SetCursorScreenPos(imgui.ImVec2(hdrStartPos.x, nextHdrY))
            imgui.Dummy(imgui.ImVec2(0, 0))
            imgui.Separator()

            -- ================= BODY: LEFT-NAV + RIGHT-PANE =================
            -- Hitung tinggi footer dari metrik ImGui aktual (ZERO ruang hitam kosong!)
            local st = imgui.GetStyle()
            local lineH = imgui.GetTextLineHeight()
            local footRowH = math.max(lineH, 22 * AL_DPI_SCALE)
            local footerH = st.ItemSpacing.y * 2 + 1 + footRowH + 2
            local bodyH = math.max(80 * AL_DPI_SCALE, imgui.GetContentRegionAvail().y - footerH)
            local navW = clamp(curSize.x * 0.21, 78 * AL_DPI_SCALE, 122 * AL_DPI_SCALE)

            -- Rail Navigasi Kiri
            local railNc = pushColSafe(imgui.Col.ChildBg, t.railBg)
            local navOk = imgui.BeginChild("##hub_left_nav", imgui.ImVec2(navW, bodyH), true)
            if navOk then
                local navH = 34
                if drawSelectButton("HOME##hubnav0",  activePage == 0, -1, navH) then activePage = 0 end
                if drawSelectButton("FISH##hubnav1",  activePage == 1, -1, navH) then activePage = 1 end
                if drawSelectButton("SWEEP##hubnav2", activePage == 2, -1, navH) then activePage = 2 end
                if drawSelectButton("PILOT##hubnav3", activePage == 3, -1, navH) then activePage = 3 end
                if drawSelectButton("MECH##hubnav4",  activePage == 4, -1, navH) then activePage = 4 end
                imgui.Separator()
                if drawSelectButton("SET##hubnav5",   activePage == 5, -1, navH) then activePage = 5 end
            end
            imgui.EndChild()
            if railNc > 0 then imgui.PopStyleColor(railNc) end

            imgui.SameLine()

            -- Panel Konten Kanan (dinamis & scrollable)
            local rightOk = imgui.BeginChild("##hub_right_pane", imgui.ImVec2(0, bodyH), true)
            if rightOk then
                local fn = nil
                local errMsg = nil
                if activePage == 0 then
                    fn = drawHomeTab
                elseif activePage == 1 then
                    if Fish and Fish.drawTab then fn = Fish.drawTab else errMsg = modErrors.fish or "fish.lua gagal dimuat" end
                elseif activePage == 2 then
                    if Sweep and Sweep.drawTab then fn = Sweep.drawTab else errMsg = modErrors.sweep or "sweep.lua gagal dimuat" end
                elseif activePage == 3 then
                    if Pilot and Pilot.drawTab then fn = Pilot.drawTab else errMsg = modErrors.pilot or "pilot.lua gagal dimuat" end
                elseif activePage == 4 then
                    if Mech and Mech.drawTab then fn = Mech.drawTab else errMsg = modErrors.mech or "mech.lua gagal dimuat" end
                else
                    if Setting and Setting.drawTab then fn = Setting.drawTab else fn = drawSettingFallback end
                end

                if fn then
                    local okTab, errTab = pcall(fn)
                    if not okTab then
                        -- Bersihkan sisa autoCardStack bila tab melempar error di tengah card
                        while #autoCardStack > 0 do
                            local leaked = table.remove(autoCardStack)
                            if leaked.visible then pcall(imgui.EndGroup) end
                            pcall(imgui.EndChild)
                        end
                        imgui.TextColored(t.errText, "Tab Error:")
                        imgui.TextWrapped(tostring(errTab))
                    end
                else
                    imgui.TextColored(t.errText, tostring(errMsg))
                end
            end
            imgui.EndChild()

            -- ================= FOOTER + TOUCH RESIZE GRIP =================
            imgui.Separator()
            local footPos = imgui.GetCursorScreenPos()
            local gripSz = footRowH
            local footAvail = imgui.GetContentRegionAvail().x
            local infoText = "AzrielSulvi | /hub"
            if HotKey.vk > 0 and type(wasKeyPressed) == "function" then
                infoText = "AzrielSulvi | /hub | " .. HotKey.getName(HotKey.vk)
            end
            imgui.SetCursorScreenPos(imgui.ImVec2(footPos.x, footPos.y + math.max(0, (footRowH - lineH) * 0.5)))
            imgui.TextDisabled(infoText)

            -- Touch-friendly corner resize handle (pas di dalam footer, tidak overflow)
            imgui.SetCursorScreenPos(imgui.ImVec2(footPos.x + math.max(0, footAvail - gripSz), footPos.y))
            imgui.InvisibleButton("##nh_touch_resize", imgui.ImVec2(gripSz, gripSz))
            local rActive = imgui.IsItemActive()
            local rHovered = imgui.IsItemHovered()
            local mx = io.MousePos and io.MousePos.x or -99999
            local my = io.MousePos and io.MousePos.y or -99999
            local rValidPtr = (type(mx) == "number" and type(my) == "number" and mx > -1000 and my > -1000)

            if rActive then
                if not winState.resizing then
                    winState.resizing = true
                    winState.resizeValidAnchor = false
                    winState.resizeStartW = curSize.x
                    winState.resizeStartH = curSize.y
                end
                if not winState.resizeValidAnchor and rValidPtr then
                    winState.resizeValidAnchor = true
                    winState.resizeStartMx = mx
                    winState.resizeStartMy = my
                elseif winState.resizeValidAnchor and rValidPtr then
                    winState.w = clamp(winState.resizeStartW + (mx - winState.resizeStartMx), minW, maxW)
                    winState.h = clamp(winState.resizeStartH + (my - winState.resizeStartMy), minH, maxH)
                end
            elseif winState.resizing then
                winState.resizing = false
                winState.resizeValidAnchor = false
                Config.markDirty()
            end

            -- Gambar garis diagonal grip monokrom tipis di sudut kanan bawah
            local gCol = colU32(rActive and t.gripAct or (rHovered and t.gripHov or t.grip))
            local gx2 = curPos.x + curSize.x - 4 * AL_DPI_SCALE
            local gy2 = curPos.y + curSize.y - 4 * AL_DPI_SCALE
            for i = 0, 2 do
                local off = (4 + i * 5) * AL_DPI_SCALE
                dl:AddLine(imgui.ImVec2(gx2 - off, gy2), imgui.ImVec2(gx2, gy2 - off), gCol, 1.3)
            end
        end
        imgui.End()

        if nv > 0 then imgui.PopStyleVar(nv) end
        if nc > 0 then imgui.PopStyleColor(nc) end
    end
)

-- ============================================================
-- STARTUP, HOTKEY PC, COMMANDS & MAIN LOOP
-- ============================================================
local function openHubPage(page)
    if show[0] and activePage == page then
        setHubOpen(false)
    else
        activePage = page
        setHubOpen(true)
    end
end

pcall(function()
    math.randomseed((os.time() % 1000000000) + math.floor((os.clock() % 1) * 100000))
    math.random(); math.random()
end)

FloatingLogo.rescanCustom()
pcall(Config.load)

if Fish and Fish.writeLog then
    Fish.writeLog("INFO", "=== NEKOHUB MODULAR " .. formatVer(HUB_VERSION) .. " LOADED ===")
end

local okEvt, errEvt = pcall(addEventHandler, "onSendPacket", function(id, bs)
    if id == 207 and Fish then
        local okCap, errCap = pcall(Fish.captureSyncPacket, bs)
        if not okCap and Fish.writeLogThrottled then
            Fish.writeLogThrottled("cap_err", 5, "ERROR", "captureSyncPacket: " .. tostring(errCap))
        end
    end
end)
if not okEvt and Fish and Fish.writeLog then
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

regCmd(HUB_MAIN_CMD,  toggleHub, true)
regCmd(HUB_ALT_CMD,   toggleHub, HUB_MAIN_CMD == nil)
regCmd(HUB_FISH_CMD,  function() openHubPage(1) end, true)
regCmd(HUB_SWEEP_CMD, function() openHubPage(2) end, true)
regCmd(HUB_PILOT_CMD, function() openHubPage(3) end, true)
regCmd(HUB_MECH_CMD,  function() openHubPage(4) end, true)
regCmd(HUB_SET_CMD,   function() openHubPage(5) end, true)

local cmdMsg = (#cmdListForMsg > 0) and table.concat(cmdListForMsg, " | ") or "/hub"
sampAddChatMessage("[NekoHub " .. formatVer(HUB_VERSION) .. "] Loaded! CMD: " .. cmdMsg, 0xEAEAEF)

pcall(addEventHandler, "onScriptTerminate", function(script)
    if (not thisScript) or script == thisScript() then
        if Sweep and Sweep.releaseDriveKeys then pcall(Sweep.releaseDriveKeys) end
        if Pilot and Pilot.releaseDriveKeys then pcall(Pilot.releaseDriveKeys) end
        if Mech and Mech.flush then pcall(Mech.flush) end
        pcall(FloatingLogo.releaseTextures)
        pcall(Config.flush)
    end
end)

local function tickPcHotkey(now)
    if type(wasKeyPressed) ~= "function" then return end

    if HotKey.recording then
        -- Tunggu sebentar agar klik tombol "Rekam" tidak langsung terbaca
        if (now - HotKey.recordStartedAt) < 0.25 then return end
        for vk = 0x08, 0xDE do
            local ok, pressed = pcall(wasKeyPressed, vk)
            if ok and pressed then
                if vk == 0x1B then
                    -- ESC batal rekam
                    HotKey.recording = false
                    return
                elseif vk == 0x08 then
                    -- Backspace hapus shortcut
                    HotKey.vk = 0
                    HotKey.recording = false
                    Config.markDirty()
                    return
                else
                    HotKey.vk = vk
                    HotKey.recording = false
                    HotKey.lastToggleAt = now
                    Config.markDirty()
                    return
                end
            end
        end
        return
    end

    if HotKey.vk <= 0 then return end
    if (now - HotKey.lastToggleAt) < 0.20 then return end
    if sampIsChatInputActive() or sampIsDialogActive() then return end

    local ok, pressed = pcall(wasKeyPressed, HotKey.vk)
    if ok and pressed then
        HotKey.lastToggleAt = now
        toggleHub()
    end
end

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
            if Fish.writeLogThrottled then
                Fish.writeLogThrottled("main_err", 2, "ERROR", "FISH_LOOP_ERR: " .. Fish.lastMainErr)
            end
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

    if Setting and Setting.tick then
        pcall(Setting.tick, now)
    end

    pcall(tickPcHotkey, now)
    pcall(Config.tick)
end
