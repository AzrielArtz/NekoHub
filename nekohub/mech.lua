-- nekohub/mech.lua
-- Modul 4: Mechanic Helper (Remake Native NekoHub - Universal PC & Android)
return function(ctx)
    local imgui = ctx.imgui
    local ffi = ctx.ffi
    local AL_DPI_SCALE = ctx.dpi or 1.0
    local stripColors, trim, clamp, shortText = ctx.stripColors, ctx.trim, ctx.clamp, ctx.shortText
    local parseBoolStr = ctx.parseBoolStr
    local itemEditFinished, drawSelectButton = ctx.itemEditFinished, ctx.drawSelectButton
    local Config = ctx.Config
    local modDir = ctx.modDir or "nekohub/"
    if modDir:sub(-1) ~= "/" and modDir:sub(-1) ~= "\\" then modDir = modDir .. "/" end

    local DATA_DIR = modDir .. "mech_data/"
    local AUTORP_DIR = DATA_DIR .. "autorp/"
    local AUTORP_INDEX = AUTORP_DIR .. "_index.txt"
    local LOG_FILE = DATA_DIR .. "mech_logs.txt"
    local RES_WHEELS_DIR = modDir .. "resource/wheels/"
    local RES_PJ_DIR = modDir .. "resource/paintjobs/"

    -- ============================================================
    -- HELPER FILE & DIREKTORI LINTAS PLATFORM (PC + ANDROID)
    -- ============================================================
    local function normDirNoSlash(p)
        return tostring(p or ""):gsub("\\", "/"):gsub("/+$", "")
    end

    local function ensureDir(path)
        local clean = normDirNoSlash(path)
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

    local function fileExists(path)
        local f = io.open(path, "rb")
        if f then f:close(); return true end
        return false
    end

    local function sanitizeFileName(name)
        local s = trim(tostring(name or "")):gsub('[%/%\\:%*%?%"%<%>%|]', "")
        s = s:gsub("[%r%n]", "")
        if s == "" then s = "rp_sequence" end
        return s
    end

    local function fmtNum(n)
        local v = tonumber(n) or 0
        if math.abs(v - math.floor(v + 0.5)) < 0.0001 then
            return tostring(math.floor(v + 0.5))
        end
        local s = string.format("%.2f", v)
        s = s:gsub("0+$", ""):gsub("%.$", "")
        return s
    end

    local function botNotify(msg, color)
        if sampAddChatMessage then
            pcall(sampAddChatMessage, tostring(msg), color or 0x4DA6FF)
        end
    end

    -- ============================================================
    -- DATA KENDARAAN, VELG, & PAINTJOB
    -- ============================================================
    local VEHICLE_NAMES = {
        [400] = "Landstalker", [401] = "Bravura", [402] = "Buffalo", [403] = "Linerunner", [404] = "Perennial",
        [405] = "Sentinel", [406] = "Dumper", [407] = "Firetruck", [408] = "Trashmaster", [409] = "Stretch",
        [410] = "Manana", [411] = "Infernus", [412] = "Voodoo", [413] = "Pony", [414] = "Mule",
        [415] = "Cheetah", [416] = "Ambulance", [417] = "Leviathan", [418] = "Moonbeam", [419] = "Esperanto",
        [420] = "Taxi", [421] = "Washington", [422] = "Bobcat", [423] = "Mr Whoopee", [424] = "BF Injection",
        [425] = "Hunter", [426] = "Premier", [427] = "Enforcer", [428] = "Securicar", [429] = "Banshee",
        [430] = "Predator", [431] = "Bus", [432] = "Rhino", [433] = "Barracks", [434] = "Hotknife",
        [435] = "Article Trailer", [436] = "Previon", [437] = "Coach", [438] = "Cabbie", [439] = "Stallion",
        [440] = "Rumpo", [441] = "RC Bandito", [442] = "Romero", [443] = "Packer", [444] = "Monster",
        [445] = "Admiral", [446] = "Squalo", [447] = "Seasparrow", [448] = "Pizzaboy", [449] = "Tram",
        [450] = "Article Trailer 2", [451] = "Turismo", [452] = "Speeder", [453] = "Reefer", [454] = "Tropic",
        [455] = "Flatbed", [456] = "Yankee", [457] = "Caddy", [458] = "Solair", [459] = "Topfun Van",
        [460] = "Skimmer", [461] = "PCJ-600", [462] = "Faggio", [463] = "Freeway", [464] = "RC Baron",
        [465] = "RC Raider", [466] = "Glendale", [467] = "Oceanic", [468] = "Sanchez", [469] = "Sparrow",
        [470] = "Patriot", [471] = "Quad", [472] = "Coastguard", [473] = "Dinghy", [474] = "Hermes",
        [475] = "Sabre", [476] = "Rustler", [477] = "ZR-350", [478] = "Walton", [479] = "Regina",
        [480] = "Comet", [481] = "BMX", [482] = "Burrito", [483] = "Camper", [484] = "Marquis",
        [485] = "Baggage", [486] = "Dozer", [487] = "Maverick", [488] = "SAN Maverick", [489] = "Rancher",
        [490] = "FBI Rancher", [491] = "Virgo", [492] = "Greenwood", [493] = "Jetmax", [494] = "Hotring",
        [495] = "Sandking", [496] = "Blistac", [497] = "Police Maverick", [498] = "Boxville", [499] = "Benson",
        [500] = "Mesa", [501] = "RC Goblin", [502] = "Hotring A", [503] = "Hotring B", [504] = "Bloodring Banger",
        [505] = "Rancher", [506] = "Super GT", [507] = "Elegant", [508] = "Journey", [509] = "Bike",
        [510] = "Mountain Bike", [511] = "Beagle", [512] = "Cropduster", [513] = "Stunt", [514] = "Tanker",
        [515] = "Roadtrain", [516] = "Nebula", [517] = "Majestic", [518] = "Buccaneer", [519] = "Shamal",
        [520] = "Hydra", [521] = "FCR-900", [522] = "NRG-500", [523] = "HPV1000", [524] = "Cement Truck",
        [525] = "Tow Truck", [526] = "Fortune", [527] = "Cadrona", [528] = "FBI Truck", [529] = "Willard",
        [530] = "Forklift", [531] = "Tractor", [532] = "Combine", [533] = "Feltzer", [534] = "Remington",
        [535] = "Slamvan", [536] = "Blade", [537] = "Freight", [538] = "Streak", [539] = "Vortex",
        [540] = "Vincent", [541] = "Bullet", [542] = "Clover", [543] = "Sadler", [544] = "Firetruck LA",
        [545] = "Hustler", [546] = "Intruder", [547] = "Primo", [548] = "Cargobob", [549] = "Tampa",
        [550] = "Sunrise", [551] = "Merit", [552] = "Utility", [553] = "Nevada", [554] = "Yosemite",
        [555] = "Windsor", [556] = "Monster A", [557] = "Monster B", [558] = "Uranus", [559] = "Jester",
        [560] = "Sultan", [561] = "Stratum", [562] = "Elegy", [563] = "Raindance", [564] = "RC Tiger",
        [565] = "Flash", [566] = "Taho", [567] = "Savanna", [568] = "Bandito", [569] = "Freight Flat",
        [570] = "Streak Trailer", [571] = "Kart", [572] = "Mower", [573] = "Duneride", [574] = "Sweeper",
        [575] = "Broadway", [576] = "Tornado", [577] = "AT-400", [578] = "DFT-30", [579] = "Huntley",
        [580] = "Stafford", [581] = "BF-400", [582] = "Newsvan", [583] = "Tug", [584] = "Trailer 3",
        [585] = "Emperor", [586] = "Wayfarer", [587] = "Euros", [588] = "Hotdog", [589] = "Club",
        [590] = "Freight Box", [591] = "Article Trailer 3", [592] = "Andromada", [593] = "Dodo", [594] = "RC Cam",
        [595] = "Launch", [596] = "Police Car (LSPD)", [597] = "Police Car (SFPD)", [598] = "Police Car (LVPD)", [599] = "Police Ranger",
        [600] = "Picador", [601] = "S.W.A.T. Van", [602] = "Alpha", [603] = "Phoenix", [604] = "Glendale",
        [605] = "Sadler", [606] = "Luggage Trailer A", [607] = "Luggage Trailer B", [608] = "Stairs Trailer", [609] = "Boxville",
        [610] = "Farm Plow", [611] = "Utility Trailer",
    }

    local WHEELS = {
        { name = "Ahab", file = "ahab.png" }, { name = "Virtual", file = "virtual.png" },
        { name = "Access", file = "access.png" }, { name = "Shadow", file = "shadow.png" },
        { name = "Mega", file = "mega.png" }, { name = "Rimshine", file = "rimshine.png" },
        { name = "Wires", file = "wires.png" }, { name = "Classic", file = "classic.png" },
        { name = "Twist", file = "twist.png" }, { name = "Cutter", file = "cutter.png" },
        { name = "Switch", file = "switch.png" }, { name = "Grove", file = "grove.png" },
        { name = "Import", file = "import.png" }, { name = "Dollar", file = "dollar.png" },
        { name = "Trance", file = "trance.png" }, { name = "Atomic", file = "atomic.png" },
        { name = "Offroad", file = "offroad.png" },
    }

    local PAINTJOB_CARS = {
        { name = "Camper Van", pjs = { 0 } }, { name = "Broadway", pjs = { 0, 1 } },
        { name = "Remington", pjs = { 0, 1, 2 } }, { name = "Slamvan", pjs = { 0, 1, 2 } },
        { name = "Blade", pjs = { 0, 1, 2 } }, { name = "Uranus", pjs = { 0, 1, 2 } },
        { name = "Jester", pjs = { 0, 1, 2 } }, { name = "Sultan", pjs = { 0, 1, 2 } },
        { name = "Stratum", pjs = { 0, 1, 2 } }, { name = "Elegy", pjs = { 0, 1, 2 } },
        { name = "Flash", pjs = { 0, 1, 2 } }, { name = "Savanna", pjs = { 0, 1, 2 } },
        { name = "Tornado", pjs = { 0, 1, 2 } },
    }

    local SORTED_WHEEL_NAMES = {}
    for _, w in ipairs(WHEELS) do table.insert(SORTED_WHEEL_NAMES, w.name) end
    table.sort(SORTED_WHEEL_NAMES, function(a, b) return a:lower() < b:lower() end)

    local REMOVABLE_MODS = {
        "Front Bumper", "Rear Bumper", "Side Skirts", "Roof", "Hydraulics",
        "Nitro x2", "Nitro x5", "Nitro x10", "Stereo", "Wheels", "Spoiler",
    }

    local PLACEHOLDER_DEFS = {
        {
            key = "mc",
            labels = { "modification component", "modification", "mc" },
            title = "Pilih Modification Component",
            options = {
                { "Spoiler", "Spoiler" }, { "Front Bumper", "Front Bumper" }, { "Rear Bumper", "Rear Bumper" },
                { "Hood", "Hood" }, { "Roof", "Roof" }, { "Exhaust", "Exhaust" },
                { "Side Skirt", "Side Skirt" }, { "Hydraulic", "Hydraulic" }, { "Neon", "Neon" },
                { "Velg (Pilih Nama)", "__WHEEL__" },
            },
        },
        {
            key = "el",
            labels = { "engine level", "el" },
            title = "Pilih Engine Upgrade",
            options = { { "Upgrade 1", "1/3" }, { "Upgrade 2", "2/3" }, { "Upgrade 3", "3/3" } },
        },
        {
            key = "bl",
            labels = { "body level", "bl" },
            title = "Pilih Body Upgrade",
            options = { { "Upgrade 1", "1/3" }, { "Upgrade 2", "2/3" }, { "Upgrade 3", "3/3" } },
        },
        {
            key = "ftl",
            labels = { "fuel tank level", "ftl" },
            title = "Pilih Fuel Tank Upgrade",
            options = { { "Upgrade 1", "1/2" }, { "Upgrade 2", "2/2" } },
        },
        {
            key = "nl",
            labels = { "nitro level", "nl" },
            title = "Pilih Nitro Level",
            options = { { "Nitro 2x", "Nitro x2" }, { "Nitro 5x", "Nitro x5" }, { "Nitro 10x", "Nitro x10" } },
        },
        {
            key = "remove",
            labels = { "remove" },
            title = "Pilih Item Remove",
            options = { { "Modification", "__REMOVE_MOD__" }, { "Neon", "Neon" }, { "Paintjob", "Paintjob" } },
        },
    }

    -- ============================================================
    -- HARGA DEFAULT
    -- ============================================================
    local PRICE_SCHEMA = {
        { key = "engine_body",  cat = "Repair",    label = "Engine/Body (/comp)", default = 3.5 },
        { key = "tire",         cat = "Repair",    label = "Tire (/comp)",        default = 2.5 },
        { key = "fastfix",      cat = "Repair",    label = "Fast Fix",            default = 600 },
        { key = "paintjob",     cat = "Modif",     label = "Paintjob",            default = 300 },
        { key = "wheels",       cat = "Modif",     label = "Wheels",              default = 300 },
        { key = "spray",        cat = "Modif",     label = "Spray (default 10)",  default = 10 },
        { key = "stereo",       cat = "Modif",     label = "Stereo",              default = 420 },
        { key = "nitro1",       cat = "Install",   label = "Nitro x2",            default = 650 },
        { key = "nitro2",       cat = "Install",   label = "Nitro x5",            default = 850 },
        { key = "nitro3",       cat = "Install",   label = "Nitro x10",           default = 1000 },
        { key = "hydraulics",   cat = "Install",   label = "Hydraulics",          default = 500 },
        { key = "neon",         cat = "Install",   label = "Neon",                default = 450 },
        { key = "spoiler",      cat = "BodyParts", label = "Spoiler",             default = 380 },
        { key = "hood",         cat = "BodyParts", label = "Hood",                default = 380 },
        { key = "roof",         cat = "BodyParts", label = "Roof",                default = 350 },
        { key = "exhaust",      cat = "BodyParts", label = "Exhaust",             default = 400 },
        { key = "vents",        cat = "BodyParts", label = "Vents",               default = 380 },
        { key = "lights",       cat = "BodyParts", label = "Lights",              default = 380 },
        { key = "front_bumper", cat = "BodyParts", label = "Front Bumper",        default = 400 },
        { key = "rear_bumper",  cat = "BodyParts", label = "Rear Bumper",         default = 400 },
        { key = "side_skirts",  cat = "BodyParts", label = "Side Skirts",         default = 350 },
        { key = "bullbars",     cat = "BodyParts", label = "Bullbars",            default = 350 },
        { key = "up_engine",    cat = "Upgrade",   label = "Up Engine",           default = 1000 },
        { key = "up_body",      cat = "Upgrade",   label = "Up Body",             default = 850 },
        { key = "up_tank",      cat = "Upgrade",   label = "Up Fuel Tank",        default = 850 },
        { key = "full_up",      cat = "Packages",  label = "Full Up",             default = 6700 },
        { key = "full_all",     cat = "Packages",  label = "Full All",            default = 7700 },
        { key = "rem_neon",     cat = "Remove",    label = "Remove Neon",         default = 50 },
        { key = "rem_modif",    cat = "Remove",    label = "Remove Modif",        default = 50 },
        { key = "rem_pj",       cat = "Remove",    label = "Remove Paintjob",     default = 300 },
    }

    local SERVICE_DEFS = {
        { cmd = "fastfix",     name = "fast fix",          key = "fastfix" },
        { cmd = "paintjob",    name = "paintjob",          key = "paintjob" },
        { cmd = "wheels",      name = "wheels",            key = "wheels" },
        { cmd = "mspray",      name = "spray",             key = "spray" },
        { cmd = "stereo",      name = "stereo",            key = "stereo" },
        { cmd = "nitro2",      name = "nitro x2",          key = "nitro1" },
        { cmd = "nitro5",      name = "nitro x5",          key = "nitro2" },
        { cmd = "nitro10",     name = "nitro x10",         key = "nitro3" },
        { cmd = "hydraulic",   name = "hydraulics",        key = "hydraulics" },
        { cmd = "neon",        name = "neon",              key = "neon" },
        { cmd = "spoiler",     name = "spoiler",           key = "spoiler" },
        { cmd = "mhood",       name = "hood",              key = "hood" },
        { cmd = "roof",        name = "roof",              key = "roof" },
        { cmd = "exhaust",     name = "exhaust",           key = "exhaust" },
        { cmd = "vents",       name = "vents",             key = "vents" },
        { cmd = "lights",      name = "lights",            key = "lights" },
        { cmd = "fbumper",     name = "front bumper",      key = "front_bumper" },
        { cmd = "rbumper",     name = "rear bumper",       key = "rear_bumper" },
        { cmd = "sideskirt",   name = "side skirts",       key = "side_skirts" },
        { cmd = "bullbars",    name = "bullbars",          key = "bullbars" },
        { cmd = "upengine",    name = "engine upgrade",    key = "up_engine" },
        { cmd = "upbody",      name = "body upgrade",      key = "up_body" },
        { cmd = "uptank",      name = "fuel tank upgrade", key = "up_tank" },
        { cmd = "fullup",      name = "full up",           key = "full_up" },
        { cmd = "fullall",     name = "full all",          key = "full_all" },
        { cmd = "remneon",     name = "remove neon",       key = "rem_neon" },
        { cmd = "remmodif",    name = "remove modif",      key = "rem_modif" },
        { cmd = "rempaintjob", name = "remove paintjob",   key = "rem_pj" },
    }

    local SERVICE_MAP = {}
    for _, s in ipairs(SERVICE_DEFS) do SERVICE_MAP[s.cmd] = s end

    -- ============================================================
    -- STATE MODUL
    -- ============================================================
    local Mech = {
        enabled = false,
        activeTab = 1,
        statusText = "OFF (Manual)",

        -- Setting config
        sendToChat = imgui.new.bool(false),
        detailOutput = imgui.new.bool(true),
        autoLogComp = imgui.new.bool(false),
        autoLogMat = imgui.new.bool(false),
        payNotifEnabled = imgui.new.bool(true),
        dutyCompRate = imgui.new.float(2.4),
        dutyMatRate = imgui.new.float(1.9),
        currentComp = imgui.new.int(0),
        currentSpray = imgui.new.int(0),
        colorComp = imgui.new.int(40),
        prices = {},
        priceBuf = {},

        -- Live data repair & pembayaran
        serviceDetected = false,
        lastVehicleName = nil,
        lastCompEngine = 0,
        lastCompBody = 0,
        lastCompTire = 0,
        lastCompSpray = 0,
        lastPriceEngine = 0,
        lastPriceBody = 0,
        lastPriceTire = 0,
        lastPriceSpray = 0,
        lastExpectedTotal = 0,
        lastPayStatus = "-",
        lastPollSig = "",
        lastPollAt = 0,
        lastInvScanAt = 0,
        invOpenPrev = false,
        lastCalcResult = "-",
        manualExprBuf = imgui.new.char[96](),

        -- Duty & Logs
        dutyComp = imgui.new.int(0),
        dutyMat = imgui.new.int(0),
        dutyDeposit = imgui.new.int(0),
        totalLoggedComp = 0,
        totalLoggedMat = 0,
        historyLog = {},
        logsDirty = false,
        lastExportStatus = "-",

        -- Preview aset
        wheelSearch = imgui.new.char[64](),
        pjSearch = imgui.new.char[64](),
        pjCarIdx = 1,
        pjIdIdx = 0,
        texturesLoaded = false,

        -- AutoRP
        autoRpList = {},
        selectedRpIdx = 0,
        rpNameBuf = imgui.new.char[64](),
        rpCmdBuf = imgui.new.char[48](),
        rpDelayBuf = imgui.new.int(1500),
        rpSeqBuf = imgui.new.char[1024](),
        rpStatus = "-",
        pendingRp = nil,
        pickerMode = nil,
    }

    for _, item in ipairs(PRICE_SCHEMA) do
        Mech.prices[item.key] = item.default
        Mech.priceBuf[item.key] = imgui.new.float(item.default)
    end

    local function syncPriceBufs()
        for _, item in ipairs(PRICE_SCHEMA) do
            Mech.priceBuf[item.key][0] = Mech.prices[item.key]
        end
    end

    local function getColorChangeTotal()
        local c = math.max(0, tonumber(Mech.colorComp[0]) or 0)
        local compRate = tonumber(Mech.prices.engine_body) or 3.5
        local sprayPrice = tonumber(Mech.prices.spray) or 10
        return math.ceil((c * compRate) + sprayPrice - 0.0000001)
    end

    local function recalcLivePrices()
        local eb = tonumber(Mech.prices.engine_body) or 3.5
        local tr = tonumber(Mech.prices.tire) or 2.5
        Mech.lastPriceEngine = Mech.lastCompEngine * eb
        Mech.lastPriceBody = Mech.lastCompBody * eb
        Mech.lastPriceTire = Mech.lastCompTire * tr
        Mech.lastPriceSpray = (Mech.lastCompSpray > 0) and getColorChangeTotal() or 0
    end

    local function fmtCompPair(needed)
        local n = tonumber(needed) or 0
        local cur = math.max(0, tonumber(Mech.currentComp[0]) or 0)
        return string.format("%d/%d", n, cur)
    end

    function Mech.turnOff()
        Mech.enabled = false
        Mech.pendingRp = nil
        Mech.pickerMode = nil
        Mech.statusText = "OFF (Manual)"
    end

    function Mech.toggle()
        Mech.enabled = not Mech.enabled
        if Mech.enabled then
            Mech.statusTexdy level", "bl" },
            title = "Pilih Body Upgrade",
            options = { { "Upgrade 1", "1/3" }, { "Upgrade 2", "2/3" }, { "Upgrade 3", "3/3" } },
        },
        {
            key = "ftl",
            labels = { "fuel tank level", "ftl" },
            title = "Pilih Fuel Tank Upgrade",
            options = { { "Upgrade 1", "1/2" }, { "Upgrade 2", "2/2" } },
        },
        {
            key = "nl",
            labels = { "nitro level", "nl" },
            title = "Pilih Nitro Level",
            options = { { "Nitro 2x", "Nitro x2" }, { "Nitro 5x", "Nitro x5" }, { "Nitro 10x", "Nitro x10" } },
        },
        {
            key = "remove",
            labels = { "remove" },
            title = "Pilih Item Remove",
            options = { { "Modification", "__REMOVE_MOD__" }, { "Neon", "Neon" }, { "Paintjob", "Paintjob" } },
        },
    }

    -- ============================================================
    -- HARGA DEFAULT
    -- ============================================================
    local PRICE_SCHEMA = {
        { key = "engine_body",  cat = "Repair",    label = "Engine/Body (/comp)", default = 3.5 },
        { key = "tire",         cat = "Repair",    label = "Tire (/comp)",        default = 2.5 },
        { key = "fastfix",      cat = "Repair",    label = "Fast Fix",            default = 600 },
        { key = "paintjob",     cat = "Modif",     label = "Paintjob",            default = 300 },
        { key = "wheels",       cat = "Modif",     label = "Wheels",              default = 300 },
        { key = "spray",        cat = "Modif",     label = "Spray (default 10)",  default = 10 },
        { key = "stereo",       cat = "Modif",     label = "Stereo",              default = 420 },
        { key = "nitro1",       cat = "Install",   label = "Nitro x2",            default = 650 },
        { key = "nitro2",       cat = "Install",   label = "Nitro x5",            default = 850 },
        { key = "nitro3",       cat = "Install",   label = "Nitro x10",           default = 1000 },
        { key = "hydraulics",   cat = "Install",   label = "Hydraulics",          default = 500 },
        { key = "neon",         cat = "Install",   label = "Neon",                default = 450 },
        { key = "spoiler",      cat = "BodyParts", label = "Spoiler",             default = 380 },
        { key = "hood",         cat = "BodyParts", label = "Hood",                default = 380 },
        { key = "roof",         cat = "BodyParts", label = "Roof",                default = 350 },
        { key = "exhaust",      cat = "BodyParts", label = "Exhaust",             default = 400 },
        { key = "vents",        cat = "BodyParts", label = "Vents",               default = 380 },
        { key = "lights",       cat = "BodyParts", label = "Lights",              default = 380 },
        { key = "front_bumper", cat = "BodyParts", label = "Front Bumper",        default = 400 },
        { key = "rear_bumper",  cat = "BodyParts", label = "Rear Bumper",         default = 400 },
        { key = "side_skirts",  cat = "BodyParts", label = "Side Skirts",         default = 350 },
        { key = "bullbars",     cat = "BodyParts", label = "Bullbars",            default = 350 },
        { key = "up_engine",    cat = "Upgrade",   label = "Up Engine",           default = 1000 },
        { key = "up_body",      cat = "Upgrade",   label = "Up Body",             default = 850 },
        { key = "up_tank",      cat = "Upgrade",   label = "Up Fuel Tank",        default = 850 },
        { key = "full_up",      cat = "Packages",  label = "Full Up",             default = 6700 },
        { key = "full_all",     cat = "Packages",  label = "Full All",            default = 7700 },
        { key = "rem_neon",     cat = "Remove",    label = "Remove Neon",         default = 50 },
        { key = "rem_modif",    cat = "Remove",    label = "Remove Modif",        default = 50 },
        { key = "rem_pj",       cat = "Remove",    label = "Remove Paintjob",     default = 300 },
    }

    local SERVICE_DEFS = {
        { cmd = "fastfix",     name = "fast fix",          key = "fastfix" },
        { cmd = "paintjob",    name = "paintjob",          key = "paintjob" },
        { cmd = "wheels",      name = "wheels",            key = "wheels" },
        { cmd = "mspray",      name = "spray",             key = "spray" },
        { cmd = "stereo",      name = "stereo",            key = "stereo" },
        { cmd = "nitro2",      name = "nitro x2",          key = "nitro1" },
        { cmd = "nitro5",      name = "nitro x5",          key = "nitro2" },
        { cmd = "nitro10",     name = "nitro x10",         key = "nitro3" },
        { cmd = "hydraulic",   name = "hydraulics",        key = "hydraulics" },
        { cmd = "neon",        name = "neon",              key = "neon" },
        { cmd = "spoiler",     name = "spoiler",           key = "spoiler" },
        { cmd = "mhood",       name = "hood",              key = "hood" },
        { cmd = "roof",        name = "roof",              key = "roof" },
        { cmd = "exhaust",     name = "exhaust",           key = "exhaust" },
        { cmd = "vents",       name = "vents",             key = "vents" },
        { cmd = "lights",      name = "lights",            key = "lights" },
        { cmd = "fbumper",     name = "front bumper",      key = "front_bumper" },
        { cmd = "rbumper",     name = "rear bumper",       key = "rear_bumper" },
        { cmd = "sideskirt",   name = "side skirts",       key = "side_skirts" },
        { cmd = "bullbars",    name = "bullbars",          key = "bullbars" },
        { cmd = "upengine",    name = "engine upgrade",    key = "up_engine" },
        { cmd = "upbody",      name = "body upgrade",      key = "up_body" },
        { cmd = "uptank",      name = "fuel tank upgrade", key = "up_tank" },
        { cmd = "fullup",      name = "full up",           key = "full_up" },
        { cmd = "fullall",     name = "full all",          key = "full_all" },
        { cmd = "remneon",     name = "remove neon",       key = "rem_neon" },
        { cmd = "remmodif",    name = "remove modif",      key = "rem_modif" },
        { cmd = "rempaintjob", name = "remove paintjob",   key = "rem_pj" },
    }

    local SERVICE_MAP = {}
    for _, s in ipairs(SERVICE_DEFS) do SERVICE_MAP[s.cmd] = s end

    -- ============================================================
    -- STATE MODUL
    -- ============================================================
    local Mech = {
        enabled = false,
        activeTab = 1,
        statusText = "OFF (Manual)",

        -- Setting config
        sendToChat = imgui.new.bool(false),
        detailOutput = imgui.new.bool(true),
        autoLogComp = imgui.new.bool(false),
        autoLogMat = imgui.new.bool(false),
        payNotifEnabled = imgui.new.bool(true),
        dutyCompRate = imgui.new.float(2.4),
        dutyMatRate = imgui.new.float(1.9),
        currentComp = imgui.new.int(0),
        currentSpray = imgui.new.int(0),
        colorComp = imgui.new.int(40),
        prices = {},
        priceBuf = {},

        -- Live data repair & pembayaran
        serviceDetected = false,
        lastVehicleName = nil,
        lastCompEngine = 0,
        lastCompBody = 0,
        lastCompTire = 0,
        lastCompSpray = 0,
        lastPriceEngine = 0,
        lastPriceBody = 0,
        lastPriceTire = 0,
        lastPriceSpray = 0,
        lastExpectedTotal = 0,
        lastPayStatus = "-",
        lastPollSig = "",
        lastPollAt = 0,
        lastInvScanAt = 0,
        invOpenPrev = false,
        lastCalcResult = "-",
        manualExprBuf = imgui.new.char[96](),

        -- Duty & Logs
        dutyComp = imgui.new.int(0),
        dutyMat = imgui.new.int(0),
        dutyDeposit = imgui.new.int(0),
        totalLoggedComp = 0,
        totalLoggedMat = 0,
        historyLog = {},
        logsDirty = false,
        lastExportStatus = "-",

        -- Preview aset
        wheelSearch = imgui.new.char[64](),
        pjSearch = imgui.new.char[64](),
        pjCarIdx = 1,
        pjIdIdx = 0,
        texturesLoaded = false,

        -- AutoRP
        autoRpList = {},
        selectedRpIdx = 0,
        rpNameBuf = imgui.new.char[64](),
        rpCmdBuf = imgui.new.char[48](),
        rpDelayBuf = imgui.new.int(1500),
        rpSeqBuf = imgui.new.char[1024](),
        rpStatus = "-",
        pendingRp = nil,
        pickerMode = nil,
    }

    for _, item in ipairs(PRICE_SCHEMA) do
        Mech.prices[item.key] = item.default
        Mech.priceBuf[item.key] = imgui.new.float(item.default)
    end

    local function syncPriceBufs()
        for _, item in ipairs(PRICE_SCHEMA) do
            Mech.priceBuf[item.key][0] = Mech.prices[item.key]
        end
    end

    local function getColorChangeTotal()
        local c = math.max(0, tonumber(Mech.colorComp[0]) or 0)
        local compRate = tonumber(Mech.prices.engine_body) or 3.5
        local sprayPrice = tonumber(Mech.prices.spray) or 10
        return math.ceil((c * compRate) + sprayPrice - 0.0000001)
    end

    local function recalcLivePrices()
        local eb = tonumber(Mech.prices.engine_body) or 3.5
        local tr = tonumber(Mech.prices.tire) or 2.5
        Mech.lastPriceEngine = Mech.lastCompEngine * eb
        Mech.lastPriceBody = Mech.lastCompBody * eb
        Mech.lastPriceTire = Mech.lastCompTire * tr
        Mech.lastPriceSpray = (Mech.lastCompSpray > 0) and getColorChangeTotal() or 0
    end

    local function fmtCompPair(needed)
        local n = tonumber(needed) or 0
        local cur = math.max(0, tonumber(Mech.currentComp[0]) or 0)
        return string.format("%d/%d", n, cur)
    end

    function Mech.turnOff()
        Mech.enabled = false
        Mech.pendingRp = nil
        Mech.pickerMode = nil
        Mech.statusText = "OFF (Manual)"
    end

    function Mech.toggle()
        Mech.enabled = not Mech.enabled
        if Mech.enabled then
            Mech.statusTexdy level", "bl" },
            title = "Pilih Body Upgrade",
            options = { { "Upgrade 1", "1/3" }, { "Upgrade 2", "2/3" }, { "Upgrade 3", "3/3" } },
        },
        {
            key = "ftl",
            labels = { "fuel tank level", "ftl" },
            title = "Pilih Fuel Tank Upgrade",
            options = { { "Upgrade 1", "1/2" }, { "Upgrade 2", "2/2" } },
        },
        {
            key = "nl",
            labels = { "nitro level", "nl" },
            title = "Pilih Nitro Level",
            options = { { "Nitro 2x", "Nitro x2" }, { "Nitro 5x", "Nitro x5" }, { "Nitro 10x", "Nitro x10" } },
        },
        {
            key = "remove",
            labels = { "remove" },
            title = "Pilih Item Remove",
            options = { { "Modification", "__REMOVE_MOD__" }, { "Neon", "Neon" }, { "Paintjob", "Paintjob" } },
        },
    }

    -- ============================================================
    -- HARGA DEFAULT
    -- ============================================================
    local PRICE_SCHEMA = {
        { key = "engine_body",  cat = "Repair",    label = "Engine/Body (/comp)", default = 3.5 },
        { key = "tire",         cat = "Repair",    label = "Tire (/comp)",        default = 2.5 },
        { key = "fastfix",      cat = "Repair",    label = "Fast Fix",            default = 600 },
        { key = "paintjob",     cat = "Modif",     label = "Paintjob",            default = 300 },
        { key = "wheels",       cat = "Modif",     label = "Wheels",              default = 300 },
        { key = "spray",        cat = "Modif",     label = "Spray (default 10)",  default = 10 },
        { key = "stereo",       cat = "Modif",     label = "Stereo",              default = 420 },
        { key = "nitro1",       cat = "Install",   label = "Nitro x2",            default = 650 },
        { key = "nitro2",       cat = "Install",   label = "Nitro x5",            default = 850 },
        { key = "nitro3",       cat = "Install",   label = "Nitro x10",           default = 1000 },
        { key = "hydraulics",   cat = "Install",   label = "Hydraulics",          default = 500 },
        { key = "neon",         cat = "Install",   label = "Neon",                default = 450 },
        { key = "spoiler",      cat = "BodyParts", label = "Spoiler",             default = 380 },
        { key = "hood",         cat = "BodyParts", label = "Hood",                default = 380 },
        { key = "roof",         cat = "BodyParts", label = "Roof",                default = 350 },
        { key = "exhaust",      cat = "BodyParts", label = "Exhaust",             default = 400 },
        { key = "vents",        cat = "BodyParts", label = "Vents",               default = 380 },
        { key = "lights",       cat = "BodyParts", label = "Lights",              default = 380 },
        { key = "front_bumper", cat = "BodyParts", label = "Front Bumper",        default = 400 },
        { key = "rear_bumper",  cat = "BodyParts", label = "Rear Bumper",         default = 400 },
        { key = "side_skirts",  cat = "BodyParts", label = "Side Skirts",         default = 350 },
        { key = "bullbars",     cat = "BodyParts", label = "Bullbars",            default = 350 },
        { key = "up_engine",    cat = "Upgrade",   label = "Up Engine",           default = 1000 },
        { key = "up_body",      cat = "Upgrade",   label = "Up Body",             default = 850 },
        { key = "up_tank",      cat = "Upgrade",   label = "Up Fuel Tank",        default = 850 },
        { key = "full_up",      cat = "Packages",  label = "Full Up",             default = 6700 },
        { key = "full_all",     cat = "Packages",  label = "Full All",            default = 7700 },
        { key = "rem_neon",     cat = "Remove",    label = "Remove Neon",         default = 50 },
        { key = "rem_modif",    cat = "Remove",    label = "Remove Modif",        default = 50 },
        { key = "rem_pj",       cat = "Remove",    label = "Remove Paintjob",     default = 300 },
    }

    local SERVICE_DEFS = {
        { cmd = "fastfix",     name = "fast fix",          key = "fastfix" },
        { cmd = "paintjob",    name = "paintjob",          key = "paintjob" },
        { cmd = "wheels",      name = "wheels",            key = "wheels" },
        { cmd = "mspray",      name = "spray",             key = "spray" },
        { cmd = "stereo",      name = "stereo",            key = "stereo" },
        { cmd = "nitro2",      name = "nitro x2",          key = "nitro1" },
        { cmd = "nitro5",      name = "nitro x5",          key = "nitro2" },
        { cmd = "nitro10",     name = "nitro x10",         key = "nitro3" },
        { cmd = "hydraulic",   name = "hydraulics",        key = "hydraulics" },
        { cmd = "neon",        name = "neon",              key = "neon" },
        { cmd = "spoiler",     name = "spoiler",           key = "spoiler" },
        { cmd = "mhood",       name = "hood",              key = "hood" },
        { cmd = "roof",        name = "roof",              key = "roof" },
        { cmd = "exhaust",     name = "exhaust",           key = "exhaust" },
        { cmd = "vents",       name = "vents",             key = "vents" },
        { cmd = "lights",      name = "lights",            key = "lights" },
        { cmd = "fbumper",     name = "front bumper",      key = "front_bumper" },
        { cmd = "rbumper",     name = "rear bumper",       key = "rear_bumper" },
        { cmd = "sideskirt",   name = "side skirts",       key = "side_skirts" },
        { cmd = "bullbars",    name = "bullbars",          key = "bullbars" },
        { cmd = "upengine",    name = "engine upgrade",    key = "up_engine" },
        { cmd = "upbody",      name = "body upgrade",      key = "up_body" },
        { cmd = "uptank",      name = "fuel tank upgrade", key = "up_tank" },
        { cmd = "fullup",      name = "full up",           key = "full_up" },
        { cmd = "fullall",     name = "full all",          key = "full_all" },
        { cmd = "remneon",     name = "remove neon",       key = "rem_neon" },
        { cmd = "remmodif",    name = "remove modif",      key = "rem_modif" },
        { cmd = "rempaintjob", name = "remove paintjob",   key = "rem_pj" },
    }

    local SERVICE_MAP = {}
    for _, s in ipairs(SERVICE_DEFS) do SERVICE_MAP[s.cmd] = s end

    -- ============================================================
    -- STATE MODUL
    -- ============================================================
    local Mech = {
        enabled = false,
        activeTab = 1,
        statusText = "OFF (Manual)",

        -- Setting config
        sendToChat = imgui.new.bool(false),
        detailOutput = imgui.new.bool(true),
        autoLogComp = imgui.new.bool(false),
        autoLogMat = imgui.new.bool(false),
        payNotifEnabled = imgui.new.bool(true),
        dutyCompRate = imgui.new.float(2.4),
        dutyMatRate = imgui.new.float(1.9),
        currentComp = imgui.new.int(0),
        currentSpray = imgui.new.int(0),
        colorComp = imgui.new.int(40),
        prices = {},
        priceBuf = {},

        -- Live data repair & pembayaran
        serviceDetected = false,
        lastVehicleName = nil,
        lastCompEngine = 0,
        lastCompBody = 0,
        lastCompTire = 0,
        lastCompSpray = 0,
        lastPriceEngine = 0,
        lastPriceBody = 0,
        lastPriceTire = 0,
        lastPriceSpray = 0,
        lastExpectedTotal = 0,
        lastPayStatus = "-",
        lastPollSig = "",
        lastPollAt = 0,
        lastInvScanAt = 0,
        invOpenPrev = false,
        lastCalcResult = "-",
        manualExprBuf = imgui.new.char[96](),

        -- Duty & Logs
        dutyComp = imgui.new.int(0),
        dutyMat = imgui.new.int(0),
        dutyDeposit = imgui.new.int(0),
        totalLoggedComp = 0,
        totalLoggedMat = 0,
        historyLog = {},
        logsDirty = false,
        lastExportStatus = "-",

        -- Preview aset
        wheelSearch = imgui.new.char[64](),
        pjSearch = imgui.new.char[64](),
        pjCarIdx = 1,
        pjIdIdx = 0,
        texturesLoaded = false,

        -- AutoRP
        autoRpList = {},
        selectedRpIdx = 0,
        rpNameBuf = imgui.new.char[64](),
        rpCmdBuf = imgui.new.char[48](),
        rpDelayBuf = imgui.new.int(1500),
        rpSeqBuf = imgui.new.char[1024](),
        rpStatus = "-",
        pendingRp = nil,
        pickerMode = nil,
    }

    for _, item in ipairs(PRICE_SCHEMA) do
        Mech.prices[item.key] = item.default
        Mech.priceBuf[item.key] = imgui.new.float(item.default)
    end

    local function syncPriceBufs()
        for _, item in ipairs(PRICE_SCHEMA) do
            Mech.priceBuf[item.key][0] = Mech.prices[item.key]
        end
    end

    local function getColorChangeTotal()
        local c = math.max(0, tonumber(Mech.colorComp[0]) or 0)
        local compRate = tonumber(Mech.prices.engine_body) or 3.5
        local sprayPrice = tonumber(Mech.prices.spray) or 10
        return math.ceil((c * compRate) + sprayPrice - 0.0000001)
    end

    local function recalcLivePrices()
        local eb = tonumber(Mech.prices.engine_body) or 3.5
        local tr = tonumber(Mech.prices.tire) or 2.5
        Mech.lastPriceEngine = Mech.lastCompEngine * eb
        Mech.lastPriceBody = Mech.lastCompBody * eb
        Mech.lastPriceTire = Mech.lastCompTire * tr
        Mech.lastPriceSpray = (Mech.lastCompSpray > 0) and getColorChangeTotal() or 0
    end

    local function fmtCompPair(needed)
        local n = tonumber(needed) or 0
        local cur = math.max(0, tonumber(Mech.currentComp[0]) or 0)
        return string.format("%d/%d", n, cur)
    end

    function Mech.turnOff()
        Mech.enabled = false
        Mech.pendingRp = nil
        Mech.pickerMode = nil
        Mech.statusText = "OFF (Manual)"
    end

    function Mech.toggle()
        Mech.enabled = not Mech.enabled
        if Mech.enabled then
            Mech.statusTex    {
            key = "bl",
            labels = { "body level", "bl" },
            title = "Pilih Body Upgrade",
            options = { { "Upgrade 1", "1/3" }, { "Upgrade 2", "2/3" }, { "Upgrade 3", "3/3" } },
        },
        {
            key = "ftl",
            labels = { "fuel tank level", "ftl" },
            title = "Pilih Fuel Tank Upgrade",
            options = { { "Upgrade 1", "1/2" }, { "Upgrade 2", "2/2" } },
        },
        {
            key = "nl",
            labels = { "nitro level", "nl" },
            title = "Pilih Nitro Level",
            options = { { "Nitro 2x", "Nitro x2" }, { "Nitro 5x", "Nitro x5" }, { "Nitro 10x", "Nitro x10" } },
        },
        {
            key = "remove",
            labels = { "remove" },
            title = "Pilih Item Remove",
            options = { { "Modification", "__REMOVE_MOD__" }, { "Neon", "Neon" }, { "Paintjob", "Paintjob" } },
        },
    }

    -- ============================================================
    -- HARGA DEFAULT (1:1 DENGAN getConfigLines/loadConfig/resetConfig)
    -- ============================================================
    local PRICE_SCHEMA = {
        { key = "engine_body",  cat = "Repair",    label = "Engine/Body (/comp)", default = 3.5 },
        { key = "tire",         cat = "Repair",    label = "Tire (/comp)",        default = 2.5 },
        { key = "fastfix",      cat = "Repair",    label = "Fast Fix",            default = 600 },
        { key = "paintjob",     cat = "Modif",     label = "Paintjob",            default = 300 },
        { key = "wheels",       cat = "Modif",     label = "Wheels",              default = 300 },
        { key = "spray",        cat = "Modif",     label = "Spray",               default = 200 },
        { key = "stereo",       cat = "Modif",     label = "Stereo",              default = 420 },
        { key = "nitro1",       cat = "Install",   label = "Nitro x2",            default = 650 },
        { key = "nitro2",       cat = "Install",   label = "Nitro x5",            default = 850 },
        { key = "nitro3",       cat = "Install",   label = "Nitro x10",           default = 1000 },
        { key = "hydraulics",   cat = "Install",   label = "Hydraulics",          default = 500 },
        { key = "neon",         cat = "Install",   label = "Neon",                default = 450 },
        { key = "spoiler",      cat = "BodyParts", label = "Spoiler",             default = 380 },
        { key = "hood",         cat = "BodyParts", label = "Hood",                default = 380 },
        { key = "roof",         cat = "BodyParts", label = "Roof",                default = 350 },
        { key = "exhaust",      cat = "BodyParts", label = "Exhaust",             default = 400 },
        { key = "vents",        cat = "BodyParts", label = "Vents",               default = 380 },
        { key = "lights",       cat = "BodyParts", label = "Lights",              default = 380 },
        { key = "front_bumper", cat = "BodyParts", label = "Front Bumper",        default = 400 },
        { key = "rear_bumper",  cat = "BodyParts", label = "Rear Bumper",         default = 400 },
        { key = "side_skirts",  cat = "BodyParts", label = "Side Skirts",         default = 350 },
        { key = "bullbars",     cat = "BodyParts", label = "Bullbars",            default = 350 },
        { key = "up_engine",    cat = "Upgrade",   label = "Up Engine",           default = 1000 },
        { key = "up_body",      cat = "Upgrade",   label = "Up Body",             default = 850 },
        { key = "up_tank",      cat = "Upgrade",   label = "Up Fuel Tank",        default = 850 },
        { key = "full_up",      cat = "Packages",  label = "Full Up",             default = 6700 },
        { key = "full_all",     cat = "Packages",  label = "Full All",            default = 7700 },
        { key = "rem_neon",     cat = "Remove",    label = "Remove Neon",         default = 50 },
        { key = "rem_modif",    cat = "Remove",    label = "Remove Modif",        default = 50 },
        { key = "rem_pj",       cat = "Remove",    label = "Remove Paintjob",     default = 300 },
    }

    local SERVICE_DEFS = {
        { cmd = "fastfix",     name = "fast fix",          key = "fastfix" },
        { cmd = "paintjob",    name = "paintjob",          key = "paintjob" },
        { cmd = "wheels",      name = "wheels",            key = "wheels" },
        { cmd = "mspray",      name = "spray",             key = "spray" },
        { cmd = "stereo",      name = "stereo",            key = "stereo" },
        { cmd = "nitro2",      name = "nitro x2",          key = "nitro1" },
        { cmd = "nitro5",      name = "nitro x5",          key = "nitro2" },
        { cmd = "nitro10",     name = "nitro x10",         key = "nitro3" },
        { cmd = "hydraulic",   name = "hydraulics",        key = "hydraulics" },
        { cmd = "neon",        name = "neon",              key = "neon" },
        { cmd = "spoiler",     name = "spoiler",           key = "spoiler" },
        { cmd = "mhood",       name = "hood",              key = "hood" },
        { cmd = "roof",        name = "roof",              key = "roof" },
        { cmd = "exhaust",     name = "exhaust",           key = "exhaust" },
        { cmd = "vents",       name = "vents",             key = "vents" },
        { cmd = "lights",      name = "lights",            key = "lights" },
        { cmd = "fbumper",     name = "front bumper",      key = "front_bumper" },
        { cmd = "rbumper",     name = "rear bumper",       key = "rear_bumper" },
        { cmd = "sideskirt",   name = "side skirts",       key = "side_skirts" },
        { cmd = "bullbars",    name = "bullbars",          key = "bullbars" },
        { cmd = "upengine",    name = "engine upgrade",    key = "up_engine" },
        { cmd = "upbody",      name = "body upgrade",      key = "up_body" },
        { cmd = "uptank",      name = "fuel tank upgrade", key = "up_tank" },
        { cmd = "fullup",      name = "full up",           key = "full_up" },
        { cmd = "fullall",     name = "full all",          key = "full_all" },
        { cmd = "remneon",     name = "remove neon",       key = "rem_neon" },
        { cmd = "remmodif",    name = "remove modif",      key = "rem_modif" },
        { cmd = "rempaintjob", name = "remove paintjob",   key = "rem_pj" },
    }

    local SERVICE_MAP = {}
    for _, s in ipairs(SERVICE_DEFS) do SERVICE_MAP[s.cmd] = s end

    -- ============================================================
    -- STATE MODUL
    -- ============================================================
    local Mech = {
        enabled = false,
        activeTab = 1, -- 1=REPAIR 2=PRICES 3=LOGS 4=WHEELS 5=PAINT 6=AUTORP
        statusText = "OFF (Manual)",

        -- Setting config
        sendToChat = imgui.new.bool(false),
        detailOutput = imgui.new.bool(true),
        autoLogComp = imgui.new.bool(false),
        autoLogMat = imgui.new.bool(false),
        dutyCompRate = imgui.new.float(2.4),
        dutyMatRate = imgui.new.float(1.9),
        prices = {},
        priceBuf = {},

        -- Live data repair
        serviceDetected = false,
        lastVehicleName = nil,
        lastCompEngine = 0,
        lastCompBody = 0,
        lastCompTire = 0,
        lastPriceEngine = 0,
        lastPriceBody = 0,
        lastPriceTire = 0,
        lastPollSig = "",
        lastPollAt = 0,
        lastCalcResult = "-",
        manualExprBuf = imgui.new.char[96](),

        -- Duty & Logs
        dutyComp = imgui.new.int(0),
        dutyMat = imgui.new.int(0),
        dutyDeposit = imgui.new.int(0),
        totalLoggedComp = 0,
        totalLoggedMat = 0,
        historyLog = {},
        logsDirty = false,
        lastExportStatus = "-",

        -- Preview aset
        wheelSearch = imgui.new.char[64](),
        pjSearch = imgui.new.char[64](),
        pjCarIdx = 1,
        pjIdIdx = 0,
        texturesLoaded = false,

        -- AutoRP
        autoRpList = {},
        selectedRpIdx = 0,
        rpNameBuf = imgui.new.char[64](),
        rpCmdBuf = imgui.new.char[48](),
        rpDelayBuf = imgui.new.int(1500),
        rpSeqBuf = imgui.new.char[1024](),
        rpStatus = "-",
        pendingRp = nil,
        pickerMode = nil, -- nil | "main" | "wheel" | "remove_mod"
    }

    for _, item in ipairs(PRICE_SCHEMA) do
        Mech.prices[item.key] = item.default
        Mech.priceBuf[item.key] = imgui.new.float(item.default)
    end

    local function syncPriceBufs()
        for _, item in ipairs(PRICE_SCHEMA) do
            Mech.priceBuf[item.key][0] = Mech.prices[item.key]
        end
    end

    local function recalcLivePrices()
        local eb = tonumber(Mech.prices.engine_body) or 3.5
        local tr = tonumber(Mech.prices.tire) or 2.5
        Mech.lastPriceEngine = Mech.lastCompEngine * eb
        Mech.lastPriceBody = Mech.lastCompBody * eb
        Mech.lastPriceTire = Mech.lastCompTire * tr
    end

    function Mech.turnOff()
        Mech.enabled = false
        Mech.pendingRp = nil
        Mech.pickerMode = nil
        Mech.statusText = "OFF (Manual)"
    end

    function Mech.toggle()
        Mech.enabled = not Mech.enabled
        if Mech.enabled then
            Mech.statusText = "ON (Manual)"
            botNotify("{00FF88}[NekoHub Mech]{FFFFFF} Mode Mechanic AKTIF.")
        else
            Mech.turnOff()
            botNotify("{FFAA00}[NekoHub Mech]{FFFFFF} Mode Mechanic NONAKTIF.")
        end
    end

    -- ============================================================
    -- CONFIG TERPUSAT (lunar_pride_hub.cfg)
    -- ============================================================
    function Mech.getConfigLines()
        local lines = {
            "# --- Mechanic Helper ---",
            "mech_send_chat=" .. tostring(Mech.sendToChat[0]),
            "mech_detail_output=" .. tostring(Mech.detailOutput[0]),
            "mech_auto_log_comp=" .. tostring(Mech.autoLogComp[0]),
            "mech_auto_log_mat=" .. tostring(Mech.autoLogMat[0]),
            "mech_duty_comp_rate=" .. fmtNum(Mech.dutyCompRate[0]),
            "mech_duty_mat_rate=" .. fmtNum(Mech.dutyMatRate[0]),
        }
        for _, item in ipairs(PRICE_SCHEMA) do
            table.insert(lines, "mech_price_" .. item.key .. "=" .. fmtNum(Mech.prices[item.key]))
        end
        return lines
    end

    function Mech.loadConfig(parsed)
        if type(parsed) ~= "table" then return end
        if parsed.mech_send_chat ~= nil then Mech.sendToChat[0] = parseBoolStr(parsed.mech_send_chat, false) end
        if parsed.mech_detail_output ~= nil then Mech.detailOutput[0] = parseBoolStr(parsed.mech_detail_output, true) end
        if parsed.mech_auto_log_comp ~= nil then Mech.autoLogComp[0] = parseBoolStr(parsed.mech_auto_log_comp, false) end
        if parsed.mech_auto_log_mat ~= nil then Mech.autoLogMat[0] = parseBoolStr(parsed.mech_auto_log_mat, false) end
        if parsed.mech_duty_comp_rate ~= nil then
            local n = tonumber(parsed.mech_duty_comp_rate)
            if n and n >= 0 then Mech.dutyCompRate[0] = n end
        end
        if parsed.mech_duty_mat_rate ~= nil then
            local n = tonumber(parsed.mech_duty_mat_rate)
            if n and n >= 0 then Mech.dutyMatRate[0] = n end
        end
        for _, item in ipairs(PRICE_SCHEMA) do
            local raw = parsed["mech_price_" .. item.key]
            if raw ~= nil then
                local n = tonumber(raw)
                if n and n >= 0 then Mech.prices[item.key] = n end
            end
        end
        syncPriceBufs()
        recalcLivePrices()
    end

    function Mech.resetConfig()
        Mech.sendToChat[0] = false
        Mech.detailOutput[0] = true
        Mech.autoLogComp[0] = false
        Mech.autoLogMat[0] = false
        Mech.dutyCompRate[0] = 2.4
        Mech.dutyMatRate[0] = 1.9
        for _, item in ipairs(PRICE_SCHEMA) do
            Mech.prices[item.key] = item.default
        end
        syncPriceBufs()
        recalcLivePrices()
    end

    -- ============================================================
    -- LOGS & EXPORT TXT (UNIVERSAL PC + ANDROID)
    -- ============================================================
    local function loadLogs()
        ensureDir(DATA_DIR)
        local f = io.open(LOG_FILE, "r")
        if not f then
            Mech.totalLoggedComp = 0
            Mech.totalLoggedMat = 0
            Mech.historyLog = {}
            return
        end
        Mech.totalLoggedComp = tonumber(f:read("*l")) or 0
        Mech.totalLoggedMat = tonumber(f:read("*l")) or 0
        Mech.historyLog = {}
        for line in f:lines() do
            local cleanLine = tostring(line):gsub("\r", "")
            local t = trim(cleanLine)
            if t ~= "" then table.insert(Mech.historyLog, t) end
        end
        f:close()
    end

    local function saveLogs()
        ensureDir(DATA_DIR)
        local f = io.open(LOG_FILE, "w")
        if not f then return false end
        f:write(tostring(Mech.totalLoggedComp) .. "\n")
        f:write(tostring(Mech.totalLoggedMat) .. "\n")
        for _, line in ipairs(Mech.historyLog) do
            f:write(line .. "\n")
        end
        f:flush()
        f:close()
        Mech.logsDirty = false
        return true
    end

    function Mech.flush()
        if Mech.logsDirty then saveLogs() end
    end

    local function exportLogsToTxt()
        ensureDir(DATA_DIR)
        local dateStr = os.date("%d-%m-%Y")
        local fullPath = DATA_DIR .. "export_" .. dateStr .. ".txt"
        local f = io.open(fullPath, "w")
        if not f then
            Mech.lastExportStatus = "Gagal menulis file!"
            botNotify("{FF4444}[NekoHub Mech]{FFFFFF} Gagal export TXT ke " .. fullPath)
            return
        end
        f:write("=================================================\n")
        f:write("       NEKOHUB MECHANIC DUTY REPORT LOGS\n")
        f:write("       Export Date: " .. os.date("%Y-%m-%d %H:%M:%S") .. "\n")
        f:write("=================================================\n\n")
        f:write("USAGE DETAILS:\n")
        for _, v in ipairs(Mech.historyLog) do
            f:write("- " .. v .. "\n")
        end
        f:write("\n-------------------------------------------------\n")
        f:write("OVERALL TOTALS:\n")
        f:write("> Total Components Used : " .. tostring(Mech.totalLoggedComp) .. "\n")
        f:write("> Total Materials Used  : " .. tostring(Mech.totalLoggedMat) .. "\n")
        f:write("=================================================\n")
        f:flush()
        f:close()
        Mech.lastExportStatus = "OK: export_" .. dateStr .. ".txt"
        botNotify("{55FF88}[NekoHub Mech]{FFFFFF} Export disimpan: " .. fullPath)
    end

    -- ============================================================
    -- AUTORP (TANPA LOCK PASSWORD, NATIVE LFS PC + FALLBACK _index.txt ANDROID)
    -- ============================================================
    local function getNearestVehicleName()
        -- 1. Jika player sedang di dalam kendaraan
        if isCharInAnyCar and PLAYER_PED then
            local okIn, inCar = pcall(isCharInAnyCar, PLAYER_PED)
            if okIn and inCar then
                local okVeh, veh = pcall(storeCarCharIsInNoSave, PLAYER_PED)
                if okVeh and veh and doesVehicleExist and doesVehicleExist(veh) then
                    local okM, model = pcall(getCarModel, veh)
                    if okM and model then return VEHICLE_NAMES[model] or "Vehicle" end
                end
            end
        end

        -- 2. Cari kendaraan terdekat di sekitar player (wajib getCarCoordinates)
        if getCharCoordinates and getCarCoordinates and getAllVehicles and PLAYER_PED then
            local okP, myX, myY, myZ = pcall(getCharCoordinates, PLAYER_PED)
            local okAll, list = pcall(getAllVehicles)
            if okP and okAll and type(list) == "table" then
                local closestModel, closestDist = nil, 15.0
                for _, veh in ipairs(list) do
                    if doesVehicleExist and doesVehicleExist(veh) then
                        local okC, vx, vy, vz = pcall(getCarCoordinates, veh)
                        if okC and vx and vy and vz then
                            local dx, dy, dz = vx - myX, vy - myY, vz - myZ
                            local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
                            if dist < closestDist then
                                closestDist = dist
                                local okM, model = pcall(getCarModel, veh)
                                if okM and model then closestModel = model end
                            end
                        end
                    end
                end
                if closestModel and VEHICLE_NAMES[closestModel] then
                    return VEHICLE_NAMES[closestModel]
                end
            end
        end

        -- 3. Fallback: ambil dari pesan [Mechanic] You're now starts checking ...
        if Mech.lastVehicleName and Mech.lastVehicleName ~= "" then
            return Mech.lastVehicleName
        end

        return "Vehicle"
    end

    local function saveAutoRpIndex()
        ensureDir(AUTORP_DIR)
        local f = io.open(AUTORP_INDEX, "w")
        if not f then return end
        for _, rp in ipairs(Mech.autoRpList) do
            f:write(rp.filename .. "\n")
        end
        f:flush()
        f:close()
    end

    local function writeAutoRpFile(rp)
        ensureDir(AUTORP_DIR)
        local f = io.open(AUTORP_DIR .. rp.filename, "w")
        if not f then return false end
        f:write(tostring(rp.name or "") .. "\n")
        f:write(tostring(rp.mainCmd or "") .. "\n")
        f:write(tostring(tonumber(rp.delay) or 1500) .. "\n")
        f:write(tostring(rp.sequence or ""))
        f:flush()
        f:close()
        return true
    end

    local function syncUiFromSelectedRp()
        local rp = Mech.autoRpList[Mech.selectedRpIdx]
        if not rp then
            imgui.StrCopy(Mech.rpNameBuf, "")
            imgui.StrCopy(Mech.rpCmdBuf, "")
            Mech.rpDelayBuf[0] = 1500
            imgui.StrCopy(Mech.rpSeqBuf, "")
            return
        end
        imgui.StrCopy(Mech.rpNameBuf, tostring(rp.name or ""))
        imgui.StrCopy(Mech.rpCmdBuf, tostring(rp.mainCmd or ""))
        Mech.rpDelayBuf[0] = clamp(tonumber(rp.delay) or 1500, 100, 10000)
        imgui.StrCopy(Mech.rpSeqBuf, tostring(rp.sequence or ""))
    end

    local function loadAutoRpList()
        ensureDir(AUTORP_DIR)
        Mech.autoRpList = {}
        local seen = {}

        local function tryLoadFile(fn)
            local cleanFn = tostring(fn or ""):gsub("\r", "")
            fn = trim(cleanFn)
            if fn == "" or fn == "_index.txt" or not fn:match("%.txt$") or seen[fn] then
                return
            end
            local f = io.open(AUTORP_DIR .. fn, "r")
            if not f then return end
            seen[fn] = true
            local name = f:read("*l") or fn:gsub("%.txt$", "")
            local cmd = f:read("*l") or ""
            local delay = tonumber(f:read("*l")) or 1500
            local seqLines = {}
            for sl in f:lines() do
                local cleanLine = tostring(sl):gsub("\r", "")
                table.insert(seqLines, cleanLine)
            end
            f:close()
            table.insert(Mech.autoRpList, {
                filename = fn,
                name = trim(name),
                mainCmd = trim(cmd),
                delay = clamp(delay, 100, 10000),
                sequence = table.concat(seqLines, "\n"),
            })
        end

        -- 1. Baca dari _index.txt dulu (fallback utama untuk Android/MonetLoader)
        local idxFile = io.open(AUTORP_INDEX, "r")
        if idxFile then
            for line in idxFile:lines() do
                tryLoadFile(line)
            end
            idxFile:close()
        end

        -- 2. Scan langsung semua file .txt di folder autorp (Native lfs + fallback dir /b)
        local okLfs, lfs = pcall(require, "lfs")
        if okLfs and lfs and lfs.dir then
            local cleanDir = normDirNoSlash(AUTORP_DIR)
            local okIter, iter, dirObj = pcall(lfs.dir, cleanDir)
            if okIter and iter then
                for fn in iter, dirObj do
                    tryLoadFile(fn)
                end
            end
        elseif package.config and package.config:sub(1, 1) == "\\" and io.popen then
            local winDir = AUTORP_DIR:gsub("/", "\\")
            local p = io.popen('cmd /c dir /b "' .. winDir .. '*.txt" 2>nul')
            if p then
                for fn in p:lines() do
                    tryLoadFile(fn)
                end
                p:close()
            end
        end

        -- 3. Jika ada file yang ditemukan, sinkronkan _index.txt
        if #Mech.autoRpList > 0 then
            saveAutoRpIndex()
        else
            local def = {
                filename = "Repair Vehicle.txt",
                name = "Repair Vehicle",
                mainCmd = "reng",
                delay = 1500,
                sequence = "/me membuka kap mesin {vehicle} dan mengecek kondisinya.\n/me memperbaiki bagian {vehicle} dengan peralatan bengkel.\n/do Perbaikan pada {vehicle} selesai.",
            }
            if writeAutoRpFile(def) then
                table.insert(Mech.autoRpList, def)
                saveAutoRpIndex()
            end
        end

        Mech.rpStatus = string.format("Terbaca: %d | %s", #Mech.autoRpList, AUTORP_DIR)
        botNotify(string.format("{4DA6FF}[NekoHub Mech]{FFFFFF} AutoRP terbaca: %d | Path: %s", #Mech.autoRpList, AUTORP_DIR))

        Mech.selectedRpIdx = (#Mech.autoRpList > 0) and 1 or 0
        syncUiFromSelectedRp()
    end

    local function hasPlaceholder(seqText, def)
        for _, label in ipairs(def.labels) do
            if seqText:find("{" .. label .. "}", 1, true) then return true end
        end
        return false
    end

    local function getNextPlaceholder(seqText, choices)
        for _, def in ipairs(PLACEHOLDER_DEFS) do
            if not choices[def.key] and hasPlaceholder(seqText, def) then return def end
        end
        return nil
    end

    local function replacePlaceholders(text, choices)
        local result = tostring(text):gsub("{vehicle}", getNearestVehicleName())
        for _, def in ipairs(PLACEHOLDER_DEFS) do
            local val = choices and choices[def.key]
            if val then
                for _, label in ipairs(def.labels) do
                    result = result:gsub("{" .. label .. "}", val)
                end
            end
        end
        return result
    end

    local function executeRpSequence(seqText, delayMs, choices)
        if not lua_thread or not sampSendChat then return end
        local d = clamp(tonumber(delayMs) or 1500, 100, 10000)
        lua_thread.create(function()
            for line in tostring(seqText):gmatch("[^\r\n]+") do
                local t = trim(line)
                if t ~= "" then
                    local out = replacePlaceholders(t, choices or {})
                    pcall(sampSendChat, out)
                    wait(d)
                end
            end
        end)
    end

    local function advanceRpPrompt()
        if not Mech.pendingRp then Mech.pickerMode = nil; return end
        local nextDef = getNextPlaceholder(Mech.pendingRp.rp.sequence, Mech.pendingRp.choices)
        if nextDef then
            Mech.pendingRp.currentDef = nextDef
            Mech.pickerMode = "main"
        else
            local rp = Mech.pendingRp.rp
            local choices = Mech.pendingRp.choices
            Mech.pendingRp = nil
            Mech.pickerMode = nil
            executeRpSequence(rp.sequence, rp.delay, choices)
        end
    end

    local function startRpPrompt(rp)
        Mech.pendingRp = { rp = rp, choices = {}, currentDef = nil }
        advanceRpPrompt()
    end

    -- ============================================================
    -- KALKULATOR REPAIR & EKSPRESI
    -- ============================================================
    local function resolveRepairAlias(cmd)
        if not cmd:match("^f[ebt]+$") then return nil end
        local hasE = cmd:find("e", 1, true) ~= nil
        local hasB = cmd:find("b", 1, true) ~= nil
        local hasT = cmd:find("t", 1, true) ~= nil
        local canonical = "f" .. (hasE and "e" or "") .. (hasB and "b" or "") .. (hasT and "t" or "")
        return canonical, hasE, hasB, hasT
    end

    local function evalAtom(token)
        local t = trim(token):lower():gsub("^/+", "")
        if t == "" then return nil, "Token kosong" end

        local num = tonumber(t)
        if num then
            return { total = num, entries = {}, safe = {}, hasRepair = false }
        end

        local canonical, hasE, hasB, hasT = resolveRepairAlias(t)
        if canonical then
            if not Mech.serviceDetected then
                return nil, "Belum baca dialog Mech Service"
            end
            local total = 0
            local entries, safe = {}, {}
            local function addPart(flag, label, price)
                if not flag then return end
                if price > 0 then
                    total = total + price
                    table.insert(entries, { name = label, price = price, isRepair = true })
                else
                    table.insert(safe, label)
                end
            end
            addPart(hasE, "engine", Mech.lastPriceEngine)
            addPart(hasB, "body", Mech.lastPriceBody)
            addPart(hasT, "tire", Mech.lastPriceTire)
            return { total = total, entries = entries, safe = safe, hasRepair = (#entries > 0) }
        end

        local svc = SERVICE_MAP[t]
        if svc then
            local p = tonumber(Mech.prices[svc.key]) or 0
            return {
                total = p,
                entries = { { name = svc.name, price = p, isRepair = false } },
                safe = {},
                hasRepair = false,
            }
        end
        return nil, "Command tidak dikenal: " .. t
    end

    local function isMechExpression(lowerCmd)
        local body = lowerCmd:gsub("^/+", "")
        if body == "" or body:find("%s") then return false end
        -- Token pertama harus berupa alias repair atau nama service
        local first = body:match("^([a-z0-9]+)")
        if not first then return false end
        if not resolveRepairAlias(first) and not SERVICE_MAP[first] then return false end
        -- Pastikan hanya berisi karakter ekspresi kalkulator
        return body:match("^[a-z0-9%+%-%*%:%.]+$") ~= nil
    end

    local function evaluateExpression(expr)
        local body = trim(expr):lower():gsub("^/+", "")
        if body == "" then return nil, "Ekspresi kosong" end

        local tokens, ops = {}, {}
        local pos = 1
        while pos <= #body do
            local opPos = body:find("[%+%-%*%:]", pos)
            if opPos then
                table.insert(tokens, body:sub(pos, opPos - 1))
                table.insert(ops, body:sub(opPos, opPos))
                pos = opPos + 1
            else
                table.insert(tokens, body:sub(pos))
                break
            end
        end

        local firstRes, err = evalAtom(tokens[1] or "")
        if not firstRes then return nil, err end

        local total = firstRes.total
        local entries = firstRes.entries
        local safe = firstRes.safe
        local hasRepair = firstRes.hasRepair
        local hadOperator = (#ops > 0)

        for i = 1, #ops do
            local op = ops[i]
            local rhs, rErr = evalAtom(tokens[i + 1] or "")
            if not rhs then return nil, rErr end
            if op == "+" then
                total = total + rhs.total
                for _, e in ipairs(rhs.entries) do table.insert(entries, e) end
                for _, s in ipairs(rhs.safe) do table.insert(safe, s) end
                if rhs.hasRepair then hasRepair = true end
            elseif op == "-" then
                total = total - rhs.total
            elseif op == "*" then
                total = total * rhs.total
            elseif op == ":" then
                if math.abs(rhs.total) < 0.000001 then return nil, "Tidak bisa bagi 0" end
                total = total / rhs.total
            end
        end

        local displayTotal = hasRepair and math.ceil(total - 0.0000001) or total
        local names = {}
        for _, e in ipairs(entries) do table.insert(names, e.name) end
        local safeTxt = (#safe > 0) and (table.concat(safe, " & ") .. "nya masih aman") or ""
        local totalTxt = "$" .. fmtNum(displayTotal)

        local msg
        if not Mech.detailOutput[0] and math.abs(displayTotal) > 0.000001 then
            msg = totalTxt .. (safeTxt ~= "" and (", " .. safeTxt) or "")
        elseif #names == 0 then
            msg = (safeTxt ~= "") and (table.concat(safe, " & ") .. " masih aman") or ("totalnya " .. totalTxt)
        elseif hasRepair and not hadOperator and #names == 1 then
            msg = "fix " .. names[1] .. " aja " .. totalTxt .. (safeTxt ~= "" and (", " .. safeTxt) or "")
        elseif hasRepair then
            msg = "fix " .. table.concat(names, ", ") .. " totalnya " .. totalTxt .. (safeTxt ~= "" and (", " .. safeTxt) or "")
        else
            msg = table.concat(names, ", ") .. (hadOperator and " totalnya " or " ") .. totalTxt .. (safeTxt ~= "" and (", " .. safeTxt) or "")
        end

        return msg, nil
    end

    local function handleMechCommand(cmdText, forceLocal)
        local msg, err = evaluateExpression(cmdText)
        if not msg then
            Mech.lastCalcResult = "ERR: " .. tostring(err)
            botNotify("{FF5555}[NekoHub Mech]{FFFFFF} " .. tostring(err))
            return false
        end
        Mech.lastCalcResult = msg
        if (not forceLocal) and Mech.sendToChat[0] and sampSendChat then
            pcall(sampSendChat, msg)
        else
            botNotify("{4DA6FF}[NekoHub Mech]{FFFFFF} " .. msg)
        end
        return false
    end

    -- ============================================================
    -- PARSING DIALOG MECH SERVICE (ONSHOWDIALOG + POLLING SA-MP ADDON)
    -- ============================================================
    local function parseMechServiceDialog(title, text)
        local cleanTitle = stripColors(title or "")
        local cleanText = stripColors(text or "")
        if not cleanTitle:find("Mech Service", 1, true) and not cleanText:find("Engine Fix", 1, true) then
            return false
        end

        local eComp, bComp, tComp = 0, 0, 0
        local found = false
        for line in cleanText:gmatch("[^\r\n]+") do
            if line:find("Engine Fix", 1, true) then
                eComp = tonumber(line:match("(%d+)%s*Component")) or 0
                found = true
            elseif line:find("Body Fix", 1, true) then
                bComp = tonumber(line:match("(%d+)%s*Component")) or 0
                found = true
            elseif line:find("Tire Fix", 1, true) then
                tComp = tonumber(line:match("(%d+)%s*Component")) or 0
                found = true
            end
        end

        if not found then return false end
        Mech.lastCompEngine = eComp
        Mech.lastCompBody = bComp
        Mech.lastCompTire = tComp
        Mech.serviceDetected = true
        recalcLivePrices()

        local info = string.format(
            "{4DA6FF}[NekoHub Mech]{FFFFFF} Price check >> Engine: {55FF88}$%s{FFFFFF} (%d) | Body: {55FF88}$%s{FFFFFF} (%d) | Tire: {55FF88}$%s{FFFFFF} (%d)",
            fmtNum(Mech.lastPriceEngine), eComp,
            fmtNum(Mech.lastPriceBody), bComp,
            fmtNum(Mech.lastPriceTire), tComp
        )
        botNotify(info)
        return true
    end

    function Mech.handleShowDialog(dialogId, style, title, button1, button2, text)
        if not Mech.enabled then return nil end
        local ok = parseMechServiceDialog(title, text)
        if ok then
            Mech.lastPollSig = tostring(title or "") .. "|" .. tostring(text or "")
        end
        -- Selalu return nil agar dialog tetap tampil normal di layar
        return nil
    end

    function Mech.tick()
        if not Mech.enabled then return end
        local now = os.clock()
        if (now - Mech.lastPollAt) < 0.25 then return end
        Mech.lastPollAt = now

        -- Polling dialog langsung (SA-MP Addon Bypass)
        if not sampIsDialogActive then return end
        local okAct, active = pcall(sampIsDialogActive)
        if not okAct or not active then
            Mech.lastPollSig = ""
            return
        end
        local title, text = "", ""
        if sampGetDialogCaption then
            local okT, t = pcall(sampGetDialogCaption)
            if okT and t then title = tostring(t) end
        end
        if sampGetDialogText then
            local okX, x = pcall(sampGetDialogText)
            if okX and x then text = tostring(x) end
        end
        local sig = title .. "|" .. text
        if sig == Mech.lastPollSig or text == "" then return end
        if parseMechServiceDialog(title, text) then
            Mech.lastPollSig = sig
        end
    end

    -- ============================================================
    -- EVENT HOOKS: SERVER MESSAGE, COMMAND, CHAT
    -- ============================================================
    function Mech.onServerMessage(color, text)
        if not Mech.enabled then return end
        local clean = stripColors(text or "")

        local checkedVeh = clean:match("%[Mechanic%]%s*You're now starts checking%s+(.+)$")
            or clean:match("%[Mechanic%]%s*Your%s+(.-)%s+is on process checked")
        if checkedVeh then
            checkedVeh = trim(checkedVeh)
            if checkedVeh ~= "" then
                Mech.lastVehicleName = checkedVeh
            end
        end

        if not clean:match("^%s*%[Workshop%]") then return end

        if Mech.autoLogComp[0] and clean:find("You've used", 1, true) and clean:find("component", 1, true) and clean:find("from Workshop", 1, true) then
            local val = tonumber(clean:match("(%d+)%s*component"))
            if val and val > 0 then
                Mech.totalLoggedComp = Mech.totalLoggedComp + val
                table.insert(Mech.historyLog, string.format("[%s] Used: %d components", os.date("%H:%M:%S"), val))
                Mech.logsDirty = true
                saveLogs()
                botNotify("{4DA6FF}[NekoHub Mech]{FFFFFF} Auto-log: +" .. val .. " components")
            end
        end

        if Mech.autoLogMat[0] and clean:find("You've used", 1, true) and clean:find("material", 1, true) and clean:find("from Workshop", 1, true) then
            local val = tonumber(clean:match("(%d+)%s*material"))
            if val and val > 0 then
                Mech.totalLoggedMat = Mech.totalLoggedMat + val
                table.insert(Mech.historyLog, string.format("[%s] Used: %d materials", os.date("%H:%M:%S"), val))
                Mech.logsDirty = true
                saveLogs()
                botNotify("{4DA6FF}[NekoHub Mech]{FFFFFF} Auto-log: +" .. val .. " materials")
            end
        end
    end

    function Mech.onSendCommand(command)
        if not Mech.enabled then return end
        local clean = trim(command or ""):lower()
        if clean:sub(1, 1) ~= "/" then clean = "/" .. clean end
        if isMechExpression(clean) then
            return handleMechCommand(clean, false)
        end
    end

    function Mech.onSendChat(text)
        if not Mech.enabled then return end
        local msg = trim(text or "")
        if msg == "" then return end
        for _, rp in ipairs(Mech.autoRpList) do
            if rp.mainCmd ~= "" and msg == rp.mainCmd then
                local needsPrompt = false
                for _, def in ipairs(PLACEHOLDER_DEFS) do
                    if hasPlaceholder(rp.sequence, def) then needsPrompt = true; break end
                end
                if needsPrompt then
                    startRpPrompt(rp)
                    botNotify("{4DA6FF}[NekoHub Mech]{FFFFFF} Buka tab MECH > AUTORP untuk memilih placeholder.")
                else
                    executeRpSequence(rp.sequence, rp.delay, {})
                end
                return false
            end
        end
    end

    -- ============================================================
    -- TEXTURE LOADER AMAN (LAZY, TANPA CRASH JIKA PNG HILANG)
    -- ============================================================
    local function ensureTexturesLoaded()
        if Mech.texturesLoaded then return end
        Mech.texturesLoaded = true
        if not imgui.CreateTextureFromFile then return end

        for _, w in ipairs(WHEELS) do
            local p = RES_WHEELS_DIR .. w.file
            if fileExists(p) then
                local ok, tex = pcall(imgui.CreateTextureFromFile, p)
                w.texture = ok and tex or nil
            else
                w.texture = nil
            end
        end
        for _, car in ipairs(PAINTJOB_CARS) do
            car.textures = {}
            local slug = car.name:lower():gsub(" ", "_")
            for _, pid in ipairs(car.pjs) do
                local p = RES_PJ_DIR .. slug .. "_" .. pid .. ".png"
                if fileExists(p) then
                    local ok, tex = pcall(imgui.CreateTextureFromFile, p)
                    car.textures[pid] = ok and tex or nil
                else
                    car.textures[pid] = nil
                end
            end
        end
    end

    -- ============================================================
    -- UI NATIVE NEKOHUB (6 SUB-TAB, TANPA MONKEY-PATCH GLOBAL)
    -- ============================================================
    local function drawRepairTab()
        imgui.TextColored(imgui.ImVec4(1.0, 0.38, 0.68, 1.0), "KALKULATOR & PRICE CHECK")
        imgui.Checkbox("Kirim hasil /fe /fb /ft langsung ke chat##m_sc", Mech.sendToChat)
        if itemEditFinished() then Config.markDirty() end
        imgui.Checkbox("Tampilkan detail teks (OFF = hanya $total)##m_do", Mech.detailOutput)
        if itemEditFinished() then Config.markDirty() end

        imgui.Separator()
        if Mech.serviceDetected then
            imgui.TextColored(imgui.ImVec4(0.35, 1.0, 0.55, 1.0), string.format("Engine: $%s (%d comp)", fmtNum(Mech.lastPriceEngine), Mech.lastCompEngine))
            imgui.TextColored(imgui.ImVec4(0.35, 1.0, 0.55, 1.0), string.format("Body  : $%s (%d comp)", fmtNum(Mech.lastPriceBody), Mech.lastCompBody))
            imgui.TextColored(imgui.ImVec4(0.35, 1.0, 0.55, 1.0), string.format("Tire  : $%s (%d comp)", fmtNum(Mech.lastPriceTire), Mech.lastCompTire))
        else
            imgui.TextDisabled("Belum ada dialog Mech Service terbaca.")
        end

        imgui.Spacing()
        local sp = imgui.GetStyle().ItemSpacing.x
        local bw = (imgui.GetContentRegionAvail().x - sp * 3) / 4
        if imgui.Button("/fe##m_fe", imgui.ImVec2(bw, 26 * AL_DPI_SCALE)) then handleMechCommand("/fe", false) end
        imgui.SameLine()
        if imgui.Button("/fb##m_fb", imgui.ImVec2(bw, 26 * AL_DPI_SCALE)) then handleMechCommand("/fb", false) end
        imgui.SameLine()
        if imgui.Button("/ft##m_ft", imgui.ImVec2(bw, 26 * AL_DPI_SCALE)) then handleMechCommand("/ft", false) end
        imgui.SameLine()
        if imgui.Button("/feb##m_feb", imgui.ImVec2(bw, 26 * AL_DPI_SCALE)) then handleMechCommand("/feb", false) end

        local bw2 = (imgui.GetContentRegionAvail().x - sp * 2) / 3
        if imgui.Button("/fet##m_fet", imgui.ImVec2(bw2, 26 * AL_DPI_SCALE)) then handleMechCommand("/fet", false) end
        imgui.SameLine()
        if imgui.Button("/fbt##m_fbt", imgui.ImVec2(bw2, 26 * AL_DPI_SCALE)) then handleMechCommand("/fbt", false) end
        imgui.SameLine()
        if imgui.Button("/febt##m_febt", imgui.ImVec2(bw2, 26 * AL_DPI_SCALE)) then handleMechCommand("/febt", false) end

        imgui.Spacing()
        imgui.TextDisabled("Tes ekspresi (contoh: /feb+spoiler, /wheels*2):")
        imgui.SetNextItemWidth(imgui.GetContentRegionAvail().x - 70 * AL_DPI_SCALE)
        imgui.InputText("##m_expr", Mech.manualExprBuf, 96)
        imgui.SameLine()
        if imgui.Button("HITUNG##m_calc", imgui.ImVec2(62 * AL_DPI_SCALE, 0)) then
            local expr = ffi.string(Mech.manualExprBuf)
            handleMechCommand(expr, true)
        end
        imgui.TextDisabled("Hasil: " .. shortText(Mech.lastCalcResult, 46))
    end

    local function drawPricesTab()
        imgui.TextColored(imgui.ImVec4(1.0, 0.38, 0.68, 1.0), "DAFTAR HARGA (AUTO-SAVE)")
        imgui.BeginChild("##m_prices_scroll", imgui.ImVec2(-1, 250 * AL_DPI_SCALE), true)
        local lastCat = ""
        for _, item in ipairs(PRICE_SCHEMA) do
            if item.cat ~= lastCat then
                lastCat = item.cat
                imgui.TextColored(imgui.ImVec4(0.45, 0.90, 1.0, 1.0), "[" .. lastCat .. "]")
            end
            imgui.SetNextItemWidth(110 * AL_DPI_SCALE)
            if imgui.InputFloat(item.label .. "##mp_" .. item.key, Mech.priceBuf[item.key], 0, 0, "%.1f") then
                local v = Mech.priceBuf[item.key][0]
                if v < 0 then v = 0 end
                Mech.prices[item.key] = v
                recalcLivePrices()
                Config.markDirty()
            end
        end
        imgui.EndChild()
    end

    local function drawLogsTab()
        imgui.TextColored(imgui.ImVec4(1.0, 0.38, 0.68, 1.0), "AUTO DETECT LOG & DUTY CALC")
        if imgui.Checkbox("Auto Detect Component##m_alc", Mech.autoLogComp) then Config.markDirty() end
        if imgui.Checkbox("Auto Detect Material##m_alm", Mech.autoLogMat) then Config.markDirty() end
        imgui.Text(string.format("Total Log: %d Comp | %d Mat", Mech.totalLoggedComp, Mech.totalLoggedMat))

        local sp = imgui.GetStyle().ItemSpacing.x
        local bw = (imgui.GetContentRegionAvail().x - sp) / 2
        if imgui.Button("EXPORT TXT##m_exp", imgui.ImVec2(bw, 26 * AL_DPI_SCALE)) then exportLogsToTxt() end
        imgui.SameLine()
        if imgui.Button("RESET LOG##m_rlog", imgui.ImVec2(bw, 26 * AL_DPI_SCALE)) then
            Mech.totalLoggedComp = 0
            Mech.totalLoggedMat = 0
            Mech.historyLog = {}
            saveLogs()
            Mech.lastExportStatus = "Log direset"
        end
        imgui.TextDisabled("Status: " .. shortText(Mech.lastExportStatus, 40))

        imgui.Separator()
        imgui.TextColored(imgui.ImVec4(0.45, 0.90, 1.0, 1.0), "KALKULATOR DUTY MANUAL")
        imgui.SetNextItemWidth(120 * AL_DPI_SCALE)
        imgui.InputInt("Component##m_dc", Mech.dutyComp)
        imgui.SetNextItemWidth(120 * AL_DPI_SCALE)
        if imgui.InputFloat("Harga/Comp##m_dcr", Mech.dutyCompRate, 0, 0, "%.2f") then Config.markDirty() end
        imgui.SetNextItemWidth(120 * AL_DPI_SCALE)
        imgui.InputInt("Material##m_dm", Mech.dutyMat)
        imgui.SetNextItemWidth(120 * AL_DPI_SCALE)
        if imgui.InputFloat("Harga/Mat##m_dmr", Mech.dutyMatRate, 0, 0, "%.2f") then Config.markDirty() end
        imgui.SetNextItemWidth(120 * AL_DPI_SCALE)
        imgui.InputInt("Deposit ($)##m_dd", Mech.dutyDeposit)

        local totalModal = (Mech.dutyComp[0] * Mech.dutyCompRate[0]) + (Mech.dutyMat[0] * Mech.dutyMatRate[0])
        local net = Mech.dutyDeposit[0] - totalModal
        imgui.TextColored(imgui.ImVec4(0.35, 1.0, 0.55, 1.0), string.format("Modal: $%s | Selisih: $%s", fmtNum(totalModal), fmtNum(net)))

        imgui.Separator()
        imgui.TextDisabled("Riwayat Terbaru (" .. tostring(#Mech.historyLog) .. "):")
        imgui.BeginChild("##m_loghist", imgui.ImVec2(-1, 90 * AL_DPI_SCALE), true)
        for i = #Mech.historyLog, math.max(1, #Mech.historyLog - 29), -1 do
            imgui.TextDisabled(Mech.historyLog[i])
        end
        imgui.EndChild()
    end

    local function drawWheelsTab()
        ensureTexturesLoaded()
        imgui.TextColored(imgui.ImVec4(1.0, 0.38, 0.68, 1.0), "PREVIEW VELG (17)")
        imgui.SetNextItemWidth(-1)
        imgui.InputTextWithHint("##m_ws", "Cari nama velg...", Mech.wheelSearch, 64)
        local query = trim(ffi.string(Mech.wheelSearch)):lower()

        imgui.BeginChild("##m_wlist", imgui.ImVec2(-1, 240 * AL_DPI_SCALE), true)
        local imgSz = 96 * AL_DPI_SCALE
        for _, w in ipairs(WHEELS) do
            if query == "" or w.name:lower():find(query, 1, true) then
                imgui.TextColored(imgui.ImVec4(1.0, 0.85, 0.45, 1.0), w.name)
                if w.texture then
                    pcall(imgui.Image, w.texture, imgui.ImVec2(imgSz, imgSz))
                else
                    imgui.TextDisabled("[Gambar tidak ditemukan: " .. w.file .. "]")
                end
                imgui.Separator()
            end
        end
        imgui.EndChild()
    end

    local function drawPaintjobTab()
        ensureTexturesLoaded()
        imgui.TextColored(imgui.ImVec4(1.0, 0.38, 0.68, 1.0), "PREVIEW PAINTJOB (36)")
        imgui.SetNextItemWidth(-1)
        imgui.InputTextWithHint("##m_ps", "Cari nama mobil...", Mech.pjSearch, 64)
        local query = trim(ffi.string(Mech.pjSearch)):lower()

        imgui.BeginChild("##m_plist", imgui.ImVec2(-1, 240 * AL_DPI_SCALE), true)
        for _, car in ipairs(PAINTJOB_CARS) do
            if query == "" or car.name:lower():find(query, 1, true) then
                imgui.TextColored(imgui.ImVec4(0.45, 0.90, 1.0, 1.0), car.name)
                for _, pid in ipairs(car.pjs) do
                    imgui.TextDisabled("Paintjob ID " .. tostring(pid))
                    local tex = car.textures and car.textures[pid]
                    if tex then
                        pcall(imgui.Image, tex, imgui.ImVec2(140 * AL_DPI_SCALE, 84 * AL_DPI_SCALE))
                    else
                        local fname = car.name:lower():gsub(" ", "_") .. "_" .. pid .. ".png"
                        imgui.TextDisabled("[Gambar tidak ditemukan: " .. fname .. "]")
                    end
                end
                imgui.Separator()
            end
        end
        imgui.EndChild()
    end

    local function drawAutoRpTab()
        imgui.TextColored(imgui.ImVec4(1.0, 0.38, 0.68, 1.0), "AUTORP MANAGER (TANPA LOCK)")

        if imgui.Button("REFRESH LIST##m_rpref", imgui.ImVec2(-1, 22 * AL_DPI_SCALE)) then
            local ok, err = pcall(loadAutoRpList)
            if not ok then
                Mech.rpStatus = "ERR: " .. tostring(err)
                botNotify("{FF4444}[NekoHub Mech ERR]{FFFFFF} " .. tostring(err))
            end
        end

        -- Panel pilihan placeholder jika ada AutoRP interaktif yang sedang menunggu
        if Mech.pendingRp and Mech.pickerMode then
            imgui.BeginChild("##m_rp_picker", imgui.ImVec2(-1, 155 * AL_DPI_SCALE), true)
            if Mech.pickerMode == "wheel" then
                imgui.TextColored(imgui.ImVec4(1.0, 0.78, 0.28, 1.0), "Pilih Nama Velg:")
                for _, wn in ipairs(SORTED_WHEEL_NAMES) do
                    if imgui.Button(wn .. "##mw_" .. wn, imgui.ImVec2(-1, 22 * AL_DPI_SCALE)) then
                        Mech.pendingRp.choices[Mech.pendingRp.currentDef.key] = wn
                        advanceRpPrompt()
                        break
                    end
                end
            elseif Mech.pickerMode == "remove_mod" then
                imgui.TextColored(imgui.ImVec4(1.0, 0.78, 0.28, 1.0), "Pilih Modification yang Dihapus:")
                for _, rn in ipairs(REMOVABLE_MODS) do
                    if imgui.Button(rn .. "##mrm_" .. rn, imgui.ImVec2(-1, 22 * AL_DPI_SCALE)) then
                        Mech.pendingRp.choices[Mech.pendingRp.currentDef.key] = rn
                        advanceRpPrompt()
                        break
                    end
                end
            elseif Mech.pendingRp.currentDef then
                local def = Mech.pendingRp.currentDef
                imgui.TextColored(imgui.ImVec4(1.0, 0.78, 0.28, 1.0), def.title)
                for _, opt in ipairs(def.options) do
                    if imgui.Button(opt[1] .. "##mopt_" .. opt[1], imgui.ImVec2(-1, 22 * AL_DPI_SCALE)) then
                        if opt[2] == "__WHEEL__" then
                            Mech.pickerMode = "wheel"
                        elseif opt[2] == "__REMOVE_MOD__" then
                            Mech.pickerMode = "remove_mod"
                        else
                            Mech.pendingRp.choices[def.key] = opt[2]
                            advanceRpPrompt()
                        end
                        break
                    end
                end
            end
            if imgui.Button("BATALKAN##m_rpp_cancel", imgui.ImVec2(-1, 22 * AL_DPI_SCALE)) then
                Mech.pendingRp = nil
                Mech.pickerMode = nil
            end
            imgui.EndChild()
            imgui.Spacing()
        end

        imgui.BeginChild("##m_rplist", imgui.ImVec2(-1, 88 * AL_DPI_SCALE), true)
        for i, rp in ipairs(Mech.autoRpList) do
            local sel = (i == Mech.selectedRpIdx)
            local lbl = string.format("%s [%s]##mrp_%d", rp.name, rp.mainCmd ~= "" and rp.mainCmd or "-", i)
            if drawSelectButton(lbl, sel, -1, 22) then
                Mech.selectedRpIdx = i
                syncUiFromSelectedRp()
            end
        end
        imgui.EndChild()

        local sp = imgui.GetStyle().ItemSpacing.x
        local bw = (imgui.GetContentRegionAvail().x - sp * 2) / 3
        if imgui.Button("BARU##m_rpnew", imgui.ImVec2(bw, 24 * AL_DPI_SCALE)) then
            local n = #Mech.autoRpList + 1
            local item = {
                filename = sanitizeFileName("Sequence_" .. n) .. ".txt",
                name = "Sequence " .. n,
                mainCmd = "rp" .. n,
                delay = 1500,
                sequence = "/me memperbaiki {vehicle}.",
            }
            if writeAutoRpFile(item) then
                table.insert(Mech.autoRpList, item)
                Mech.selectedRpIdx = #Mech.autoRpList
                saveAutoRpIndex()
                syncUiFromSelectedRp()
                Mech.rpStatus = "Sequence baru dibuat"
            end
        end
        imgui.SameLine()
        if imgui.Button("SIMPAN##m_rpsave", imgui.ImVec2(bw, 24 * AL_DPI_SCALE)) then
            local rp = Mech.autoRpList[Mech.selectedRpIdx]
            if rp then
                local oldFn = rp.filename
                rp.name = trim(ffi.string(Mech.rpNameBuf))
                if rp.name == "" then rp.name = "Sequence" end
                rp.mainCmd = trim(ffi.string(Mech.rpCmdBuf))
                rp.delay = clamp(Mech.rpDelayBuf[0], 100, 10000)
                rp.sequence = ffi.string(Mech.rpSeqBuf)
                rp.filename = sanitizeFileName(rp.name) .. ".txt"
                if oldFn ~= rp.filename then pcall(os.remove, AUTORP_DIR .. oldFn) end
                if writeAutoRpFile(rp) then
                    saveAutoRpIndex()
                    Mech.rpStatus = "Tersimpan: " .. rp.name
                else
                    Mech.rpStatus = "Gagal simpan file"
                end
            end
        end
        imgui.SameLine()
        if imgui.Button("HAPUS##m_rpdel", imgui.ImVec2(bw, 24 * AL_DPI_SCALE)) then
            local rp = Mech.autoRpList[Mech.selectedRpIdx]
            if rp then
                pcall(os.remove, AUTORP_DIR .. rp.filename)
                table.remove(Mech.autoRpList, Mech.selectedRpIdx)
                saveAutoRpIndex()
                Mech.selectedRpIdx = (#Mech.autoRpList > 0) and 1 or 0
                syncUiFromSelectedRp()
                Mech.rpStatus = "Sequence dihapus"
            end
        end

        imgui.SetNextItemWidth(-1)
        imgui.InputTextWithHint("##m_rpn", "Nama sequence", Mech.rpNameBuf, 64)
        imgui.SetNextItemWidth(140 * AL_DPI_SCALE)
        imgui.InputTextWithHint("##m_rpc", "Trigger (cth: reng)", Mech.rpCmdBuf, 48)
        imgui.SameLine()
        imgui.SetNextItemWidth(-1)
        imgui.InputInt("ms##m_rpd", Mech.rpDelayBuf)
        imgui.InputTextMultiline("##m_rps", Mech.rpSeqBuf, 1024, imgui.ImVec2(-1, 80 * AL_DPI_SCALE))
        imgui.TextDisabled("Placeholder: {vehicle} {mc} {el} {bl} {ftl} {nl} {remove}")

        local selRp = Mech.autoRpList[Mech.selectedRpIdx]
        if selRp and imgui.Button("TES JALANKAN##m_rprun", imgui.ImVec2(-1, 24 * AL_DPI_SCALE)) then
            local hasP = false
            for _, def in ipairs(PLACEHOLDER_DEFS) do
                if hasPlaceholder(selRp.sequence, def) then hasP = true; break end
            end
            if hasP then startRpPrompt(selRp) else executeRpSequence(selRp.sequence, selRp.delay, {}) end
        end
        imgui.TextDisabled("Status: " .. shortText(Mech.rpStatus, 46))
    end

    function Mech.drawTab()
        local statusCol = Mech.enabled and imgui.ImVec4(0.35, 1.0, 0.55, 1.0) or imgui.ImVec4(1.0, 0.35, 0.40, 1.0)
        imgui.TextColored(statusCol, Mech.enabled and "● MECHANIC: ON (Manual)" or "○ MECHANIC: OFF (Manual)")
        if imgui.Button(Mech.enabled and "MATIKAN MECHANIC##m_tog" or "NYALAKAN MECHANIC##m_tog", imgui.ImVec2(-1, 28 * AL_DPI_SCALE)) then
            Mech.toggle()
        end
        imgui.Spacing()

        local sp = imgui.GetStyle().ItemSpacing.x
        local w3 = (imgui.GetContentRegionAvail().x - sp * 2) / 3
        if drawSelectButton("REPAIR##mt1", Mech.activeTab == 1, w3, 24) then Mech.activeTab = 1 end
        imgui.SameLine()
        if drawSelectButton("PRICES##mt2", Mech.activeTab == 2, w3, 24) then Mech.activeTab = 2 end
        imgui.SameLine()
        if drawSelectButton("LOGS##mt3", Mech.activeTab == 3, w3, 24) then Mech.activeTab = 3 end

        if drawSelectButton("WHEELS##mt4", Mech.activeTab == 4, w3, 24) then Mech.activeTab = 4 end
        imgui.SameLine()
        if drawSelectButton("PAINT##mt5", Mech.activeTab == 5, w3, 24) then Mech.activeTab = 5 end
        imgui.SameLine()
        if drawSelectButton("AUTORP##mt6", Mech.activeTab == 6, w3, 24) then Mech.activeTab = 6 end

        imgui.Separator()
        imgui.Spacing()

        if Mech.activeTab == 1 then
            drawRepairTab()
        elseif Mech.activeTab == 2 then
            drawPricesTab()
        elseif Mech.activeTab == 3 then
            drawLogsTab()
        elseif Mech.activeTab == 4 then
            drawWheelsTab()
        elseif Mech.activeTab == 5 then
            drawPaintjobTab()
        else
            drawAutoRpTab()
        end
    end

    -- Muat data lokal saat modul diinisialisasi
    pcall(loadLogs)
    local okRp, errRp = pcall(loadAutoRpList)
    if not okRp then
        Mech.rpStatus = "ERR: " .. tostring(errRp)
        botNotify("{FF4444}[NekoHub Mech ERR]{FFFFFF} " .. tostring(errRp))
    end

    return Mech
end
