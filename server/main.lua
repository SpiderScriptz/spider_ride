-- Spider Ride - server
local RES = GetCurrentResourceName()
local DockList = {}     -- ordered array of dock data (saved to docks.json)
local Docks = {}        -- id -> dock data
local Busy = {}         -- id -> bool
local rentals = {}      -- citizenid -> { src, netId, plate, start, dock }

-- ---------------------------------------------------------------------------
-- helpers
-- ---------------------------------------------------------------------------
local function notify(src, msg, typ)
    TriggerClientEvent('ox_lib:notify', src, { title = 'Spider Ride', description = msg, type = typ or 'inform' })
end

local function getPlayer(src) return exports.qbx_core:GetPlayer(src) end

local function charge(src, amount, reason)
    if amount <= 0 then return true end
    local p = getPlayer(src)
    if not p then return false end
    if p.Functions.RemoveMoney('bank', amount, reason) then return true end
    if p.Functions.RemoveMoney('cash', amount, reason) then return true end
    return false
end

local function isAdmin(src)
    if IsPlayerAceAllowed(src, Config.AdminAce) or IsPlayerAceAllowed(src, 'command.admintablet') then return true end
    local ok, res = pcall(function() return exports.qbx_core:HasPermission(src, 'admin') end)
    return ok and res == true
end

local function num(v, d) v = tonumber(v); if v == nil or v ~= v then return d end return v end
local function int(v, d, lo, hi) return math.floor(math.max(lo, math.min(hi, num(v, d)))) end

local function dockPos(d) return vec3(d.coords.x, d.coords.y, d.coords.z) end

-- heading in [0, 360) rounded to 0.1 degrees, so 89.9999 is stored as 90.0
local function cleanHeading(w)
    w = math.floor(num(w, 0) * 10 + 0.5) / 10
    w = w % 360.0
    return w + 0.0
end

-- local dock offset -> world (heading rotation about Z, same as GetOffsetFromEntityInWorldCoords)
local function offset(d, x, y, z)
    local r = math.rad(d.coords.w)
    local cs, sn = math.cos(r), math.sin(r)
    return vec3(d.coords.x + x * cs - y * sn, d.coords.y + x * sn + y * cs, d.coords.z + z)
end

local function slug(s)
    s = tostring(s or 'dock'):lower():gsub('[^%w]+', '_'):gsub('^_+', ''):gsub('_+$', '')
    if s == '' then s = 'dock' end
    return s:sub(1, 24)
end

local function uniqueId(label)
    local base, id, n = slug(label), slug(label), 1
    while Docks[id] do n = n + 1; id = base .. '_' .. n end
    return id
end

-- validate / normalise dock data coming from the config file or an admin client
local function sanitize(src, old)
    old = old or {}
    local c = src.coords or old.coords or { x = 0, y = 0, z = 0, w = 0 }
    local d = {
        id        = old.id or src.id,
        label     = tostring(src.label or old.label or 'Dock'):sub(1, 40),
        coords    = { x = num(c.x, 0) + 0.0, y = num(c.y, 0) + 0.0, z = num(c.z, 0) + 0.0, w = cleanHeading(c.w) },
        maxStock  = int(src.maxStock, old.maxStock or Config.Defaults.maxStock, 1, 50),
        unlockFee = int(src.unlockFee, old.unlockFee or Config.Defaults.unlockFee, 0, 100000),
        perMinute = int(src.perMinute, old.perMinute or Config.Defaults.perMinute, 0, 100000),
        blip      = (src.blip == nil) and (old.blip ~= false and Config.Defaults.blip) or (src.blip == true),
        enabled   = (src.enabled == nil) and (old.enabled ~= false) or (src.enabled == true),
    }
    d.stock = int(src.stock, old.stock or Config.Defaults.stock, 0, d.maxStock)
    return d
end

-- ---------------------------------------------------------------------------
-- persistence + sync
-- ---------------------------------------------------------------------------
local savePending = false
local function save()
    SaveResourceFile(RES, 'docks.json', json.encode(DockList, { indent = true }), -1)
end
local function saveSoon()
    if savePending then return end
    savePending = true
    SetTimeout(5000, function() savePending = false; save() end)
end

local function syncState(id)
    local d = Docks[id]
    GlobalState['sr_dock:' .. id] = d and { busy = Busy[id] == true, stock = d.stock } or nil
end

local function publish()
    GlobalState.sr_docks = DockList
    for _, d in ipairs(DockList) do syncState(d.id) end
    TriggerClientEvent('spider_ride:client:docksChanged', -1, DockList)
end

local function rebuildIndex()
    Docks = {}
    for _, d in ipairs(DockList) do Docks[d.id] = d end
end

local function load()
    local raw = LoadResourceFile(RES, 'docks.json')
    local list = raw and json.decode(raw)
    DockList = {}
    if type(list) == 'table' and #list > 0 then
        for _, d in ipairs(list) do
            if d.id then DockList[#DockList + 1] = sanitize(d, { id = d.id }) end
        end
    else
        for _, s in ipairs(Config.SeedDocks) do
            rebuildIndex()
            local d = sanitize({ label = s.label, coords = { x = s.coords.x, y = s.coords.y, z = s.coords.z, w = s.coords.w } })
            d.id = uniqueId(d.label)
            DockList[#DockList + 1] = d
        end
        rebuildIndex(); save()
    end
    rebuildIndex()
    print(('[spider_ride] loaded %d dock(s)'):format(#DockList))
end

-- global settings (settings.json overrides config.lua)
local function loadSettings()
    local raw = LoadResourceFile(RES, 'settings.json')
    local s = raw and json.decode(raw)
    if type(s) == 'table' then SR.ApplySettings(SR.SanitizeSettings(s)) end
    GlobalState.sr_settings = SR.CurrentSettings()
end

loadSettings()
load()
publish()

local function setBusy(id, seconds)
    Busy[id] = true; syncState(id)
    SetTimeout(math.floor(seconds * 1000), function()
        Busy[id] = nil; syncState(id)
    end)
end

local function addStock(id, n)
    local d = Docks[id]
    if not d then return end
    d.stock = math.max(0, math.min(d.maxStock, d.stock + n))
    syncState(id); saveSoon()
end

local function endRental(cid, opts)
    local r = rentals[cid]
    if not r then return end
    rentals[cid] = nil
    if r.netId then
        local veh = NetworkGetEntityFromNetworkId(r.netId)
        if opts.delete and veh ~= 0 and DoesEntityExist(veh) then DeleteEntity(veh) end
    end
    if r.src and GetPlayerName(r.src) then
        Player(r.src).state:set('srRental', false, true)
        Player(r.src).state:set('srRentalNet', 0, true)
    end
end

-- ---------------------------------------------------------------------------
-- Rent
-- ---------------------------------------------------------------------------
lib.callback.register('spider_ride:rent', function(src, dockId)
    local d = Docks[dockId]
    local p = getPlayer(src)
    if not d or not p or not d.enabled then return false end
    local cid = p.PlayerData.citizenid
    if rentals[cid] then notify(src, 'You already have a scooter rented.', 'error') return false end
    if Busy[dockId] then notify(src, 'This dock is busy, wait a moment.', 'error') return false end
    if d.stock <= 0 then notify(src, 'No scooters left at this dock.', 'error') return false end
    if #(GetEntityCoords(GetPlayerPed(src)) - dockPos(d)) > 6.0 then return false end
    if not charge(src, d.unlockFee, 'spider-ride-unlock') then
        notify(src, ('You need $%d to unlock a scooter.'):format(d.unlockFee), 'error') return false
    end

    addStock(dockId, -1)
    setBusy(dockId, Config.Timing.dispense.total)
    rentals[cid] = { src = src, dock = dockId, pending = true }
    TriggerClientEvent('spider_ride:client:sequence', -1, dockId, 'dispense', {})

    SetTimeout(math.floor(Config.Timing.dispense.handover * 1000), function()
        local pos = offset(d, Config.Geo.releaseX, 0.0, 0.05)
        local veh = CreateVehicleServerSetter(Config.Model, 'bike', pos.x, pos.y, pos.z, d.coords.w + Config.Geo.headingOff)
        local t = 0
        while not DoesEntityExist(veh) and t < 50 do Wait(20); t = t + 1 end
        if not DoesEntityExist(veh) then
            notify(src, 'Scooter failed to spawn, fee refunded.', 'error')
            local pl = getPlayer(src); if pl then pl.Functions.AddMoney('bank', d.unlockFee, 'spider-ride-refund') end
            addStock(dockId, 1); rentals[cid] = nil
            return
        end
        local plate = (Config.PlatePrefix .. tostring(math.random(100, 999))):sub(1, 8)
        SetVehicleNumberPlateText(veh, plate)
        local netId = NetworkGetNetworkIdFromEntity(veh)
        Entity(veh).state:set('srRental', cid, true)
        Config.SetFuel(veh)
        rentals[cid] = { src = src, netId = netId, plate = plate, start = os.time(), dock = dockId, rate = d.perMinute }
        Player(src).state:set('srRental', true, true)
        Player(src).state:set('srRentalNet', netId, true)
        Config.GiveKeys(src, veh, plate)
        notify(src, ('Scooter unlocked! $%d/min - return it to any Spider Ride dock.'):format(d.perMinute), 'success')
    end)
    return true
end)

-- ---------------------------------------------------------------------------
-- Return
-- ---------------------------------------------------------------------------
lib.callback.register('spider_ride:return', function(src, dockId)
    local d = Docks[dockId]
    local p = getPlayer(src)
    if not d or not p or not d.enabled then return false end
    local cid = p.PlayerData.citizenid
    local r = rentals[cid]
    if not r or not r.netId then notify(src, 'You have no active rental.', 'error') return false end
    if Busy[dockId] then notify(src, 'This dock is busy, wait a moment.', 'error') return false end
    if d.stock >= d.maxStock then notify(src, 'This dock is full, try another one.', 'error') return false end

    local veh = NetworkGetEntityFromNetworkId(r.netId)
    if veh == 0 or not DoesEntityExist(veh) then
        endRental(cid, { delete = false })
        charge(src, Config.LateFee, 'spider-ride-lost')
        notify(src, ('Scooter lost - $%d fee charged.'):format(Config.LateFee), 'error')
        return false
    end
    local vpos = GetEntityCoords(veh)
    if #(vpos - dockPos(d)) > Config.ReturnRadius + 2.0 then
        notify(src, 'Bring the scooter next to the dock.', 'error') return false
    end
    if GetPedInVehicleSeat(veh, -1) ~= 0 then notify(src, 'Get off the scooter first.', 'error') return false end

    local minutes = math.max(1, math.ceil((os.time() - r.start) / 60))
    local cost = minutes * (r.rate or d.perMinute)
    local damaged = GetVehicleBodyHealth(veh) < Config.DamageThreshold
    if damaged then cost = cost + Config.DamageFee end
    charge(src, cost, 'spider-ride-trip')

    local vh = GetEntityHeading(veh)
    endRental(cid, { delete = true })
    addStock(dockId, 1)
    setBusy(dockId, Config.Timing.ret.total)
    TriggerClientEvent('spider_ride:client:sequence', -1, dockId, 'return', { from = vpos, heading = vh })
    notify(src, ('Trip ended: %d min, $%d%s. Thanks for riding!'):format(minutes, cost, damaged and ' (incl. damage fee)' or ''), 'success')
    return true
end)

-- ---------------------------------------------------------------------------
-- Admin configurator API
-- ---------------------------------------------------------------------------
lib.callback.register('spider_ride:admin:isAdmin', function(src) return isAdmin(src) end)

-- admin tablet: docks with live stock/busy state + global settings
local function snapshot()
    local list = {}
    for _, d in ipairs(DockList) do
        local row = {}
        for k, v in pairs(d) do row[k] = v end
        row.busy = Busy[d.id] == true
        list[#list + 1] = row
    end
    return { docks = list, settings = SR.CurrentSettings() }
end

lib.callback.register('spider_ride:admin:list', function(src)
    if not isAdmin(src) then return false, 'No permission' end
    return snapshot()
end)

lib.callback.register('spider_ride:admin:saveSettings', function(src, input)
    if not isAdmin(src) then return false, 'No permission' end
    local s = SR.SanitizeSettings(input)
    SR.ApplySettings(s)
    SaveResourceFile(RES, 'settings.json', json.encode(s, { indent = true }), -1)
    GlobalState.sr_settings = s
    publish()                                   -- re-sends docks so blips / labels rebuild
    print(('[spider_ride] %s changed the global settings'):format(GetPlayerName(src)))
    return snapshot()
end)

lib.callback.register('spider_ride:admin:create', function(src, data)
    if not isAdmin(src) or type(data) ~= 'table' or not data.coords then return false end
    local d = sanitize(data)
    d.id = uniqueId(d.label)
    DockList[#DockList + 1] = d
    rebuildIndex(); save(); publish()
    print(('[spider_ride] %s created dock %s'):format(GetPlayerName(src), d.id))
    return d.id
end)

lib.callback.register('spider_ride:admin:update', function(src, id, data)
    local old = Docks[id]
    if not isAdmin(src) or not old or type(data) ~= 'table' then return false end
    data.coords = nil                       -- position changes go through :move
    local d = sanitize(data, old)
    for k, v in pairs(d) do old[k] = v end
    save(); publish()
    return true
end)

lib.callback.register('spider_ride:admin:move', function(src, id, coords)
    local d = Docks[id]
    if not isAdmin(src) or not d or type(coords) ~= 'table' and type(coords) ~= 'vector4' then return false end
    if Busy[id] then notify(src, 'Dock is busy - try again in a few seconds.', 'error') return false end
    d.coords = { x = num(coords.x, d.coords.x) + 0.0, y = num(coords.y, d.coords.y) + 0.0,
                 z = num(coords.z, d.coords.z) + 0.0, w = cleanHeading(num(coords.w, d.coords.w)) }
    save(); publish()
    return true
end)

lib.callback.register('spider_ride:admin:delete', function(src, id)
    if not isAdmin(src) or not Docks[id] then return false end
    if Busy[id] then notify(src, 'Dock is busy - try again in a few seconds.', 'error') return false end
    for i, d in ipairs(DockList) do
        if d.id == id then table.remove(DockList, i) break end
    end
    GlobalState['sr_dock:' .. id] = nil
    rebuildIndex(); save(); publish()
    print(('[spider_ride] %s deleted dock %s'):format(GetPlayerName(src), id))
    return true
end)

-- ---------------------------------------------------------------------------
-- Timeouts and cleanup
-- ---------------------------------------------------------------------------
CreateThread(function()
    while true do
        Wait(30000)
        local now = os.time()
        for cid, r in pairs(rentals) do
            if r.start and now - r.start > Config.MaxMinutes * 60 then
                local cost = Config.MaxMinutes * (r.rate or 0) + Config.LateFee
                if r.src and GetPlayerName(r.src) then
                    charge(r.src, cost, 'spider-ride-timeout')
                    notify(r.src, ('Rental time limit reached - $%d charged.'):format(cost), 'error')
                end
                addStock(r.dock, 1)
                endRental(cid, { delete = true })
            end
        end
    end
end)

AddEventHandler('playerDropped', function()
    local src = source
    for cid, r in pairs(rentals) do
        if r.src == src then
            addStock(r.dock, 1)
            endRental(cid, { delete = true })
        end
    end
end)

RegisterNetEvent('QBCore:Server:OnPlayerLoaded', function()
    local src = source
    local p = getPlayer(src)
    if not p then return end
    local r = rentals[p.PlayerData.citizenid]
    if r and r.netId then
        r.src = src
        Player(src).state:set('srRental', true, true)
        Player(src).state:set('srRentalNet', r.netId, true)
    end
end)

AddEventHandler('onResourceStop', function(res)
    if res ~= RES then return end
    save()
    for cid in pairs(rentals) do endRental(cid, { delete = true }) end
end)
