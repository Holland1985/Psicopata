-- Psicopata: dano causado a jogadores inimigos.
--
-- Le o medidor de dano do proprio jogo (C_DamageMeter). Os numeros dele sao
-- secretos durante o combate, entao cada luta e lida logo depois que o combate
-- acaba. O tipo "dano sofrido por inimigos" (EnemyDamageTaken) lista os
-- inimigos atingidos, com GUID, nome, classe e o dano que levaram:
--   sozinho, esse dano e todo seu (e do seu ajudante);
--   em grupo, ele inclui o dano do grupo, entao o addon separa a sua parte
--   pelo detalhamento de cada inimigo e deixa de fora o que nao der para
--   atribuir a voce.
-- Nao contam: lutas em campo de batalha ou arena, dano em jogadores da sua
-- faccao (duelos) e o que ja estava no medidor quando o addon carregou.

local ADDON, ns = ...

local Plain, Safe = ns.Plain, ns.Safe

local DAYS_KEPT = 9 -- dias guardados um a um (a semana precisa de ate 7)

local seen = {}      -- [sessionID] = { [guid] = dano ja contado }
local done = {}      -- [sessionID] = true: luta encerrada e ja lida (nao muda mais)
local excluded = {}  -- [sessionID] = true: luta (em parte) num campo de batalha ou arena
local wasGrouped = false
local needBaseline = true
local scheduled = false
local info = { counted = 0, unattributed = 0 }

local function Meter()
    local meter = C_DamageMeter
    if type(meter) ~= "table" or type(meter.GetAvailableCombatSessions) ~= "function"
        or type(meter.GetCombatSessionFromID) ~= "function" then
        return nil
    end
    local meterType = Enum and Enum.DamageMeterType and Enum.DamageMeterType.EnemyDamageTaken
    if type(meterType) ~= "number" then return nil end
    return meter, meterType
end

local function InCombat()
    return Safe(InCombatLockdown) == true or Safe(UnitAffectingCombat, "player") == true
end

local function Grouped()
    return Safe(IsInGroup) == true or Safe(IsInRaid) == true
end

local function Me()
    local first = Safe(UnitName, "player")
    local pet = Safe(UnitName, "pet")
    return {
        full = ns.FullName("player"),
        first = type(first) == "string" and first or nil,
        pet = (type(pet) == "string" and pet ~= "" and pet ~= UNKNOWNOBJECT) and pet or nil,
    }
end

local function IsMe(name, me)
    if type(name) ~= "string" or name == "" then return false end
    if name == me.full or name == me.first or (me.pet and name == me.pet) then return true end
    return me.first ~= nil and ns.FirstToken(name) == me.first
end

-- Em grupo: a minha parte do dano que o inimigo levou, pelo detalhamento dele.
-- Devolve nil se o detalhamento nao disser quem causou o dano.
local function MyShare(meter, meterType, sessionID, guid, enemyName, me)
    if type(meter.GetCombatSessionSourceFromID) ~= "function" then return nil end
    local ok, detail = pcall(meter.GetCombatSessionSourceFromID, sessionID, meterType, guid)
    detail = ok and Plain(detail) or nil
    local spells = type(detail) == "table" and Plain(detail.combatSpells) or nil
    if type(spells) ~= "table" then return nil end
    local mine, attributed = 0, false
    for _, spell in ipairs(spells) do
        spell = Plain(spell)
        if type(spell) == "table" then
            local details = Plain(spell.combatSpellDetails)
            local who = type(details) == "table" and Plain(details.unitName) or nil
            local creature = Plain(spell.creatureName)
            local amount = Plain(spell.totalAmount)
            if type(amount) ~= "number" and type(details) == "table" then amount = Plain(details.amount) end
            if type(who) == "string" and who ~= "" and who ~= enemyName then
                attributed = true
                if type(amount) == "number" and IsMe(who, me) then mine = mine + amount end
            elseif me.pet and creature == me.pet and type(amount) == "number" then
                attributed = true
                mine = mine + amount
            end
        end
    end
    if not attributed then return nil end
    return mine
end

-- Soma dano ao total e ao dia de hoje, por raca e por classe.
local function AddDamage(guid, name, classFile, amount)
    local db = ns.db
    if not db or type(amount) ~= "number" or amount <= 0 then return end
    local race, class = ns.PlayerRaceClass(guid, name)
    if type(classFile) == "string" and classFile ~= "" then class = classFile end
    race, class = race or "?", class or "?"

    local function Add(bucket)
        bucket.all = (tonumber(bucket.all) or 0) + amount
        if type(bucket.race) ~= "table" then bucket.race = {} end
        if type(bucket.class) ~= "table" then bucket.class = {} end
        bucket.race[race] = (bucket.race[race] or 0) + amount
        bucket.class[class] = (bucket.class[class] or 0) + amount
    end

    local days = db.damage.days
    local today = ns.DayKey(time())
    if type(days[today]) ~= "table" then days[today] = {} end
    Add(days[today])
    Add(db.damage.total)
    info.counted = info.counted + amount

    local oldest = ns.DayKey(time() - DAYS_KEPT * 86400)
    for key in pairs(days) do
        if type(key) ~= "number" or key < oldest then days[key] = nil end
    end
end

-- Le as lutas que o medidor guarda e soma o dano novo desde a ultima leitura.
-- baseline: so anota o que ja existe, sem somar.
local function Process(baseline)
    scheduled = false
    local meter, meterType = Meter()
    if not meter or not ns.db or InCombat() then return end
    local ok, sessions = pcall(meter.GetAvailableCombatSessions)
    sessions = ok and Plain(sessions) or nil
    if type(sessions) ~= "table" then return end

    local myFaction = Safe(UnitFactionGroup, "player")
    local inBG = ns.InBattleground()
    local grouped = wasGrouped or Grouped()
    wasGrouped = Grouped()
    local me = Me()
    local changed = false

    -- uma luta mais antiga que a mais nova ja acabou: depois de lida, nao muda mais
    local ids, newest = {}, nil
    for _, available in ipairs(sessions) do
        available = Plain(available)
        local id = type(available) == "table" and Plain(available.sessionID) or nil
        if type(id) == "number" then
            ids[#ids + 1] = id
            if not newest or id > newest then newest = id end
        end
    end

    for _, id in ipairs(ids) do
        if not done[id] then
            local okSession, session = pcall(meter.GetCombatSessionFromID, id, meterType)
            session = okSession and Plain(session) or nil
            local sources = type(session) == "table" and Plain(session.combatSources) or nil
            if type(sources) == "table" then
                local counted = seen[id]
                if not counted then
                    counted = {}
                    seen[id] = counted
                end
                local skip = baseline or inBG or excluded[id]
                for _, source in ipairs(sources) do
                    source = Plain(source)
                    local guid = type(source) == "table" and Plain(source.sourceGUID) or nil
                    if type(guid) == "string" and guid:sub(1, 7) == "Player-" and guid ~= ns.playerGUID then
                        local faction = Plain(source.factionGroup)
                        local total = Plain(source.totalAmount)
                        local name = Plain(source.name)
                        if type(name) ~= "string" or name == "" then name = nil end
                        local sameFaction = type(faction) == "string" and faction == myFaction
                        if not sameFaction and type(total) == "number" and total > 0 then
                            local amount = total
                            if grouped then
                                amount = MyShare(meter, meterType, id, guid, name, me)
                                if amount == nil then
                                    -- o detalhamento nao disse quem causou: fica de fora
                                    local key = "?" .. guid
                                    if total > (counted[key] or 0) then
                                        if not skip then
                                            info.unattributed = info.unattributed + total - (counted[key] or 0)
                                        end
                                        counted[key] = total
                                    end
                                end
                            end
                            local before = counted[guid] or 0
                            if amount and amount > before then
                                counted[guid] = amount
                                if not skip then
                                    AddDamage(guid, name, Plain(source.classFilename), amount - before)
                                    changed = true
                                end
                            end
                        end
                    end
                end
                if id < newest then done[id] = true end
            end
        end
    end
    if changed and ns.Refresh then ns.Refresh() end
end

local function SafeProcess(baseline)
    local ok, err = pcall(Process, baseline)
    if not ok then
        scheduled = false
        ns.Debug("dano: " .. tostring(err))
    end
end

local function Baseline()
    if needBaseline and not InCombat() then
        SafeProcess(true)
        needBaseline = false
    end
end

local function Schedule()
    if scheduled then return end
    scheduled = true
    C_Timer.After(1, function() SafeProcess(false) end)
end

----------------------------------------------------------------------
-- Eventos
----------------------------------------------------------------------

local frame = CreateFrame("Frame")
frame:SetScript("OnEvent", function(_, event, ...)
    if not ns.db then return end
    if event == "PLAYER_ENTERING_WORLD" then
        wasGrouped = wasGrouped or Grouped()
        if needBaseline then C_Timer.After(2, Baseline) end
    elseif event == "PLAYER_REGEN_DISABLED" or event == "GROUP_ROSTER_UPDATE" then
        if Grouped() then wasGrouped = true end
    elseif event == "PLAYER_REGEN_ENABLED" then
        if needBaseline then
            C_Timer.After(1, Baseline)
        else
            Schedule()
        end
    elseif event == "DAMAGE_METER_COMBAT_SESSION_UPDATED" then
        local _, sessionID = ...
        sessionID = Plain(sessionID)
        if type(sessionID) == "number" and sessionID > 0 and ns.InBattleground() then
            excluded[sessionID] = true
        end
    elseif event == "DAMAGE_METER_RESET" then
        wipe(seen)
        wipe(done)
        wipe(excluded)
    elseif event == "PLAYER_LEAVING_WORLD" then
        -- antes da tela de carregamento: le a ultima luta ainda no lugar onde ela foi
        if not needBaseline and not InCombat() then SafeProcess(false) end
    end
end)
for _, event in ipairs({
    "PLAYER_ENTERING_WORLD", "PLAYER_LEAVING_WORLD", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED",
    "GROUP_ROSTER_UPDATE", "DAMAGE_METER_COMBAT_SESSION_UPDATED", "DAMAGE_METER_RESET",
}) do
    pcall(frame.RegisterEvent, frame, event)
end

----------------------------------------------------------------------
-- Diagnostico (/psicopata status e /psicopata dano)
----------------------------------------------------------------------

local function CVar(name)
    local get = (C_CVar and C_CVar.GetCVar) or GetCVar
    return Safe(get, name)
end

-- "missing": cliente sem o medidor; "unavailable": o jogo diz que nao da para
-- usar; "off": a opcao do medidor esta desligada; "ok".
function ns.DamageStatus()
    local meter = Meter()
    if not meter then return "missing" end
    if type(meter.IsDamageMeterAvailable) == "function" then
        local available = Safe(meter.IsDamageMeterAvailable)
        if available == false then return "unavailable" end
    end
    if CVar("damageMeterEnabled") == "0" then return "off" end
    return "ok"
end

function ns.DamageStatusText()
    local status = ns.DamageStatus()
    local text = {
        missing = "Medidor de dano do jogo: não existe neste cliente (o dano causado não é contado).",
        unavailable = "Medidor de dano do jogo: indisponível para este personagem.",
        off = "Medidor de dano do jogo: a opção está desligada; se o dano não for contado, ligue o Medidor de Dano nas opções do jogo.",
        ok = "Medidor de dano do jogo: disponível.",
    }
    return format("%s Dano contado nesta sessão: %s; deixado de fora em grupo (sem autor): %s.",
        text[status] or "?", ns.FormatAmount(info.counted), ns.FormatAmount(info.unattributed))
end

-- Mostra no chat os jogadores inimigos da luta mais recente que o medidor guarda.
function ns.DamageReport()
    local P = ns.Print
    P(ns.DamageStatusText())
    local meter, meterType = Meter()
    if not meter then return end
    if InCombat() then
        P("o medidor esconde os números durante o combate; use de novo fora de combate.")
        return
    end
    local ok, sessions = pcall(meter.GetAvailableCombatSessions)
    sessions = ok and Plain(sessions) or nil
    if type(sessions) ~= "table" or #sessions == 0 then
        P("o medidor não tem nenhuma luta guardada.")
        return
    end
    local last
    for _, available in ipairs(sessions) do
        local id = type(available) == "table" and Plain(available.sessionID) or nil
        if type(id) == "number" and (not last or id > last) then last = id end
    end
    if not last then
        P("as lutas guardadas no medidor não puderam ser lidas.")
        return
    end
    local okSession, session = pcall(meter.GetCombatSessionFromID, last, meterType)
    session = okSession and Plain(session) or nil
    local sources = type(session) == "table" and Plain(session.combatSources) or nil
    if type(sources) ~= "table" then
        P(format("luta %d: sem dados de dano sofrido por inimigos.", last))
        return
    end
    local grouped, me, shown = Grouped(), Me(), 0
    P(format("luta %d: %d alvos no medidor%s.", last, #sources, grouped and " (você está em grupo)" or ""))
    for _, source in ipairs(sources) do
        source = Plain(source)
        local guid = type(source) == "table" and Plain(source.sourceGUID) or nil
        if type(guid) == "string" and guid:sub(1, 7) == "Player-" then
            local name = Plain(source.name)
            local total = Plain(source.totalAmount)
            local share = grouped and MyShare(meter, meterType, last, guid, name, me) or nil
            print(format("  %s (%s, %s): levou %s%s", tostring(name), tostring(Plain(source.classFilename)),
                tostring(Plain(source.factionGroup)), ns.FormatAmount(total),
                grouped and (share and (", sua parte " .. ns.FormatAmount(share)) or ", sua parte: sem autor no detalhamento") or ""))
            shown = shown + 1
        end
    end
    if shown == 0 then P("nenhum jogador entre os alvos dessa luta.") end
end
