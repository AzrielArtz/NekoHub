-- nekohub/sweep.lua
-- Modul 2: Auto Sweeper v1.1 (mandiri pakai ctx.Math)
return function(ctx)
    local imgui = ctx.imgui
    local ffi = ctx.ffi
    local AL_DPI_SCALE = ctx.dpi
    local Math = ctx.Math
    local clamp, shortText = ctx.clamp, ctx.shortText
    local itemEditFinished, drawSelectButton = ctx.itemEditFinished, ctx.drawSelectButton
    local Config = ctx.Config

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

        activeCP = nil, lastCPPos = nil, segStartX = nil, segStartY = nil, segStartVer = -1,
        cpVersion = 0, lastDrivenVersion = -1, lastTargetSource = "-",
        statusText = "IDLE", lastAiLog = "-", cpCompleted = 0, currentVehModel = 0,
        currentDist = 0, currentSpeedKmh = 0, activeLimitMs = 14, turnStateLabel = "LURUS",
        lastUpcomingAngle = 0, lastAppliedLaneOff = 0,
        lastMoveCheckTime = 0, lastCheckX = 0, lastCheckY = 0, stuckPhase = 0, stuckTimer = 0, stuckDir = -128, stuckCount = 0,
        lastTaskIssueTime = 0, isTaskActive = false,
        finalGlideActive = false, finalGlideVersion = -1,
        sharpTurnActive = false, sharpTurnVersion = -1, sharpTurnStartTime = 0, sharpTurnCooldownUntil = 0,
        lastYawHeading = nil, lastYawTime = 0, smoothedYawRate = 0, turnHoldUntil = 0,
        lastAppliedCruiseMs = -1, lastCruiseApplyTime = 0,
        pendingClearTask = false, pendingForceRetask = false, pendingResetCP = false, pendingBrakeUntil = 0,
        lastTickAt = 0, errCount = 0, lastErr = "-"
    }

    function Sweep.getConfigLines()
        local dm = (Sweep.driveMode == 2) and 2 or 1
        local ds = (Sweep.drivingStyle == 0 or Sweep.drivingStyle == 2 or Sweep.drivingStyle == 4) and Sweep.drivingStyle or 4
        return {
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
        }
    end

    function Sweep.loadConfig(p)
        Sweep.enabled = false
        if p.sweep_drive_mode then Sweep.driveMode = ctx.parseIntClamped(p.sweep_drive_mode, 1, 1, 2) end
        if p.sweep_driving_style then
            local ds = ctx.parseIntClamped(p.sweep_driving_style, 4, 0, 4)
            Sweep.drivingStyle = (ds == 0 or ds == 2 or ds == 4) and ds or 4
        end
        if p.sweep_only_sweeper then Sweep.onlySweeper[0] = ctx.parseBoolStr(p.sweep_only_sweeper, true) end
        if p.sweep_anti_stuck then Sweep.antiStuck[0] = ctx.parseBoolStr(p.sweep_anti_stuck, true) end
        if p.sweep_use_map_wp then Sweep.useMapWaypoint[0] = ctx.parseBoolStr(p.sweep_use_map_wp, false) end
        if p.sweep_auto_corner then Sweep.autoCornerSpeed[0] = ctx.parseBoolStr(p.sweep_auto_corner, true) end
        if p.sweep_sharp_turn then Sweep.sharpTurnMode[0] = ctx.parseBoolStr(p.sweep_sharp_turn, true) end
        if p.sweep_right_lane then Sweep.rightLane[0] = ctx.parseBoolStr(p.sweep_right_lane, true) end
        if p.sweep_speed then Sweep.speedSlider[0] = ctx.parseIntClamped(p.sweep_speed, 14, 6, 30) end
        if p.sweep_corner_pct then Sweep.cornerPctSlider[0] = ctx.parseIntClamped(p.sweep_corner_pct, 45, 25, 75) end
        if p.sweep_lane_offset_dm then Sweep.laneOffsetDm[0] = ctx.parseIntClamped(p.sweep_lane_offset_dm, 22, 5, 40) end
        if p.sweep_glide_dist then Sweep.glideDist[0] = ctx.parseIntClamped(p.sweep_glide_dist, 10, 5, 16) end
        Sweep.activeLimitMs = Sweep.speedSlider[0]
    end

    function Sweep.resetConfig()
        Sweep.driveMode, Sweep.drivingStyle = 1, 4
        Sweep.onlySweeper[0], Sweep.antiStuck[0], Sweep.useMapWaypoint[0] = true, true, false
        Sweep.autoCornerSpeed[0], Sweep.sharpTurnMode[0], Sweep.rightLane[0] = true, true, true
        Sweep.speedSlider[0], Sweep.cornerPctSlider[0], Sweep.laneOffsetDm[0], Sweep.glideDist[0] = 14, 45, 22, 10
        Sweep.activeLimitMs = 14
    end

    function Sweep.releaseDriveKeys()
        if not setGameKeyState then return end
        pcall(setGameKeyState, 0, 0); pcall(setGameKeyState, 14, 0); pcall(setGameKeyState, 16, 0)
    end

    function Sweep.safeClearTasks()
        Sweep.releaseDriveKeys()
        if Sweep.isTaskActive and clearCharTasks then pcall(clearCharTasks, PLAYER_PED) end
        Sweep.isTaskActive = false
    end

    function Sweep.resetMotionState()
        Sweep.finalGlideActive, Sweep.finalGlideVersion = false, -1
        Sweep.sharpTurnActive, Sweep.sharpTurnVersion, Sweep.sharpTurnStartTime, Sweep.sharpTurnCooldownUntil = false, -1, 0, 0
        Sweep.lastYawHeading, Sweep.lastYawTime, Sweep.smoothedYawRate, Sweep.turnHoldUntil = nil, 0, 0, 0
        Sweep.lastAppliedCruiseMs, Sweep.lastCruiseApplyTime = -1, 0
        Sweep.turnStateLabel, Sweep.lastUpcomingAngle, Sweep.lastAppliedLaneOff = "LURUS", 0, 0
    end

    function Sweep.toggle()
        Sweep.enabled = not Sweep.enabled
        Sweep.lastDrivenVersion = -1
        Sweep.resetMotionState()
        if Sweep.enabled then
            ctx.stopOtherDrive("sweep")
            Sweep.cpCompleted, Sweep.stuckCount, Sweep.stuckPhase = 0, 0, 0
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
        if Sweep.enabled then Sweep.toggle() end
    end

    function Sweep.handleNewCheckpoint(x, y, z, radius, kind, nx, ny, nz)
        if not Math.isValidCoord(x, y, z) then return end
        local validNext = Math.isValidCoord(nx, ny, nz) and (Math.dist2d(x, y, nx, ny) > 2.0)
        local isDiff = (not Sweep.activeCP) or (Math.dist2d(Sweep.activeCP.x, Sweep.activeCP.y, x, y) > 1.0)
        if isDiff then
            if Sweep.activeCP then
                Sweep.lastCPPos = { x = Sweep.activeCP.x, y = Sweep.activeCP.y }
                if Sweep.enabled and Sweep.lastDrivenVersion >= 0 then Sweep.cpCompleted = Sweep.cpCompleted + 1 end
            end
            if Sweep.lastCPPos and Math.dist2d(Sweep.lastCPPos.x, Sweep.lastCPPos.y, x, y) <= 200.0 then
                Sweep.segStartX, Sweep.segStartY = Sweep.lastCPPos.x, Sweep.lastCPPos.y
            else
                Sweep.segStartX, Sweep.segStartY = nil, nil
            end
        end
        Sweep.activeCP = { x = x, y = y, z = z, radius = tonumber(radius) or 4.0, kind = kind, nx = validNext and nx or nil, ny = validNext and ny or nil, nz = validNext and nz or nil }
        if isDiff then
            Sweep.cpVersion = Sweep.cpVersion + 1
            Sweep.segStartVer = Sweep.cpVersion
            Sweep.finalGlideActive, Sweep.sharpTurnActive, Sweep.pendingForceRetask = false, false, true
        end
    end

    function Sweep.handleDisableCheckpoint(kind)
        if Sweep.activeCP and Sweep.activeCP.kind == kind then
            Sweep.lastCPPos = { x = Sweep.activeCP.x, y = Sweep.activeCP.y }
            Sweep.activeCP = nil
            if Sweep.enabled then Sweep.cpCompleted = Sweep.cpCompleted + 1 end
            Sweep.lastDrivenVersion = -1
            Sweep.resetMotionState()
            Sweep.pendingClearTask = true
        end
    end

    local function issueDriveTask(car, tx, ty, tz, speedMs, style)
        if not car or not doesVehicleExist(car) then return false end
        local model = getCarModel and getCarModel(car) or 0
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
        return false
    end

    local function applyDirectSteer(car, cx, cy, aimX, aimY, targetSpdMs, curSpeedMs, sharpMode)
        if not setGameKeyState or not getCarHeading then return 0 end
        local diff = Math.angleDiff(Math.headingToCoord(cx, cy, aimX, aimY), getCarHeading(car))
        local absDiff = math.abs(diff)
        local steer = 0
        local thresh = sharpMode and 2.5 or 6.0
        if absDiff > thresh then
            local mag = absDiff < 20 and clamp(math.floor(38 + absDiff * 4.5), 38, 128) or 128
            steer = (diff > 0) and -mag or mag
        end
        local gas, brake = 0, 0
        if curSpeedMs > targetSpdMs + 1.5 then brake = 220 elseif curSpeedMs < targetSpdMs then gas = 255 end
        pcall(setGameKeyState, 0, steer); pcall(setGameKeyState, 16, gas); pcall(setGameKeyState, 14, brake)
        return absDiff
    end

    function Sweep.tick()
        local now = os.clock()
        if Sweep.pendingResetCP then
            Sweep.pendingResetCP = false
            Sweep.activeCP, Sweep.lastCPPos, Sweep.segStartX, Sweep.segStartY = nil, nil, nil, nil
            Sweep.lastDrivenVersion, Sweep.lastTargetSource, Sweep.stuckPhase = -1, "-", 0
            Sweep.resetMotionState(); Sweep.safeClearTasks(); Sweep.statusText = "CP direset"
        end
        if Sweep.pendingClearTask then Sweep.pendingClearTask = false; Sweep.safeClearTasks() end
        if not Sweep.enabled and Sweep.pendingBrakeUntil > 0 then
            if now < Sweep.pendingBrakeUntil and not ctx.isOtherDriveEnabled("sweep") and isCharInAnyCar(PLAYER_PED) and setGameKeyState then
                local car = storeCarCharIsInNoSave(PLAYER_PED)
                if car and doesVehicleExist(car) and getCarSpeed(car) > 1.5 then pcall(setGameKeyState, 14, 255) else pcall(setGameKeyState, 14, 0) Sweep.pendingBrakeUntil = 0 end
            else
                if not ctx.isOtherDriveEnabled("sweep") and setGameKeyState then pcall(setGameKeyState, 14, 0) end
                Sweep.pendingBrakeUntil = 0
            end
        end

        local car, isDriver = nil, false
        if isCharInAnyCar(PLAYER_PED) then
            local c = storeCarCharIsInNoSave(PLAYER_PED)
            if c and doesVehicleExist(c) and getDriverOfCar(c) == PLAYER_PED then
                car, isDriver = c, true
                Sweep.currentVehModel = getCarModel(c)
                Sweep.currentSpeedKmh = math.floor(getCarSpeed(c) * 3.6)
            end
        end
        if not isDriver then Sweep.currentVehModel, Sweep.currentSpeedKmh = 0, 0 end
        if not Sweep.enabled then return end

        if not isDriver then
            if Sweep.isTaskActive then Sweep.safeClearTasks() end
            Sweep.statusText = "Naik mobil Sweeper dulu"; return
        end
        if Sweep.onlySweeper[0] and Sweep.currentVehModel ~= Sweep.MODEL_ID then
            if Sweep.isTaskActive then Sweep.safeClearTasks() end
            Sweep.statusText = "Bukan Sweeper (ID " .. tostring(Sweep.currentVehModel) .. ")"; return
        end

        local tx, ty, tz, cpRad, srcKind, ver, nx, ny
        if Sweep.activeCP and Math.isValidCoord(Sweep.activeCP.x, Sweep.activeCP.y, Sweep.activeCP.z) then
            tx, ty, tz, cpRad, srcKind, ver, nx, ny = Sweep.activeCP.x, Sweep.activeCP.y, Sweep.activeCP.z, Sweep.activeCP.radius or 4.0, Sweep.activeCP.kind, Sweep.cpVersion, Sweep.activeCP.nx, Sweep.activeCP.ny
        elseif Sweep.useMapWaypoint[0] and getTargetBlipCoordinates then
            local ok, res, wx, wy, wz = pcall(getTargetBlipCoordinates)
            if ok and res and Math.isValidCoord(wx, wy, wz) then tx, ty, tz, cpRad, srcKind, ver = wx, wy, wz, 5.0, "WAYPOINT", -10 end
        end

        if not tx then
            if Sweep.isTaskActive then Sweep.safeClearTasks() end
            Sweep.lastTargetSource, Sweep.currentDist, Sweep.statusText = "-", 0, "Menunggu CP..."
            return
        end

        Sweep.lastTargetSource = srcKind
        local cx, cy, cz = getCarCoordinates(car)
        local curSpeedMs = getCarSpeed(car)
        local userSpeedMs = clamp(tonumber(Sweep.speedSlider[0]) or 14, 6, 30)
        local d2 = Math.dist2d(cx, cy, tx, ty)
        Sweep.currentDist = Math.dist3d(cx, cy, cz, tx, ty, tz)

        if Sweep.stuckPhase == 1 then
            if setGameKeyState then pcall(setGameKeyState, 16, 0); pcall(setGameKeyState, 14, 255); pcall(setGameKeyState, 0, Sweep.stuckDir) end
            if now >= Sweep.stuckTimer then Sweep.releaseDriveKeys(); Sweep.stuckPhase = 2; Sweep.stuckTimer = now + 0.25 end
            return
        elseif Sweep.stuckPhase == 2 then
            if now >= Sweep.stuckTimer then Sweep.stuckPhase = 0; Sweep.lastMoveCheckTime = now; Sweep.lastCheckX, Sweep.lastCheckY = cx, cy; Sweep.pendingForceRetask = true end
            return
        end

        if Sweep.antiStuck[0] and d2 > 5.0 then
            if Sweep.lastMoveCheckTime == 0 then
                Sweep.lastMoveCheckTime, Sweep.lastCheckX, Sweep.lastCheckY = now, cx, cy
            elseif (now - Sweep.lastMoveCheckTime) >= 2.5 then
                if Math.dist2d(cx, cy, Sweep.lastCheckX, Sweep.lastCheckY) < 1.2 and curSpeedMs < 1.8 then
                    Sweep.stuckCount = Sweep.stuckCount + 1
                    Sweep.stuckDir = (Sweep.stuckDir < 0) and 128 or -128
                    Sweep.safeClearTasks(); Sweep.resetMotionState()
                    Sweep.stuckPhase, Sweep.stuckTimer = 1, now + 0.9
                    Sweep.lastAiLog = "Stuck #" .. tostring(Sweep.stuckCount)
                    return
                else
                    Sweep.lastMoveCheckTime, Sweep.lastCheckX, Sweep.lastCheckY = now, cx, cy
                end
            end
        end

        local upAngle = Math.computeUpcomingTurn(cx, cy, tx, ty, nx, ny)
        Sweep.lastUpcomingAngle = upAngle
        local targetSpdMs = userSpeedMs
        if Sweep.autoCornerSpeed[0] and upAngle >= 30 and d2 < 28 then
            local pct = clamp((tonumber(Sweep.cornerPctSlider[0]) or 45) / 100.0, 0.25, 0.75)
            targetSpdMs = math.max(5.0, userSpeedMs * pct)
            Sweep.turnStateLabel = "REM " .. tostring(math.floor(upAngle + 0.5)) .. "°"
        else
            Sweep.turnStateLabel = "LURUS"
        end
        Sweep.activeLimitMs = targetSpdMs

        if Sweep.driveMode == 1 then
            local gDist = clamp(tonumber(Sweep.glideDist[0]) or 10, 5, 16)
            if d2 <= gDist and curSpeedMs < 2.2 then
                if Sweep.isTaskActive then Sweep.safeClearTasks() end
                applyDirectSteer(car, cx, cy, tx, ty, math.min(targetSpdMs, 8.0), curSpeedMs, Sweep.sharpTurnMode[0])
                Sweep.statusText = "Final Glide ke CP..."
            elseif Sweep.pendingForceRetask or Sweep.lastDrivenVersion ~= ver or (not Sweep.isTaskActive and (now - Sweep.lastTaskIssueTime) > 0.5) then
                Sweep.pendingForceRetask = false
                Sweep.lastDrivenVersion = ver
                Sweep.releaseDriveKeys()
                issueDriveTask(car, tx, ty, tz, targetSpdMs, Sweep.drivingStyle)
                Sweep.statusText = "AI (" .. Sweep.turnStateLabel .. ")"
            elseif setCarCruiseSpeed and (now - Sweep.lastCruiseApplyTime) >= 0.15 then
                pcall(setCarCruiseSpeed, car, targetSpdMs)
                Sweep.lastCruiseApplyTime = now
                Sweep.statusText = "AI (" .. Sweep.turnStateLabel .. ")"
            end
        else
            if Sweep.isTaskActive then Sweep.safeClearTasks() end
            applyDirectSteer(car, cx, cy, tx, ty, targetSpdMs, curSpeedMs, Sweep.sharpTurnMode[0])
            Sweep.statusText = "Direct (" .. Sweep.turnStateLabel .. ")"
        end
    end

    function Sweep.drawTab()
        imgui.Text("STATUS")
        imgui.TextColored(Sweep.enabled and imgui.ImVec4(0.35,1,0.55,1) or imgui.ImVec4(1,0.35,0.4,1), Sweep.enabled and ("● ACTIVE - " .. Sweep.statusText) or "● DISABLED")
        imgui.Spacing()
        if imgui.Button(Sweep.enabled and "TURN OFF##swtoggle" or "TURN ON##swtoggle", imgui.ImVec2(-1, 40 * AL_DPI_SCALE)) then Sweep.toggle() end
        imgui.Spacing(); imgui.Separator()
        local hw = (imgui.GetContentRegionAvail().x - 6 * AL_DPI_SCALE) / 2
        if drawSelectButton("AI Jalan##swm1", Sweep.driveMode == 1, hw, 28) then Sweep.driveMode = 1; Sweep.pendingForceRetask = true; Config.saveNow() end
        imgui.SameLine()
        if drawSelectButton("Direct Steer##swm2", Sweep.driveMode == 2, hw, 28) then Sweep.driveMode = 2; Sweep.pendingClearTask = true; Config.saveNow() end
        imgui.PushItemWidth(-1)
        if imgui.SliderInt("Speed (m/s)##swspeed", Sweep.speedSlider, 6, 30) then Sweep.pendingForceRetask = (Sweep.driveMode == 1); Config.markDirty() end
        if itemEditFinished() then Config.saveNow() end
        imgui.PopItemWidth()
        if imgui.Checkbox("Auto kurangi speed belok##swautocorner", Sweep.autoCornerSpeed) then Config.saveNow() end
        if imgui.Checkbox("Hanya Sweeper (ID 574)##swonly", Sweep.onlySweeper) then Config.saveNow() end
        if imgui.Checkbox("Anti-Stuck otomatis##swantistuck", Sweep.antiStuck) then Config.saveNow() end
        if imgui.Checkbox("Fallback Waypoint Map##swusewp", Sweep.useMapWaypoint) then Config.saveNow() end
        if imgui.Button("RESET CP##swreset", imgui.ImVec2(-1, 28 * AL_DPI_SCALE)) then Sweep.pendingResetCP = true end
        imgui.TextDisabled(string.format("CP: %s | Jarak: %.1f m | %d km/h", tostring(Sweep.lastTargetSource), Sweep.currentDist, Sweep.currentSpeedKmh))
        imgui.TextDisabled("Log: " .. tostring(Sweep.lastAiLog))
    end

    return Sweep
end
