-- Psicopata: amigo na mira.
-- Ao selecionar como alvo um jogador da faccao inimiga que esta na minha
-- lista de amigos (a do personagem ou a da Battle.net), toca um som.

local ADDON, ns = ...

local Plain, Safe = ns.Plain, ns.Safe

local SOUND = "Interface\\AddOns\\Psicopata\\Sounds\\screaming-goat.mp3"
local REPEAT_GAP = 3 -- s: nao repete o som ao reselecionar o mesmo jogador em seguida

local lastWho, lastAt = nil, 0
local warnedMissing = false

-- Devolve true se o jogo aceitou tocar o arquivo.
local function PlayAlert()
    local ok, willPlay = pcall(PlaySoundFile, SOUND, "Master")
    return ok and Plain(willPlay) and true or false
end

local function IsEnemyFaction(unit)
    local mine = Safe(UnitFactionGroup, "player")
    local theirs = Safe(UnitFactionGroup, unit)
    if type(mine) ~= "string" or type(theirs) ~= "string" then return false end
    return mine ~= theirs and theirs ~= "Neutral" and mine ~= "Neutral"
end

local function IsFriend(unit)
    local guid = Safe(UnitGUID, unit)
    if type(guid) == "string" and guid ~= "" then
        -- lista de amigos do personagem
        if C_FriendList and Safe(C_FriendList.IsFriend, guid) == true then return true end
        -- amigos da Battle.net
        if C_BattleNet then
            local account = Safe(C_BattleNet.GetAccountInfoByGUID, guid)
            if type(account) == "table" and Plain(account.isFriend) == true then return true end
        end
    end

    -- sem GUID legivel, ou cliente sem a consulta por GUID: confere pelo nome
    local full = ns.FullName(unit)
    local first = Safe(UnitName, unit)
    if not full or not C_FriendList then return false end
    local count = Safe(C_FriendList.GetNumFriends)
    if type(count) ~= "number" then return false end
    for i = 1, count do
        local info = Safe(C_FriendList.GetFriendInfoByIndex, i)
        local name = type(info) == "table" and Plain(info.name)
        if type(name) == "string" and name ~= "" and (name == full or name == first) then
            return true
        end
    end
    return false
end

local function OnTargetChanged()
    local db = ns.db
    if not db or not db.options.friendSound then return end
    if Safe(UnitExists, "target") ~= true or Safe(UnitIsPlayer, "target") ~= true then return end
    if Safe(UnitIsUnit, "target", "player") == true then return end
    if not IsEnemyFaction("target") or not IsFriend("target") then return end

    local who = Safe(UnitGUID, "target") or ns.FullName("target")
    local now = GetTime()
    if who and who == lastWho and now - lastAt < REPEAT_GAP then return end
    lastWho, lastAt = who, now

    if not PlayAlert() and not warnedMissing then
        warnedMissing = true
        print("|cffc41e3aPsicopata|r: amigo inimigo na mira, mas o som não tocou. "
            .. "Feche o jogo por completo e abra de novo para ele reconhecer o arquivo de som.")
    end
end

-- /psicopata som teste
function ns.TestFriendSound()
    return PlayAlert()
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("PLAYER_TARGET_CHANGED")
frame:SetScript("OnEvent", function()
    pcall(OnTargetChanged)
end)
