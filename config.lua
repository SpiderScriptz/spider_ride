Config = {}

-- ---------------------------------------------------------------------------
-- Admin / configurator
-- Docks are placed in-game with /srdocks and saved to docks.json in this
-- resource. SeedDocks below is only used the very first time (no docks.json).
-- Permission: players with ace `spider_ride.admin` OR the Qbox 'admin' permission.
--   add_ace group.admin spider_ride.admin allow
-- ---------------------------------------------------------------------------
Config.AdminCommand = 'srdocks'
Config.AdminAce     = 'spider_ride.admin'

Config.SeedDocks = {
    { label = 'Legion Square',  coords = vec4(196.10, -933.20, 29.69, 145.0) },
}

-- defaults for new docks (each dock can override these in the configurator)
Config.Defaults = {
    stock     = 5,      -- scooters available
    maxStock  = 8,      -- a full dock refuses returns
    unlockFee = 50,
    perMinute = 10,
    blip      = true,
}

Config.SpawnDistance  = 120.0  -- props spawn within this distance
Config.ReturnRadius   = 5.0    -- scooter must be this close to the pad to return

-- ---------------------------------------------------------------------------
-- Fees (charged from bank, falls back to cash)
-- ---------------------------------------------------------------------------
Config.MaxMinutes      = 60    -- rental auto-ends after this
Config.LateFee         = 500   -- charged when auto-ended / scooter lost
Config.DamageFee       = 300   -- charged when body health below threshold
Config.DamageThreshold = 600.0

-- ---------------------------------------------------------------------------
-- Vehicle
-- ---------------------------------------------------------------------------
Config.ModelName      = 'srscoot'   -- spawn name (changeable from the admin tablet)
Config.Model          = joaat(Config.ModelName)
Config.PlatePrefix    = 'SRIDE'
Config.MaxSpeedKmh    = 45.0
Config.AnimateScooter = true   -- false = dock animates without the scooter riding on the arm

-- Riding pose. GTA has no stand-up scooter layout, so the script layers a pose
-- over the seated bike pose as a SECONDARY anim (flag 33 = loop + secondary),
-- which keeps throttle/steering working.
-- Custom poses in stream/sr_scooter.ycd:
--   ride = both feet on the deck (moving)
--   stop = hands on the grips, front foot on the deck, other foot on the ground
-- Fallback (used until the .ycd is in stream/): a vanilla standing pose.
Config.RideAnim = {
    enabled   = true,
    dict      = 'sr_scooter',
    clip      = 'ride',
    stopClip  = 'stop',
    stopSpeed = 0.6,    -- m/s: below this (and no throttle) the foot goes down
    moveSpeed = 1.4,    -- m/s: above this (or throttle pressed) the foot comes back up
    blend     = 4.0,    -- blend speed between the two poses (higher = snappier)
    mountBlend = 2.0,   -- blend speed in/out of the pose while getting on/off (lower = smoother)
    steerLock = 38.0,   -- must match fSteeringLock in data/handling.meta (hands follow the bars)
    fallback  = { dict = 'anim@heists@box_carry@', clip = 'idle' },
    flag      = 33,
}

-- Kickstand: folds up when someone rides, drops when the scooter is left parked.
-- Built into srscoot.yft as two extras (1 = stand down, 2 = stand folded).
Config.NoHelmet     = true   -- don't auto-equip a motorbike helmet on the scooter
Config.InstantMount = false  -- true = teleport onto the deck (not recommended: GTA leaves the bike on its stand)

-- Stability: no wheelies / stoppies, keeps the scooter upright, and puts it back on the
-- road if it ever sinks through the ground (the custom model has a thin collision shape).
Config.Stability = {
    enabled   = true,
    maxPitch  = 12.0,   -- degrees nose up/down before the scooter is levelled again
    fallDepth = 1.0,    -- metres below the ground before it is rescued
}

Config.Kickstand = { enabled = true, downExtra = 1, upExtra = 2 }

-- Give keys / set fuel (edit for your key & fuel resources)
Config.GiveKeys = function(source, vehicle, plate)
    if GetResourceState('qbx_vehiclekeys') == 'started' then
        local ok = pcall(function() exports.qbx_vehiclekeys:GiveKeys(source, vehicle) end)
        if ok then return end
    end
    TriggerClientEvent('vehiclekeys:client:SetOwner', source, plate)
end

Config.SetFuel = function(vehicle)
    Entity(vehicle).state.fuel = 100.0     -- ox_fuel / statebag fuel systems
end

Config.Blip = { sprite = 226, colour = 25, scale = 0.7, name = 'Spider Ride' }

-- ---------------------------------------------------------------------------
-- Placement mode controls (configurator)
-- ---------------------------------------------------------------------------
Config.Placement = {
    rotateStep     = 5.0,   -- degrees per scroll notch (hold Shift for 1 degree)
    heightStep     = 0.01,  -- metres per frame with arrow up/down
    maxDistance    = 25.0,  -- how far you can aim the ghost dock
    exitClearance  = 2.6,   -- metres checked on the door side for the scooter
}

-- ---------------------------------------------------------------------------
-- Dock geometry (matches the exported models - do not change)
-- ---------------------------------------------------------------------------
Config.Geo = {
    boxDown     = -1.44,   -- box z offset when lowered (lid flush with pad)
    floor       = 0.08,    -- box floor height
    doorDrop    = -1.32,   -- door slides down by this much
    armTravel   = 1.62,    -- arm extension
    armStages   = 4,
    storedX     = -0.30,   -- scooter x inside the box
    releaseX    = -1.92,   -- scooter x when set down outside
    headingOff  = 90.0,    -- scooter heading relative to the dock
}

-- Sequence timings in seconds (same as the Blender animation, 30 fps)
Config.Timing = {
    dispense = {
        boxUp     = { 0.00, 2.00 },
        doorOpen  = { 2.15, 3.00 },
        armOut    = { 3.15, 5.15 },
        setDown   = { 5.15, 5.50 },
        armIn     = { 5.65, 6.85 },
        doorClose = { 7.00, 7.85 },
        boxDown   = { 8.30, 10.00 },
        handover  = 5.50,
        total     = 10.1,
    },
    ret = {
        snap      = { 0.00, 0.60 },
        boxUp     = { 0.60, 2.60 },
        doorOpen  = { 2.75, 3.60 },
        armOut    = { 3.75, 5.00 },
        lift      = { 5.00, 5.30 },
        armIn     = { 5.45, 7.45 },
        doorClose = { 7.60, 8.45 },
        boxDown   = { 8.90, 10.60 },
        total     = 10.7,
    },
}

Config.Models = {
    pad  = `sr_dock_pad`,
    box  = `sr_dock_box`,
    door = `sr_dock_door`,
    arms = { `sr_dock_arm1`, `sr_dock_arm2`, `sr_dock_arm3`, `sr_dock_arm4` },
}
