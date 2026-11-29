-- Spider Ride - in-game dock configurator (/srdocks)
SR = SR or {}
local G, M, P = Config.Geo, Config.Models, Config.Placement
local placing = false

-- ---------------------------------------------------------------------------
-- placement mode
-- ---------------------------------------------------------------------------
local CONTROLS = { 14, 15, 16, 17, 24, 25, 37, 44, 140, 141, 142, 172, 173, 174, 175, 177, 191, 194, 200, 201, 322 }

local function ghost(model, pos, h)
    local e = SR.spawnProp(model, pos, h)
    SetEntityAlpha(e, 170, false)
    SetEntityCollision(e, false, false)
    SetEntityDrawOutline(e, true)
    return e
end

local function exitClear(pad, ignore)
    -- capsule along the door side at riding height, from the box wall to past the drop-off spot
    local a = GetOffsetFromEntityInWorldCoords(pad, -1.05, 0.0, 0.6)
    local b = GetOffsetFromEntityInWorldCoords(pad, -1.05 - P.exitClearance, 0.0, 0.6)
    local h = StartShapeTestCapsule(a.x, a.y, a.z, b.x, b.y, b.z, 0.45, 1 | 16, ignore, 7)
    local state, hit
    repeat state, hit = GetShapeTestResult(h); if state == 1 then Wait(0) end until state ~= 1
    -- the drop-off spot must also be roughly level with the pad
    local spot = GetOffsetFromEntityInWorldCoords(pad, G.releaseX, 0.0, 0.0)
    local ok, gz = GetGroundZFor_3dCoord(spot.x, spot.y, spot.z + 1.0, false)
    local level = ok and math.abs(gz - spot.z) < 0.25
    return hit == 0 or hit == false, level
end

local function help(heading)
    lib.showTextUI(table.concat({
        ('**Heading %.1f°**'):format(heading),
        '[Mouse] Aim', '[Scroll] Rotate 5° (Shift = 1°)', '[Arrow Left/Right] Rotate 90°',
        '[X] Line up with the nearest wall / kerb', '[Z] Square to the map (0/90/180/270)',
        '[Arrow Up/Down] Height', '[Enter] Place', '[Backspace] Cancel' }, '  \n'),
        { position = 'left-center', icon = 'fa-solid fa-bolt' })
end

-- snap to a multiple of `step` (keeps headings clean: 5° steps land on 0, 5, 10 ... not 143.7, 148.7 ...)
local function snap(h, step) return (math.floor(h / step + 0.5) * step) % 360.0 end

--- Heading that puts the dock's long side flat against the closest wall / kerb face around `pos`.
local function wallHeading(pos, current)
    local best, bestDist
    for i = 0, 15 do
        local a = math.rad(i * 22.5)
        local from = pos + vec3(0.0, 0.0, 0.35)
        local to = from + vec3(math.cos(a), math.sin(a), 0.0) * 4.0
        local h = StartShapeTestLosProbe(from.x, from.y, from.z, to.x, to.y, to.z, 1, 0, 7)
        local state, hit, coords, normal
        repeat state, hit, coords, normal = GetShapeTestResult(h); if state == 1 then Wait(0) end until state ~= 1
        if (hit == 1 or hit == true) and normal and math.abs(normal.z) < 0.5 then
            local d = #(coords - from)
            if not bestDist or d < bestDist then best, bestDist = normal, d end
        end
    end
    if not best then return nil end
    -- dock +Y (its back) points into the wall: forward(h) = (-sin h, cos h) = -normal
    local h = math.deg(math.atan(best.x, -best.y)) % 360.0
    -- of the two ways the dock can face the wall, keep the one nearest to the current heading
    local alt = (h + 180.0) % 360.0
    local function diff(a, b) return math.abs(((a - b + 180.0) % 360.0) - 180.0) end
    return diff(alt, current) < diff(h, current) and alt or h
end

--- Interactive placement. Returns vec4 (pad position on the ground + heading) or nil.
function SR.place(start)
    if placing then return end
    if not SR.modelsReady() then
        lib.notify({ type = 'error', description = 'Dock models are not loaded. Rejoin the server (needed after restarting spider_ride).' })
        return
    end
    placing = true
    local base = start and vec3(start.x, start.y, start.z) or GetEntityCoords(cache.ped)
    -- new docks start square to the map, not at the player's random facing angle
    local heading = start and start.w or snap(GetEntityHeading(cache.ped), 90.0)
    local zOff = 0.0
    local pad = ghost(M.pad, base, heading)
    local box = ghost(M.box, base, heading)        -- shown raised so you see the full footprint
    help(heading)
    local result
    while true do
        for _, c in ipairs(CONTROLS) do DisableControlAction(0, c, true) end
        DisableControlAction(0, 73, true); DisableControlAction(0, 20, true)   -- X, Z
        local hit, _, coords = lib.raycast.cam(1, 7, P.maxDistance)     -- world only, ignores the ghost
        if hit and coords then base = coords end

        local before = heading
        local fine = IsDisabledControlPressed(0, 21)
        local step = fine and 1.0 or P.rotateStep
        if IsDisabledControlJustPressed(0, 15) then heading = snap(heading + step, step) end
        if IsDisabledControlJustPressed(0, 14) then heading = snap(heading - step, step) end
        if IsDisabledControlJustPressed(0, 174) then heading = (heading + 90.0) % 360.0 end
        if IsDisabledControlJustPressed(0, 175) then heading = (heading - 90.0) % 360.0 end
        if IsDisabledControlJustPressed(0, 20) then heading = snap(heading, 90.0) end
        if IsDisabledControlJustPressed(0, 73) then
            local w = wallHeading(base, heading)
            if w then heading = w else lib.notify({ type = 'error', description = 'No wall or kerb within 4 m of the dock.' }) end
        end
        if IsDisabledControlPressed(0, 172) then zOff = math.min(1.0, zOff + P.heightStep) end
        if IsDisabledControlPressed(0, 173) then zOff = math.max(-1.0, zOff - P.heightStep) end
        heading = math.floor(heading * 10 + 0.5) / 10 % 360.0
        if heading ~= before then help(heading) end

        local pos = base + vec3(0.0, 0.0, zOff)
        SR.placeEntity(pad, pos, heading)
        SR.placeEntity(box, pos, heading)

        local clear, level = exitClear(pad, pad)
        local good = clear and level
        local r, g = good and 60 or 230, good and 220 or 60
        SetEntityDrawOutlineColor(r, g, 60, 255)
        -- drop-off spot + direction the scooter comes out
        local spot = GetOffsetFromEntityInWorldCoords(pad, G.releaseX, 0.0, 0.03)
        local door = GetOffsetFromEntityInWorldCoords(pad, -1.05, 0.0, 0.3)
        DrawMarker(27, spot.x, spot.y, spot.z, 0, 0, 0, 0, 0, 0, 1.5, 1.5, 1.0, r, g, 60, 160, false, false, 2, false, nil, nil, false)
        DrawLine(door.x, door.y, door.z, spot.x, spot.y, spot.z + 0.3, r, g, 60, 255)
        DrawMarker(2, spot.x, spot.y, spot.z + 0.9, 0, 0, 0, 180.0, 0, 0, 0.35, 0.35, 0.35, r, g, 60, 200, true, true, 2, false, nil, nil, false)

        if IsDisabledControlJustPressed(0, 191) or IsDisabledControlJustPressed(0, 201) then
            if not good then
                lib.notify({ type = 'warning', description = clear and 'The drop-off spot is not level with the pad.' or 'Something is blocking the door side.' })
            end
            result = vec4(pos.x, pos.y, pos.z, heading)
            break
        end
        if IsDisabledControlJustPressed(0, 194) or IsDisabledControlJustPressed(0, 177) or IsDisabledControlJustPressed(0, 200) then break end
        Wait(0)
    end
    lib.hideTextUI()
    DeleteEntity(pad); DeleteEntity(box)
    placing = false
    return result
end

-- ---------------------------------------------------------------------------
-- dialogs
-- ---------------------------------------------------------------------------
local function detailsDialog(title, d)
    d = d or {}
    local s = d.id and SR.state(d.id) or {}
    local input = lib.inputDialog(title, {
        { type = 'input',    label = 'Dock name',        default = d.label or 'New Dock', required = true, max = 40 },
        { type = 'number',   label = 'Scooters in stock', default = s.stock or d.stock or Config.Defaults.stock, min = 0, max = 50 },
        { type = 'number',   label = 'Max stock',         default = d.maxStock or Config.Defaults.maxStock, min = 1, max = 50 },
        { type = 'number',   label = 'Unlock fee ($)',    default = d.unlockFee or Config.Defaults.unlockFee, min = 0 },
        { type = 'number',   label = 'Price per minute ($)', default = d.perMinute or Config.Defaults.perMinute, min = 0 },
        { type = 'checkbox', label = 'Show map blip',     checked = (d.blip == nil) and Config.Defaults.blip or d.blip },
        { type = 'checkbox', label = 'Dock enabled',      checked = d.enabled ~= false },
    })
    if not input then return end
    return { label = input[1], stock = input[2], maxStock = input[3], unlockFee = input[4],
             perMinute = input[5], blip = input[6] == true, enabled = input[7] == true }
end

local openMain, openDock

local function createDock()
    local coords = SR.place()
    if not coords then return openMain() end
    local data = detailsDialog('New Spider Ride dock')
    if not data then return openMain() end
    data.coords = { x = coords.x, y = coords.y, z = coords.z, w = coords.w }
    local id = lib.callback.await('spider_ride:admin:create', false, data)
    if id then
        lib.notify({ type = 'success', description = ('Dock "%s" created.'):format(data.label) })
        Wait(300); openDock(id)
    else
        lib.notify({ type = 'error', description = 'Could not create the dock.' })
    end
end

openDock = function(id)
    local d = SR.find(id)
    if not d then return openMain() end
    local s = SR.state(id)
    local c = d.coords
    lib.registerContext({
        id = 'sr_admin_dock', title = d.label, menu = 'sr_admin_main',
        options = {
            { title = ('%s  ·  stock %d/%d  ·  $%d + $%d/min'):format(d.enabled and 'Active' or 'Disabled', s.stock or d.stock, d.maxStock, d.unlockFee, d.perMinute),
              description = ('id: %s  ·  %.2f, %.2f, %.2f  ·  heading %.1f'):format(d.id, c.x, c.y, c.z, c.w), icon = 'circle-info', readOnly = true },
            { title = 'Teleport to dock', icon = 'location-arrow', onSelect = function()
                local r = math.rad(c.w)
                local x, y = c.x + 2.5 * -math.sin(r), c.y + 2.5 * math.cos(r)     -- in front of the dock
                SetEntityCoords(cache.ped, x, y, c.z + 0.1, false, false, false, false)
                SetEntityHeading(cache.ped, (c.w + 180.0) % 360.0)
            end },
            { title = 'Move / rotate', description = 'Place the dock again with the ghost preview', icon = 'up-down-left-right', onSelect = function()
                local coords = SR.place(vec4(c.x, c.y, c.z, c.w))
                if coords and lib.callback.await('spider_ride:admin:move', false, id, { x = coords.x, y = coords.y, z = coords.z, w = coords.w }) then
                    lib.notify({ type = 'success', description = 'Dock moved.' })
                end
                Wait(300); openDock(id)
            end },
            { title = 'Edit name, stock & prices', icon = 'pen-to-square', onSelect = function()
                local data = detailsDialog('Edit ' .. d.label, d)
                if data and lib.callback.await('spider_ride:admin:update', false, id, data) then
                    lib.notify({ type = 'success', description = 'Dock updated.' })
                end
                Wait(300); openDock(id)
            end },
            { title = 'Refill to max stock', icon = 'battery-full', onSelect = function()
                lib.callback.await('spider_ride:admin:update', false, id, { stock = d.maxStock })
                Wait(300); openDock(id)
            end },
            { title = d.enabled and 'Disable dock' or 'Enable dock', icon = d.enabled and 'toggle-off' or 'toggle-on', onSelect = function()
                lib.callback.await('spider_ride:admin:update', false, id, { enabled = not d.enabled })
                Wait(300); openDock(id)
            end },
            { title = 'Preview animation', description = 'Plays the dispense sequence for you only', icon = 'play', onSelect = function()
                if not SR.play(id, 'dispense', {}) then
                    lib.notify({ type = 'error', description = 'Get closer to the dock (or wait for it to finish).' })
                end
            end },
            { title = 'Delete dock', icon = 'trash', iconColor = '#e03131', onSelect = function()
                local ok = lib.alertDialog({ header = 'Delete ' .. d.label .. '?', content = 'This removes the dock for everyone.', centered = true, cancel = true })
                if ok == 'confirm' and lib.callback.await('spider_ride:admin:delete', false, id) then
                    lib.notify({ type = 'success', description = 'Dock deleted.' })
                end
                Wait(300); openMain()
            end },
        },
    })
    lib.showContext('sr_admin_dock')
end

openMain = function()
    local list = SR.list()
    local opts = {
        { title = 'Create new dock', description = 'Aim where it should go, rotate, press Enter', icon = 'plus', onSelect = createDock },
    }
    local me = GetEntityCoords(cache.ped)
    table.sort(list, function(a, b)
        return #(me - vec3(a.coords.x, a.coords.y, a.coords.z)) < #(me - vec3(b.coords.x, b.coords.y, b.coords.z))
    end)
    for _, d in ipairs(list) do
        local s = SR.state(d.id)
        local dist = #(me - vec3(d.coords.x, d.coords.y, d.coords.z))
        opts[#opts + 1] = {
            title = d.label, icon = d.enabled and 'bolt' or 'ban', arrow = true,
            description = ('%s · stock %d/%d · $%d + $%d/min · %dm away'):format(
                d.enabled and 'Active' or 'Disabled', s.stock or d.stock, d.maxStock, d.unlockFee, d.perMinute, math.floor(dist)),
            onSelect = function() openDock(d.id) end,
        }
    end
    lib.registerContext({ id = 'sr_admin_main', title = ('Spider Ride docks (%d)'):format(#list), options = opts })
    lib.showContext('sr_admin_main')
end

RegisterCommand(Config.AdminCommand, function()
    if placing then return end
    if not lib.callback.await('spider_ride:admin:isAdmin', false) then
        return lib.notify({ type = 'error', description = 'You are not allowed to use this.' })
    end
    openMain()
end, false)
TriggerEvent('chat:addSuggestion', '/' .. Config.AdminCommand, 'Spider Ride: place and manage scooter docks')

-- Diagnostic: spawn a local scooter in front of you (only you see it). If this alone crashes,
-- the problem is the vehicle model/meta, not the dock or the script.
RegisterCommand('sr_testscooter', function()
    if not lib.callback.await('spider_ride:admin:isAdmin', false) then return end
    if not IsModelInCdimage(Config.Model) or not IsModelAVehicle(Config.Model) then
        return lib.notify({ type = 'error', description = 'srscoot model is not loaded - check the stream folder and data files.' })
    end
    lib.requestModel(Config.Model, 10000)
    local p = GetOffsetFromEntityInWorldCoords(cache.ped, 0.0, 2.5, 0.0)
    local v = CreateVehicle(Config.Model, p.x, p.y, p.z, GetEntityHeading(cache.ped), false, false)
    SetModelAsNoLongerNeeded(Config.Model)
    lib.notify({ type = 'success', description = 'Test scooter spawned (deleted in 60 s).' })
    SetTimeout(60000, function() if DoesEntityExist(v) then DeleteEntity(v) end end)
end, false)
