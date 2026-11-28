-- Global settings that can be changed in-game (admin tablet -> Spider Ride -> Settings).
-- config.lua holds the defaults; the server saves changes to settings.json and shares the
-- live values through GlobalState.sr_settings. Both sides copy them onto Config.
-- Per-dock values (name, stock, prices, blip, enabled) live in docks.json as before.

SR = SR or {}

--- key -> { min, max } for numeric settings
local NUMERIC = {
    MaxMinutes      = { 1, 1440 },
    LateFee         = { 0, 1000000 },
    DamageFee       = { 0, 1000000 },
    DamageThreshold = { 0, 1000 },
    ReturnRadius    = { 1, 30 },
    SpawnDistance   = { 30, 500 },
    MaxSpeedKmh     = { 5, 200 },
}
local DEFAULTS = { stock = { 0, 50 }, maxStock = { 1, 50 }, unlockFee = { 0, 100000 }, perMinute = { 0, 100000 } }

local function clamp(v, r, d)
    v = tonumber(v)
    if not v or v ~= v then return d end
    return math.max(r[1], math.min(r[2], v))
end

--- Current settings as a plain table (safe for JSON / state bags).
function SR.CurrentSettings()
    local s = { Defaults = {}, Blip = {} }
    for k in pairs(NUMERIC) do s[k] = Config[k] end
    for k in pairs(DEFAULTS) do s.Defaults[k] = Config.Defaults[k] end
    s.Defaults.blip = Config.Defaults.blip ~= false
    s.ModelName = Config.ModelName
    s.AnimateScooter = Config.AnimateScooter ~= false
    s.Blip = { sprite = Config.Blip.sprite, colour = Config.Blip.colour, scale = Config.Blip.scale, name = Config.Blip.name }
    return s
end

--- Cleans admin input. Unknown keys are dropped, numbers clamped. Missing keys keep the current value.
function SR.SanitizeSettings(input)
    local cur = SR.CurrentSettings()
    if type(input) ~= 'table' then return cur end
    local out = { Defaults = {}, Blip = {} }
    for k, r in pairs(NUMERIC) do out[k] = clamp(input[k], r, cur[k]) end
    local d = type(input.Defaults) == 'table' and input.Defaults or {}
    for k, r in pairs(DEFAULTS) do out.Defaults[k] = math.floor(clamp(d[k], r, cur.Defaults[k])) end
    if out.Defaults.stock > out.Defaults.maxStock then out.Defaults.stock = out.Defaults.maxStock end
    if d.blip == nil then out.Defaults.blip = cur.Defaults.blip else out.Defaults.blip = d.blip == true end
    local model = type(input.ModelName) == 'string' and input.ModelName:gsub('[^%w_]', ''):sub(1, 32) or ''
    out.ModelName = model ~= '' and model:lower() or cur.ModelName
    if input.AnimateScooter == nil then out.AnimateScooter = cur.AnimateScooter else out.AnimateScooter = input.AnimateScooter == true end
    local b = type(input.Blip) == 'table' and input.Blip or {}
    out.Blip.sprite = math.floor(clamp(b.sprite, { 0, 1000 }, cur.Blip.sprite))
    out.Blip.colour = math.floor(clamp(b.colour, { 0, 85 }, cur.Blip.colour))
    out.Blip.scale = clamp(b.scale, { 0.1, 3.0 }, cur.Blip.scale)
    out.Blip.name = type(b.name) == 'string' and b.name ~= '' and b.name:sub(1, 40) or cur.Blip.name
    return out
end

--- Copies a sanitized settings table onto Config.
function SR.ApplySettings(s)
    if type(s) ~= 'table' then return end
    for k in pairs(NUMERIC) do if tonumber(s[k]) then Config[k] = tonumber(s[k]) end end
    if type(s.Defaults) == 'table' then
        for k, v in pairs(s.Defaults) do Config.Defaults[k] = v end
    end
    if type(s.ModelName) == 'string' and s.ModelName ~= '' then
        Config.ModelName = s.ModelName
        Config.Model = joaat(s.ModelName)
    end
    if s.AnimateScooter ~= nil then Config.AnimateScooter = s.AnimateScooter end
    if type(s.Blip) == 'table' then
        for k, v in pairs(s.Blip) do Config.Blip[k] = v end
    end
end
