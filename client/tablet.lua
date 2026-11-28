-- Adapter for the srp-admintablet "Spider Ride" app: in-world tools only.
-- Data goes through the spider_ride:admin:* server callbacks.
-- Protocol: TriggerEvent('srp-admintablet:req:spiderride', id, action, data) -> 'srp-admintablet:res'.

local actions = {}

--- data = { start? = {x,y,z,w} } -> { placed, value = {x,y,z,w} }
function actions.place(data)
    local s = data.start
    local start = s and tonumber(s.x) and vec4(s.x + 0.0, s.y + 0.0, s.z + 0.0, (tonumber(s.w) or 0.0) + 0.0) or nil
    local c = SR.place(start)
    if not c then return { placed = false } end
    return { placed = true, value = { x = c.x, y = c.y, z = c.z, w = c.w } }
end

--- Stand in front of the dock, looking at it.
function actions.teleport(c)
    c = c and (c.coords or c)
    if type(c) ~= 'table' or not tonumber(c.x) then return { error = 'No coordinates' } end
    local r = math.rad(tonumber(c.w) or 0.0)
    local x, y = c.x + 2.5 * -math.sin(r), c.y + 2.5 * math.cos(r)
    SetEntityCoords(cache.ped, x, y, c.z + 0.1, false, false, false, false)
    SetEntityHeading(cache.ped, ((tonumber(c.w) or 0.0) + 180.0) % 360.0)
    return { ok = true }
end

--- Plays the dispense animation for this player only.
function actions.preview(data)
    if not SR.play(data.id, 'dispense', {}) then
        return { error = 'Get within 120 m of the dock (and wait for it to finish any animation).' }
    end
    return { ok = true }
end

function actions.myPosition()
    local c = GetEntityCoords(cache.ped)
    return { x = c.x, y = c.y, z = c.z, w = GetEntityHeading(cache.ped) }
end

AddEventHandler('srp-admintablet:req:spiderride', function(id, action, data)
    local fn = actions[action]
    CreateThread(function()
        local ok, result
        if fn then ok, result = pcall(fn, data or {}) end
        TriggerEvent('srp-admintablet:res', id, ok and result or { error = fn and tostring(result) or 'Unknown action' })
    end)
end)
