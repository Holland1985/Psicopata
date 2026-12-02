-- Psicopata: livro de registros de PvP para o WoW Forever.
-- Criado por CLAD Holland.
--
-- O Forever fecha o log de combate (COMBAT_LOG_EVENT_*) para addons, entao
-- os dados vem de outras fontes:
--   abates : evento PARTY_KILL (golpe final, traz os GUIDs) e a linha de
--            honra do chat (CHAT_MSG_COMBAT_HONOR_GAIN, traz o nome e a honra);
--   honra  : qualquer sinal de que o abate deu honra, o que chegar primeiro:
--            a linha de honra do chat, o contador de abates honrosos do dia
--            (GetPVPSessionStats), o texto de combate "+N Honra", a moeda de
--            honra ou a barra de honra (UnitHonor);
--   mortes : C_DeathRecap (quem causou o dano que me matou) e, se ele nao
--            responder, o jogador hostil que estava me tendo como alvo;
--   dano   : o medidor de dano do proprio jogo, lido fora de combate (Damage.lua);
--   raca, classe e nivel : das unidades vistas (alvo, mouse, placas de nome).
-- Campos de batalha e arenas ficam de fora: nada que acontece neles entra no
-- livro. Tudo o que o cliente entrega como "valor secreto" e ignorado.
--
-- Termos:
--   abate        jogador derrotado com a minha participacao: golpe final meu
--                ou do meu ajudante, golpe final de alguem do grupo num alvo
--                que eu estava enfrentando, ou honra recebida por um alvo meu;
--   golpe fatal  abate em que o golpe final foi meu (ou do meu ajudante);
--   honrado      abate que deu honra (algum sinal de honra chegou);
--   desonrado    abate que nao deu honra (vitima de nivel baixo, abatida
--                vezes demais, ...).

local ADDON, ns = ...

-- Log.lua carrega antes e define ns.Protected, ns.Trace e ns.Count. Se o jogo
-- ainda estiver com o TOC antigo (um /reload logo depois da atualizacao, sem
-- reabrir o jogo), os arquivos novos nao carregam: estas versoes simples
-- seguram o addon ate o jogo ser reaberto.
if not ns.Protected then
    ns.Protected = function(_, fn, ...)
        local ok, err = pcall(fn, ...)
        if not ok then
            local handler = geterrorhandler and geterrorhandler()
            if handler then handler(err) end
        end
        return ok, err
    end
end
ns.Trace = ns.Trace or function() end
ns.TraceLimit = ns.TraceLimit or function() return false end
ns.Count = ns.Count or function() end

local PREFIX = "|cffc41e3aPsicopata|r: "
local IS_FOREVER = WOW_PROJECT_CAMELOT ~= nil and WOW_PROJECT_ID == WOW_PROJECT_CAMELOT
local DB_VERSION = 3

local ENGAGE_WINDOW = 20   -- s: "era o meu alvo" ainda vale depois de trocar de alvo
local AGGRO_WINDOW = 12    -- s: jogador hostil visto me tendo como alvo
local DEDUP_WINDOW = 10    -- s: o mesmo abate avisado por dois eventos
local HONOR_WINDOW = 6     -- s: sinal de honra que chega antes ou depois do abate
local SIGNAL_BURST = 2     -- s: sinais de fontes diferentes juntos sao o mesmo ganho de honra
local ANNOUNCE_DELAY = 0.5 -- s: depois do veredito, espera os pontos de honra antes de avisar
local MAX_SEEN = 400       -- jogadores lembrados na sessao antes da limpeza

local DEFAULTS = {
    period = "total",   -- periodo da janela: "total", "week" ou "day"
    metric = "kills",   -- pizza de abates ("kills") ou de dano causado ("damage")
    chart = "race",     -- pizza por raca ("race") ou por classe ("class")
    tooltip = true,     -- placar no tooltip
    announce = true,    -- placar no meu chat a cada abate ou derrota (so eu vejo)
    allHonor = false,   -- contar todo abate honroso, mesmo sem ter sido o meu alvo
    friendSound = true, -- som ao mirar um amigo da faccao inimiga
    debug = false,
    -- avisos num canal de chat (Notice.lua, menu em Options.lua)
    killNotice = false,     -- avisar quando eu abater um jogador
    deathNotice = false,    -- avisar quando um jogador me derrotar
    noticeGuild = true,     -- os avisos vao para a guilda (/g)
    noticeChannel = false,  -- os avisos vao para o canal proprio
    channelName = "clad",   -- o canal proprio, pelo nome (o numero e lido na hora)
    noticeHidden = true,    -- avisos escondidos (sem Enter) para quem do canal tem o Psicopata
    peerNotices = true,     -- mostrar no meu chat os avisos escondidos dos outros
}

local db
local playerGUID

local stats = {
    partyKill = 0, partyKillHidden = 0, honor = 0, honorParsed = 0, honorXP = 0,
    honorHK = 0, honorCT = 0, honorCur = 0, lastHonorSource = nil,
    deaths = 0, recap = 0, guessed = 0, hidden = 0, ignoredBG = 0,
}

----------------------------------------------------------------------
-- Valores secretos e chamadas seguras
----------------------------------------------------------------------

local issecret = type(issecretvalue) == "function" and issecretvalue or nil

local function Plain(v)
    if issecret and issecret(v) then return nil end
    return v
end

-- Chama fn sem deixar erro escapar e devolve so valores legiveis.
local function Safe(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, a, b, c, d, e, f, g, h = pcall(fn, ...)
    if not ok then return nil end
    return Plain(a), Plain(b), Plain(c), Plain(d), Plain(e), Plain(f), Plain(g), Plain(h)
end

local function Print(msg)
    print(PREFIX .. msg)
end

local function Debug(msg)
    if db and db.options.debug then
        print(PREFIX .. "|cff888888[debug] " .. tostring(msg) .. "|r")
    end
end

-- No Forever os personagens tem nome e sobrenome: UnitName devolve os dois.
local function FullName(unit)
    local first, second = Safe(UnitName, unit)
    if type(first) ~= "string" or first == "" or first == UNKNOWNOBJECT then return nil end
    if type(second) == "string" and second ~= "" then
        return first .. (IS_FOREVER and " " or "-") .. second
    end
    return first
end

local function FirstToken(s)
    return s:match("^[^%s%-]+") or s
end

local function ZoneText()
    local zone = Safe(GetRealZoneText)
    if type(zone) ~= "string" or zone == "" then zone = Safe(GetZoneText) end
    local sub = Safe(GetSubZoneText)
    if type(zone) ~= "string" then zone = "" end
    if type(sub) == "string" and sub ~= "" and sub ~= zone then
        return zone ~= "" and (sub .. ", " .. zone) or sub
    end
    return zone
end

-- Campos de batalha e arenas nao entram no livro.
local function InBattleground()
    local inInstance, instanceType = Safe(IsInInstance)
    if inInstance and (instanceType == "pvp" or instanceType == "arena") then return true end
    if C_PvP and (Safe(C_PvP.IsBattleground) == true or Safe(C_PvP.IsArena) == true) then return true end
    return false
end

----------------------------------------------------------------------
-- Jogadores vistos nesta sessao (nao e salvo)
----------------------------------------------------------------------

local byGUID, byName = {}, {}
local seenCount = 0
local lastPrune = 0
local engaged = setmetatable({}, { __mode = "k" })    -- info -> hora em que foi meu alvo pela ultima vez
local aggressors = setmetatable({}, { __mode = "k" }) -- info -> hora em que foi visto me tendo como alvo
local plates = {}      -- placas de nome visiveis
local currentTarget    -- info do alvo atual, se for um jogador
local targetHidden = false -- o alvo e um jogador, mas o cliente esconde quem e

local function Prune()
    local now = GetTime()
    lastPrune = now
    for guid, info in pairs(byGUID) do
        if now - info.t > 600 and info ~= currentTarget then byGUID[guid] = nil end
    end
    for name, info in pairs(byName) do
        if now - info.t > 600 and info ~= currentTarget then
            byName[name] = nil
            engaged[info] = nil
            aggressors[info] = nil
        end
    end
    seenCount = 0
    for _ in pairs(byName) do seenCount = seenCount + 1 end
end

-- Nome da raca guardado por raca (a janela precisa dele mesmo para quem so levou dano).
local function RememberRace(token, name, id)
    if not db or type(token) ~= "string" or token == "" then return end
    local r = db.races[token]
    if type(r) ~= "table" then
        r = {}
        db.races[token] = r
    end
    if type(name) == "string" and name ~= "" then r.name = name end
    if type(id) == "number" then r.id = id end
end

local function ApplyInfo(rec, info)
    if info.raceFile then
        rec.raceFile = info.raceFile
        rec.race = info.race or rec.race
        RememberRace(info.raceFile, info.race, info.raceID)
    end
    if info.raceID then rec.raceID = info.raceID end
    if info.classFile then
        rec.classFile = info.classFile
        rec.class = info.class or rec.class
    end
    if info.level then rec.level = info.level end
end

local function InfoFromGUID(guid)
    local class, classFile, race, raceFile, sex, name, _, level = Safe(GetPlayerInfoByGUID, guid)
    local info = {}
    if type(name) == "string" and name ~= "" then info.name = name end
    if type(sex) == "number" and sex > 1 then info.sex = sex end
    if type(raceFile) == "string" and raceFile ~= "" then
        info.raceFile = raceFile
        info.race = type(race) == "string" and race or raceFile
    end
    if type(classFile) == "string" and classFile ~= "" then
        info.classFile = classFile
        info.class = type(class) == "string" and class or classFile
    end
    if type(level) == "number" and level > 0 then info.level = level end
    if not (info.name or info.raceFile or info.classFile) then return nil end
    return info
end

----------------------------------------------------------------------
-- Registros salvos (PsicopataCharDB, versao 2)
--   players[chave] = { guid, name, race, raceFile, raceID, class, classFile,
--                      level, kills, kb, deaths, lastKill, lastDeath }
--     chave = GUID do jogador; "n:Nome" enquanto o GUID nao for conhecido.
--     kills = abates, kb = golpes fatais, deaths = vezes que ele me derrotou.
--   recent = todos os abates, do mais novo ao mais antigo:
--     { k = chave, t = hora, zone = texto, kb = golpe fatal,
--       hon = true (honrado) / false (desonrado) / nil (anterior a versao 2),
--       honor = pontos de honra }
--   deaths = todas as derrotas desde a versao 2, da mais nova a mais antiga:
--     { k = chave, t = hora, zone = texto, est = autor estimado }
--     (as derrotas anteriores so existem nos contadores dos jogadores)
--   damage = { total = balde, days = { [AAAAMMDD] = balde } }  (Damage.lua)
--     balde = { all = dano, race = { [raca] = dano }, class = { [classe] = dano } }
--   races[raca] = { name = nome no jogo, id = raceID }
----------------------------------------------------------------------

local nameIndex = {} -- nome -> chave

local function RebuildNameIndex()
    wipe(nameIndex)
    for key, rec in pairs(db.players) do
        if rec.name then nameIndex[rec.name] = key end
    end
end

local function FindRecord(guid, name)
    if not db then return nil end
    local players = db.players
    if guid and players[guid] then return players[guid], guid end
    if name then
        local key = nameIndex[name]
        local rec = key and players[key]
        if rec and (not guid or not rec.guid or rec.guid == guid) then return rec, key end
    end
    return nil
end

local function Rekey(oldKey, newKey)
    for _, e in ipairs(db.recent) do
        if e.k == oldKey then e.k = newKey end
    end
    for _, e in ipairs(db.deaths) do
        if e.k == oldKey then e.k = newKey end
    end
end

-- weakName: nome vindo de fonte menos confiavel; so e usado se nao houver outro.
local function EnsureRecord(guid, name, weakName)
    local players = db.players
    local rec, key = FindRecord(guid, name)
    if not rec then
        key = guid or ("n:" .. name)
        rec = { guid = guid, kills = 0, kb = 0, deaths = 0 }
        players[key] = rec
    elseif guid and key ~= guid then
        -- registro so por nome cujo GUID agora e conhecido
        players[key] = nil
        players[guid] = rec
        rec.guid = guid
        Rekey(key, guid)
        key = guid
    end
    if guid and name then
        local nkey = "n:" .. name
        local other = players[nkey]
        if other and other ~= rec then
            -- o mesmo jogador registrado duas vezes: junta
            rec.kills = (rec.kills or 0) + (other.kills or 0)
            rec.kb = (rec.kb or 0) + (other.kb or 0)
            rec.deaths = (rec.deaths or 0) + (other.deaths or 0)
            if (other.lastKill or 0) > (rec.lastKill or 0) then rec.lastKill = other.lastKill end
            if (other.lastDeath or 0) > (rec.lastDeath or 0) then rec.lastDeath = other.lastDeath end
            players[nkey] = nil
            Rekey(nkey, guid)
        end
    end
    if name and rec.name ~= name and not (weakName and rec.name) then
        if rec.name and nameIndex[rec.name] == key then nameIndex[rec.name] = nil end
        rec.name = name
    end
    if rec.name then nameIndex[rec.name] = key end
    return rec, key
end

----------------------------------------------------------------------
-- Observacao de unidades
----------------------------------------------------------------------

-- Devolve a info do jogador; ou nil, true se for um jogador de identidade oculta.
local function Observe(unit)
    if type(unit) ~= "string" then return nil end
    if Safe(UnitExists, unit) ~= true then return nil end
    if Safe(UnitIsPlayer, unit) ~= true then return nil end
    if Safe(UnitIsUnit, unit, "player") == true then return nil end

    local guid = Safe(UnitGUID, unit)
    if type(guid) ~= "string" or guid == "" then guid = nil end
    if guid and guid == playerGUID then return nil end
    local name = FullName(unit)
    if not guid and not name then
        stats.hidden = stats.hidden + 1
        return nil, true
    end

    local info = (guid and byGUID[guid]) or (name and byName[name])
    if not info then
        info = {}
        seenCount = seenCount + 1
    end
    info.guid = guid or info.guid
    info.name = name or info.name
    local race, raceFile, raceID = Safe(UnitRace, unit)
    if type(raceFile) == "string" and raceFile ~= "" then
        info.raceFile = raceFile
        info.race = type(race) == "string" and race or raceFile
        if type(raceID) == "number" then info.raceID = raceID end
    end
    local class, classFile = Safe(UnitClass, unit)
    if type(classFile) == "string" and classFile ~= "" then
        info.classFile = classFile
        info.class = type(class) == "string" and class or classFile
    end
    local level = Safe(UnitLevel, unit)
    if type(level) == "number" and level > 0 then info.level = level end
    local sex = Safe(UnitSex, unit) -- para o aviso no chat: "um Fulano" / "uma Fulana"
    if type(sex) == "number" and sex > 1 then info.sex = sex end
    info.t = GetTime()
    if info.guid then byGUID[info.guid] = info end
    if info.name then byName[info.name] = info end

    -- pode me atacar e esta me tendo como alvo?
    if Safe(UnitCanAttack, unit, "player") == true
        and Safe(UnitIsUnit, unit .. "target", "player") == true then
        aggressors[info] = info.t
    end

    -- mantem o registro salvo em dia (nome, raca, classe, nivel)
    if FindRecord(info.guid, info.name) then
        ApplyInfo(EnsureRecord(info.guid, info.name), info)
    end

    if seenCount > MAX_SEEN and info.t - lastPrune > 60 then Prune() end
    return info
end

local function IsEngaged(info)
    if info == currentTarget then return true end
    local t = engaged[info]
    return t ~= nil and GetTime() - t <= ENGAGE_WINDOW
end

local function OnTargetChanged()
    local now = GetTime()
    if currentTarget then engaged[currentTarget] = now end
    currentTarget, targetHidden = nil, false
    local info, hidden = Observe("target")
    if info then
        currentTarget = info
        engaged[info] = now
    elseif hidden then
        targetHidden = true
    end
end

----------------------------------------------------------------------
-- Abates
----------------------------------------------------------------------

-- A honra de um abate chega por varios caminhos, e o que chegar primeiro vale:
--   a linha de honra do chat, com o nome da vitima e os pontos (a mais confiavel);
--   sinais sem nome: o contador de abates honrosos do dia, o texto de combate
--   "+N Honra", a moeda de honra e a barra de honra (UnitHonor).
-- Um sinal sem nome vai para o abate mais recente que ainda nao tem honra.
-- Sinais que chegam juntos (SIGNAL_BURST) sao o mesmo ganho de honra avisado
-- por fontes diferentes e contam uma vez so.
local recentKills = {} -- { guid, name, t, entry, verdict }: o mesmo abate avisado por mais de um evento
local honorLines = {}  -- { name, honored, points, t }: linhas de honra ainda sem abate
local honorGains = {}  -- { points, t, burst }: sinais de honra sem nome ainda sem abate
local honorState       -- ultimo { value, max, level } da barra de honra
local hkSeen           -- ultimo valor do contador de abates honrosos do dia
local currencySeen = {} -- moeda -> ultima quantidade lida
local burst            -- { t, kill, points, byName }: ganho de honra em andamento

local function ColoredName(rec)
    local name = rec.name or "Desconhecido"
    local c = rec.classFile and RAID_CLASS_COLORS and RAID_CLASS_COLORS[rec.classFile]
    if c then
        return format("|cff%02x%02x%02x%s|r", c.r * 255, c.g * 255, c.b * 255, name)
    end
    return name
end

local function Describe(rec)
    local parts = {}
    if rec.race then parts[#parts + 1] = rec.race end
    if rec.class then parts[#parts + 1] = rec.class end
    if #parts == 0 then return "" end
    return " (" .. table.concat(parts, " ") .. ")"
end

-- O que o aviso no chat (Notice.lua) precisa saber do outro jogador.
local function NoticeTarget(rec, info, extra)
    return {
        name = rec.name,
        classFile = rec.classFile,
        class = rec.class,
        level = (info and info.level) or rec.level or (extra and extra.level),
        sex = (info and info.sex) or (extra and extra.sex),
    }
end

local function SameKill(k, guid, name)
    if guid and k.guid then return k.guid == guid end
    if name and k.name then
        return k.name == name or FirstToken(k.name) == FirstToken(name)
    end
    return false
end

local function FindRecentKill(guid, name)
    local now = GetTime()
    for i = #recentKills, 1, -1 do
        local k = recentKills[i]
        if now - k.t > DEDUP_WINDOW then
            table.remove(recentKills, i)
        elseif SameKill(k, guid, name) then
            return k
        end
    end
    return nil
end

local function SetKillingBlow(entry)
    if entry.kb then return end
    entry.kb = true
    local rec = db.players[entry.k]
    if rec then rec.kb = (rec.kb or 0) + 1 end
end

local function SetHonor(entry, honor)
    entry.hon = honor.honored and true or false
    entry.honor = honor.honored and honor.points or nil
end

local function Refresh()
    if ns.Refresh then ns.Refresh() end
end

local Announce -- definido mais abaixo

local function ApplyHonor(k, honor)
    SetHonor(k.entry, honor)
    k.verdict = true
    if k.waiting then
        -- o aviso estava esperando a honra: avisa agora
        k.waiting = nil
        C_Timer.After(ANNOUNCE_DELAY, function() Announce(k.entry) end)
    end
end

-- Desfaz a honra dada por um sinal sem nome que foi para o abate errado.
local function ClearHonor(k)
    k.entry.hon = false
    k.entry.honor = nil
    k.verdict = nil
end

-- Quanto a barra de honra subiu desde a ultima leitura (nil se nao subiu).
local function ReadHonorGain()
    local value = Safe(UnitHonor, "player")
    if type(value) ~= "number" then return nil end
    local max, level = Safe(UnitHonorMax, "player"), Safe(UnitHonorLevel, "player")
    local prev = honorState
    honorState = { value = value, max = max, level = level }
    if not prev then return nil end
    if type(level) == "number" and type(prev.level) == "number" and level > prev.level then
        -- subiu de nivel de honra: a barra recomecou do zero
        if type(prev.max) == "number" and prev.max >= prev.value then
            return (prev.max - prev.value) + value
        end
        return value
    end
    if value > prev.value then return value - prev.value end
    return nil
end

-- Quantos abates honrosos o contador do dia ganhou desde a ultima leitura.
local function ReadHKGain()
    local hk = Safe(GetPVPSessionStats)
    if type(hk) ~= "number" then return nil end
    local prev = hkSeen
    hkSeen = hk
    if type(prev) == "number" and hk > prev then return hk - prev end
    return nil -- primeira leitura, sem mudanca ou contador zerado na virada do dia
end

-- E a moeda de honra?
local function IsHonorCurrency(id)
    if type(id) ~= "number" then return false end
    local consts = Constants and Constants.CurrencyConsts
    local honorID = consts and Plain(consts.HONOR_CURRENCY_ID)
    if honorID and id == honorID then return true end
    if not (C_CurrencyInfo and C_CurrencyInfo.GetCurrencyInfo) then return false end
    local info = Safe(C_CurrencyInfo.GetCurrencyInfo, id)
    local name = type(info) == "table" and Plain(info.name)
    if type(name) ~= "string" then return false end
    name = name:lower()
    return (type(HONOR) == "string" and name == HONOR:lower())
        or (type(HONOR_POINTS) == "string" and name == HONOR_POINTS:lower())
end

-- Quanto a moeda subiu (usa a variacao que o evento manda; se nao vier, compara leituras).
local function ReadCurrencyGain(id, quantity, change)
    local prev = currencySeen[id]
    if type(quantity) == "number" then currencySeen[id] = quantity end
    if type(change) == "number" then return change > 0 and change or nil end
    if type(quantity) == "number" and type(prev) == "number" and quantity > prev then
        return quantity - prev
    end
    return nil
end

-- Sinais sem nome que ainda esperam um abate deste ganho de honra: descarta.
local function DropPendingGains(b)
    for i = #honorGains, 1, -1 do
        if honorGains[i].burst == b then table.remove(honorGains, i) end
    end
end

-- A linha de honra do chat (com nome) decidiu o abate k (ou um abate que ainda
-- vai chegar, se k for nil): os sinais sem nome do mesmo ganho de honra sao dela.
local function MarkBurst(k, points)
    local now = GetTime()
    if burst and now - burst.t <= SIGNAL_BURST then
        if burst.kill and burst.kill ~= k and not burst.byName then
            ClearHonor(burst.kill) -- o sinal sem nome tinha ido para o abate errado
        end
        DropPendingGains(burst)
        burst.kill, burst.byName = k, true
        if points then burst.points = points end
    else
        burst = { t = now, kill = k, points = points, byName = true }
    end
    ReadHKGain() -- o contador ja subiu por este abate: nao conta de novo
end

-- Algum sinal sem nome diz que um abate deu honra.
local function HonorSignal(source, points)
    if InBattleground() then return end
    local now = GetTime()
    Debug(format("sinal de honra (%s): %s", source, points and tostring(points) or "sem pontos"))
    if burst and now - burst.t <= SIGNAL_BURST then
        -- o mesmo ganho de honra, avisado por outra fonte
        if points and not burst.points then
            burst.points = points
            local k = burst.kill
            if k and k.entry.hon and not k.entry.honor then
                k.entry.honor = points
                Refresh()
            end
            for _, g in ipairs(honorGains) do
                if g.burst == burst and not g.points then g.points = points end
            end
        end
        return
    end
    burst = { t = now, points = points }
    stats.lastHonorSource = source
    if source ~= "contador" then ReadHKGain() end
    -- o abate mais recente que ainda nao tem honra
    for i = #recentKills, 1, -1 do
        local k = recentKills[i]
        if now - k.t <= HONOR_WINDOW and not k.verdict then
            ApplyHonor(k, { honored = true, points = points })
            burst.kill = k
            Refresh()
            return
        end
    end
    -- nenhum abate esperando: guarda para o golpe fatal que pode vir em seguida
    -- (o contador nao precisa: o abate le o contador quando e registrado)
    if source == "contador" then return end
    honorGains[#honorGains + 1] = { points = points, t = now, burst = burst }
end

-- Sinal sem nome que chegou pouco antes do abate.
local function TakeHonorGain()
    local now = GetTime()
    for i = #honorGains, 1, -1 do
        local g = honorGains[i]
        table.remove(honorGains, i)
        if now - g.t <= HONOR_WINDOW then
            return { honored = true, points = g.points, burst = g.burst }
        end
    end
    return nil
end

-- O contador de abates honrosos do dia subiu?
local function CheckHonorCounter()
    local gain = ReadHKGain()
    if gain then
        stats.honorHK = stats.honorHK + 1
        HonorSignal("contador", nil)
    end
end

-- Linha de honra que chegou antes do abate.
local function TakeHonorLine(name)
    if not name then return nil end
    local now = GetTime()
    for i = #honorLines, 1, -1 do
        local h = honorLines[i]
        if now - h.t > HONOR_WINDOW then
            table.remove(honorLines, i)
        elseif h.name == name or FirstToken(h.name) == FirstToken(name) then
            table.remove(honorLines, i)
            return h
        end
    end
    return nil
end

function Announce(entry)
    local rec = db and db.players[entry.k]
    if not rec or not db.options.announce then return end
    local honor
    if entry.hon then
        honor = entry.honor and format("abate honrado, +%s de honra", tostring(entry.honor)) or "abate honrado"
    else
        honor = "abate desonrado"
    end
    Print(format("%s %s%s, %s. Placar: você %d x %d.",
        entry.kb and "golpe fatal em" or "abate de", ColoredName(rec), Describe(rec), honor,
        rec.kills or 0, rec.deaths or 0))
end

-- Avisa no chat quando a honra for decidida, ou depois de HONOR_WINDOW sem
-- nenhum sinal de honra (abate desonrado).
local function ScheduleAnnounce(k)
    if k.verdict then
        C_Timer.After(ANNOUNCE_DELAY, function() Announce(k.entry) end)
        return
    end
    k.waiting = true
    C_Timer.After(HONOR_WINDOW, function()
        if k.waiting then
            k.waiting = nil
            Announce(k.entry)
        end
    end)
end

-- honor: nil ou { honored = true/false, points = numero ou nil } (vem da linha de honra do chat)
local function RecordKill(guid, name, killingBlow, honor)
    if InBattleground() then
        stats.ignoredBG = stats.ignoredBG + 1
        return
    end
    local info = (guid and byGUID[guid]) or (name and byName[name])
    local weak = false
    if info then
        guid = guid or info.guid
        name = info.name or name
    end
    local extra
    if guid and not (info and info.raceFile and info.classFile and name) then
        extra = InfoFromGUID(guid)
        if extra and not name then
            name = extra.name
            weak = true
        end
    end
    if not guid and not name then return end

    local k = FindRecentKill(guid, name)
    if k then
        -- o mesmo abate, avisado por outro evento: completa o que faltava
        if killingBlow then SetKillingBlow(k.entry) end
        if honor then ApplyHonor(k, honor) end
        if ns.Refresh then ns.Refresh() end
        return
    end

    local rec, key = EnsureRecord(guid, name, weak)
    if extra then ApplyInfo(rec, extra) end
    if info then ApplyInfo(rec, info) end
    rec.kills = (rec.kills or 0) + 1
    rec.lastKill = time()

    -- desonrado ate algum sinal de honra chegar
    local entry = { k = key, t = rec.lastKill, zone = ZoneText(), hon = false }
    table.insert(db.recent, 1, entry)
    k = { guid = guid, name = name, t = GetTime(), entry = entry }
    recentKills[#recentKills + 1] = k
    if killingBlow then SetKillingBlow(entry) end
    honor = honor or TakeHonorLine(name)
    if honor then
        ApplyHonor(k, honor)
        if honor.honored then MarkBurst(k, honor.points) end
    else
        local gain = TakeHonorGain()
        if gain then
            ApplyHonor(k, gain)
            if gain.burst then gain.burst.kill = k end
        end
    end
    -- o contador de abates honrosos pode ter subido agora ou subir daqui a pouco
    CheckHonorCounter()
    for _, delay in ipairs({ 1, 3, 5 }) do C_Timer.After(delay, CheckHonorCounter) end

    if db.options.announce then ScheduleAnnounce(k) end
    ns.Trace("ABATE", "%s (%s %s, nível %s)%s em %s", tostring(rec.name), tostring(rec.raceFile),
        tostring(rec.classFile), tostring(rec.level), killingBlow and ", golpe fatal" or "", tostring(entry.zone))
    ns.Count("abates")
    -- aviso na guilda / no canal proprio
    if ns.NoticeKill then ns.Protected("aviso de abate", ns.NoticeKill, NoticeTarget(rec, info, extra)) end
    Refresh()
end

local function OnPartyKill(attacker, target)
    stats.partyKill = stats.partyKill + 1
    attacker, target = Plain(attacker), Plain(target)
    Debug("PARTY_KILL de " .. tostring(attacker) .. " em " .. tostring(target))
    if type(target) ~= "string" then
        stats.partyKillHidden = stats.partyKillHidden + 1
        return
    end
    if target:sub(1, 7) ~= "Player-" or target == playerGUID then return end
    if InBattleground() then
        stats.ignoredBG = stats.ignoredBG + 1
        return
    end

    local mine = type(attacker) == "string"
        and (attacker == playerGUID or attacker == Safe(UnitGUID, "pet"))
    if mine then
        RecordKill(target, nil, true) -- golpe fatal
    else
        -- golpe final de alguem do grupo (ou de autor oculto): e abate meu se
        -- a vitima era o meu alvo
        local info = byGUID[target]
        if info and IsEngaged(info) then RecordKill(target, nil, false) end
    end
end

-- Transforma um texto de formato do jogo ("%s morre, ...") em padrao de busca.
-- Devolve o padrao e, para cada captura, o numero do argumento e a conversao.
local function FormatToPattern(fmt)
    local out, argOf, convOf, nextArg = { "^" }, {}, {}, 0
    local i, len = 1, #fmt
    while i <= len do
        local c = fmt:sub(i, i)
        if c == "%" then
            if fmt:sub(i + 1, i + 1) == "%" then
                out[#out + 1] = "%%"
                i = i + 2
            else
                local s, e, idx, conv = fmt:find("^%%(%d+)%$[%-%d%.]*(%a)", i)
                if not s then
                    s, e, conv = fmt:find("^%%[%-%d%.]*(%a)", i)
                    idx = nil
                end
                if s then
                    nextArg = idx and tonumber(idx) or (nextArg + 1)
                    argOf[#argOf + 1] = nextArg
                    convOf[#convOf + 1] = conv
                    out[#out + 1] = (conv == "s") and "(.-)" or "([%d%.,]+)"
                    i = e + 1
                else
                    out[#out + 1] = "%%"
                    i = i + 1
                end
            end
        else
            if c:find("[%^%$%(%)%.%[%]%*%+%-%?]") then c = "%" .. c end
            out[#out + 1] = c
            i = i + 1
        end
    end
    out[#out + 1] = "$"
    return table.concat(out), argOf, convOf
end

local HONOR_FORMATS = {
    { "COMBATLOG_HONORGAIN" },
    { "COMBATLOG_HONORGAIN_NO_RANK" },
    { "COMBATLOG_HONORGAIN_EXHAUSTION1" },
    { "COMBATLOG_HONORGAIN_NO_RANK_EXHAUSTION1" },
    { "COMBATLOG_DISHONORGAIN", dishonor = true },
}

local honorPatterns

local function BuildHonorPatterns()
    honorPatterns = {}
    for _, def in ipairs(HONOR_FORMATS) do
        local fmt = _G[def[1]]
        if type(fmt) == "string" and fmt ~= "" then
            local pattern, argOf, convOf = FormatToPattern(fmt)
            local nameCapture, pointsCapture
            for capture, arg in ipairs(argOf) do
                if arg == 1 and convOf[capture] == "s" then nameCapture = capture end -- quem morreu
                if not pointsCapture and convOf[capture] ~= "s" then pointsCapture = capture end -- honra
            end
            if nameCapture then
                honorPatterns[#honorPatterns + 1] = {
                    pattern = pattern, name = nameCapture, points = pointsCapture, dishonor = def.dishonor,
                }
            end
        end
    end
end

local function ToNumber(s)
    if type(s) ~= "string" then return nil end
    return tonumber((s:gsub(",", "."))) or tonumber(s:match("%d+"))
end

-- Devolve o nome de quem morreu, os pontos de honra e se o abate foi desonroso.
local function ParseHonorLine(text)
    if not honorPatterns then BuildHonorPatterns() end
    for _, p in ipairs(honorPatterns) do
        local caps = { text:match(p.pattern) }
        local name = caps[p.name]
        if type(name) == "string" and name ~= "" then
            return name, p.points and ToNumber(caps[p.points]) or nil, p.dishonor
        end
    end
    return nil
end

local function OnHonorGain(text)
    text = Plain(text)
    if type(text) ~= "string" then return end
    stats.honor = stats.honor + 1
    local name, points, dishonor = ParseHonorLine(text)
    Debug("linha de honra: " .. text .. " -> " .. tostring(name) .. ", honra " .. tostring(points))
    if not name then return end
    stats.honorParsed = stats.honorParsed + 1
    if InBattleground() then
        stats.ignoredBG = stats.ignoredBG + 1
        return
    end
    local honor = { honored = (not dishonor) and (points == nil or points > 0), points = points }
    if not dishonor then db.honorChat = true end -- este cliente manda a linha de honra

    local info = byName[name]
    if not info and currentTarget and currentTarget.name
        and FirstToken(currentTarget.name) == FirstToken(name) then
        info = currentTarget
    end

    -- o abate pode ja estar registrado (o PARTY_KILL chegou antes)
    local k = FindRecentKill(info and info.guid, (info and info.name) or name)
    if k then
        ApplyHonor(k, honor)
        if honor.honored then MarkBurst(k, points) end
        Refresh()
        return
    end
    if dishonor then return end -- "morre, abate desonroso": em geral um civil (NPC)

    if info then
        if db.options.allHonor or IsEngaged(info) then
            RecordKill(info.guid, info.name or name, false, honor)
            return
        end
    elseif db.options.allHonor or targetHidden then
        -- nunca vi esse jogador: nao era o meu alvo (a nao ser que o cliente
        -- esteja escondendo a identidade do alvo)
        RecordKill(nil, name, false, honor)
        return
    end
    -- ainda nao e um abate meu: guarda a linha caso o golpe fatal venha em seguida
    honorLines[#honorLines + 1] = { name = name, honored = honor.honored, points = points, t = GetTime() }
    if honor.honored then MarkBurst(nil, points) end
end

-- A barra de honra subiu.
local function OnHonorXP(unit)
    if Plain(unit) ~= "player" then return end
    local gain = ReadHonorGain()
    if not gain or gain <= 0 then return end
    stats.honorXP = stats.honorXP + 1
    HonorSignal("barra", gain)
end

-- Texto de combate flutuante: "+N Honra".
local function OnCombatText(kind)
    if Plain(kind) ~= "HONOR_GAINED" then return end
    local amount = Safe(GetCurrentCombatTextEventInfo)
    amount = tonumber(amount)
    stats.honorCT = stats.honorCT + 1
    HonorSignal("texto de combate", amount and amount > 0 and amount or nil)
end

-- A moeda de honra mudou.
local function OnCurrency(id, quantity, change)
    id, quantity, change = Plain(id), Plain(quantity), Plain(change)
    if not IsHonorCurrency(id) then return end
    local gain = ReadCurrencyGain(id, quantity, change)
    if not gain then return end
    stats.honorCur = stats.honorCur + 1
    HonorSignal("moeda", gain)
end

----------------------------------------------------------------------
-- Mortes
----------------------------------------------------------------------

local lastDeathAt = -100
local lastRecapStamp
local deathPlace -- onde o jogador estava ao morrer (para o aviso no chat)

local function RecordDeath(killer, estimated)
    if InBattleground() then return end
    local guid, name = killer.guid, killer.name
    local info = (guid and byGUID[guid]) or (name and byName[name])
    local weak = true
    if info then
        guid = guid or info.guid
        if info.name then
            name = info.name
            weak = false
        end
    end
    local extra
    if guid and not (info and info.raceFile and info.classFile and name) then
        extra = InfoFromGUID(guid)
        if extra and not name then name = extra.name end
    end
    if not guid and not name then return end

    local rec, key = EnsureRecord(guid, name, weak)
    if extra then ApplyInfo(rec, extra) end
    if info then ApplyInfo(rec, info) end
    rec.deaths = (rec.deaths or 0) + 1
    rec.lastDeath = time()
    table.insert(db.deaths, 1, { k = key, t = rec.lastDeath, zone = ZoneText(), est = estimated or nil })
    if estimated then stats.guessed = stats.guessed + 1 end

    if db.options.announce then
        Print(format("%s%s derrotou você%s. Placar: você %d x %d.",
            ColoredName(rec), Describe(rec),
            estimated and " (autor estimado: era quem tinha você como alvo)" or "",
            rec.kills or 0, rec.deaths))
    end
    ns.Trace("DERROTA", "%s (%s %s, nível %s)%s", tostring(rec.name), tostring(rec.raceFile),
        tostring(rec.classFile), tostring(rec.level), estimated and ", autor estimado" or "")
    ns.Count("derrotas")
    -- aviso na guilda / no canal proprio
    local place = deathPlace
    deathPlace = nil
    if ns.NoticeDeath then ns.Protected("aviso de derrota", ns.NoticeDeath, NoticeTarget(rec, info, extra), place) end
    if ns.Refresh then ns.Refresh() end
end

-- Le a recapitulacao da morte. O primeiro evento e o que matou.
local function ReadRecap()
    local result = { usable = false, names = {} }
    local api = C_DeathRecap and C_DeathRecap.GetRecapEvents
    if type(api) ~= "function" then return result end
    result.hasAPI = true
    local events = Safe(api)
    if type(events) ~= "table" or type(events[1]) ~= "table" then return result end

    local stamp = Plain(events[1].timestamp)
    if type(stamp) == "number" then
        if stamp == lastRecapStamp then
            result.stale = true -- ainda e a recapitulacao da morte anterior
            return result
        end
        result.stamp = stamp
    end

    for i = 1, #events do
        local ev = events[i]
        if type(ev) == "table" and Plain(ev.hideCaster) ~= true then
            local guid, name = Plain(ev.sourceGUID), Plain(ev.sourceName)
            if type(guid) ~= "string" or guid == "" then guid = nil end
            if type(name) ~= "string" or name == "" then name = nil end
            if guid and guid == playerGUID then
                -- dano causado por mim mesmo
            elseif guid then
                result.usable = true
                if guid:sub(1, 7) == "Player-" then
                    result.killer = { guid = guid, name = name }
                    return result
                end
            elseif name then
                result.usable = true
                if byName[name] then
                    result.killer = byName[name]
                    return result
                end
                result.names[#result.names + 1] = name
            end
        end
    end
    return result
end

local function RememberRecapStamp()
    local ok, recap = pcall(ReadRecap)
    if ok and type(recap) == "table" and recap.stamp then lastRecapStamp = recap.stamp end
end

-- Jogadores hostis que estavam me tendo como alvo, o mais provavel primeiro.
local function Candidates()
    Observe("target")
    Observe("focus")
    Observe("mouseover")
    for unit in pairs(plates) do Observe(unit) end

    local now, list = GetTime(), {}
    for info, t in pairs(aggressors) do
        if now - t <= AGGRO_WINDOW then
            list[#list + 1] = info
        else
            aggressors[info] = nil
        end
    end
    table.sort(list, function(a, b)
        if (a == currentTarget) ~= (b == currentTarget) then return a == currentTarget end
        return aggressors[a] > aggressors[b]
    end)
    if #list == 0 and currentTarget and Safe(UnitCanAttack, "target", "player") == true then
        list[1] = currentTarget -- ultimo recurso: o jogador hostil que eu tinha como alvo
    end
    return list
end

local function ResolveDeath(candidates, attempt)
    local ok, recap = pcall(ReadRecap)
    if not ok or type(recap) ~= "table" then recap = { usable = false, names = {} } end

    if not recap.killer and not recap.usable and recap.hasAPI and attempt < 3 then
        -- a recapitulacao pode chegar um instante depois da morte
        C_Timer.After(0.5, function() ResolveDeath(candidates, attempt + 1) end)
        return
    end
    if recap.stamp then lastRecapStamp = recap.stamp end

    if recap.killer then
        stats.recap = stats.recap + 1
        RecordDeath(recap.killer, false)
        return
    end
    if recap.usable then
        -- a recapitulacao deu nomes, mas nenhum de jogador conhecido: confere
        -- com quem estava me atacando (o nome pode vir abreviado)
        stats.recap = stats.recap + 1
        for _, sourceName in ipairs(recap.names) do
            for _, info in ipairs(candidates) do
                if info.name and FirstToken(info.name) == FirstToken(sourceName) then
                    RecordDeath(info, false)
                    return
                end
            end
        end
        Debug("morte: nenhum jogador entre os autores do dano")
        return
    end
    if candidates[1] then
        RecordDeath(candidates[1], true)
    else
        Debug("morte: sem recapitulacao e sem jogador hostil por perto")
    end
end

local function OnPlayerDead()
    local now = GetTime()
    if now - lastDeathAt < 3 then return end
    lastDeathAt = now
    stats.deaths = stats.deaths + 1
    if InBattleground() then
        -- nao conta; so anota a recapitulacao, para a proxima morte fora daqui
        -- nao herdar o autor desta
        stats.ignoredBG = stats.ignoredBG + 1
        Debug("morte em campo de batalha ou arena: nao conta")
        C_Timer.After(1, RememberRecapStamp)
        return
    end
    -- o lugar da morte, antes de o jogador poder liberar o espirito
    deathPlace = nil
    if ns.WhereNow then
        local okPlace, place = pcall(ns.WhereNow)
        if okPlace then deathPlace = place end
    end
    ResolveDeath(Candidates(), 1)
end

----------------------------------------------------------------------
-- Eventos
----------------------------------------------------------------------

local frame = CreateFrame("Frame")

local function Register(event)
    -- registrar um evento que nao existe neste cliente da erro: protege
    return pcall(frame.RegisterEvent, frame, event)
end

local function OnLogin()
    playerGUID = Safe(UnitGUID, "player")
    ns.playerGUID = playerGUID
    for _, event in ipairs({
        "PLAYER_ENTERING_WORLD", "PLAYER_TARGET_CHANGED", "PLAYER_FOCUS_CHANGED",
        "UPDATE_MOUSEOVER_UNIT", "NAME_PLATE_UNIT_ADDED", "NAME_PLATE_UNIT_REMOVED",
        "UNIT_TARGET", "PARTY_KILL", "CHAT_MSG_COMBAT_HONOR_GAIN", "PLAYER_DEAD",
        "HONOR_XP_UPDATE", "PLAYER_PVP_KILLS_CHANGED", "COMBAT_TEXT_UPDATE",
        "CURRENCY_DISPLAY_UPDATE",
    }) do
        if not Register(event) then
            Debug("evento indisponivel: " .. event)
            ns.Trace("LOG", "evento indisponível neste cliente: %s", event)
        end
    end
    -- a recapitulacao que ja existir ao entrar nao e de uma morte nova
    RememberRecapStamp()
    ReadHonorGain() -- ponto de partida da barra de honra
    ReadHKGain()    -- ponto de partida do contador de abates honrosos
    if ns.InstallTooltip then ns.InstallTooltip() end
    if ns.InstallMinimapButton then
        local ok, installed = pcall(ns.InstallMinimapButton)
        if not (ok and installed) then Debug("botao do minimapa nao foi criado: " .. tostring(installed)) end
    end
    -- o menu tambem fica nas opcoes do jogo (Esc > Opcoes > AddOns > Psicopata)
    if ns.InstallOptions then ns.Protected("opções do jogo", ns.InstallOptions) end
    -- arquivos novos que o TOC antigo nao carregou: o jogo precisa ser reaberto
    if not (ns.NoticeKill and ns.ToggleOptions and ns.LogSession) then
        C_Timer.After(5, function()
            Print("feche o jogo por completo e abra de novo: só assim ele carrega os arquivos novos do Psicopata "
                .. "(avisos no chat, menu de opções e log em disco).")
        end)
        return
    end
    -- a novidade desta versao, uma vez por personagem
    if not db.options.noticeIntro then
        db.options.noticeIntro = true
        C_Timer.After(6, function()
            Print("novo: avisos de abate e de derrota na guilda ou no seu canal (por exemplo o /clad). "
                .. "Ligue no menu: botão Opções da janela, clique direito no botão do minimapa ou /psicopata opcoes.")
        end)
    end
end

-- Atualiza registros de versoes anteriores.
local function Migrate()
    local version = tonumber(db.version) or 1
    if version < 2 then
        -- golpes fatais por jogador, contados no historico de abates; os
        -- abates antigos ficam sem dado de honra (hon = nil)
        for _, rec in pairs(db.players) do
            rec.kb = 0
            if rec.raceFile then RememberRace(rec.raceFile, rec.race, rec.raceID) end
        end
        for _, e in ipairs(db.recent) do
            local rec = db.players[e.k]
            if rec and e.kb then rec.kb = rec.kb + 1 end
        end
    end
    if version < 3 then
        -- ate a versao 2 so a linha de honra do chat ou a barra de honra davam o
        -- veredito, e no Forever elas nao chegavam: todo abate ficava desonrado.
        -- Esses vereditos nao valem: os abates passam a ficar sem dado de honra.
        for _, e in ipairs(db.recent) do
            if e.hon == false then e.hon = nil end
        end
    end
    db.version = DB_VERSION
end

local function InitDB()
    PsicopataCharDB = type(PsicopataCharDB) == "table" and PsicopataCharDB or {}
    db = PsicopataCharDB
    for _, field in ipairs({ "players", "recent", "deaths", "races", "options", "damage" }) do
        if type(db[field]) ~= "table" then db[field] = {} end
    end
    if type(db.damage.total) ~= "table" then db.damage.total = {} end
    if type(db.damage.days) ~= "table" then db.damage.days = {} end
    for k, v in pairs(DEFAULTS) do
        if db.options[k] == nil then db.options[k] = v end
    end
    Migrate()
    ns.db = db
    RebuildNameIndex()
end

local function OnEvent(event, ...)
    if event == "ADDON_LOADED" then
        if ... ~= ADDON then return end
        frame:UnregisterEvent("ADDON_LOADED")
        InitDB()
    elseif not db then
        return
    elseif event == "PLAYER_LOGIN" then
        OnLogin()
    elseif event == "PLAYER_ENTERING_WORLD" then
        playerGUID = Safe(UnitGUID, "player") or playerGUID
        ns.playerGUID = playerGUID
        wipe(plates)
    elseif event == "PLAYER_TARGET_CHANGED" then
        OnTargetChanged()
    elseif event == "PLAYER_FOCUS_CHANGED" then
        Observe("focus")
    elseif event == "UPDATE_MOUSEOVER_UNIT" then
        Observe("mouseover")
    elseif event == "NAME_PLATE_UNIT_ADDED" then
        local unit = Plain((...))
        if type(unit) == "string" then
            plates[unit] = true
            Observe(unit)
        end
    elseif event == "NAME_PLATE_UNIT_REMOVED" then
        local unit = Plain((...))
        if type(unit) == "string" then plates[unit] = nil end
    elseif event == "UNIT_TARGET" then
        local unit = Plain((...))
        if type(unit) == "string" and (unit == "target" or unit == "focus" or plates[unit]) then
            Observe(unit)
        end
    elseif event == "PARTY_KILL" then
        OnPartyKill(...)
    elseif event == "CHAT_MSG_COMBAT_HONOR_GAIN" then
        OnHonorGain((...))
    elseif event == "HONOR_XP_UPDATE" then
        OnHonorXP((...))
    elseif event == "PLAYER_PVP_KILLS_CHANGED" then
        CheckHonorCounter()
    elseif event == "COMBAT_TEXT_UPDATE" then
        OnCombatText((...))
    elseif event == "CURRENCY_DISPLAY_UPDATE" then
        OnCurrency(...)
    elseif event == "PLAYER_DEAD" then
        OnPlayerDead()
    end
end

-- Todo evento roda protegido: um erro vai para o log (Log.lua) com a pilha.
frame:SetScript("OnEvent", function(_, event, ...)
    ns.Protected(event, OnEvent, event, ...)
end)
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")

----------------------------------------------------------------------
-- Consultas para os outros arquivos
----------------------------------------------------------------------

-- Raca e classe de um jogador, pelo que foi visto, pelo livro ou pelo jogo.
function ns.PlayerRaceClass(guid, name)
    local info = (guid and byGUID[guid]) or (name and byName[name])
    local race, class = info and info.raceFile, info and info.classFile
    if not (race and class) then
        local rec = FindRecord(guid, name)
        if rec then
            race = race or rec.raceFile
            class = class or rec.classFile
        end
    end
    if not (race and class) and guid then
        local extra = InfoFromGUID(guid)
        if extra then
            race = race or extra.raceFile
            class = class or extra.classFile
            if extra.raceFile then RememberRace(extra.raceFile, extra.race, nil) end
        end
    end
    return race, class
end

-- Nome de uma raca (pelo identificador do jogo, como "NightElf").
function ns.RaceName(token)
    if token == nil or token == "?" then return "Não identificada" end
    local r = db and db.races[token]
    if type(r) == "table" and r.id and C_CreatureInfo and C_CreatureInfo.GetRaceInfo then
        local info = Safe(C_CreatureInfo.GetRaceInfo, r.id)
        local name = type(info) == "table" and Plain(info.raceName)
        if type(name) == "string" and name ~= "" then return name end
    end
    return (type(r) == "table" and r.name) or token
end

-- Nome de uma classe (pelo identificador do jogo, como "WARRIOR").
function ns.ClassName(token)
    if token == nil or token == "?" then return "Não identificada" end
    local name = LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[token]
    if type(name) == "string" and name ~= "" then return name end
    return token
end

ns.Plain = Plain
ns.Safe = Safe
ns.Print = Print
ns.Debug = Debug
ns.FullName = FullName
ns.FirstToken = FirstToken
ns.FindRecord = FindRecord
ns.InBattleground = InBattleground

----------------------------------------------------------------------
-- Comandos
----------------------------------------------------------------------

local function OnOff(v)
    return v and "|cff40c040ligado|r" or "|cffe05050desligado|r"
end

local function Toggle(option, label)
    db.options[option] = not db.options[option]
    Print(label .. ": " .. OnOff(db.options[option]))
end

local function ShowStatus()
    local s = ns.Summary and ns.Summary("total")
    if s then
        Print(format("%d abates (%d golpes fatais) em %d jogadores, %d derrotas para jogadores, %s de dano causado.",
            s.kills, s.kb, s.victims, s.deaths, ns.FormatAmount(s.damage)))
    end
    print(format("  Placar no tooltip: %s  |  Placar no meu chat: %s", OnOff(db.options.tooltip), OnOff(db.options.announce)))
    print(format("  Contar todo abate honroso: %s  |  Debug: %s", OnOff(db.options.allHonor), OnOff(db.options.debug)))
    print(format("  Som de amigo inimigo na mira: %s", OnOff(db.options.friendSound)))
    local n = ns.NoticeStatus and ns.NoticeStatus()
    if n then
        print(format("  Aviso de abate no chat: %s  |  aviso de derrota no chat: %s",
            OnOff(db.options.killNotice), OnOff(db.options.deathNotice)))
        print(format("  Onde: guilda %s%s  |  canal próprio %s ('%s'%s)", OnOff(db.options.noticeGuild),
            n.inGuild and "" or " (você não está numa guilda)", OnOff(db.options.noticeChannel),
            tostring(db.options.channelName), n.channelId and (", agora é o /" .. n.channelId) or ", você não está nele"))
        print(format("  Reino recusa chat de addons: %s  |  avisos esperando: %d",
            n.restricted and "sim (os avisos vão pela caixa de chat: Enter envia)" or "não", n.pending))
    end
    local h = ns.HiddenStatus and ns.HiddenStatus()
    if h then
        print(format("  Avisos escondidos (sem Enter): mandar %s  |  mostrar os dos outros %s  |  com o Psicopata no canal: %d%s",
            OnOff(db.options.noticeHidden), OnOff(db.options.peerNotices), #h.peers,
            #h.peers > 0 and (" (" .. table.concat(h.peers, ", ") .. ")") or ""))
    end
    print(format("  Nesta sessão - PARTY_KILL: %d (%d ocultos)  |  linhas de honra no chat: %d (%d reconhecidas)",
        stats.partyKill, stats.partyKillHidden, stats.honor, stats.honorParsed))
    print(format("  Sinais de honra - contador de abates honrosos: %d  |  texto de combate: %d  |  moeda: %d  |  barra: %d",
        stats.honorHK, stats.honorCT, stats.honorCur, stats.honorXP))
    print(format("  Último sinal de honra sem nome veio de: %s", stats.lastHonorSource or "nenhum ainda"))
    print(format("  Mortes: %d (recapitulação usada em %d, autor estimado em %d)  |  jogadores vistos: %d  |  identidades ocultas: %d",
        stats.deaths, stats.recap, stats.guessed, seenCount, stats.hidden))
    print(format("  Ignorados em campo de batalha ou arena nesta sessão: %d", stats.ignoredBG))
    print(format("  Recapitulação de morte (C_DeathRecap): %s",
        (C_DeathRecap and C_DeathRecap.GetRecapEvents) and "disponível" or "indisponível"))
    if ns.DamageStatusText then print("  " .. ns.DamageStatusText()) end
end

local function ShowHelp()
    Print("comandos (também /psico):")
    print("  /psicopata - abre ou fecha o livro de registros")
    print("  /psicopata opcoes - abre o menu: avisos de abate e de derrota na guilda ou no seu canal, e o resto")
    print("  /psicopata quem - mostra quem do seu canal tem o Psicopata (avisos escondidos) e procura de novo")
    print("  /psicopata minimapa - mostra ou esconde o botão do minimapa")
    print("  /psicopata tooltip - liga ou desliga o placar no tooltip")
    print("  /psicopata avisos - liga ou desliga o placar no seu chat a cada abate ou derrota (só você vê)")
    print("  /psicopata honra - conta todo abate honroso, mesmo sem ter sido o seu alvo")
    print("  /psicopata som - liga ou desliga o som ao mirar um amigo da facção inimiga")
    print("  /psicopata som teste - toca o som agora, para conferir o arquivo")
    print("  /psicopata status - mostra totais e o que o addon recebeu do jogo")
    print("  /psicopata dano - mostra o que o medidor de dano do jogo registrou na última luta")
    print("  /psicopata debug - mostra no chat cada evento recebido")
    print("  /psicopata salvar - recarrega a interface, o que grava o log de erros no disco")
    print("  /psicopata diag - roda o diagnóstico e o autoteste de novo (resultado no log)")
    print("  /psicopata log limpar - apaga o log de erros e testes")
    print("  /psicopata reset mortes confirmar - zera só as derrotas (os abates ficam)")
    print("  /psicopata reset confirmar - apaga todos os registros deste personagem")
    print("  Psicopata - criado por CLAD Holland.")
end

local function ResetDeaths()
    for key, rec in pairs(db.players) do
        rec.deaths = 0
        rec.lastDeath = nil
        if (rec.kills or 0) == 0 then db.players[key] = nil end -- so tinha derrotas
    end
    wipe(db.deaths)
    RebuildNameIndex()
end

local function ResetAll()
    wipe(db.players)
    wipe(db.recent)
    wipe(db.deaths)
    db.damage.total = {}
    db.damage.days = {}
    wipe(nameIndex)
    wipe(recentKills)
    wipe(honorLines)
end

SLASH_PSICOPATA1 = "/psicopata"
SLASH_PSICOPATA2 = "/psico"
SlashCmdList["PSICOPATA"] = function(msg)
    if not db then return end
    local cmd, arg, arg2 = (msg or ""):lower():match("^%s*(%S*)%s*(%S*)%s*(%S*)")
    if cmd == "" then
        if ns.Toggle then ns.Toggle() end
    elseif cmd == "opcoes" or cmd == "opções" or cmd == "opcao" or cmd == "opção" or cmd == "menu"
        or cmd == "config" or cmd == "op" then
        if ns.ToggleOptions then ns.Protected("menu de opções", ns.ToggleOptions) end
    elseif cmd == "quem" then
        if ns.HiddenWho then ns.Protected("avisos escondidos", ns.HiddenWho) end
    elseif cmd == "salvar" then
        Print("recarregando a interface para gravar o log no disco...")
        ReloadUI()
    elseif cmd == "diag" or cmd == "teste" then
        if ns.Diagnose then ns.Protected("diagnóstico", ns.Diagnose, "comando") end
        if ns.SelfTest then ns.SelfTest(true) end
    elseif cmd == "log" then
        if arg == "limpar" and ns.LogClear then
            ns.LogClear()
            Print("log apagado (o arquivo no disco muda no próximo /psicopata salvar).")
        else
            local s = ns.LogSession and ns.LogSession()
            local mine, other = 0, 0
            for _, e in ipairs(s and s.errors or {}) do
                if e.mine then mine = mine + 1 else other = other + 1 end
            end
            Print(format("log desta sessão: %d erros do Psicopata, %d de outros addons, %d linhas de rastro. "
                .. "/psicopata salvar grava no disco; /psicopata log limpar apaga.", mine, other, #(s and s.trace or {})))
        end
    elseif cmd == "tooltip" then
        Toggle("tooltip", "placar no tooltip")
    elseif cmd == "avisos" then
        Toggle("announce", "avisos no chat")
    elseif cmd == "honra" then
        Toggle("allHonor", "contar todo abate honroso")
    elseif cmd == "minimapa" then
        local visible = ns.ToggleMinimapButton and ns.ToggleMinimapButton()
        if visible == nil then
            Print("o botão do minimapa não está disponível.")
        else
            Print("botão do minimapa: " .. (visible and "|cff40c040visível|r" or "|cffe05050oculto|r"))
        end
    elseif cmd == "som" then
        if arg == "teste" then
            if ns.TestFriendSound and ns.TestFriendSound() then
                Print("tocando o som de amigo inimigo na mira.")
            else
                Print("o som não tocou. Feche o jogo por completo e abra de novo para ele reconhecer o arquivo de som.")
            end
        else
            Toggle("friendSound", "som ao mirar um amigo da facção inimiga")
        end
    elseif cmd == "debug" then
        Toggle("debug", "debug")
    elseif cmd == "status" then
        ShowStatus()
    elseif cmd == "dano" then
        if ns.DamageReport then ns.DamageReport() end
    elseif cmd == "reset" then
        if arg == "confirmar" then
            ResetAll()
            Print("todos os registros deste personagem foram apagados.")
            if ns.Refresh then ns.Refresh() end
        elseif arg == "mortes" and arg2 == "confirmar" then
            ResetDeaths()
            Print("as derrotas foram zeradas; os abates continuam no livro.")
            if ns.Refresh then ns.Refresh() end
        elseif arg == "mortes" then
            Print("isso zera todas as derrotas deste personagem (os abates ficam). Para confirmar: /psicopata reset mortes confirmar")
        else
            Print("para zerar só as derrotas: /psicopata reset mortes confirmar")
            Print("para apagar todos os registros deste personagem: /psicopata reset confirmar")
        end
    else
        ShowHelp()
    end
end

-- Botao do addon na lista do minimapa: clique abre o livro; clique direito, as opcoes.
function Psicopata_OnAddonCompartmentClick(_, button)
    if not db then return end
    if button == "RightButton" and ns.ToggleOptions then
        ns.Protected("menu de opções", ns.ToggleOptions)
    elseif ns.Toggle then
        ns.Toggle()
    end
end
