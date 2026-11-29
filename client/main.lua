-- Spider Ride - client core (dock props, synced animation, rent / return)
SR = SR or {}
local G, M = Config.Geo, Config.Models
local docks = {}          -- id -> { cfg, ents, pose, point, blip, running, display }
SR.docks = docks

-- ---------------------------------------------------------------------------
-- helpers
-- ---------------------------------------------------------------------------
local function smooth(x) return x * x * (3 - 2 * x) end
local function prog(t, seg)
    if t <= seg[1] then return 0.0 end
    if t >= seg[2] then return 1.0 end
    return smooth((t - seg[1]) / (seg[2] - seg[1]))
end
local function lerp(a, b, p) return a + (b - a) * p end

function SR.state(id) return GlobalState['sr_dock:' .. id] or { busy = false, stock = 0 } end
local dockCache            -- latest dock list received from the server
function SR.list() return dockCache or GlobalState.sr_docks or {} end
function SR.find(id)
    for _, d in ipairs(SR.list()) do if d.id == id then return d end end
end

--- True once every dock prop is registered by the game (stream/spider_ride.ytyp).
--- After `restart spider_ride` while connected they can be missing until you rejoin.
local warnedModels = false
function SR.modelsReady()
    local list = { M.pad, M.box, M.door }
    for _, a in ipairs(M.arms) do list[#list + 1] = a end
    for _, m in ipairs(list) do
        if not IsModelInCdimage(m) or not IsModelValid(m) then
            if not warnedModels then
                warnedModels = true
                print('^3[spider_ride] dock models are not loaded yet - waiting (rejoin if this was a resource restart)^0')
            end
            return false
        end
    end
    warnedModels = false
    return true
end

local function spawnProp(model, pos, heading)
    if not IsModelInCdimage(model) or not IsModelValid(model) then return nil end
    lib.requestModel(model, 10000)
    local e = CreateObjectNoOffset(model, pos.x, pos.y, pos.z, false, false, false)
    FreezeEntityPosition(e, true)
    SetEntityRotation(e, 0.0, 0.0, heading + 0.0, 2, false)   -- upright, exact yaw (no pitch/roll)
    SetEntityInvincible(e, true)
    SetModelAsNoLongerNeeded(model)
    return e
end
SR.spawnProp = spawnProp

local function world(d, x, y, z) return GetOffsetFromEntityInWorldCoords(d.ents.pad, x, y, z) end

local function place(ent, pos, heading)
    SetEntityCoordsNoOffset(ent, pos.x, pos.y, pos.z, false, false, false)
    SetEntityRotation(ent, 0.0, 0.0, heading + 0.0, 2, false)
end
SR.placeEntity = place

local function applyPose(d)
    local e, p, h = d.ents, d.pose, d.cfg.coords.w
    if not e.pad then return end
    place(e.box, world(d, 0.0, 0.0, p.box), h)
    place(e.door, world(d, 0.0, 0.0, p.box + p.door), h)
    for i = 1, G.armStages do
        place(e.arms[i], world(d, -p.ext * i / G.armStages, 0.0, p.box), h)
    end
end

local function restPose() return { box = G.boxDown, door = 0.0, ext = 0.0 } end

-- ---------------------------------------------------------------------------
-- targets
-- ---------------------------------------------------------------------------
local function myScooter()
    local net = LocalPlayer.state.srRentalNet
    if not net or net == 0 or not NetworkDoesNetworkIdExist(net) then return nil end
    local v = NetToVeh(net)
    return (v ~= 0 and DoesEntityExist(v)) and v or nil
end

local function removeTarget(d)
    if d.ents.pad then exports.ox_target:removeLocalEntity({ d.ents.pad, d.ents.box }) end
end

local function addTarget(d)
    local id, cfg = d.cfg.id, d.cfg
    exports.ox_target:addLocalEntity({ d.ents.pad, d.ents.box }, {
        {
            name = 'sr_rent', icon = 'fa-solid fa-bolt', distance = 3.0,
            label = ('Rent scooter ($%d + $%d/min)'):format(cfg.unlockFee, cfg.perMinute),
            canInteract = function()
                local s = SR.state(id)
                return d.cfg.enabled and not LocalPlayer.state.srRental and not s.busy and (s.stock or 0) > 0
            end,
            onSelect = function() lib.callback.await('spider_ride:rent', false, id) end,
        },
        {
            name = 'sr_return', icon = 'fa-solid fa-rotate-left', distance = 3.0,
            label = 'Return scooter',
            canInteract = function()
                if not d.cfg.enabled or not LocalPlayer.state.srRental or SR.state(id).busy then return false end
                local v = myScooter()
                local c = d.cfg.coords
                return v ~= nil and #(GetEntityCoords(v) - vec3(c.x, c.y, c.z)) <= Config.ReturnRadius
            end,
            onSelect = function()
                local ped = cache.ped
                local v = myScooter()
                if v and GetVehiclePedIsIn(ped, false) == v then
                    TaskLeaveVehicle(ped, v, 0)
                    local t = 0
                    while IsPedInAnyVehicle(ped, false) and t < 40 do Wait(100); t = t + 1 end
                end
                lib.callback.await('spider_ride:return', false, id)
            end,
        },
        {
            name = 'sr_info', icon = 'fa-solid fa-circle-info', distance = 3.0,
            label = 'Dock info',
            onSelect = function()
                local s = SR.state(id)
                lib.notify({ title = 'Spider Ride - ' .. d.cfg.label,
                    description = d.cfg.enabled
                        and ('%d scooter(s) available. $%d unlock + $%d/min.'):format(s.stock or 0, d.cfg.unlockFee, d.cfg.perMinute)
                        or 'This dock is out of service.' })
            end,
        },
    })
end

-- ---------------------------------------------------------------------------
-- spawn / despawn
-- ---------------------------------------------------------------------------
local function spawnDock(d)
    if d.ents.pad or d.waiting then return end
    if not SR.modelsReady() then
        -- retry every 2 s while the player is still near the dock
        d.waiting = true
        CreateThread(function()
            while d.waiting and not SR.modelsReady() do Wait(2000) end
            local near = d.waiting
            d.waiting = false
            if near then spawnDock(d) end
        end)
        return
    end
    local c = d.cfg.coords
    local base, h = vec3(c.x, c.y, c.z), c.w
    d.ents.pad = spawnProp(M.pad, base, h)
    d.ents.box = spawnProp(M.box, base + vec3(0, 0, G.boxDown), h)
    d.ents.door = spawnProp(M.door, base + vec3(0, 0, G.boxDown), h)
    d.ents.arms = {}
    for i = 1, G.armStages do d.ents.arms[i] = spawnProp(M.arms[i], base + vec3(0, 0, G.boxDown), h) end
    d.pose = restPose()
    applyPose(d)
    addTarget(d)
end

local function removeDisplay(d)
    if d.display and DoesEntityExist(d.display) then DeleteEntity(d.display) end
    d.display = nil
end

local function despawnDock(d)
    d.waiting = false
    d.running = false
    removeDisplay(d)
    if not d.ents.pad then return end
    removeTarget(d)
    for _, e in pairs(d.ents) do
        if type(e) == 'table' then
            for _, x in ipairs(e) do if DoesEntityExist(x) then DeleteEntity(x) end end
        elseif DoesEntityExist(e) then DeleteEntity(e) end
    end
    d.ents = {}
end

local function makeBlip(d)
    if d.blip then RemoveBlip(d.blip); d.blip = nil end
    if not d.cfg.blip or not d.cfg.enabled then return end
    local c = d.cfg.coords
    local b = AddBlipForCoord(c.x, c.y, c.z)
    SetBlipSprite(b, Config.Blip.sprite); SetBlipColour(b, Config.Blip.colour)
    SetBlipScale(b, Config.Blip.scale); SetBlipAsShortRange(b, true)
    BeginTextCommandSetBlipName('STRING'); AddTextComponentSubstringPlayerName(Config.Blip.name)
    EndTextCommandSetBlipName(b)
    d.blip = b
end

local function createDock(cfg)
    local d = { cfg = cfg, ents = {}, pose = restPose() }
    d.point = lib.points.new({
        coords = vec3(cfg.coords.x, cfg.coords.y, cfg.coords.z),
        distance = Config.SpawnDistance,
        onEnter = function() spawnDock(d) end,
        onExit = function() despawnDock(d) end,
    })
    makeBlip(d)
    docks[cfg.id] = d
    return d
end

local function destroyDock(d)
    despawnDock(d)
    if d.point then d.point:remove() end
    if d.blip then RemoveBlip(d.blip) end
    docks[d.cfg.id] = nil
end

local function sameCoords(a, b)
    return math.abs(a.x - b.x) < 0.001 and math.abs(a.y - b.y) < 0.001 and math.abs(a.z - b.z) < 0.001 and math.abs(a.w - b.w) < 0.01
end

-- rebuild from the server list: only touches docks that changed
function SR.refresh()
    local seen = {}
    for _, cfg in ipairs(SR.list()) do
        seen[cfg.id] = true
        local d = docks[cfg.id]
        if not d then
            createDock(cfg)
        elseif not sameCoords(d.cfg.coords, cfg.coords) then
            destroyDock(d); createDock(cfg)
        else
            d.cfg = cfg
            makeBlip(d)
            if d.ents.pad then removeTarget(d); addTarget(d) end
        end
    end
    for id, d in pairs(docks) do if not seen[id] then destroyDock(d) end end
end

-- the server sends the new list with the event, so we never compare against stale state
RegisterNetEvent('spider_ride:client:docksChanged', function(list)
    if type(list) == 'table' then dockCache = list end
    SR.refresh()
end)
-- backup path: the replicated global state itself
AddStateBagChangeHandler('sr_docks', 'global', function(_, _, value)
    if type(value) ~= 'table' then return end
    dockCache = value
    SetTimeout(0, SR.refresh)
end)
-- global settings from the server (settings.json / admin tablet)
SR.ApplySettings(GlobalState.sr_settings)
AddStateBagChangeHandler('sr_settings', 'global', function(_, _, value)
    SR.ApplySettings(value)
end)

CreateThread(function()
    while not GlobalState.sr_docks do Wait(250) end
    dockCache = dockCache or GlobalState.sr_docks
    SR.refresh()
end)

-- ---------------------------------------------------------------------------
-- sequences
-- ---------------------------------------------------------------------------
local function spawnDisplay(d, pos, heading)
    if not Config.AnimateScooter then return end
    if not IsModelInCdimage(Config.Model) or not IsModelAVehicle(Config.Model) then
        print('^1[spider_ride] scooter model not found - is srscoot.yft streaming?^0')
        return
    end
    lib.requestModel(Config.Model, 10000)
    local v = CreateVehicle(Config.Model, pos.x, pos.y, pos.z, heading, false, false)
    SetEntityCollision(v, false, false)
    FreezeEntityPosition(v, true)
    SetVehicleDoorsLocked(v, 2)
    SetEntityInvincible(v, true)
    SetVehicleEngineOn(v, false, true, true)
    SetModelAsNoLongerNeeded(Config.Model)
    SR.setStand(v, false)
    d.display = v
end

local function runDispense(d)
    local T, sh = Config.Timing.dispense, d.cfg.coords.w + G.headingOff
    spawnDisplay(d, world(d, G.storedX, 0.0, G.boxDown + G.floor), sh)
    local start = GetGameTimer()
    while d.running and d.ents.pad do
        local t = (GetGameTimer() - start) / 1000.0
        local p = d.pose
        p.box = (t < T.boxDown[1]) and lerp(G.boxDown, 0.0, prog(t, T.boxUp)) or lerp(0.0, G.boxDown, prog(t, T.boxDown))
        p.door = (t < T.doorClose[1]) and lerp(0.0, G.doorDrop, prog(t, T.doorOpen)) or lerp(G.doorDrop, 0.0, prog(t, T.doorClose))
        p.ext = (t < T.armIn[1]) and lerp(0.0, G.armTravel, prog(t, T.armOut)) or lerp(G.armTravel, 0.0, prog(t, T.armIn))
        applyPose(d)
        if d.display then
            if t >= T.handover then
                removeDisplay(d)                -- the real networked scooter takes over here
            else
                local x = lerp(G.storedX, G.releaseX, prog(t, T.armOut))
                local z = (t < T.setDown[1]) and (p.box + G.floor) or lerp(G.floor, 0.0, prog(t, T.setDown))
                place(d.display, world(d, x, 0.0, z), sh)
            end
        end
        if t >= T.total then break end
        Wait(0)
    end
end

local function runReturn(d, data)
    local T, sh = Config.Timing.ret, d.cfg.coords.w + G.headingOff
    local from = vec3(data.from.x, data.from.y, data.from.z)
    local fromH = data.heading or sh
    spawnDisplay(d, from, fromH)
    local start = GetGameTimer()
    while d.running and d.ents.pad do
        local t = (GetGameTimer() - start) / 1000.0
        local p = d.pose
        p.box = (t < T.boxDown[1]) and lerp(G.boxDown, 0.0, prog(t, T.boxUp)) or lerp(0.0, G.boxDown, prog(t, T.boxDown))
        p.door = (t < T.doorClose[1]) and lerp(0.0, G.doorDrop, prog(t, T.doorOpen)) or lerp(G.doorDrop, 0.0, prog(t, T.doorClose))
        p.ext = (t < T.armIn[1]) and lerp(0.0, G.armTravel, prog(t, T.armOut)) or lerp(G.armTravel, 0.0, prog(t, T.armIn))
        applyPose(d)
        if not d.display then
            -- scooter model unavailable: animate the dock only
        elseif t < T.snap[2] then
            local s = prog(t, T.snap)
            local target = world(d, G.releaseX, 0.0, 0.0)
            local dh = ((sh - fromH + 180.0) % 360.0) - 180.0
            place(d.display, from + (target - from) * s, fromH + dh * s)
        else
            local x = lerp(G.releaseX, G.storedX, prog(t, T.armIn))
            local z = (t < T.lift[2]) and lerp(0.0, G.floor, prog(t, T.lift)) or (p.box + G.floor)
            place(d.display, world(d, x, 0.0, z), sh)
        end
        if t >= T.total then break end
        Wait(0)
    end
end

-- play a sequence on one dock (also used by the admin preview)
function SR.play(id, mode, data)
    local d = docks[id]
    if not d or not d.ents.pad or d.running then return false end
    d.running = true
    CreateThread(function()
        if mode == 'dispense' then runDispense(d) else runReturn(d, data) end
        removeDisplay(d)
        d.running = false
        d.pose = restPose()
        if d.ents.pad then applyPose(d) end
    end)
    return true
end

RegisterNetEvent('spider_ride:client:sequence', function(dockId, mode, data)
    SR.play(dockId, mode, data)
end)

-- ---------------------------------------------------------------------------
-- kickstand (vehicle extras: extra_1 = stand down, extra_2 = stand folded)
-- ---------------------------------------------------------------------------
function SR.setStand(veh, down)
    local k = Config.Kickstand
    if not k or not k.enabled or not veh or not DoesEntityExist(veh) then return end
    if not DoesExtraExist(veh, k.downExtra) or not DoesExtraExist(veh, k.upExtra) then return end
    if IsVehicleExtraTurnedOn(veh, k.downExtra) == down and IsVehicleExtraTurnedOn(veh, k.upExtra) ~= down then return end
    if NetworkGetEntityIsNetworked(veh) and not NetworkHasControlOfEntity(veh) then
        NetworkRequestControlOfEntity(veh)
        local t = GetGameTimer() + 500
        while not NetworkHasControlOfEntity(veh) and GetGameTimer() < t do Wait(0) end
        if not NetworkHasControlOfEntity(veh) then return end
    end
    -- toggling extras repairs the vehicle, so keep its damage as it was
    local body, engine, tank = GetVehicleBodyHealth(veh), GetVehicleEngineHealth(veh), GetVehiclePetrolTankHealth(veh)
    local dirt = GetVehicleDirtLevel(veh)
    SetVehicleAutoRepairDisabled(veh, true)
    SetVehicleExtra(veh, k.downExtra, not down)   -- SetVehicleExtra's 3rd arg = disable
    SetVehicleExtra(veh, k.upExtra, down)
    SetVehicleBodyHealth(veh, body + 0.0)
    SetVehicleEngineHealth(veh, engine + 0.0)
    SetVehiclePetrolTankHealth(veh, tank + 0.0)
    SetVehicleDirtLevel(veh, dirt)
end

-- parked scooters near the player keep their stand down (covers freshly
-- spawned rentals and scooters whose rider was knocked off / disconnected)
CreateThread(function()
    while true do
        local k = Config.Kickstand
        if k and k.enabled then
            local pos = GetEntityCoords(cache.ped)
            for _, v in ipairs(GetGamePool('CVehicle')) do
                if GetEntityModel(v) == Config.Model and IsVehicleSeatFree(v, -1)
                    and not IsEntityPositionFrozen(v)          -- skip the dock's display scooter
                    and #(GetEntityCoords(v) - pos) < 60.0
                    and (not NetworkGetEntityIsNetworked(v) or NetworkHasControlOfEntity(v)) then
                    SR.setStand(v, true)
                end
            end
        end
        Wait(1500)
    end
end)

-- ---------------------------------------------------------------------------
-- riding: speed cap, stand, ride / stopped pose
-- ---------------------------------------------------------------------------
local function animSet()
    local a = Config.RideAnim
    if DoesAnimDictExist(a.dict) then return a.dict, a.clip, a.stopClip, true end
    if not SR.warnedAnim then
        SR.warnedAnim = true
        print(('^1[spider_ride] %s.ycd not found in stream/ - using the fallback pose.^0'):format(a.dict))
    end
    if a.fallback and DoesAnimDictExist(a.fallback.dict) then return a.fallback.dict, a.fallback.clip, a.fallback.clip, false end
end

local function isScooter(v) return v and v ~= 0 and DoesEntityExist(v) and GetEntityModel(v) == Config.Model end

-- no motorcycle helmet on the scooter
local function noHelmet(ped)
    if not Config.NoHelmet then return end
    SetPedConfigFlag(ped, 35, false)            -- CPED_CONFIG_FLAG_PutOnMotorcycleHelmet
    if IsPedWearingHelmet(ped) and not SR.ownHelmet then RemovePedHelmet(ped, true) end
end

-- step straight onto the deck instead of GTA's climb-on-a-motorbike animation
CreateThread(function()
    while true do
        local sleep = 300
        local ped = cache.ped
        local v = GetVehiclePedIsTryingToEnter(ped)
        if isScooter(v) and not cache.vehicle then
            sleep = 0
            if SR.ownHelmet == nil then SR.ownHelmet = IsPedWearingHelmet(ped) end
            noHelmet(ped)
            if Config.InstantMount and IsVehicleSeatFree(v, -1) and GetVehicleDoorLockStatus(v) <= 1 then
                ClearPedTasksImmediately(ped)
                TaskWarpPedIntoVehicle(ped, v, -1)
                local dict, _, stopClip = animSet()
                if dict then
                    lib.requestAnimDict(dict, 2000)
                    TaskPlayAnim(ped, dict, stopClip, 1000.0, -4.0, -1, Config.RideAnim.flag, 0.5, false, false, false)
                end
                Wait(500)
            end
        elseif not cache.vehicle or not isScooter(cache.vehicle) then
            if not cache.vehicle then
                SR.ownHelmet = nil
                if Config.NoHelmet then SetPedConfigFlag(ped, 35, true) end
            end
        end
        Wait(sleep)
    end
end)

CreateThread(function()
    local capped, posing, lastVeh, stopped = 0, nil, nil, true
    local a = Config.RideAnim
    while true do
        local sleep = 250
        local ped = cache.ped
        local veh = GetVehiclePedIsIn(ped, false)
        local riding = isScooter(veh) and GetPedInVehicleSeat(veh, -1) == ped
        local entering = not riding and isScooter(GetVehiclePedIsEntering(ped))
        local exiting = riding and GetIsTaskActive(ped, 2)          -- CTaskExitVehicle
        if entering or exiting then
            -- keep our upright pose over GTA's crouching motorbike get-on / get-off
            sleep = 0
            noHelmet(ped)
            local dict, _, stopClip, custom = animSet()
            if a.enabled and dict then
                if not IsEntityPlayingAnim(ped, dict, stopClip, 3) then
                    lib.requestAnimDict(dict, 5000)
                    TaskPlayAnim(ped, dict, stopClip, a.mountBlend, -a.mountBlend, -1, a.flag, 0.5, false, false, false)
                    if posing and posing[2] ~= stopClip then StopAnimTask(ped, posing[1], posing[2], a.mountBlend) end
                    posing = { dict, stopClip }
                end
                if custom then
                    SetEntityAnimSpeed(ped, dict, stopClip, 0.0)
                    SetEntityAnimCurrentTime(ped, dict, stopClip, 0.5)
                end
            end
            if exiting then stopped = true end
        elseif riding then
            sleep = 0
            if capped ~= veh then
                SetVehicleMaxSpeed(veh, Config.MaxSpeedKmh / 3.6)
                SetVehicleEngineOn(veh, true, true, false)
                capped = veh
                stopped = true
            end
            if lastVeh ~= veh then
                SR.setStand(veh, false)
                lastVeh = veh
            end
            noHelmet(ped)
            if a.enabled then
                local dict, rideClip, stopClip, custom = animSet()
                if dict then
                    -- foot down when standing still, back on the deck as soon as
                    -- the rider moves or opens the throttle
                    local speed = GetEntitySpeed(veh)
                    local throttle = IsControlPressed(0, 71) or IsControlPressed(0, 72)
                    if stopped and (speed > a.moveSpeed or throttle) then
                        stopped = false
                    elseif not stopped and speed < a.stopSpeed and not throttle then
                        stopped = true
                    end
                    local clip = stopped and stopClip or rideClip
                    if not IsEntityPlayingAnim(ped, dict, clip, 3) then
                        lib.requestAnimDict(dict, 5000)
                        TaskPlayAnim(ped, dict, clip, a.blend, -a.blend, -1, a.flag, 0.5, false, false, false)
                        if posing and posing[2] ~= clip then
                            StopAnimTask(ped, posing[1], posing[2], a.blend)
                        end
                        posing = { dict, clip }
                    end
                    -- hands follow the handlebars: the clips run from full left
                    -- lock (start) through straight (middle) to full right (end)
                    if custom then
                        local steer = GetVehicleSteeringAngle(veh)
                        local phase = 0.5 - (steer / (2.0 * a.steerLock))
                        phase = math.min(math.max(phase, 0.0), 0.999)
                        SetEntityAnimSpeed(ped, dict, clip, 0.0)
                        SetEntityAnimCurrentTime(ped, dict, clip, phase)
                    end
                end
            end
        else
            if posing then
                StopAnimTask(ped, posing[1], posing[2], a.mountBlend)
                posing = nil
            end
            if lastVeh then
                -- just got off: drop the stand once the seat is empty
                local v = lastVeh
                lastVeh = nil
                capped = 0
                CreateThread(function()
                    local t = GetGameTimer() + 5000
                    while DoesEntityExist(v) and not IsVehicleSeatFree(v, -1) and GetGameTimer() < t do Wait(100) end
                    if DoesEntityExist(v) and IsVehicleSeatFree(v, -1) then SR.setStand(v, true) end
                end)
            end
        end
        Wait(sleep)
    end
end)

-- ---------------------------------------------------------------------------
-- stability: no wheelies, stay upright, never fall through the road
-- ---------------------------------------------------------------------------
local function groundZ(p)
    local ok, z = GetGroundZFor_3dCoord(p.x, p.y, p.z + 4.0, false)
    return ok and z or nil
end

CreateThread(function()
    local lastSafe, lastSafeH
    while true do
        local sleep = 500
        local st = Config.Stability
        local ped = cache.ped
        local veh = GetVehiclePedIsIn(ped, false)
        if st and st.enabled and isScooter(veh) and GetPedInVehicleSeat(veh, -1) == ped then
            sleep = 0
            -- lean back / forward = wheelie / stoppie on GTA bikes: block it
            DisableControlAction(0, 60, true)   -- INPUT_VEH_MOVE_UD
            DisableControlAction(0, 61, true)   -- INPUT_VEH_MOVE_UP_ONLY (lean forward)
            DisableControlAction(0, 62, true)   -- INPUT_VEH_MOVE_DOWN_ONLY (lean back)
            SetPedCanBeKnockedOffVehicle(ped, 1)  -- don't fall off from small bumps

            local pos = GetEntityCoords(veh)
            local rot = GetEntityRotation(veh, 2)
            local gz = groundZ(pos)

            -- nose too high or low: level it, keep heading and speed
            if math.abs(rot.x) > st.maxPitch and not IsEntityInAir(veh) then
                local v = GetEntityVelocity(veh)
                SetEntityRotation(veh, 0.0, rot.y, rot.z, 2, true)
                SetEntityVelocity(veh, v.x, v.y, math.min(v.z, 0.0))
            end

            if gz and pos.z < gz - st.fallDepth and lastSafe then
                -- sank through the ground: put it back where it last stood
                SetEntityCoords(veh, lastSafe.x, lastSafe.y, lastSafe.z + 0.3, false, false, false, false)
                SetEntityHeading(veh, lastSafeH)
                SetEntityVelocity(veh, 0.0, 0.0, 0.0)
                SetVehicleOnGroundProperly(veh)
            elseif gz and math.abs(pos.z - gz) < 1.2 and IsVehicleOnAllWheels(veh) then
                lastSafe, lastSafeH = pos, GetEntityHeading(veh)
            end
        end
        Wait(sleep)
    end
end)

-- a parked or abandoned rental that sank (rider thrown off) is lifted back up too
CreateThread(function()
    while true do
        Wait(1000)
        local st = Config.Stability
        local v = myScooter()
        if st and st.enabled and v and IsVehicleSeatFree(v, -1) and NetworkHasControlOfEntity(v) then
            local p = GetEntityCoords(v)
            local gz = groundZ(p)
            if gz and p.z < gz - st.fallDepth then
                SetEntityCoords(v, p.x, p.y, gz + 0.5, false, false, false, false)
                SetEntityVelocity(v, 0.0, 0.0, 0.0)
                SetVehicleOnGroundProperly(v)
            end
        end
    end
end)

AddEventHandler('onResourceStop', function(res)
    if res ~= GetCurrentResourceName() then return end
    for _, d in pairs(docks) do destroyDock(d) end
end)
