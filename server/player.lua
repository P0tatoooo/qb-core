QBCore.Players = {}
QBCore.Player = {}
MC_REMOVEWHITELIST = GetConvarInt('mc_removewhitelist', 0) ~= 0
MC_UPDATEDISCORD = GetConvarInt('mc_updatediscord', 0) ~= 0

-- On player login get their data or set defaults
-- Don't touch any of this unless you know what you are doing
-- Will cause major issues!

local resourceName = GetCurrentResourceName()

-- Shared by both branches of QBCore.Player.Login below - the new-character
-- branch used to skip this entirely (SpecialPlayerData.group stayed nil
-- until the player disconnected and reconnected, going through the
-- citizenid branch that actually computes it), so an admin/staff member's
-- permissions weren't in effect on the character they'd just created.
local function resolvePlayerGroup(source, license)
    local group = "user"
    local permissions = QBCore.Functions.GetPermission(source)

    if permissions['god'] then
        group = "god"
    elseif permissions['admin'] then
        group = "admin"
    elseif permissions['mod'] then
        group = "mod"
    elseif permissions['ped'] then
        group = "ped"
    end

    -- adminmembers groups are granted on the license at start, like the cfg's
    -- (server/events.lua): GetPermission above already sees them. A row added to
    -- the table by hand while the server runs is picked up here.
    if group == "user" then
        local result = MySQL.query.await('SELECT `group` FROM adminmembers WHERE identifier=@identifier', { ['@identifier'] = license })
        if result[1] then
            if QBCore.Functions.GrantStoredGroup(license, result[1].group) then
                QBCore.Commands.Refresh(source)
            else
                QBCore.Functions.AddPermission(source, result[1].group) -- not a staff group of Config.Server.Permissions
            end
            group = result[1].group
        end
    end

    return group
end

function QBCore.Player.Login(source, citizenid, newData)
    if source and source ~= '' then
        if citizenid then
            local license = QBCore.Functions.GetIdentifier(source, 'license')
            local steam = QBCore.Functions.GetIdentifier(source, 'steam')
            local PlayerData = MySQL.prepare.await('SELECT *, DATE_FORMAT(creationdate, "%d-%m-%Y %H:%i") AS formatted_creationdate FROM players where citizenid = ?', { citizenid })

            if PlayerData and license == PlayerData.license then
                PlayerData.steam = steam or ''
                PlayerData.money = json.decode(PlayerData.money)
                PlayerData.job = json.decode(PlayerData.job)
                PlayerData.job.grade.level = tonumber(PlayerData.job.grade.level) or 1
                if PlayerData.job.grade.level == 0 then
                    PlayerData.job.grade.level = 1
                end
                if QBCore.Shared.Jobs[PlayerData.job.name] then
                    if QBCore.Shared.Jobs[PlayerData.job.name].grades[PlayerData.job.grade.level]?.name ~= PlayerData.job.grade.name then
                        for k,v in pairs(QBCore.Shared.Jobs[PlayerData.job.name].grades) do
                            if v.name == PlayerData.job.grade.name then
                                PlayerData.job.grade.level = k
                                break
                            end
                        end
                    end

                    TriggerEvent('MyCity_CoreV2:AddDiscordRole', PlayerData.discord, PlayerData.job.name, PlayerData.job.grade.level)
                else
                    PlayerData.job = {
                        name = 'unemployed',
                        label = 'Sans Emploi',
                        payment = 10,
                        type = 'none',
                        onduty = false,
                        isboss = false,
                        grade = {
                            name = 'Chômeur',
                            level = 0
                        }
                    }
                end

                PlayerData.gang = json.decode(PlayerData.gang)
                PlayerData.gang.grade.level = tonumber(PlayerData.gang.grade.level) or 1
                if PlayerData.gang.grade.level == 0 then
                    PlayerData.gang.grade.level = 1
                end
                if QBCore.Shared.Gangs[PlayerData.gang.name] then
                    if QBCore.Shared.Gangs[PlayerData.gang.name].grades[PlayerData.gang.grade.level]?.name ~= PlayerData.gang.grade.name then
                        for k,v in pairs(QBCore.Shared.Gangs[PlayerData.gang.name].grades) do
                            if v.name == PlayerData.gang.grade.name then
                                PlayerData.gang.grade.level = k
                                break
                            end
                        end
                    end

                    TriggerEvent('MyCity_CoreV2:AddDiscordRoleIllegal', PlayerData.discord, PlayerData.gang.name, PlayerData.gang.grade.level)
                else
                    PlayerData.gang = {
                        name = 'civil',
                        label = 'Civil',
                        isboss = false,
                        grade = {
                            name = 'Sans Affiliation',
                            level = 1
                        }
                    }
                end

                PlayerData.coins = 0
                local result = MySQL.query.await('SELECT coins FROM shop_coins WHERE license=@license',{
                    ['@license'] = PlayerData.license
                })
                if result[1] then
                    PlayerData.coins = result[1].coins
                end

                PlayerData.discord = tonumber(PlayerData.discord)
                PlayerData.position = json.decode(PlayerData.position)
                PlayerData.metadata = json.decode(PlayerData.metadata)
                PlayerData.charinfo = json.decode(PlayerData.charinfo)
                PlayerData.bodyparts = json.decode(PlayerData.bodyparts)
                PlayerData.tattoos = json.decode(PlayerData.tattoos)
                PlayerData.skills = json.decode(PlayerData.skills)
                
                local SpecialPlayerData = {}
                SpecialPlayerData.favemotes = json.decode(PlayerData.favemotes) or {}
                SpecialPlayerData.furnitures = json.decode(PlayerData.furnitures) or {}
                PlayerData.favemotes = nil
                PlayerData.furnitures = nil

                SpecialPlayerData.group = resolvePlayerGroup(source, PlayerData.license)

                QBCore.Player.CheckPlayerData(source, PlayerData, SpecialPlayerData)
            else
                DropPlayer(source, Lang:t('info.exploit_dropped'))
            end
        else
            local license = QBCore.Functions.GetIdentifier(source, 'license')
            QBCore.Player.CheckPlayerData(source, newData, {
                favemotes = {},
                furnitures = {},
                group = resolvePlayerGroup(source, license)
            })
        end
        return true
    else
        QBCore.ShowError(resourceName, 'ERROR QBCORE.PLAYER.LOGIN - NO SOURCE GIVEN!')
        return false
    end
end

function QBCore.Player.GetOfflinePlayer(citizenid, discordid)
    local PlayerData
    if citizenid then
        PlayerData = MySQL.prepare.await('SELECT *, DATE_FORMAT(creationdate, "%d-%m-%Y %H:%i") AS formatted_creationdate FROM players where citizenid = ?', { citizenid })
    elseif discordid then
        PlayerData = MySQL.prepare.await('SELECT *, DATE_FORMAT(creationdate, "%d-%m-%Y %H:%i") AS formatted_creationdate FROM players where discord = ? AND cid=1', { discordid })
    end
    if PlayerData then
        PlayerData.coins = 0
        local result = MySQL.query.await('SELECT coins FROM shop_coins WHERE license=@license',{
            ['@license'] = PlayerData.license
        })
        if result[1] then
            PlayerData.coins = result[1].coins
        end

        PlayerData.discord = tonumber(PlayerData.discord)
        PlayerData.money = json.decode(PlayerData.money)
        PlayerData.job = json.decode(PlayerData.job)
        PlayerData.gang = json.decode(PlayerData.gang)
        PlayerData.position = json.decode(PlayerData.position)
        PlayerData.metadata = json.decode(PlayerData.metadata)
        PlayerData.bodyparts = json.decode(PlayerData.bodyparts)
        PlayerData.charinfo = json.decode(PlayerData.charinfo)
        PlayerData.tattoos = json.decode(PlayerData.tattoos)
        PlayerData.skills = json.decode(PlayerData.skills)

        local SpecialPlayerData = {}
        SpecialPlayerData.favemotes = json.decode(PlayerData.favemotes) or {}
        SpecialPlayerData.furnitures = json.decode(PlayerData.furnitures)
        PlayerData.favemotes = nil
        PlayerData.furnitures = nil

        return QBCore.Player.CheckPlayerData(nil, PlayerData, SpecialPlayerData)
    end
    return nil
end

function QBCore.Player.GetPlayerByLicense(license)
    if license then
        local source = QBCore.Functions.GetSource(license)
        if source > 0 then
            return QBCore.Players[source]
        else
            return QBCore.Player.GetOfflinePlayerByLicense(license)
        end
    end
    return nil
end

function QBCore.Player.GetOfflinePlayerByLicense(license)
    if license then
        local result = MySQL.query.await('SELECT *, DATE_FORMAT(creationdate, "%d-%m-%Y %H:%i") AS formatted_creationdate FROM players where license = ? AND cid=1', { license })
        local PlayerData = result[1]
        if PlayerData then
            PlayerData.coins = 0
            local result = MySQL.query.await('SELECT coins FROM shop_coins WHERE license=@license',{
                ['@license'] = PlayerData.license
            })
            if result[1] then
                PlayerData.coins = result[1].coins
            end

            PlayerData.discord = tonumber(PlayerData.discord)
            PlayerData.money = json.decode(PlayerData.money)
            PlayerData.job = json.decode(PlayerData.job)
            PlayerData.gang = json.decode(PlayerData.gang)
            PlayerData.position = json.decode(PlayerData.position)
            PlayerData.metadata = json.decode(PlayerData.metadata)
            PlayerData.charinfo = json.decode(PlayerData.charinfo)
            PlayerData.bodyparts = json.decode(PlayerData.bodyparts)
            PlayerData.tattoos = json.decode(PlayerData.tattoos)
            PlayerData.skills = json.decode(PlayerData.skills)

            local SpecialPlayerData = {}
            SpecialPlayerData.favemotes = json.decode(PlayerData.favemotes) or {}
            SpecialPlayerData.furnitures = json.decode(PlayerData.furnitures) or {}
            PlayerData.favemotes = nil
            PlayerData.furnitures = nil

            return QBCore.Player.CheckPlayerData(nil, PlayerData, SpecialPlayerData)
        end
    end
    return nil
end

local function applyDefaults(playerData, defaults)
    for key, value in pairs(defaults) do
        if type(value) == 'function' then
            playerData[key] = playerData[key] or value()
        elseif type(value) == 'table' then
            playerData[key] = playerData[key] or {}
            applyDefaults(playerData[key], value)
        else
            playerData[key] = playerData[key] or value
        end
    end
end

function QBCore.Player.CheckPlayerData(source, PlayerData, SpecialPlayerData)
    PlayerData = PlayerData or {}
    local Offline = not source

    if source then
        PlayerData.source = source
        PlayerData.license = PlayerData.license or QBCore.Functions.GetIdentifier(source, 'license')
        PlayerData.name = GetPlayerName(source)
    end

    applyDefaults(PlayerData, QBCore.Config.Player.PlayerDefaults)

    return QBCore.Player.CreatePlayer(PlayerData, Offline, SpecialPlayerData)
end

-- On player logout

function QBCore.Player.Logout(source)
    -- [playedtime patch] Logout dropped the player object without ever saving it, so the
    -- current session's playtime (and any other unsaved PlayerData) was discarded.
    if QBCore.Players[source] then QBCore.Player.Save(source) end
    TriggerClientEvent('QBCore:Client:OnPlayerUnload', source)
    TriggerEvent('QBCore:Server:OnPlayerUnload', source)
    TriggerClientEvent('QBCore:Player:UpdatePlayerData', source)
    Wait(200)
    QBCore.Players[source] = nil
end

-- Create a new character
-- Don't touch any of this unless you know what you are doing
-- Will cause major issues!

function QBCore.Player.CreatePlayer(PlayerData, Offline, SpecialPlayerData)
    local self = {}
    self.Functions = {}
    self.PlayerData = PlayerData
    self.Offline = Offline
    self.SpecialPlayerData = SpecialPlayerData


    function self.Functions.UpdatePlayerData()
        if self.Offline then return end
        TriggerEvent('QBCore:Player:SetPlayerData', self.PlayerData)
        TriggerClientEvent('QBCore:Player:SetPlayerData', self.PlayerData.source, self.PlayerData)
    end

    -- Sends only the fields that actually changed instead of the whole PlayerData table (~10.7kb).
    -- `section` is a PlayerData sub-table name ('metadata', 'money', ...) or nil for top-level keys.
    -- `patch` is a { key = value } table of the changed fields.
    -- Server-side listeners still get the full table via the local event, which costs nothing.
    function self.Functions.PatchPlayerData(section, patch)
        if self.Offline then return end
        TriggerEvent('QBCore:Player:SetPlayerData', self.PlayerData)
        TriggerClientEvent('QBCore:Player:PatchPlayerData', self.PlayerData.source, section, patch)
    end

    function self.Functions.UpdateSpecialPlayerData()
        if self.Offline then return end
        TriggerEvent('QBCore:Player:SetSpecialPlayerData', self.SpecialPlayerData)
        TriggerClientEvent('QBCore:Player:SetSpecialPlayerData', self.PlayerData.source, self.SpecialPlayerData)
    end

    local function updateDiscordRoles(discord, oldjob, oldisboss, newjob, newgrade)
        Citizen.CreateThread(function()
            if oldjob ~= 'unemployed' then
                if oldjob ~= newjob then
                    TriggerEvent("MyCity_CoreV2:RemoveDiscordRole", discord, oldjob, true)
                else
                    if (oldisboss and not QBCore.Shared.Jobs[newjob].grades[newgrade].isboss) then
                        TriggerEvent("MyCity_CoreV2:RemoveDiscordRole", discord, "boss")
                    end
                end
            end
            
            Citizen.Wait(3000)
            if newjob ~= 'unemployed' then
                TriggerEvent("MyCity_CoreV2:AddDiscordRole", discord, newjob, newgrade)
            end
        end)
    end

    function self.Functions.SetJob(job, grade)
        job = job:lower()
        grade = tonumber(grade) or 1
        if not QBCore.Shared.Jobs[job] then return false end
        if MC_UPDATEDISCORD then
            updateDiscordRoles(self.PlayerData.discord, self.PlayerData.job.name, self.PlayerData.job.grade.isboss, job, grade)
        end
        self.PlayerData.job = {
            name = job,
            label = QBCore.Shared.Jobs[job].label,
            onduty = QBCore.Shared.Jobs[job].defaultDuty,
            type = QBCore.Shared.Jobs[job].type or 'none',
            grade = {
                name = 'No Grades',
                level = 0,
                payment = 30,
                isboss = false
            }
        }
        local gradeKey = grade
        local jobGradeInfo = QBCore.Shared.Jobs[job].grades[gradeKey]
        if jobGradeInfo then
            self.PlayerData.job.grade.name = jobGradeInfo.name
            self.PlayerData.job.grade.level = tonumber(grade)
            self.PlayerData.job.grade.payment = jobGradeInfo.payment
            self.PlayerData.job.grade.isboss = jobGradeInfo.isboss or false
            self.PlayerData.job.isboss = jobGradeInfo.isboss or false
        end

        if not self.Offline then
            self.Functions.UpdatePlayerData()
            TriggerEvent('QBCore:Server:OnJobUpdate', self.PlayerData.source, self.PlayerData.job)
            TriggerClientEvent('QBCore:Client:OnJobUpdate', self.PlayerData.source, self.PlayerData.job)
        end
        self.Functions.Save()
        return true
    end

    local function updateDiscordRolesIllegal(discord, oldgang, oldisboss, newgang, newgrade)
        Citizen.CreateThread(function()
            if oldgang ~= 'civil' then
                if oldgang ~= newgang then
                    TriggerEvent("MyCity_CoreV2:RemoveDiscordRoleIllegal", discord, oldgang, true)
                else
                    if (oldisboss and not QBCore.Shared.Gangs[newgang].grades[newgrade].isboss) then
                        TriggerEvent("MyCity_CoreV2:RemoveDiscordRoleIllegal", discord, "bossillegal")
                    end
                end
            end
            
            Citizen.Wait(3000)
            if newgang ~= 'civil' then
                TriggerEvent("MyCity_CoreV2:AddDiscordRoleIllegal", discord, newgang, newgrade)
            end
        end)
    end

    function self.Functions.SetGang(gang, grade)
        gang = gang:lower()
        grade = tonumber(grade) or 1
        if not QBCore.Shared.Gangs[gang] then return false end
        if MC_UPDATEDISCORD then
            updateDiscordRolesIllegal(self.PlayerData.discord, self.PlayerData.gang.name, self.PlayerData.gang.grade.isboss, gang, grade)
        end
        self.PlayerData.gang = {
            name = gang,
            label = QBCore.Shared.Gangs[gang].label,
            grade = {
                name = 'No Grades',
                level = 0,
                isboss = false
            }
        }
        local gradeKey = grade
        local gangGradeInfo = QBCore.Shared.Gangs[gang].grades[gradeKey]
        if gangGradeInfo then
            self.PlayerData.gang.grade.name = gangGradeInfo.name
            self.PlayerData.gang.grade.level = tonumber(grade)
            self.PlayerData.gang.grade.isboss = gangGradeInfo.isboss or false
            self.PlayerData.gang.isboss = gangGradeInfo.isboss or false
        end

        if not self.Offline then
            self.Functions.UpdatePlayerData()
            TriggerEvent('QBCore:Server:OnGangUpdate', self.PlayerData.source, self.PlayerData.gang)
            TriggerClientEvent('QBCore:Client:OnGangUpdate', self.PlayerData.source, self.PlayerData.gang)
        end
        self.Functions.Save()
        return true
    end

    function self.Functions.Notify(text, type, lenght)
        TriggerClientEvent('QBCore:Notify', self.PlayerData.source, text, type, lenght)
    end

    function self.Functions.HasItem(items, amount)
        return QBCore.Functions.HasItem(self.PlayerData.source, items, amount)
    end

    function self.Functions.SetJobDuty(onDuty)
        self.PlayerData.job.onduty = onDuty
        TriggerEvent('QBCore:Server:OnJobUpdate', self.PlayerData.source, self.PlayerData.job)
        TriggerClientEvent('QBCore:Client:OnJobUpdate', self.PlayerData.source, self.PlayerData.job)
        self.Functions.UpdatePlayerData()
        self.Functions.Save()
    end

    function self.Functions.SetPlayerData(key, val)
        if not key or type(key) ~= 'string' then return end
        self.PlayerData[key] = val
        -- job/gang are read off the full table by external bridges (ox_inventory), keep them whole.
        if key == 'job' or key == 'gang' or key == 'metadata' then
            self.Functions.UpdatePlayerData()
        else
            self.Functions.PatchPlayerData(nil, { [key] = val })
        end
    end

    function self.Functions.SetSpecialPlayerData(key, val)
        if not key or type(key) ~= 'string' then return end
        self.SpecialPlayerData[key] = val
        local result = MySQL.query.await('UPDATE players SET ' .. key .. '=@key WHERE citizenid=@citizenid',{
            ['@key'] = json.encode(val),
            ['@citizenid'] = self.PlayerData.citizenid
        })
        self.Functions.UpdateSpecialPlayerData()
    end

    -- Metadata keys that external resources watch through the full-table net event
    -- (ox_inventory's qb bridge tracks isdead/inlaststand). These keep the full push;
    -- they change on death/revive only, so the cost is irrelevant.
    local FULL_SYNC_META = {
        isdead = true,
        inlaststand = true,
    }

    -- Returns true when the value is actually new. Tables are always considered changed
    -- because callers commonly mutate them in place (see AddJobReputation).
    local function metaChanged(meta, val)
        if type(val) == 'table' then return true end
        return self.PlayerData.metadata[meta] ~= val
    end

    function self.Functions.SetMetaData(meta, val)
        if not meta or type(meta) ~= 'string' then return end
        if meta == 'hunger' or meta == 'thirst' then
            val = val > 100 and 100 or val
        end
        -- Nothing to sync. This alone kills the qb-ambulancejob 100ms health/armor loop,
        -- which otherwise re-sent the whole PlayerData table while nothing had changed.
        if not metaChanged(meta, val) then return end
        if meta == 'hunger' or meta == 'thirst' then
            TriggerClientEvent('QBCore:Client:OnHungerThirstUpdate', self.PlayerData.source, meta, val)
        end
        self.PlayerData.metadata[meta] = val
        -- val == nil has to take the full-sync path: `{ [meta] = nil }` builds an
        -- EMPTY table, so the patch carries nothing and the client keeps the old
        -- value forever. Clearing a key (e.g. bulletproofvest on unequip) was
        -- silently never reaching clients at all.
        if val == nil or FULL_SYNC_META[meta] then
            self.Functions.UpdatePlayerData()
        else
            self.Functions.PatchPlayerData('metadata', { [meta] = val })
        end
    end

    -- Batch variant: applies several metadata keys in one network event instead of one each.
    function self.Functions.SetMetaDatas(metas)
        if type(metas) ~= 'table' then return end
        local patch, count, fullSync = {}, 0, false
        for meta, val in pairs(metas) do
            if type(meta) == 'string' then
                if meta == 'hunger' or meta == 'thirst' then
                    val = val > 100 and 100 or val
                end
                if metaChanged(meta, val) then
                    if meta == 'hunger' or meta == 'thirst' then
                        TriggerClientEvent('QBCore:Client:OnHungerThirstUpdate', self.PlayerData.source, meta, val)
                    end
                    self.PlayerData.metadata[meta] = val
                    patch[meta] = val
                    count = count + 1
                    -- Same nil problem as SetMetaData above: a nil never lands
                    -- in `patch`, so the deletion can only travel as a full sync.
                    if val == nil or FULL_SYNC_META[meta] then fullSync = true end
                end
            end
        end
        if count == 0 then return end
        if fullSync then
            self.Functions.UpdatePlayerData()
        else
            self.Functions.PatchPlayerData('metadata', patch)
        end
    end

    function self.Functions.GetMetaData(meta)
        if not meta or type(meta) ~= 'string' then return end
        return self.PlayerData.metadata[meta]
    end

    function self.Functions.GetCoords()
        local playerCoords

        local playerPed
        if tonumber(self.PlayerData.source) then
            playerPed = GetPlayerPed(self.PlayerData.source)
        end
        
        if playerPed and DoesEntityExist(playerPed) then
            local coord = GetEntityCoords(playerPed)
            playerCoords = vec4(coord.x, coord.y, coord.z, GetEntityHeading(playerPed))
        else
            if self.PlayerData.position and self.PlayerData.position.x then
                playerCoords = vec4(self.PlayerData.position.x, self.PlayerData.position.y, self.PlayerData.position.y, self.PlayerData.position.w or 0.0)
            else
                playerCoords = vector4(0,0,0,0)
            end
        end
        return playerCoords or vector4(0,0,0,0)
    end

    function self.Functions.AddJobReputation(amount)
        if not amount then return end
        amount = tonumber(amount)
        self.PlayerData.metadata['jobrep'][self.PlayerData.job.name] = self.PlayerData.metadata['jobrep'][self.PlayerData.job.name] + amount
        self.Functions.PatchPlayerData('metadata', { jobrep = self.PlayerData.metadata['jobrep'] })
    end

    function self.Functions.AddMoney(moneytype, amount, reason, manual)
        reason = reason or 'unknown'
        moneytype = moneytype:lower()
        amount = tonumber(amount)
        if amount < 0 then return end
        if not self.PlayerData.money[moneytype] then return false end
        self.PlayerData.money[moneytype] = self.PlayerData.money[moneytype] + amount

        if self.Offline then
            self.Functions.Save()

            if moneytype == "bank" then
                TriggerEvent('MyCity_Banking:CreateStatement2', self.PlayerData.citizenid, amount, reason, 'deposit', 'player', manual)
            end
        else
            self.Functions.PatchPlayerData('money', { [moneytype] = self.PlayerData.money[moneytype] })
            TriggerClientEvent('QBCore:Client:OnMoneyChange', self.PlayerData.source, moneytype, amount, 'add', reason)
            TriggerEvent('QBCore:Server:OnMoneyChange', self.PlayerData.source, moneytype, amount, 'add', reason)

            if moneytype == "bank" then
                TriggerEvent('MyCity_Banking:CreateStatement', self.PlayerData.source, amount, reason, 'deposit', 'player', manual)
            end
        end

        return true
    end

    function self.Functions.RemoveMoney(moneytype, amount, reason, manual)
        reason = reason or 'unknown'
        moneytype = moneytype:lower()
        amount = tonumber(amount)
        if amount < 0 then return end
        if not self.PlayerData.money[moneytype] then return false end
        for _, mtype in pairs(QBCore.Config.Money.DontAllowMinus) do
            if mtype == moneytype then
                if (self.PlayerData.money[moneytype] - amount) < 0 then
                    return false
                end
            end
        end
        self.PlayerData.money[moneytype] = self.PlayerData.money[moneytype] - amount

        if self.Offline then
            self.Functions.Save()

            if moneytype == "bank" then
                TriggerEvent('MyCity_Banking:CreateStatement2', self.PlayerData.citizenid, amount, reason, 'withdraw', 'player', manual)
            end
        else
            self.Functions.PatchPlayerData('money', { [moneytype] = self.PlayerData.money[moneytype] })

            TriggerClientEvent('QBCore:Client:OnMoneyChange', self.PlayerData.source, moneytype, amount, 'remove', reason)
            TriggerEvent('QBCore:Server:OnMoneyChange', self.PlayerData.source, moneytype, amount, 'remove', reason)

            if moneytype == "bank" then
                TriggerEvent('MyCity_Banking:CreateStatement', self.PlayerData.source, amount, reason, 'withdraw', 'player', manual)
            end
        end

        return true
    end

    function self.Functions.SetMoney(moneytype, amount, reason)
        reason = reason or 'unknown'
        moneytype = moneytype:lower()
        amount = tonumber(amount)
        if amount < 0 then return false end
        if not self.PlayerData.money[moneytype] then return false end
        local difference = amount - self.PlayerData.money[moneytype]
        self.PlayerData.money[moneytype] = amount

        if self.Offline then
            self.Functions.Save()
        else
            self.Functions.PatchPlayerData('money', { [moneytype] = self.PlayerData.money[moneytype] })
            TriggerClientEvent('QBCore:Client:OnMoneyChange', self.PlayerData.source, moneytype, amount, 'set', reason)
            TriggerEvent('QBCore:Server:OnMoneyChange', self.PlayerData.source, moneytype, amount, 'set', reason)
        end

        return true
    end

    function self.Functions.GetMoney(moneytype)
        if not moneytype then return false end
        moneytype = moneytype:lower()
        return self.PlayerData.money[moneytype]
    end

    function self.Functions.SetCreditCard(cardNumber)
        self.PlayerData.charinfo.card = cardNumber
        self.Functions.PatchPlayerData('charinfo', { card = cardNumber })
    end

    function self.Functions.GetCardSlot(cardNumber, cardType)
        local item = tostring(cardType):lower()
        local slots = exports['qb-inventory']:GetSlotsByItem(self.PlayerData.items, item)
        for _, slot in pairs(slots) do
            if slot then
                if self.PlayerData.items[slot].info.cardNumber == cardNumber then
                    return slot
                end
            end
        end
        return nil
    end

    function self.Functions.Save()
        if self.Offline then
            QBCore.Player.SaveOffline(self.PlayerData)
        else
            QBCore.Player.Save(self.PlayerData.source)
        end
    end

    function self.Functions.Logout()
        if self.Offline then return end
        QBCore.Player.Logout(self.PlayerData.source)
    end

    function self.Functions.AddMethod(methodName, handler)
        self.Functions[methodName] = handler
    end

    function self.Functions.AddField(fieldName, data)
        self[fieldName] = data
    end

    function self.Functions.AddItem(item, count, metadata, slot)
        return exports.ox_inventory:AddItem(self.PlayerData.source, item, count, metadata, slot)
    end

    function self.Functions.RemoveItem(item, count, slot, metadata)
        return exports.ox_inventory:RemoveItem(self.PlayerData.source, item, count, metadata, slot)
    end

    function self.Functions.GetItemBySlot(slot)
        return exports.ox_inventory:GetSlot(self.PlayerData.source, slot)
    end

    function self.Functions.GetItemByName(name, metadata, strict)
        local result = exports.ox_inventory:GetSlotWithItem(self.PlayerData.source, name, metadata, strict)
        if result then
            return result
        else
            local items = exports.ox_inventory:Items()
            return {count = 0, label = items[name]?.label or "N/A"}
        end
    end

    function self.Functions.GetItemsByName(name, metadata, strict)
        local result = exports.ox_inventory:GetSlotsWithItem(self.PlayerData.source, name, metadata, strict)
        return result
    end

    if self.Offline then
        return self
    else
        -- [playedtime patch] session clock. Sibling of PlayerData, not inside it,
        -- so Save() never serialises it and it dies with the player object.
        self.sessionStart = GetGameTimer()
        QBCore.Players[self.PlayerData.source] = self
        QBCore.Player.Save(self.PlayerData.source)
        TriggerEvent('QBCore:Server:PlayerLoaded', self)
        self.Functions.UpdatePlayerData()
        self.Functions.UpdateSpecialPlayerData()
    end
end

-- Add a new function to the Functions table of the player class
-- Use-case:
--[[
    AddEventHandler('QBCore:Server:PlayerLoaded', function(Player)
        QBCore.Functions.AddPlayerMethod(Player.PlayerData.source, "functionName", function(oneArg, orMore)
            -- do something here
        end)
    end)
]]

function QBCore.Functions.AddPlayerMethod(ids, methodName, handler)
    local idType = type(ids)
    if idType == 'number' then
        if ids == -1 then
            for _, v in pairs(QBCore.Players) do
                v.Functions.AddMethod(methodName, handler)
            end
        else
            if not QBCore.Players[ids] then return end

            QBCore.Players[ids].Functions.AddMethod(methodName, handler)
        end
    elseif idType == 'table' and table.type(ids) == 'array' then
        for i = 1, #ids do
            QBCore.Functions.AddPlayerMethod(ids[i], methodName, handler)
        end
    end
end

-- Add a new field table of the player class
-- Use-case:
--[[
    AddEventHandler('QBCore:Server:PlayerLoaded', function(Player)
        QBCore.Functions.AddPlayerField(Player.PlayerData.source, "fieldName", "fieldData")
    end)
]]

function QBCore.Functions.AddPlayerField(ids, fieldName, data)
    local idType = type(ids)
    if idType == 'number' then
        if ids == -1 then
            for _, v in pairs(QBCore.Players) do
                v.Functions.AddField(fieldName, data)
            end
        else
            if not QBCore.Players[ids] then return end

            QBCore.Players[ids].Functions.AddField(fieldName, data)
        end
    elseif idType == 'table' and table.type(ids) == 'array' then
        for i = 1, #ids do
            QBCore.Functions.AddPlayerField(ids[i], fieldName, data)
        end
    end
end

-- Save player info to database (make sure citizenid is the primary key in your database)

function QBCore.Player.Save(source)
    local ped = GetPlayerPed(source)
    local pcoords = GetEntityCoords(ped)
    local pheading = GetEntityHeading(ped)
    local PlayerData = QBCore.Players[source].PlayerData
    -- [playedtime patch] credit elapsed session time (ms) before metadata is serialised.
    -- Resetting sessionStart makes this idempotent: two saves back to back credit the
    -- interval once, so no caller needs to know about playedtime at all.
    local player = QBCore.Players[source]
    if player.sessionStart and PlayerData and PlayerData.metadata then
        local now = GetGameTimer()
        PlayerData.metadata.playedtime = (PlayerData.metadata.playedtime or 0) + (now - player.sessionStart)
        player.sessionStart = now
    end
    if PlayerData then
        MySQL.insert('INSERT INTO players (citizenid, cid, license, discord, name, steam, rpname, money, charinfo, job, gang, position, metadata, bodyparts, tattoos, currentproperty, mugshot, phone, skills) VALUES (:citizenid, :cid, :license, :discord, :name, :steam, :rpname, :money, :charinfo, :job, :gang, :position, :metadata, :bodyparts, :tattoos, :currentproperty, :mugshot, :phone, :skills) ON DUPLICATE KEY UPDATE cid = :cid, name = :name, steam = :steam, rpname = :rpname, money = :money, charinfo = :charinfo, job = :job, gang = :gang, position = :position, metadata = :metadata, bodyparts = :bodyparts, tattoos = :tattoos, currentproperty = :currentproperty, mugshot = :mugshot, phone = :phone, skills = :skills', {
            citizenid = PlayerData.citizenid,
            cid = tonumber(PlayerData.cid),
            license = PlayerData.license,
            discord = PlayerData.discord,
            name = PlayerData.name:gsub("[^%w%s]", ""),
            steam = PlayerData.steam or '',
            rpname = PlayerData.rpname,
            money = json.encode(PlayerData.money),
            charinfo = json.encode(PlayerData.charinfo),
            job = json.encode(PlayerData.job),
            gang = json.encode(PlayerData.gang),
            position = json.encode(vec4(pcoords.x, pcoords.y, pcoords.z, pheading)),
            metadata = json.encode(PlayerData.metadata),
            bodyparts = json.encode(PlayerData.bodyparts),
            tattoos = json.encode(PlayerData.tattoos),
            skills = json.encode(PlayerData.skills),
            currentproperty = PlayerData.currentproperty,
            mugshot = PlayerData.mugshot,
            phone = PlayerData.phone
        })
        --if GetResourceState('qb-inventory') ~= 'missing' then exports['qb-inventory']:SaveInventory(source) end
        --QBCore.ShowSuccess(resourceName, PlayerData.name .. ' PLAYER SAVED!')
    else
        QBCore.ShowError(resourceName, 'ERROR QBCORE.PLAYER.SAVE - PLAYERDATA IS EMPTY!')
    end
end

function QBCore.Player.SaveOffline(PlayerData)
    if PlayerData then
        MySQL.insert('INSERT INTO players (citizenid, cid, license, discord, name, steam, rpname, money, charinfo, job, gang, position, metadata, bodyparts, tattoos, currentproperty, mugshot, phone, skills) VALUES (:citizenid, :cid, :license, :discord, :name, :steam, :rpname, :money, :charinfo, :job, :gang, :position, :metadata, :bodyparts, :tattoos, :currentproperty, :mugshot, :phone, :skills) ON DUPLICATE KEY UPDATE cid = :cid, name = :name, steam = :steam, rpname = :rpname, money = :money, charinfo = :charinfo, job = :job, gang = :gang, position = :position, metadata = :metadata, bodyparts = :bodyparts, tattoos = :tattoos, currentproperty = :currentproperty, mugshot = :mugshot, phone = :phone, skills = :skills', {
            citizenid = PlayerData.citizenid,
            cid = tonumber(PlayerData.cid),
            license = PlayerData.license,
            discord = PlayerData.discord,
            name = PlayerData.name:gsub("[^%w%s]", ""),
            steam = PlayerData.steam or '',
            rpname = PlayerData.rpname,
            money = json.encode(PlayerData.money),
            charinfo = json.encode(PlayerData.charinfo),
            job = json.encode(PlayerData.job),
            gang = json.encode(PlayerData.gang),
            position = json.encode(PlayerData.position),
            metadata = json.encode(PlayerData.metadata),
            bodyparts = json.encode(PlayerData.bodyparts),
            tattoos = json.encode(PlayerData.tattoos),
            skills = json.encode(PlayerData.skills),
            currentproperty = PlayerData.currentproperty,
            mugshot = PlayerData.mugshot,
            phone = PlayerData.phone
        })
        --if GetResourceState('qb-inventory') ~= 'missing' then exports['qb-inventory']:SaveInventory(PlayerData, true) end
        --QBCore.ShowSuccess(resourceName, PlayerData.name .. ' OFFLINE PLAYER SAVED!')
    else
        QBCore.ShowError(resourceName, 'ERROR QBCORE.PLAYER.SAVEOFFLINE - PLAYERDATA IS EMPTY!')
    end
end

-- Delete character

local playertables = { -- Add tables as needed
    --{ table = 'players' },
    --{ table = 'apartments' },
    --{ table = 'bank_accounts' },
    --{ table = 'crypto_transactions' },
    --{ table = 'phone_invoices' },
    --{ table = 'phone_messages' },
    --{ table = 'playerskins' },
    --{ table = 'player_contacts' },
    --{ table = 'player_houses' },
    --{ table = 'player_mails' },
    --{ table = 'player_outfits' },
    --{ table = 'player_vehicles' }
}

--[[ function QBCore.Player.DeleteCharacter(source, citizenid)
    local license = QBCore.Functions.GetIdentifier(source, 'license')
    local result = MySQL.scalar.await('SELECT license FROM players where citizenid = ?', { citizenid })
    if license == result then
        local query = 'DELETE FROM %s WHERE citizenid = ?'
        local tableCount = #playertables
        local queries = table.create(tableCount, 0)

        for i = 1, tableCount do
            local v = playertables[i]
            queries[i] = { query = query:format(v.table), values = { citizenid } }
        end

        MySQL.transaction(queries, function(result2)
            if result2 then
                TriggerEvent('qb-log:server:CreateLog', 'joinleave', 'Character Deleted', 'red', '**' .. GetPlayerName(source) .. '** ' .. license .. ' deleted **' .. citizenid .. '**..')
            end
        end)
    else
        DropPlayer(source, Lang:t('info.exploit_dropped'))
        TriggerEvent('qb-log:server:CreateLog', 'anticheat', 'Anti-Cheat', 'white', GetPlayerName(source) .. ' Has Been Dropped For Character Deletion Exploit', true)
    end
end ]]

function QBCore.Player.ForceDeleteCharacter(citizenid, sourceplayer)
    local result = MySQL.scalar.await('SELECT license FROM players where citizenid = ?', { citizenid })
    if result then
        -- Un wipe à moitié fait est pire qu'un wipe qui n'a pas eu lieu : on
        -- s'assure que les trois archives sont exploitables avant de toucher
        -- au personnage.
        if not (QBCore.Functions.CanCopyRows('players', 'old_players')
            and QBCore.Functions.CanCopyRows('player_vehicles', 'old_player_vehicles')
            and QBCore.Functions.CanCopyRows('properties', 'old_properties')) then
            print(('^1[qb-core] Wipe de %s annulé : tables d\'archive inexploitables^7'):format(citizenid))
            return
        end

        local Player = QBCore.Functions.GetPlayerByCitizenId(citizenid)

        if Player and Player.PlayerData.source ~= sourceplayer then
            DropPlayer(Player.PlayerData.source, 'Votre personnage a été wipe par un administrateur')
        end

        local Player = QBCore.Functions.GetOfflinePlayerByCitizenId(citizenid)

        local archived = QBCore.Functions.CopyRows({
            { source = 'players', target = 'old_players', where = 'citizenid = ?', params = { citizenid } },
            { source = 'player_vehicles', target = 'old_player_vehicles', where = 'citizenid = ? AND premium = "no" AND job = "civ"', params = { citizenid } }
        })

        if not archived then
            print(('^1[qb-core] Wipe de %s annulé : archivage impossible^7'):format(citizenid))
            return
        end

        if MC_UPDATEDISCORD then
            if Player.PlayerData.cid == 1 then
                if Player.PlayerData.job.name ~= "unemployed" then
                    TriggerEvent('MyCity_CoreV2:RemoveDiscordRole', Player.PlayerData.discord, Player.PlayerData.job.name, true)
                end
                if Player.PlayerData.gang.name ~= "civil" then
                    TriggerEvent('MyCity_CoreV2:RemoveDiscordRoleIllegal', Player.PlayerData.discord, Player.PlayerData.gang.name, true)
                end
            end
        end

        -- Custom tattoos designed for this character: the ownership and wear
        -- rows go, and any tattoo left with no wearer at all is deleted from
        -- the catalog and MC_Tattoos' files rather than accumulating forever.
        if GetResourceState('MyCity_Appearance') == 'started' then
            pcall(function() exports['MyCity_Appearance']:OnCharacterWiped(citizenid) end)
        end

        -- Police bracelets of this character end with it: kept in the Tab's
        -- list, tagged « Terminé ».
        if GetResourceState('MyCity_Tab') == 'started' and Player and Player.PlayerData.charinfo then
            local charinfo = Player.PlayerData.charinfo
            local ok, err = pcall(function()
                exports['MyCity_Tab']:FinishBraceletsOfCharacter(charinfo.firstname, charinfo.lastname, citizenid)
            end)
            if not ok then
                print(('^1[qb-core] Wipe de %s : bracelets non terminés (%s)^7'):format(citizenid, tostring(err)))
            end
        end

        local result = MySQL.query.await('DELETE FROM players WHERE citizenid = @citizenid', {['@citizenid'] = citizenid})
        local result = MySQL.query.await('DELETE FROM player_vehicles WHERE citizenid = @citizenid AND premium = "no" AND job = "civ"', {
            ['@citizenid'] = citizenid
        })

        local result = MySQL.query.await('SELECT plate,type,glovebox,trunk FROM player_vehicles WHERE citizenid = @citizenid AND job = "civ"', {
            ['@citizenid'] = citizenid
        })

        for k,v in pairs(result) do
            local text = "Glovebox :\n" .. (v.glovebox or '') .. '\nCoffre :\n' .. (v.trunk or '')
            TriggerEvent('MyCity_CoreV2:DeleteTrunks:Logs', "Suppression Coffre Véhicule Premium - " .. v.plate, text)

            exports.ox_inventory:ClearInventory('glovebox' .. v.plate, false)
            exports.ox_inventory:ClearInventory('trunk' .. v.plate, false)

            local targetGarage = 'Parking Divin'
            if v.type == "boat" then
                targetGarage = 'Parking Bateaux Marina'
            end

            local result = MySQL.query.await('UPDATE player_vehicles SET fakeplate = @fakeplate, carkeys = @carkeys, glovebox = @glovebox, trunk = @trunk, status = @status, garage = @garage, registered=@registered WHERE plate = @plate', {
                ['@fakeplate'] = '',
                ['@carkeys'] = '{}',
                ['@glovebox'] = nil,
                ['@trunk'] = nil,
                ['@plate'] = v.plate,
                ['@status'] = 'parking',
                ['@garage'] = targetGarage,
                ['@registered'] = '',
            })
        end

        local result = MySQL.query.await('SELECT id FROM properties WHERE owner = @citizenid', {['@citizenid'] = citizenid})
        for k,v in pairs(result) do
            exports.MyCity_RealEstate:RemoveProperty(v.id, nil, Player.PlayerData.rpname)
        end

        local result2 = MySQL.query.await('SELECT coordinates FROM properties WHERE owner = @citizenid', {['@citizenid'] = citizenid})
        for l,w in pairs(result2) do
            local coordinates = json.decode(w.coordinates)
            if coordinates and coordinates.door then
                local coords = vec3(coordinates.door.x + (coordinates.xoffset or 0), coordinates.door.y + (coordinates.yoffset or 0), -150.0 + (coordinates.offset or 0))
                local posters = exports.MyCity_Posters:GetRegisteredPosters()
                for k,v in pairs(posters) do
                    if #(coords - v.pointA) < 50 then
                        -- Export et non `posters:deleteImage` : l'évènement
                        -- réseau vérifie désormais la distance du joueur, ce
                        -- ménage-là est interne.
                        exports.MyCity_Posters:RemovePoster(k)
                    end
                end
            end
        end

        -- Le personnage est déjà supprimé à ce stade : on ne remonte pas, on se
        -- contente de garder les propriétés en base si l'archivage a échoué.
        if QBCore.Functions.CopyRows({
            { source = 'properties', target = 'old_properties', where = 'owner = ?', params = { citizenid } }
        }) then
            local result = MySQL.query.await('DELETE FROM properties WHERE owner = @citizenid AND type = "civil"', {['@citizenid'] = citizenid})
        else
            print(('^1[qb-core] Wipe de %s : archivage des propriétés impossible, elles ne sont pas supprimées^7'):format(citizenid))
        end

        local result = MySQL.query.await('UPDATE properties SET owner = "", ownername = "", furniture = "{}", status = "locked" WHERE owner = @citizenid AND type = "civilipl"', {['@citizenid'] = citizenid})

        local propertiesText = ""
        local resultproperties = MySQL.query.await('SELECT * FROM properties WHERE owner=@owner', {
            ['owner'] = citizenid
        })
        for k,v in pairs(resultproperties) do
            propertiesText = propertiesText + '\nPropriété ' .. v.name .. ' (id : ' .. v.id .. ') sous le nom de ' ..  v.ownername
        end

        local result2 = MySQL.query.await('SELECT * FROM storages WHERE owner = @citizenid', {['@citizenid'] = citizenid})
        for k,v in pairs(result2) do
            exports.MyCity_RealEstate:RemoveStorage(v.id)
        end

        if MC_REMOVEWHITELIST then
            local message = 'Nom : **' .. Player.PlayerData.rpname .. '**\nJob : **' .. Player.PlayerData.job.label .. '**\nFaction : **' .. Player.PlayerData.gang.label .. '**\nCitizenId : **' .. Player.PlayerData.citizenid .. '**\nLicense : **' .. Player.PlayerData.license .. '**'
            TriggerEvent('MyCity_CoreV2:Wipe:Logs', "Wipe", message, sourceplayer)
        end
    end
end

-- Inventory Backwards Compatibility

function QBCore.Player.SaveInventory(source)
    if GetResourceState('qb-inventory') == 'missing' then return end
    exports['qb-inventory']:SaveInventory(source, false)
end

function QBCore.Player.SaveOfflineInventory(PlayerData)
    if GetResourceState('qb-inventory') == 'missing' then return end
    exports['qb-inventory']:SaveInventory(PlayerData, true)
end

function QBCore.Player.GetTotalWeight(items)
    if GetResourceState('qb-inventory') == 'missing' then return end
    return exports['qb-inventory']:GetTotalWeight(items)
end

function QBCore.Player.GetSlotsByItem(items, itemName)
    if GetResourceState('qb-inventory') == 'missing' then return end
    return exports['qb-inventory']:GetSlotsByItem(items, itemName)
end

function QBCore.Player.GetFirstSlotByItem(items, itemName)
    if GetResourceState('qb-inventory') == 'missing' then return end
    return exports['qb-inventory']:GetFirstSlotByItem(items, itemName)
end

-- Util Functions

function QBCore.Player.CreateCitizenId()
    local CitizenId = tostring(QBCore.Shared.RandomStr(3) .. QBCore.Shared.RandomInt(5)):upper()
    -- Also checked against old_players (wiped/archived characters) - not just
    -- the live players table - so a wiped citizenid never gets reassigned to
    -- a brand-new character. Reuse still gave the new row its own correct
    -- creationdate, but made the same ID appear to have two different
    -- creation dates across logs/Discord history/old_players, looking like a
    -- data-corruption bug when the stored values were actually both right.
    local result = MySQL.prepare.await('SELECT EXISTS(SELECT 1 FROM players WHERE citizenid = ?) OR EXISTS(SELECT 1 FROM old_players WHERE citizenid = ?) AS uniqueCheck', { CitizenId, CitizenId })
    if result == 0 then return CitizenId end
    return QBCore.Player.CreateCitizenId()
end

function QBCore.Functions.CreateAccountNumber()
    local AccountNumber = 'US0' .. math.random(1, 9) .. 'QBCore' .. math.random(1111, 9999) .. math.random(1111, 9999) .. math.random(11, 99)
    local result = MySQL.prepare.await('SELECT EXISTS(SELECT 1 FROM players WHERE JSON_UNQUOTE(JSON_EXTRACT(charinfo, "$.account")) = ?) AS uniqueCheck', { AccountNumber })
    if result == 0 then return AccountNumber end
    return QBCore.Functions.CreateAccountNumber()
end

function QBCore.Functions.CreatePhoneNumber()
    local PhoneNumber ="555-" .. QBCore.Shared.RandomInt(4)
    --local result = MySQL.prepare.await('SELECT 1 FROM sim WHERE phone_number=?', { PhoneNumber })
    --if not result then return PhoneNumber end
    --return QBCore.Functions.CreatePhoneNumber()
    return PhoneNumber
end

function QBCore.Player.CreateFingerId()
    local FingerId = tostring(QBCore.Shared.RandomStr(2) .. QBCore.Shared.RandomInt(3) .. QBCore.Shared.RandomStr(1) .. QBCore.Shared.RandomInt(2) .. QBCore.Shared.RandomStr(3) .. QBCore.Shared.RandomInt(4))
    local result = MySQL.prepare.await('SELECT EXISTS(SELECT 1 FROM players WHERE JSON_UNQUOTE(JSON_EXTRACT(metadata, "$.fingerprint")) = ?) AS uniqueCheck', { FingerId })
    if result == 0 then return FingerId end
    return QBCore.Player.CreateFingerId()
end

function QBCore.Player.CreateWalletId()
    local WalletId = 'QB-' .. math.random(11111111, 99999999)
    local result = MySQL.prepare.await('SELECT EXISTS(SELECT 1 FROM players WHERE JSON_UNQUOTE(JSON_EXTRACT(metadata, "$.walletid")) = ?) AS uniqueCheck', { WalletId })
    if result == 0 then return WalletId end
    return QBCore.Player.CreateWalletId()
end

function QBCore.Player.CreateSerialNumber()
    local SerialNumber = math.random(11111111, 99999999)
    local result = MySQL.prepare.await('SELECT EXISTS(SELECT 1 FROM players WHERE JSON_UNQUOTE(JSON_EXTRACT(metadata, "$.phonedata.SerialNumber")) = ?) AS uniqueCheck', { SerialNumber })
    if result == 0 then return SerialNumber end
    return QBCore.Player.CreateSerialNumber()
end

--PaycheckInterval() -- This starts the paycheck system
