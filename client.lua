local CONFIG_FILE = 'config.cfg'
local UNARMED = GetHashKey('WEAPON_UNARMED')

local defaultConfig = {
    checkInterval = 500,
    forceUnarmed = true,
    showNotifications = true,
    blips = {
        enabled = true,
        showArea = true,
        showCenter = true,
        colour = 1,
        alpha = 100,
        sprite = 310,
        scale = 0.8,
        shortRange = false
    },
    zones = {}
}

local currentZone
local config = defaultConfig
local zoneBlips = {}

local weaponControls = {
    24,  -- INPUT_ATTACK
    25,  -- INPUT_AIM
    37,  -- INPUT_SELECT_WEAPON
    47,  -- INPUT_DETONATE
    58,  -- INPUT_THROW_GRENADE
    69,  -- INPUT_VEH_ATTACK
    70,  -- INPUT_VEH_ATTACK2
    92,  -- INPUT_VEH_PASSENGER_ATTACK
    114, -- INPUT_VEH_FLY_ATTACK
    140, -- INPUT_MELEE_ATTACK_LIGHT
    141, -- INPUT_MELEE_ATTACK_HEAVY
    142, -- INPUT_MELEE_ATTACK_ALTERNATE
    143, -- INPUT_MELEE_BLOCK
    257, -- INPUT_ATTACK2
    263, -- INPUT_MELEE_ATTACK1
    264  -- INPUT_MELEE_ATTACK2
}

local function notify(message)
    if not config.showNotifications then return end

    BeginTextCommandThefeedPost('STRING')
    AddTextComponentSubstringPlayerName(message)
    EndTextCommandThefeedPostTicker(false, false)
end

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

local function normalizeBlipConfig(rawConfig)
    local rawBlips = type(rawConfig.blips) == 'table' and rawConfig.blips or {}
    local defaultBlips = defaultConfig.blips

    return {
        enabled = rawBlips.enabled ~= false,
        showArea = rawBlips.showArea ~= false,
        showCenter = rawBlips.showCenter ~= false,
        colour = toNumber(rawBlips.colour) or defaultBlips.colour,
        alpha = toNumber(rawBlips.alpha) or defaultBlips.alpha,
        sprite = toNumber(rawBlips.sprite) or defaultBlips.sprite,
        scale = toNumber(rawBlips.scale) or defaultBlips.scale,
        shortRange = rawBlips.shortRange == true
    }
end

local function normalizeConfig(rawConfig)
    local normalized = {
        checkInterval = toNumber(rawConfig.checkInterval) or defaultConfig.checkInterval,
        forceUnarmed = rawConfig.forceUnarmed ~= false,
        showNotifications = rawConfig.showNotifications ~= false,
        blips = normalizeBlipConfig(rawConfig),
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
            print(('[d_red_zone] Skipped invalid zone at index %s.'):format(i))
        end
    end

    return normalized
end

local function loadConfig()
    local raw = LoadResourceFile(GetCurrentResourceName(), CONFIG_FILE)

    if not raw then
        print(('[d_red_zone] Could not load %s.'):format(CONFIG_FILE))
        return defaultConfig
    end

    local ok, decoded = pcall(json.decode, raw)

    if not ok or type(decoded) ~= 'table' then
        print(('[d_red_zone] %s is not valid JSON.'):format(CONFIG_FILE))
        return defaultConfig
    end

    local loadedConfig = normalizeConfig(decoded)
    print(('[d_red_zone] Loaded %s zone(s).'):format(#loadedConfig.zones))

    return loadedConfig
end

local function clearZoneBlips()
    for i = 1, #zoneBlips do
        RemoveBlip(zoneBlips[i])
    end

    zoneBlips = {}
end

local function setBlipName(blip, name)
    BeginTextCommandSetBlipName('STRING')
    AddTextComponentSubstringPlayerName(name)
    EndTextCommandSetBlipName(blip)
end

local function getPolygonBounds(points)
    if not points[1] then return end

    local minX = points[1].x
    local maxX = points[1].x
    local minY = points[1].y
    local maxY = points[1].y

    for i = 2, #points do
        local point = points[i]

        minX = math.min(minX, point.x)
        maxX = math.max(maxX, point.x)
        minY = math.min(minY, point.y)
        maxY = math.max(maxY, point.y)
    end

    return {
        x = (minX + maxX) / 2,
        y = (minY + maxY) / 2,
        z = 0.0,
        width = math.max(maxX - minX, 1.0),
        height = math.max(maxY - minY, 1.0)
    }
end

local function getZoneBounds(zone)
    if zone.type == 'polygon' then
        local bounds = getPolygonBounds(zone.points)

        if bounds then
            bounds.z = (zone.minZ + zone.maxZ) / 2
        end

        return bounds
    end

    return {
        x = (zone.min.x + zone.max.x) / 2,
        y = (zone.min.y + zone.max.y) / 2,
        z = (zone.min.z + zone.max.z) / 2,
        width = math.max(zone.max.x - zone.min.x, 1.0),
        height = math.max(zone.max.y - zone.min.y, 1.0)
    }
end

local function addZoneBlip(blip)
    zoneBlips[#zoneBlips + 1] = blip
    SetBlipColour(blip, config.blips.colour)
    SetBlipAsShortRange(blip, config.blips.shortRange)
end

local function createZoneBlips()
    clearZoneBlips()

    if not config.blips.enabled then return end

    for i = 1, #config.zones do
        local zone = config.zones[i]
        local bounds = getZoneBounds(zone)

        if bounds then
            if config.blips.showArea then
                local areaBlip = AddBlipForArea(bounds.x, bounds.y, bounds.z, bounds.width, bounds.height)

                SetBlipAlpha(areaBlip, config.blips.alpha)
                addZoneBlip(areaBlip)
            end

            if config.blips.showCenter then
                local centerBlip = AddBlipForCoord(bounds.x, bounds.y, bounds.z)

                SetBlipSprite(centerBlip, config.blips.sprite)
                SetBlipScale(centerBlip, config.blips.scale)
                setBlipName(centerBlip, zone.name)
                addZoneBlip(centerBlip)
            end
        end
    end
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

local function setZone(zone)
    if currentZone == zone then return end

    currentZone = zone
    SetPlayerCanDoDriveBy(PlayerId(), zone ~= nil)

    if zone then
        notify(('Weapons are enabled in %s.'):format(zone.name))
    else
        if config.forceUnarmed then
            SetCurrentPedWeapon(PlayerPedId(), UNARMED, true)
        end

        notify('Weapons are disabled outside red zones.')
    end
end

local function disableWeapons()
    local playerId = PlayerId()
    local ped = PlayerPedId()

    DisablePlayerFiring(playerId, true)
    SetPlayerCanDoDriveBy(playerId, false)

    for i = 1, #weaponControls do
        DisableControlAction(0, weaponControls[i], true)
    end

    if config.forceUnarmed and GetSelectedPedWeapon(ped) ~= UNARMED then
        SetCurrentPedWeapon(ped, UNARMED, true)
    end
end

RegisterCommand('redzone_reload', function()
    config = loadConfig()
    createZoneBlips()
    setZone(getZoneAtCoords(GetEntityCoords(PlayerPedId())))
    TriggerServerEvent('d_red_zone:server:reloadConfig')
    notify('Red zone config reloaded.')
end, false)

CreateThread(function()
    config = loadConfig()
    createZoneBlips()

    while true do
        local ped = PlayerPedId()
        local coords = GetEntityCoords(ped)

        setZone(getZoneAtCoords(coords))

        Wait(currentZone and 100 or config.checkInterval)
    end
end)

CreateThread(function()
    while true do
        if currentZone then
            Wait(250)
        else
            disableWeapons()
            Wait(0)
        end
    end
end)
