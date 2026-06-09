local CONFIG_FILE = 'config.cfg'

local config = {
    blockInventoryWeapons = true,
    zones = {}
}

local hookId

local function toNumber(value)
    local number = tonumber(value)
    return number
end

local function normalizePoint(point)
    if type(point) ~= 'table' then return end

    local x = toNumber(point.x)
    local y = toNumber(point.y)

    if not x or not y then return end

    return { x = x, y = y }
end

local function normalizePolygonZone(zone)
    if type(zone.points) ~= 'table' or #zone.points < 3 then return end

    local points = {}

    for i = 1, #zone.points do
        local point = normalizePoint(zone.points[i])

        if point then
            points[#points + 1] = point
        end
    end

    if #points < 3 then return end

    return {
        type = 'polygon',
        name = zone.name or 'Red Zone',
        minZ = toNumber(zone.minZ) or -1000.0,
        maxZ = toNumber(zone.maxZ) or 10000.0,
        points = points
    }
end

local function normalizeBoxZone(zone)
    if type(zone.min) ~= 'table' or type(zone.max) ~= 'table' then return end

    local minX = toNumber(zone.min.x)
    local minY = toNumber(zone.min.y)
    local minZ = toNumber(zone.min.z)
    local maxX = toNumber(zone.max.x)
    local maxY = toNumber(zone.max.y)
    local maxZ = toNumber(zone.max.z)

    if not minX or not minY or not maxX or not maxY then return end

    return {
        type = 'box',
        name = zone.name or 'Red Zone',
        min = {
            x = math.min(minX, maxX),
            y = math.min(minY, maxY),
            z = math.min(minZ or -1000.0, maxZ or 10000.0)
        },
        max = {
            x = math.max(minX, maxX),
            y = math.max(minY, maxY),
            z = math.max(minZ or -1000.0, maxZ or 10000.0)
        }
    }
end

local function normalizeConfig(rawConfig)
    local normalized = {
        blockInventoryWeapons = rawConfig.blockInventoryWeapons ~= false,
        zones = {}
    }

    if type(rawConfig.zones) ~= 'table' then
        return normalized
    end

    for i = 1, #rawConfig.zones do
        local zone = rawConfig.zones[i]
        local normalizedZone = normalizePolygonZone(zone) or normalizeBoxZone(zone)

        if normalizedZone then
            normalized.zones[#normalized.zones + 1] = normalizedZone
        else
            print(('[d_red_zone] Server skipped invalid zone at index %s.'):format(i))
        end
    end

    return normalized
end

local function loadConfig()
    local raw = LoadResourceFile(GetCurrentResourceName(), CONFIG_FILE)

    if not raw then
        print(('[d_red_zone] Server could not load %s.'):format(CONFIG_FILE))
        return {
            blockInventoryWeapons = true,
            zones = {}
        }
    end

    local ok, decoded = pcall(json.decode, raw)

    if not ok or type(decoded) ~= 'table' then
        print(('[d_red_zone] Server %s is not valid JSON.'):format(CONFIG_FILE))
        return {
            blockInventoryWeapons = true,
            zones = {}
        }
    end

    local loadedConfig = normalizeConfig(decoded)
    print(('[d_red_zone] Server loaded %s zone(s).'):format(#loadedConfig.zones))

    return loadedConfig
end

local function isInsideBox(coords, zone)
    return coords.x >= zone.min.x and coords.x <= zone.max.x
        and coords.y >= zone.min.y and coords.y <= zone.max.y
        and coords.z >= zone.min.z and coords.z <= zone.max.z
end

local function isInsidePolygon(coords, zone)
    if coords.z < zone.minZ or coords.z > zone.maxZ then return false end

    local inside = false
    local points = zone.points
    local j = #points

    for i = 1, #points do
        local current = points[i]
        local previous = points[j]

        if ((current.y > coords.y) ~= (previous.y > coords.y))
            and (coords.x < (previous.x - current.x) * (coords.y - current.y) / (previous.y - current.y) + current.x) then
            inside = not inside
        end

        j = i
    end

    return inside
end

local function getZoneAtCoords(coords)
    for i = 1, #config.zones do
        local zone = config.zones[i]
        local inside

        if zone.type == 'polygon' then
            inside = isInsidePolygon(coords, zone)
        else
            inside = isInsideBox(coords, zone)
        end

        if inside then
            return zone
        end
    end
end

local function getPlayerZone(source)
    local playerSource = tonumber(source)

    if not playerSource then return end

    local ped = GetPlayerPed(playerSource)

    if not ped or ped == 0 then return end

    return getZoneAtCoords(GetEntityCoords(ped))
end

local function isWeaponItem(item)
    local itemName = type(item) == 'table' and item.name or item

    return type(itemName) == 'string' and itemName:lower():sub(1, 7) == 'weapon_'
end

local function notify(source)
    TriggerClientEvent('ox_lib:notify', source, {
        type = 'error',
        description = 'You can only equip weapons inside red zones.'
    })
end

local function registerOxInventoryHook()
    if hookId or GetResourceState('ox_inventory') ~= 'started' then return end

    hookId = exports.ox_inventory:registerHook('usingItem', function(payload)
        if not config.blockInventoryWeapons or not isWeaponItem(payload.item) then return end

        local zone = getPlayerZone(payload.source)

        if not zone then
            notify(payload.source)
            return false
        end
    end)

    print('[d_red_zone] Registered ox_inventory weapon-use hook.')
end

local function reloadServerConfig(source)
    if source ~= 0 and not IsPlayerAceAllowed(source, 'admin') then return end

    config = loadConfig()
    print('[d_red_zone] Server config reloaded.')
end

RegisterNetEvent('d_red_zone:server:reloadConfig', function()
    reloadServerConfig(source)
end)

RegisterCommand('redzone_reload_server', reloadServerConfig, false)

AddEventHandler('onResourceStart', function(resourceName)
    if resourceName == 'ox_inventory' then
        hookId = nil
        registerOxInventoryHook()
    end
end)

AddEventHandler('onResourceStop', function(resourceName)
    if resourceName == 'ox_inventory' then
        hookId = nil
    end
end)

CreateThread(function()
    config = loadConfig()
    registerOxInventoryHook()
end)
