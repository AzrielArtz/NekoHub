-- nekohub/pilot.lua
-- Modul 3: Auto Pilot Drive v1.1-beta (MANDIRI - tinggal update file ini saja di GitHub!)
return function(ctx)
    local imgui = ctx.imgui
    local ffi = ctx.ffi
    local AL_DPI_SCALE = ctx.dpi
    local Math = ctx.Math
    local clamp, shortText = ctx.clamp, ctx.shortText
    local itemEditFinished, drawSelectButton = ctx.itemEditFinished, ctx.drawSelectButton
    local Config = ctx.Config

    local Pilot = {
        enabled = false,
        targetMode = 1,   -- 1 = Auto (CP -> Marker), 2 = CP saja, 3 = Marker saja
        drivingStyle = 4, -- 4 = Hindari, 0 = Patuh, 2 = Stabil

        speedSlider = ffi.new("int[1]", 18),
        cornerPctSlider = ffi.new("int[1]", 45),
        smoothness = ffi.new("int[1]", 7),
        brakeDist = ffi.new("int[1]", 14),
        stopRadius = ffi.new("int[1]", 6),

        autoCorner = imgui.new.bool(true),
        antiCollision = imgui.new.bool(true),
        finalGlide = imgui.new.bool(true),
        antiStuck = imgui.new.bool(true),
        autoStopMarker = imgui.new.bool(true),

        activeCP = nil, cpVersion = 0, lastMarkerPos = nil, markerVersion = 0, arrivedMarker = false,
        lastDrivenVersion = -1, lastDrivenSource = "-", lastTargetSource = "-",
        lastTargetX = nil, lastTargetY = nil, lastTargetZ = nil,

        statusText = "IDLE", lastLog = "-", cpCompleted = 0, stuckCount = 0,
        currentVehModel = 0, currentDist = 0, currentSpeedKmh = 0,
        activeLimitMs = 18, smoothedTargetMs = 0, driveStateLabel = "IDLE", obstacleState = "CLEAR", lastUpcomingAngle = 0,

        isTaskActive = false, lastTaskIssueTime = 0, lastTaskSpeedMs = 0, lastAppliedCruiseMs = -1, lastCruiseApplyTime = 0,
        lastTickTime = 0, lastTickAt = 0,
        lastYawHeading = nil, lastYawTime = 0, smoothedYawRate = 0, turnHoldUntil = 0,
        brakingForObstacle = false, obsHitFrames = 0, obsWasBlocking = false,
        finalGlideActive = false, finalGlideVersion = -1,
        lastMoveCheckTime = 0, lastCheckX = 0, lastCheckY = 0, stuckPhase = 0, stuckTimer = 0, stuckDir = -128,
        pendingClearTask = false, pendingForceRetask = false, pendingReset = false, pendingBrakeUntil = 0,
        errCount = 0, lastErr = "-"
    }

    function Pilot.getConfigLines()
        local pm = (Pilot.targetMode >= 1 and Pilot.targetMode <= 3) and Pilot.targetMode or 1
        local pds = (Pilot.drivingStyle == 0 or Pilot.drivingStyle == 2 or Pilot.drivingStyle == 4) and Pilot.drivingStyle or 4
        return {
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
    end

    function Pilot.loadConfig(p)
        Pilot.enabled = false
        if p.pilot_target_mode then Pilot.targetMode = ctx.parseIntClamped(p.pilot_target_mode, 1, 1, 3) end
        if p.pilot_driving_style then
            local pds = ctx.parseIntClamped(p.pilot_driving_style, 4, 0, 4)
            Pilot.drivingStyle = (pds == 0 or pds == 2 or pds == 4) and pds or 4
        end
        if p.pilot_speed then Pilot.speedSlider[0] = ctx.parseIntClamped(p.pilot_speed, 18, 5, 45) end
        if p.pilot_corner_pct then Pilot.cornerPctSlider[0] = ctx.parseIntClamped(p.pilot_corner_pct, 45, 25, 80) end
        if p.pilot_smoothness then Pilot.smoothness[0] = ctx.parseIntClamped(p.pilot_smoothness, 7, 1, 10) end
        if p.pilot_brake_dist then Pilot.brakeDist[0] = ctx.parseIntClamped(p.pilot_brake_dist, 14, 6, 24) end
        if p.pilot_stop_radius then Pilot.stopRadius[0] = ctx.parseIntClamped(p.pilot_stop_radius, 6, 3, 15) end
        if p.pilot_auto_corner then Pilot.autoCorner[0] = ctx.parseBoolStr(p.pilot_auto_corner, true) end
        if p.pilot_anti_collision then Pilot.antiCollision[0] = ctx.parseBoolStr(p.pilot_anti_collision, true) end
        if p.pilot_final_glide then Pilot.finalGlide[0] = ctx.parseBoolStr(p.pilot_final_glide, true) end
        if p.pilot_anti_stuck then Pilot.antiStuck[0] = ctx.parseBoolStr(p.pilot_anti_stuck, true) end
        if p.pilot_auto_stop_marker then Pilot.autoStopMarker[0] = ctx.parseBoolStr(p.pilot_auto_stop_marker, true) end
        Pilot.activeLimitMs = Pilot.speedSlider[0]
    end

    function Pilot.resetConfig()
        Pilot.targetMode, Pilot.drivingStyle = 1, 4
        Pilot.speedSlider[0], Pilot.cornerPctSlider[0], Pilot.smoothness[0], Pilot.brakeDist[0], Pilot.stopRadius[0] = 18, 45, 7, 14, 6
        Pilot.autoCorner[0], Pilot.antiCollision[0], Pilot.finalGlide[0], Pilot.antiStuck[0], Pilot.autoStopMarker[0] = true, true, true, true, true
        Pilot.activeLimitMs = 18
    end

    function Pilot.releaseDriveKeys()
        if not setGameKeyState then return end
        pcall(setGameKeyState, 0, 0); pcall(setGameKeyState, 14, 0); pcall(setGameKeyState, 16, 0)
        Pilot.brakingForObstacle = false
    end

    function Pilot.safeClearTasks()
        Pilot.releaseDriveKeys()
        if Pilot.isTaskActive and clearCharTasks then pcall(clearCharTasks, PLAYER_PED) end
        Pilot.isTaskActive = false
    end

    function Pilot.resetMotionState()
        Pilot.lastYawHeading, Pilot.lastYawTime, Pilot.smoothedYawRate, Pilot.turnHoldUntil = nil, 0, 0, 0
        Pilot.lastAppliedCruiseMs, Pilot.lastCruiseApplyTime, Pilot.smoothedTargetMs = -1, 0, 0
        Pilot.activeLimitMs = tonumber(Pilot.speedSlider[0]) or 18
        Pilot.driveStateLabel, Pilot.obstacleState, Pilot.lastUpcomingAngle = "IDLE", "CLEAR", 0
        Pilot.finalGlideActive, Pilot.finalGlideVersion = false, -1
        Pilot.brakingForObstacle, Pilot.obsHitFrames, Pilot.obsWasBlocking, Pilot.lastTaskSpeedMs = false, 0, false, 0
    end

    function Pilot.toggle()
        Pilot.enabled = not Pilot.enabled
        Pilot.lastDrivenVersion, Pilot.arrivedMarker = -1, false
        Pilot.resetMotionState()
        if Pilot.enabled then
            ctx.stopOtherDrive("pilot")
            Pilot.pendingBrakeUntil, Pilot.stuckCount, Pilot.stuckPhase, Pilot.lastMoveCheckTime = 0, 0, 0, 0
            Pilot.pendingForceRetask = true
            Pilot.lastLog = "Auto Pilot aktif"
        else
            Pilot.pendingClearTask = true
            Pilot.pendingBrakeUntil = os.clock() + 0.6
            Pilot.statusText, Pilot.lastLog = "IDLE", "Stop manual"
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
        if not Math.isValidCoord(x, y, z) then return end
        local validNext = Math.isValidCoord(nx, ny, nz) and (Math.dist2d(x, y, nx, ny) > 2.0)
        local isDiff = (not Pilot.activeCP) or (Math.dist2d(Pilot.activeCP.x, Pilot.activeCP.y, x, y) > 1.0)
        if isDiff and Pilot.enabled and Pilot.activeCP and Pilot.lastDrivenSource == "CP" then
            Pilot.cpCompleted = Pilot.cpCompleted + 1
        end
        Pilot.activeCP = { x = x, y = y, z = z, radius = tonumber(radius) or 4.0, kind = kind, nx = validNext and nx or nil, ny = validNext and ny or nil, nz = validNext and nz or nil }
        if isDiff then
            Pilot.cpVersion = Pilot.cpVersion + 1
            Pilot.finalGlideActive, Pilot.pendingForceRetask = false, true
        end
    end

    function Pilot.handleDisableCheckpoint(kind)
        if Pilot.activeCP and Pilot.activeCP.kind == kind then
            Pilot.activeCP = nil
            if Pilot.enabled and Pilot.lastDrivenSource == "CP" then Pilot.cpCompleted = Pilot.cpCompleted + 1 end
            Pilot.lastDrivenVersion, Pilot.finalGlideActive = -1, false
            Pilot.pendingClearTask, Pilot.pendingForceRetask = true, true
        end
    end

    local function getMarkerTarget(cz)
        if not getTargetBlipCoordinates then return nil end
        local ok, res, wx, wy, wz = pcall(getTargetBlipCoordinates)
        if not ok or not res or not Math.isValidCoord(wx, wy, wz) then
            Pilot.lastMarkerPos, Pilot.arrivedMarker = nil, false
            return nil
        end
        local moved = (not Pilot.lastMarkerPos) or (Math.dist2d(Pilot.lastMarkerPos.x, Pilot.lastMarkerPos.y, wx, wy) > 4.0)
        local needZ = (not moved) and Pilot.lastMarkerPos and (not Pilot.lastMarkerPos.zResolved)
        local gz, zResolved = wz, (math.abs(wz) >= 0.05)
        if (moved or needZ) and math.abs(gz) < 0.05 then
            if getGroundZFor3dCoord then
                local okG, zf = pcall(getGroundZFor3dCoord, wx, wy, 500.0)
                if okG and type(zf) == "number" and zf ~= 0 and zf > -100 then gz, zResolved = zf, true else gz = cz or 0.0 end
            else
                gz = cz or 0.0
            end
        elseif not moved and Pilot.lastMarkerPos and Pilot.lastMarkerPos.zResolved then
            gz, zResolved = Pilot.lastMarkerPos.z, true
        end
        if moved then
            Pilot.lastMarkerPos = { x = wx, y = wy, z = gz, zResolved = zResolved }
            Pilot.markerVersion = Pilot.markerVersion + 1
            Pilot.arrivedMarker, Pilot.pendingForceRetask = false, true
        elseif needZ then
            Pilot.lastMarkerPos.z, Pilot.lastMarkerPos.zResolved = gz, zResolved
            if zResolved then Pilot.pendingForceRetask = true end
        end
        if Pilot.arrivedMarker then return nil, nil, nil, nil, "ARRIVED_WP", 100000 + Pilot.markerVersion end
        return wx, wy, gz, clamp(tonumber(Pilot.stopRadius[0]) or 6, 3, 15), "WAYPOINT", 100000 + Pilot.markerVersion
    end

    local function checkObstacle(car, cx, cy, cz, curHeading, curSpeedMs, model)
        if not Pilot.antiCollision[0] or not isLineOfSightClear then return "CLEAR" end
        local maxLook = clamp(tonumber(Pilot.brakeDist[0]) or 14, 6, 24)
        local dynLook = clamp(curSpeedMs * 1.15 + 3.0, 5.5, maxLook)
        local nearLook = math.max(3.8, dynLook * 0.45)
        local hRad = math.rad(curHeading)
        local fx, fy = -math.sin(hRad), math.cos(hRad)
        local rx, ry = fy, -fx
        local frontOff = (model == 431) and 5.8 or 3.5
        local zDyn = cz + ((model == 431) and 1.2 or 1.0)
        for _, lat in ipairs({ 0.0, -0.85, 0.85 }) do
            local sx, sy = cx + fx * frontOff + rx * lat, cy + fy * frontOff + ry * lat
            local nx, ny = cx + fx * (frontOff + nearLook) + rx * lat, cy + fy * (frontOff + nearLook) + ry * lat
            local okN, clearN = pcall(isLineOfSightClear, sx, sy, zDyn, nx, ny, zDyn, false, true, true, false, false)
            if okN and clearN == false then return "NEAR" end
        end
        for _, lat in ipairs({ 0.0, -0.85, 0.85 }) do
            local sx, sy = cx + fx * (frontOff + nearLook) + rx * lat, cy + fy * (frontOff + nearLook) + ry * lat
            local ex, ey = cx + fx * (frontOff + dynLook) + rx * lat, cy + fy * (frontOff + dynLook) + ry * lat
            local okF, clearF = pcall(isLineOfSightClear, sx, sy, zDyn, ex, ey, zDyn, false, true, true, false, false)
            if okF and clearF == false then return "FAR" end
        end
        return "CLEAR"
    end

    local function issueDriveTask(car, tx, ty, tz, speedMs, style)
        if not car or not doesVehicleExist(car) then return false end
        local model = getCarModel and getCarModel(car) or 0
        local safeSpeed = math.max(tonumber(speedMs) or 10.0, 2.0)
        if taskCarDriveToCoord then
            local ok = pcall(taskCarDriveToCoord, PLAYER_PED, car, tx, ty, tz, safeSpeed, 0, model, style)
            if ok then
                if setCarCruiseSpeed then pcall(setCarCruiseSpeed, car, safeSpeed) end
                Pilot.isTaskActive = true
                Pilot.lastTaskIssueTime = os.clock()
                Pilot.lastTaskSpeedMs, Pilot.lastAppliedCruiseMs = safeSpeed, safeSpeed
                Pilot.lastCruiseApplyTime = Pilot.lastTaskIssueTime
                Pilot.lastLog = string.format("AI OK (%d km/h)", math.floor(safeSpeed * 3.6 + 0.5))
                return true
            end
        end
        return false
    end

    function Pilot.tick()
        local now = os.clock()
        if Pilot.pendingReset then
            Pilot.pendingReset = false
            Pilot.activeCP, Pilot.lastMarkerPos, Pilot.arrivedMarker = nil, nil, false
            Pilot.lastDrivenVersion, Pilot.lastDrivenSource, Pilot.lastTargetSource = -1, "-", "-"
            Pilot.resetMotionState(); Pilot.safeClearTasks(); Pilot.statusText = "Target direset"
        end
        if Pilot.pendingClearTask then Pilot.pendingClearTask = false; Pilot.safeClearTasks() end
        if not Pilot.enabled and Pilot.pendingBrakeUntil > 0 then
            if now < Pilot.pendingBrakeUntil and not ctx.isOtherDriveEnabled("pilot") and isCharInAnyCar(PLAYER_PED) and setGameKeyState then
                local car = storeCarCharIsInNoSave(PLAYER_PED)
                if car and doesVehicleExist(car) and getCarSpeed(car) > 1.0 then pcall(setGameKeyState, 14, 220) else pcall(setGameKeyState, 14, 0) Pilot.pendingBrakeUntil = 0 end
            else
                if not ctx.isOtherDriveEnabled("pilot") and setGameKeyState then pcall(setGameKeyState, 14, 0) end
                Pilot.pendingBrakeUntil = 0
            end
        end

        local car, isDriver = nil, false
        if isCharInAnyCar(PLAYER_PED) then
            local c = storeCarCharIsInNoSave(PLAYER_PED)
            if c and doesVehicleExist(c) and getDriverOfCar(c) == PLAYER_PED then
                car, isDriver = c, true
                Pilot.currentVehModel = getCarModel(c)
                Pilot.currentSpeedKmh = math.floor(getCarSpeed(c) * 3.6 + 0.5)
            end
        end
        if not isDriver then Pilot.currentVehModel, Pilot.currentSpeedKmh = 0, 0 end
        if not Pilot.enabled then return end
        if not isDriver then
            if Pilot.isTaskActive then Pilot.safeClearTasks() end
            Pilot.statusText = "Masuk kursi sopir dulu"; return
        end

        local cx, cy, cz = getCarCoordinates(car)
        local curSpeedMs = getCarSpeed(car)
        local tx, ty, tz, cpRad, srcKind, ver, nx, ny
        if (Pilot.targetMode == 1 or Pilot.targetMode == 2) and Pilot.activeCP and Math.isValidCoord(Pilot.activeCP.x, Pilot.activeCP.y, Pilot.activeCP.z) then
            tx, ty, tz, cpRad, srcKind, ver, nx, ny = Pilot.activeCP.x, Pilot.activeCP.y, Pilot.activeCP.z, Pilot.activeCP.radius or 4.0, Pilot.activeCP.kind, Pilot.cpVersion, Pilot.activeCP.nx, Pilot.activeCP.ny
        elseif Pilot.targetMode == 1 or Pilot.targetMode == 3 then
            tx, ty, tz, cpRad, srcKind, ver = getMarkerTarget(cz)
        end

        if srcKind == "ARRIVED_WP" then
            if Pilot.isTaskActive then Pilot.safeClearTasks() end
            Pilot.statusText, Pilot.driveStateLabel, Pilot.currentDist = "Sampai Marker", "SAMPAI", 0
            return
        end
        if not tx then
            if Pilot.isTaskActive then Pilot.safeClearTasks() end
            Pilot.lastTargetSource, Pilot.currentDist = "-", 0
            Pilot.statusText = (Pilot.targetMode == 3) and "Pasang Marker di Map!" or "Menunggu CP / Marker..."
            return
        end

        Pilot.lastTargetSource = srcKind
        Pilot.lastTargetX, Pilot.lastTargetY, Pilot.lastTargetZ = tx, ty, tz
        local d2 = Math.dist2d(cx, cy, tx, ty)
        Pilot.currentDist = Math.dist3d(cx, cy, cz, tx, ty, tz)
        local stopRad = clamp(tonumber(Pilot.stopRadius[0]) or 6, 3, 15)

        if srcKind == "WAYPOINT" and d2 <= stopRad then
            Pilot.safeClearTasks(); Pilot.resetMotionState(); Pilot.arrivedMarker = true; Pilot.pendingBrakeUntil = now + 0.9
            if Pilot.autoStopMarker[0] then Pilot.turnOff("Sampai Marker (Auto OFF)") else Pilot.statusText = "Sampai Marker" end
            return
        end

        local curHeading = getCarHeading and getCarHeading(car) or 0
        local rawObs = checkObstacle(car, cx, cy, cz, curHeading, curSpeedMs, Pilot.currentVehModel)
        if rawObs == "NEAR" then
            Pilot.obsHitFrames = Pilot.obsHitFrames + 1
            if Pilot.obsHitFrames < 3 then rawObs = "CLEAR" end
        else
            Pilot.obsHitFrames = 0
        end
        Pilot.obstacleState = rawObs

        if rawObs == "NEAR" then
            if setGameKeyState then pcall(setGameKeyState, 16, 0); pcall(setGameKeyState, 14, curSpeedMs > 1.0 and 255 or 120); Pilot.brakingForObstacle = true end
            Pilot.obsWasBlocking = true
            Pilot.statusText = "ANTI-NABRAK"
            return
        elseif Pilot.brakingForObstacle or Pilot.obsWasBlocking then
            if setGameKeyState then pcall(setGameKeyState, 14, 0) end
            Pilot.brakingForObstacle, Pilot.obsWasBlocking, Pilot.pendingForceRetask = false, false, true
        end

        local userSpeedMs = clamp(tonumber(Pilot.speedSlider[0]) or 18, 5, 45)
        local upAngle = Math.computeUpcomingTurn(cx, cy, tx, ty, nx, ny)
        Pilot.lastUpcomingAngle = upAngle
        local targetMs = userSpeedMs
        if rawObs == "FAR" then
            targetMs = math.min(userSpeedMs * 0.45, 7.5)
            Pilot.driveStateLabel = "JAGA JARAK"
        elseif Pilot.autoCorner[0] and upAngle >= 25 and d2 < 30 then
            local pct = clamp((tonumber(Pilot.cornerPctSlider[0]) or 45) / 100.0, 0.25, 0.80)
            targetMs = math.max(5.0, userSpeedMs * pct)
            Pilot.driveStateLabel = "REM " .. tostring(math.floor(upAngle + 0.5)) .. "°"
        else
            Pilot.driveStateLabel = "LURUS"
        end
        Pilot.activeLimitMs = targetMs

        if Pilot.pendingForceRetask or Pilot.lastDrivenVersion ~= ver or (not Pilot.isTaskActive and (now - Pilot.lastTaskIssueTime) > 0.6) then
            Pilot.pendingForceRetask = false
            Pilot.lastDrivenVersion = ver
            Pilot.lastDrivenSource = (srcKind == "WAYPOINT") and "WP" or "CP"
            Pilot.releaseDriveKeys()
            issueDriveTask(car, tx, ty, tz, targetMs, Pilot.drivingStyle)
        elseif setCarCruiseSpeed and (now - Pilot.lastCruiseApplyTime) >= 0.15 then
            pcall(setCarCruiseSpeed, car, targetMs)
            Pilot.lastCruiseApplyTime = now
        end
        Pilot.statusText = (srcKind == "WAYPOINT" and "Ke Marker" or "Ke CP") .. " (" .. Pilot.driveStateLabel .. ")"
    end

    function Pilot.drawTab()
        imgui.Text("STATUS")
        imgui.TextColored(Pilot.enabled and imgui.ImVec4(0.35,1,0.55,1) or imgui.ImVec4(1,0.35,0.4,1), Pilot.enabled and ("● ACTIVE - " .. Pilot.statusText) or ("● DISABLED (" .. Pilot.statusText .. ")"))
        imgui.Spacing()
        if imgui.Button(Pilot.enabled and "TURN OFF##pltoggle" or "TURN ON##pltoggle", imgui.ImVec2(-1, 40 * AL_DPI_SCALE)) then Pilot.toggle() end
        imgui.Spacing(); imgui.Separator()
        local tw = (imgui.GetContentRegionAvail().x - imgui.GetStyle().ItemSpacing.x * 2) / 3
        if drawSelectButton("Auto##pltm1", Pilot.targetMode == 1, tw, 28) then Pilot.targetMode = 1; Pilot.arrivedMarker = false; Pilot.pendingForceRetask = true; Config.saveNow() end
        imgui.SameLine()
        if drawSelectButton("Cekpoin##pltm2", Pilot.targetMode == 2, tw, 28) then Pilot.targetMode = 2; Pilot.pendingForceRetask = true; Config.saveNow() end
        imgui.SameLine()
        if drawSelectButton("Marker##pltm3", Pilot.targetMode == 3, tw, 28) then Pilot.targetMode = 3; Pilot.arrivedMarker = false; Pilot.pendingForceRetask = true; Config.saveNow() end
        imgui.PushItemWidth(-1)
        if imgui.SliderInt("Speed (m/s)##plspeed", Pilot.speedSlider, 5, 45) then Config.markDirty() end
        if itemEditFinished() then Pilot.pendingForceRetask = true; Config.saveNow() end
        imgui.PopItemWidth()
        if imgui.Checkbox("Auto kurangi speed belok##plautocorner", Pilot.autoCorner) then Config.saveNow() end
        if imgui.Checkbox("Rem Anti-Nabrak##planticol", Pilot.antiCollision) then Config.saveNow() end
        if imgui.Checkbox("Auto OFF di Marker Map##plautostop", Pilot.autoStopMarker) then Config.saveNow() end
        if imgui.Button("RESET TARGET##plreset", imgui.ImVec2(-1, 28 * AL_DPI_SCALE)) then Pilot.pendingReset = true end
        imgui.TextDisabled(string.format("Target: %s | Jarak: %.1f m | Depan: %s", tostring(Pilot.lastTargetSource), Pilot.currentDist, tostring(Pilot.obstacleState)))
        imgui.TextDisabled("Log: " .. tostring(Pilot.lastLog))
    end

    return Pilot
end
