-- Event Handler
MC_DEBUG = GetConvarInt('mc_debug', 0) ~= 0

AddEventHandler('chatMessage', function(_, _, message)
    if string.sub(message, 1, 1) == '/' then
        CancelEvent()
        return
    end
end)

AddEventHandler('playerDropped', function(reason)
    local src = source
    if not QBCore.Players[src] then return end
    local Player = QBCore.Players[src]
    TriggerEvent('qb-log:server:CreateLog', 'joinleave', 'Dropped', 'red', '**' .. GetPlayerName(src) .. '** (' .. Player.PlayerData.license .. ') left..' .. '\n **Reason:** ' .. reason)
    Player.Functions.SetJobDuty(false)
    Player.Functions.Save()
    QBCore.Player_Buckets[Player.PlayerData.license] = nil
    QBCore.Players[src] = nil

    local result = MySQL.query.await('UPDATE players SET lastloggedout=NOW() WHERE citizenid=@citizenid',{
        ["@citizenid"] = Player.PlayerData.citizenid
    })
end)

-- Player Connecting
local function onPlayerConnecting(name, _, deferrals)
    local src = source
    deferrals.defer()

    if QBCore.Config.Server.Closed and not IsPlayerAceAllowed(src, 'qbadmin.join') then
        return deferrals.done(QBCore.Config.Server.ClosedReason)
    end

    if QBCore.Config.Server.Whitelist then
        Wait(0)
        deferrals.update(string.format(Lang:t('info.checking_whitelisted'), name))
        if not QBCore.Functions.IsWhitelisted(src) then
            return deferrals.done(Lang:t('error.not_whitelisted'))
        end
    end

    Wait(0)
    deferrals.update(string.format('Hello %s. Your license is being checked', name))
    local license = QBCore.Functions.GetIdentifier(src, 'license')

    if not license then
        return deferrals.done(Lang:t('error.no_valid_license'))
    elseif QBCore.Config.Server.CheckDuplicateLicense and QBCore.Functions.IsLicenseInUse(license) and not MC_DEBUG then
        return deferrals.done(Lang:t('error.duplicate_license'))
    end

    Wait(0)
    deferrals.update(string.format(Lang:t('info.checking_ban'), name))

    local success, isBanned, reason = pcall(QBCore.Functions.IsPlayerBanned, src)
    if not success then return deferrals.done(Lang:t('error.connecting_database_error')) end
    if isBanned then return deferrals.done(reason) end

    Wait(0)
    deferrals.update(string.format(Lang:t('info.join_server'), name))
    deferrals.done()

    -- Plus de TriggerClientEvent('QBCore:Client:SharedUpdate', src, QBCore.Shared) ici :
    -- ~127 Ko à chaque connexion (MyCity_PerfMonitor) pour rien. Le joueur est encore à
    -- l'écran de chargement, le script client de qb-core ne tourne pas, personne ne
    -- reçoit l'évènement. Le client a QBShared par ses shared_scripts, demande jobs et
    -- gangs lui-même (client/main.lua, QBCore:GetServerGangs) et les changements à chaud
    -- passent par QBCore:Client:OnSharedUpdateMultiple.
end

AddEventHandler('playerConnecting', onPlayerConnecting)

-- Open & Close Server (prevents players from joining)

--[[
RegisterNetEvent('QBCore:Server:CloseServer', function(reason)
    local src = source
    if QBCore.Functions.HasPermission(src, 'admin') then
        reason = reason or 'No reason specified'
        QBCore.Config.Server.Closed = true
        QBCore.Config.Server.ClosedReason = reason
        for k in pairs(QBCore.Players) do
            if not QBCore.Functions.HasPermission(k, QBCore.Config.Server.WhitelistPermission) then
                QBCore.Functions.Kick(k, reason, nil, nil)
            end
        end
    else
        QBCore.Functions.Kick(src, Lang:t('error.no_permission'), nil, nil)
    end
end)

RegisterNetEvent('QBCore:Server:OpenServer', function()
    local src = source
    if QBCore.Functions.HasPermission(src, 'admin') then
        QBCore.Config.Server.Closed = false
    else
        QBCore.Functions.Kick(src, Lang:t('error.no_permission'), nil, nil)
    end
end)]]

-- Callback Events --

-- Client Callback
RegisterNetEvent('QBCore:Server:TriggerClientCallback', function(name, ...)
    if QBCore.ClientCallbacks[name] then
        QBCore.ClientCallbacks[name](...)
        QBCore.ClientCallbacks[name] = nil
    end
end)

-- Server Callback
RegisterNetEvent('QBCore:Server:TriggerCallback', function(name, ...)
    local src = source
    QBCore.Functions.TriggerCallback(name, src, function(...)
        TriggerClientEvent('QBCore:Client:TriggerCallback', src, name, ...)
    end, ...)
end)

-- Server Latent Callback
RegisterNetEvent('QBCore:Server:TriggerLatentCallback', function(name, ...)
    local src = source
    QBCore.Functions.TriggerCallback(name, src, function(...)
        TriggerLatentClientEvent('QBCore:Client:TriggerCallback', src, 1000000, name, ...)
    end, ...)
end)

-- Player

RegisterNetEvent('QBCore:UpdatePlayer', function()
    local src = source
    -- MyCity: hunger and thirst on hold while the character is being made (MyCity_Appearance sets it server-side)
    local paused = Player(src).state.needsPaused == true
    local Player = QBCore.Functions.GetPlayer(src)
    if not Player then return end
    local newHunger = Player.PlayerData.metadata['hunger']
    local newThirst = Player.PlayerData.metadata['thirst']
    if not Player.PlayerData.metadata.autoheal and not paused then
        newHunger = newHunger - QBCore.Config.Player.HungerRate
        newThirst = newThirst - QBCore.Config.Player.ThirstRate
        if newHunger <= 0 then
            newHunger = 0
        end
        if newThirst <= 0 then
            newThirst = 0
        end
        -- One network event for both values instead of one per key
        Player.Functions.SetMetaDatas({ thirst = newThirst, hunger = newHunger })
    end
    TriggerClientEvent('hud:client:UpdateNeeds', src, newHunger, newThirst)
    Player.Functions.Save()
end)

local function GetCurrentPlayerOnDuty(job)
    local xPlayers = QBCore.Functions.GetQBPlayers()
    local curPlayersOnDuty = 0
    for k, xPlayer in pairs(xPlayers) do
        if xPlayer.PlayerData.job.name == job and xPlayer.PlayerData.job.onduty then
            curPlayersOnDuty = curPlayersOnDuty + 1
        end
    end
    return curPlayersOnDuty
end

-- Prise / fin de service de `src`. Avant, l'évènement réseau prenait le joueur en second
-- argument : n'importe quel client pouvait mettre n'importe qui en ou hors service (par
-- exemple sortir toute la police de service).
local function toggleDuty(src, forcetoggle)
    local Player = QBCore.Functions.GetPlayer(src)
    if not Player then return end

    local bool = Player.PlayerData.job.onduty

    if forcetoggle == 'on' then
        if Player.PlayerData.job.onduty then
            return
        end
    elseif forcetoggle == 'off' then
        if not Player.PlayerData.job.onduty then
            return
        end
    end

    if Player.PlayerData.job.onduty then
        Player.Functions.SetJobDuty(false)
        TriggerClientEvent('QBCore:Notify', src, Lang:t('info.off_duty'))
        TriggerEvent('MyCity_CoreV2:Service:Logs', Player.PlayerData.job.label .. ' - Fin de Service - ' .. Player.PlayerData.rpname, Player.PlayerData.source)
    else
        local autoStatus = (QBCore.Shared.Jobs[Player.PlayerData.job.name] or {}).autostatus == true

        local curPlayerOnDuty = 0
        if autoStatus then
            curPlayerOnDuty = GetCurrentPlayerOnDuty(Player.PlayerData.job.name)
        end

        Player.Functions.SetJobDuty(true)
        TriggerClientEvent('QBCore:Notify', src, Lang:t('info.on_duty'))
        TriggerEvent('MyCity_CoreV2:Service:Logs', Player.PlayerData.job.label .. ' - Prise de Service - ' .. Player.PlayerData.rpname, Player.PlayerData.source)

        if autoStatus and curPlayerOnDuty == 0 then
            TriggerEvent('MyCity_Tab:SetCompanyStatus', true, Player.PlayerData.job.name)
        end
    end

    TriggerEvent('QBCore:Server:SetDuty', src, Player.PlayerData.job.onduty)
    TriggerClientEvent('QBCore:Client:SetDuty', src, Player.PlayerData.job.onduty)
end

-- Clients (vestiaires, téléphone, tablette de police…) : toujours pour l'appelant
RegisterNetEvent('QBCore:ToggleDuty', function(forcetoggle)
    toggleDuty(source, forcetoggle)
end)

-- Appels serveur qui retirent un autre joueur du service (MyCity_Tab, menu admin de
-- MyCity_CoreV2) : évènement non réseau, le joueur est explicite
AddEventHandler('QBCore:ToggleDuty:Server', function(forcetoggle, src)
    toggleDuty(src, forcetoggle)
end)

-- BaseEvents

-- Vehicles
--[[ RegisterServerEvent('baseevents:enteringVehicle', function(veh, seat, modelName, netid)
    local src = source
    local data = {
        vehicle = veh,
        seat = seat,
        name = modelName,
        event = 'Entering'
    }
    TriggerClientEvent('QBCore:Client:VehicleInfo', src, data)
end)

RegisterServerEvent('baseevents:enteredVehicle', function(veh, seat, modelName, netid)
    local src = source
    local data = {
        vehicle = veh,
        seat = seat,
        name = modelName,
        event = 'Entered'
    }
    TriggerClientEvent('QBCore:Client:VehicleInfo', src, data)
    Entity(NetworkGetEntityFromNetworkId(netid)).state.entered = true
end)

RegisterServerEvent('baseevents:enteringAborted', function()
    local src = source
    TriggerClientEvent('QBCore:Client:AbortVehicleEntering', src)
end)

RegisterServerEvent('baseevents:leftVehicle', function(veh, seat, modelName)
    local src = source
    local data = {
        vehicle = veh,
        seat = seat,
        name = modelName,
        event = 'Left'
    }
    TriggerClientEvent('QBCore:Client:VehicleInfo', src, data)
end) ]]

-- Items

-- This event is exploitable and should not be used. It has been deprecated, and will be removed soon.
RegisterNetEvent('QBCore:Server:UseItem', function(item)
    print(string.format('%s triggered QBCore:Server:UseItem by ID %s with the following data. This event is deprecated due to exploitation, and will be removed soon. Check qb-inventory for the right use on this event.', GetInvokingResource(), source))
    QBCore.Debug(item)
end)

-- This event is exploitable and should not be used. It has been deprecated, and will be removed soon. function(itemName, amount, slot)
RegisterNetEvent('QBCore:Server:RemoveItem', function(itemName, amount)
    local src = source
    print(string.format('%s triggered QBCore:Server:RemoveItem by ID %s for %s %s. This event is deprecated due to exploitation, and will be removed soon. Adjust your events accordingly to do this server side with player functions.', GetInvokingResource(), src, amount, itemName))
end)

-- This event is exploitable and should not be used. It has been deprecated, and will be removed soon. function(itemName, amount, slot, info)
RegisterNetEvent('QBCore:Server:AddItem', function(itemName, amount)
    local src = source
    print(string.format('%s triggered QBCore:Server:AddItem by ID %s for %s %s. This event is deprecated due to exploitation, and will be removed soon. Adjust your events accordingly to do this server side with player functions.', GetInvokingResource(), src, amount, itemName))
end)

-- Non-Chat Command Calling (ex: qb-adminmenu)

RegisterNetEvent('QBCore:CallCommand', function(command, args)
    local src = source
    if not QBCore.Commands.List[command] then return end
    local Player = QBCore.Functions.GetPlayer(src)
    if not Player then return end
    local hasPerm = QBCore.Functions.HasPermission(src, 'command.' .. QBCore.Commands.List[command].name)
    if hasPerm then
        if QBCore.Commands.List[command].argsrequired and #QBCore.Commands.List[command].arguments ~= 0 and not args[#QBCore.Commands.List[command].arguments] then
            TriggerClientEvent('QBCore:Notify', src, Lang:t('error.missing_args2'), 'error')
        else
            QBCore.Commands.List[command].callback(src, args)
        end
    else
        TriggerClientEvent('QBCore:Notify', src, Lang:t('error.no_access'), 'error')
    end
end)

-- Use this for player vehicle spawning
-- Vehicle server-side spawning callback (netId)
-- use the netid on the client with the NetworkGetEntityFromNetworkId native
-- convert it to a vehicle via the NetToVeh native
QBCore.Functions.CreateCallback('QBCore:Server:SpawnVehicle', function(source, cb, model, coords, warp)
    local veh = QBCore.Functions.SpawnVehicle(source, model, coords, warp)
    cb(NetworkGetNetworkIdFromEntity(veh))
end)

-- Use this for long distance vehicle spawning
-- vehicle server-side spawning callback (netId)
-- use the netid on the client with the NetworkGetEntityFromNetworkId native
-- convert it to a vehicle via the NetToVeh native
QBCore.Functions.CreateCallback('QBCore:Server:CreateVehicle', function(source, cb, model, coords, warp)
    local veh = QBCore.Functions.CreateAutomobile(source, model, coords, warp)
    cb(NetworkGetNetworkIdFromEntity(veh))
end)

--QBCore.Functions.CreateCallback('QBCore:HasItem', function(source, cb, items, amount)
-- https://github.com/qbcore-framework/qb-inventory/blob/e4ef156d93dd1727234d388c3f25110c350b3bcf/server/main.lua#L2066
--end)

RegisterServerEvent('qb-core:server:forcedeleteentity')
AddEventHandler('qb-core:server:forcedeleteentity', function(entitynetid)
    local entity = NetworkGetEntityFromNetworkId(entitynetid)
    if DoesEntityExist(entity) then
        DeleteEntity(entity)
    end
end)

-- Staff groups from adminmembers: granted on the identifier at start, like the
-- cfg's (QBCore.Functions.GrantStoredGroup), so they apply from the first
-- connection check instead of a second after the character is loaded.
CreateThread(function()
    Wait(0) -- after server/commands.lua has given each qbcore.<group> its ace
    local rows = MySQL.query.await('SELECT identifier, `group` FROM adminmembers') or {}
    local granted = 0
    for i = 1, #rows do
        if QBCore.Functions.GrantStoredGroup(rows[i].identifier, rows[i].group) then
            granted = granted + 1
        end
    end
    print(('[qb-core] %d staff group(s) from adminmembers granted on their license.'):format(granted))
end)

RegisterNetEvent('QBCore:UpdatePlayerHealthAndArmor', function(health, armor)
    local src = source
	local xPlayer = QBCore.Functions.GetPlayer(src)
	if xPlayer then
        -- Fired from a 100ms loop in qb-ambulancejob: batch both keys into one event,
        -- and SetMetaDatas drops it entirely when neither value actually changed.
        xPlayer.Functions.SetMetaDatas({ health = health, armor = armor })
	end
end)

local finishedJobsGangsInit
QBCore.Functions.CreateCallback('QBCore:GetServerGangs', function(source, cb)
    while not finishedJobsGangsInit do Citizen.Wait(0) end
    cb(QBCore.Shared.Gangs, QBCore.Shared.Jobs)
end)

Citizen.CreateThread(function()
    local result = MySQL.query.await([[
        UPDATE players
        SET job = REPLACE(job, '"onduty":true', '"onduty":false')
        WHERE job LIKE '%"onduty":true%';
    ]])

    local jobs = MySQL.query.await('SELECT * FROM jobs', {})
    local jobsData = {}

    -- Le statut automatique était une liste écrite dans shared/jobs.lua ; il est
    -- maintenant une colonne. Sans elle, aucune entreprise n'ouvrirait plus à la
    -- prise de service, et rien ne le dirait : on le dit.
    if jobs[1] and jobs[1].autostatus == nil then
        print('^1[qb-core] La colonne `jobs`.`autostatus` manque : aucune entreprise n\'ouvrira à la prise de service. Voir MyCity_CoreV2/sql/job_autostatus.sql.^0')
    end
    if jobs[1] and jobs[1].loyaltycard == nil then
        print('^1[qb-core] La colonne `jobs`.`loyaltycard` manque : aucune entreprise ne donnera de carte de fidélité. Voir MyCity_CoreV2/sql/job_loyaltycard.sql.^0')
    end

    -- Les grades complétés ci-dessous, à réécrire dans la base : { grades json, nom }
    local filledGrades = {}

    for k,v in pairs(jobs) do
        local grades = json.decode(v.grades) or {}

        -- Un grade sans salaire n'est jamais payé (la boucle de paie de
        -- MyCity_Tab l'ignore, temps de service compris) et un grade sans
        -- période fait échouer l'onglet Grades de la tablette. Les entreprises
        -- créées avant que MyCity_CoreV2 ne mette ses grades en forme *avant*
        -- de les écrire en ont gardé : on comble ce qui manque, sans toucher à
        -- ce qui a été réglé. La période est la même pour tous : 15 min, celle de
        -- la boucle de paie. Ce qui a été comblé est réécrit dans `jobs`.`grades`,
        -- pour que la base dise la même chose que le jeu (1 $ par défaut, 15 min).
        local filled = false
        for level, grade in pairs(grades) do
            if type(grade) == 'table' then
                if grade.label == nil and grade.name ~= nil then grade.label = grade.name; filled = true end
                if grade.level == nil then grade.level = level; filled = true end
                if tonumber(grade.salary) == nil then grade.salary = 1; filled = true
                elseif type(grade.salary) ~= 'number' then grade.salary = tonumber(grade.salary); filled = true end
                if type(grade.period) ~= 'table' or tonumber(grade.period.time) ~= 900000 then
                    grade.period = { label = '15 Minutes', time = 900000 }; filled = true
                end
            end
        end
        if filled then filledGrades[#filledGrades + 1] = { json.encode(grades), v.name } end

        jobsData[v.name] = {
            name = v.name,
            label = v.label,
            type = v.type,
            grades = grades,
            status = v.status,
            announcements = json.decode(v.announcements) or {},
            taxes = json.decode(v.taxes) or {},
            -- oxmysql rend un TINYINT(1) en booléen : `== 1` seul ne suffit pas.
            autostatus = v.autostatus == true or tonumber(v.autostatus) == 1,
            -- Ses employés donnent des cartes de fidélité (MyCity_CoreV2 LoyaltyCard.lua).
            loyaltycard = v.loyaltycard == true or tonumber(v.loyaltycard) == 1
        }
    end

    QBCore.Shared.Jobs = jobsData
    exports['qb-core']:UpdateJobs(QBCore.Shared.Jobs)

    -- Un seul aller-retour pour toutes les entreprises complétées, sans attendre la réponse :
    -- le démarrage n'a pas à patienter, et une seconde fois il n'y a plus rien à réécrire.
    if #filledGrades > 0 then
        MySQL.prepare('UPDATE jobs SET grades = ? WHERE name = ?', filledGrades, function(res)
            if res == nil then
                print(('^1[qb-core] Grades complétés (1 $, 15 min) non réécrits dans `jobs` : %d entreprise(s)^0'):format(#filledGrades))
            else
                print(('^2[qb-core] Grades complétés réécrits dans `jobs` (1 $, 15 min) : %d entreprise(s)^0'):format(#filledGrades))
            end
        end)
    end

    local gangs = MySQL.query.await('SELECT * FROM gangs', {})
    local pvpTypes = MySQL.query.await('SELECT * FROM pvptypes', {})
    local gangsData = {}
    for k,v in pairs(gangs) do
        local grades = json.decode(v.grades) or {}

        for l,w in pairs(grades) do
            grades[l].label = w.name
            grades[l].salary = 0
            grades[l].level = l
            grades[l].period = {
                label = "Aucune",
                time = 0
            }
        end

        gangsData[v.name] = {
            label = v.label,
            type = v.type,
            grades = grades,
        }

        local pvpTypeData = {}
        for l,w in pairs(pvpTypes) do
            if w.name == v.type then
                pvpTypeData = w
            end
        end

        for l,w in pairs(pvpTypeData) do
            if string.match(l, "pvp") then
                gangsData[v.name][l] = w == 1
            end
        end
    end

    QBCore.Shared.Gangs = gangsData
    exports['qb-core']:UpdateGangs(QBCore.Shared.Gangs)
    finishedJobsGangsInit = true
end)