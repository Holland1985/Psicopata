-- Psicopata: avisos de abate e de derrota num canal de chat.
-- Criado por CLAD Holland.
--
-- Ao abater um jogador:
--   "Ravel (Sacerdote, nível 39) matou um Fulano no mapa Arathi Highlands (45.2, 60.1)."
-- Ao ser derrotado por um jogador:
--   "Foi derrotado por Fulano (Guerreiro, nível 40) no mapa Arathi Highlands (45.2, 60.1)."
-- O que vier secreto ou faltar sai da frase: as coordenadas, o mapa, a classe,
-- o nivel. Campos de batalha e arenas nao geram aviso (Core.lua nem registra).
--
-- Para onde: a guilda (/g) e/ou um canal proprio, guardado pelo nome (o
-- numero do canal muda de uma sessao para outra; o nome nao). O numero e lido
-- na hora em que a linha vai para o chat.
--
-- Como a linha sai. Medido pelo addon LayerSwap no Forever (out-nov 2026):
--   * os reinos ao vivo recusam linhas de chat mandadas por addons
--     (C_ChatInfo.AreOutgoingAddonChatMessagesRestricted, uma regra de cada
--     reino). O servidor responde "That operation is not permitted in this
--     channel", e uma linha recusada num canal proprio pode deixar a conta sem
--     voz nesse canal. Nesses reinos o addon nunca manda a linha: ele a deixa
--     pronta na caixa de chat, e o Enter do jogador a envia (o Esc descarta);
--   * onde addons podem falar, o tipo CHANNEL ainda exige um clique ou uma
--     tecla (sem isso o jogo bloqueia: ADDON_ACTION_BLOCKED). Entao o canal
--     proprio vai sempre pela caixa de chat; so a guilda sai sozinha, e so
--     onde o reino deixa.
-- A caixa so abre fora de combate, com o personagem parado e sem outra caixa de
-- texto em uso, para nao roubar o teclado no meio de uma luta; se um combate
-- comecar com a linha ainda intocada na caixa, a caixa fecha e a linha espera
-- de novo. Uma linha que espera mais de QUEUE_TTL e descartada.
--
-- Abates seguidos numa linha so (1.3.1): enquanto a linha de um abate espera
-- na fila (em combate, andando...), os abates seguintes para o mesmo destino
-- entram nela - "matou um Fulano, um Beltrano (2x) e uma Ciclana no mapa X" -,
-- e uma luta com tres abates pede um Enter so. So entra na ultima linha do
-- destino (uma derrota no meio separa os abates, para a ordem ficar certa), no
-- mesmo mapa, e se a frase couber inteira no limite do chat; senao o abate
-- ganha uma linha nova. A linha que ja esta na caixa nao muda.
--
-- Avisos escondidos (1.4.0): alem da linha visivel, o aviso sai na hora, sem
-- Enter e ate em combate, para quem do canal proprio tambem tem o Psicopata -
-- por mensagem de addon, que os reinos ao vivo deixam passar. Detalhes na
-- secao "Avisos escondidos", mais abaixo.

local ADDON, ns = ...

local Plain, Safe = ns.Plain, ns.Safe

local TICK = 0.5        -- s: intervalo entre as olhadas na fila e na caixa de chat
local QUEUE_TTL = 180   -- s: aviso que nao conseguiu ir para a caixa a tempo e descartado
local BOX_WAIT = 2.5    -- s: a linha precisa aparecer na caixa de chat ate la
local BOX_TTL = 120     -- s: caixa ilegivel: desiste de acompanhar a linha
local ECHO_WAIT = 3     -- s: a linha saiu da caixa; espera o eco dela no chat
local GAP = 1           -- s: entre uma linha e a proxima
local MAX_QUEUE = 12
local MAX_BYTES = 250   -- o chat aceita 255

-- Nomes das classes em portugues (masculino, feminino): a frase e em
-- portugues, e o cliente do jogo pode estar em ingles.
local CLASS_PT = {
    WARRIOR = { "Guerreiro", "Guerreira" },
    PALADIN = { "Paladino", "Paladina" },
    HUNTER = { "Caçador", "Caçadora" },
    ROGUE = { "Ladino", "Ladina" },
    PRIEST = { "Sacerdote", "Sacerdotisa" },
    SHAMAN = { "Xamã", "Xamã" },
    MAGE = { "Mago", "Maga" },
    WARLOCK = { "Bruxo", "Bruxa" },
    DRUID = { "Druida", "Druidesa" },
    DEATHKNIGHT = { "Cavaleiro da Morte", "Cavaleira da Morte" },
    MONK = { "Monge", "Monja" },
    DEMONHUNTER = { "Caçador de Demônios", "Caçadora de Demônios" },
    EVOKER = { "Conjurante", "Conjurante" },
}

local SEX_FEMALE = 3 -- UnitSex: 1 desconhecido, 2 masculino, 3 feminino

----------------------------------------------------------------------
-- Pecas da frase
----------------------------------------------------------------------

-- Texto legivel, sem espacos nas pontas e sem "|" (o chat recusa codigos
-- soltos); nil se for secreto, vazio ou nao for texto.
local function Text(v)
    v = Plain(v)
    if type(v) ~= "string" then return nil end
    v = v:gsub("[|\r\n]", ""):gsub("^%s+", ""):gsub("%s+$", "")
    if v == "" then return nil end
    return v
end

local function LevelOf(v)
    v = Plain(v)
    if type(v) == "number" and v >= 1 and v < 1000 then return math.floor(v) end
    return nil
end

local function SexOf(v)
    v = Plain(v)
    if type(v) == "number" then return v end
    return nil
end

-- Nome da classe em portugues; senao o nome que o jogo deu; senao nil.
local function ClassText(classFile, sex, localized)
    local names = type(classFile) == "string" and CLASS_PT[classFile]
    if names then return sex == SEX_FEMALE and names[2] or names[1] end
    return Text(localized)
end

-- "Nome (Classe, nível N)", "Nome (Classe)", "Nome (nível N)", "Nome"; nil sem nome.
local function Who(name, class, level)
    if not name then return nil end
    local parts = {}
    if class then parts[#parts + 1] = class end
    if level then parts[#parts + 1] = "nível " .. level end
    if #parts == 0 then return name end
    return name .. " (" .. table.concat(parts, ", ") .. ")"
end

-- "no mapa Arathi Highlands (45.2, 60.1)", "no mapa Arathi Highlands"; nil sem mapa.
local function Place(p)
    if type(p) ~= "table" then return nil end
    local map = Text(p.map)
    if not map then return nil end
    local x, y = Plain(p.x), Plain(p.y)
    if type(x) == "number" and type(y) == "number" then
        return format("no mapa %s (%.1f, %.1f)", map, x, y)
    end
    return "no mapa " .. map
end

-- O nome do mapa de um lugar (ns.WhereNow); nil sem mapa.
local function MapOf(p)
    return type(p) == "table" and Text(p.map) or nil
end

-- Corta no limite do chat (ou em max bytes) sem partir um caractere UTF-8 no meio.
local function Fit(s, max)
    max = max or MAX_BYTES
    if #s <= max then return s end
    local cut = max
    while cut > 1 do
        local b = s:byte(cut + 1)
        if not b or b < 0x80 or b >= 0xC0 then break end -- o proximo byte comeca um caractere
        cut = cut - 1
    end
    return s:sub(1, cut)
end

----------------------------------------------------------------------
-- O jogador e o lugar, agora
----------------------------------------------------------------------

-- O jogador: primeiro nome, classe (em portugues), nivel e sexo.
function ns.MeNow()
    local first = Text((Safe(UnitName, "player")))
    local localized, classFile = Safe(UnitClass, "player")
    local sex = SexOf(Safe(UnitSex, "player"))
    return {
        name = first,
        class = ClassText(classFile, sex, localized),
        level = LevelOf(Safe(UnitLevel, "player")),
        sex = sex,
    }
end

-- O mapa e as coordenadas do jogador (de 0 a 100). Dentro de instancias o
-- mapa pode nao vir: fica o nome da zona, sem coordenadas.
function ns.WhereNow()
    local p = {}
    local M = C_Map
    local mapID = type(M) == "table" and Safe(M.GetBestMapForUnit, "player") or nil
    if type(mapID) == "number" and mapID > 0 then
        local info = Safe(M.GetMapInfo, mapID)
        p.map = type(info) == "table" and Text(info.name) or nil
        p.mapID = mapID
        local pos = Safe(M.GetPlayerMapPosition, mapID, "player")
        if type(pos) == "table" then
            local x, y = Plain(pos.x), Plain(pos.y)
            if (type(x) ~= "number" or type(y) ~= "number") and type(pos.GetXY) == "function" then
                local ok, a, b = pcall(pos.GetXY, pos)
                if ok then x, y = Plain(a), Plain(b) end
            end
            if type(x) == "number" and type(y) == "number" and x >= 0 and x <= 1 and y >= 0 and y <= 1
                and (x > 0 or y > 0) then
                p.x, p.y = x * 100, y * 100
            end
        end
    end
    if not p.map then
        p.map = Text(Safe(GetRealZoneText)) or Text(Safe(GetZoneText))
        p.x, p.y = nil, nil
    end
    return p
end

----------------------------------------------------------------------
-- As frases
----------------------------------------------------------------------

-- me = { name, class (texto), level, sex }
-- victim/killer = { name, classFile, class (nome do jogo), level, sex }
-- place = { map, x, y } (ns.WhereNow)

-- O oponente com o artigo: "um Fulano", "uma Maga", "um inimigo".
local function Victim(v)
    v = type(v) == "table" and v or {}
    local sex = SexOf(v.sex)
    local target = Text(v.name) or ClassText(v.classFile, sex, v.class)
        or (sex == SEX_FEMALE and "inimiga" or "inimigo")
    return (sex == SEX_FEMALE and "uma " or "um ") .. target
end

-- "A", "A e B", "A, B e C".
local function Series(items)
    if #items < 2 then return items[1] or "" end
    return table.concat(items, ", ", 1, #items - 1) .. " e " .. items[#items]
end

-- A frase de um ou mais abates, ainda sem o corte no limite do chat. O mesmo
-- oponente mais de uma vez aparece uma vez so, com a conta: "um Fulano (2x)".
local function KillsText(me, victims, place)
    me = type(me) == "table" and me or {}
    local order, count = {}, {}
    for _, v in ipairs(type(victims) == "table" and victims or {}) do
        local t = Victim(v)
        if not count[t] then
            order[#order + 1] = t
            count[t] = 0
        end
        count[t] = count[t] + 1
    end
    if #order == 0 then
        order[1] = Victim(nil)
        count[order[1]] = 1
    end
    local items = {}
    for i, t in ipairs(order) do
        items[i] = count[t] > 1 and format("%s (%dx)", t, count[t]) or t
    end
    local subject = Who(Text(me.name), Text(me.class), LevelOf(me.level))
    local s = (subject and (subject .. " matou ") or "Matou ") .. Series(items)
    local where = Place(place)
    if where then s = s .. " " .. where end
    return s .. "."
end

-- "$Jogador matou um {Nome do Oponente} no mapa {mapa e coordenadas}."
function ns.KillMessage(me, victim, place)
    return Fit(KillsText(me, { type(victim) == "table" and victim or {} }, place))
end

-- Varios abates numa linha so:
-- "$Jogador matou um Fulano, um Beltrano (2x) e uma Ciclana no mapa {mapa e coordenadas}."
function ns.KillsMessage(me, victims, place)
    return Fit(KillsText(me, victims, place))
end

-- "Foi derrotado por {nome do inimigo, classe e nível} no mapa {mapa e coordenadas}."
function ns.DeathMessage(me, killer, place)
    me, killer = type(me) == "table" and me or {}, type(killer) == "table" and killer or {}
    local sex = SexOf(killer.sex)
    local class = ClassText(killer.classFile, sex, killer.class)
    local level = LevelOf(killer.level)
    local by = Who(Text(killer.name), class, level)
    if not by then
        -- sem o nome: "um Guerreiro de nível 40", "um jogador"
        by = (sex == SEX_FEMALE and "uma " or "um ")
            .. (class or (sex == SEX_FEMALE and "jogadora" or "jogador"))
            .. (level and (" de nível " .. level) or "")
    end
    local s = (SexOf(me.sex) == SEX_FEMALE and "Foi derrotada por " or "Foi derrotado por ") .. by
    local where = Place(place)
    if where then s = s .. " " .. where end
    return Fit(s .. ".")
end

-- Linha do botao "Testar envio": mostra o formato sem inventar um abate.
function ns.TestMessage(me, place)
    me = type(me) == "table" and me or {}
    local subject = Who(Text(me.name), Text(me.class), LevelOf(me.level))
    local s = "[Psicopata] Teste de aviso" .. (subject and (": " .. subject) or "")
    local where = Place(place)
    if where then s = s .. (subject and " está " or ", ") .. where end
    return Fit(s .. ".")
end

-- Exemplos para o menu, com o jogador e o lugar de agora.
function ns.NoticeExamples()
    local me, place = ns.MeNow(), ns.WhereNow()
    return ns.KillMessage(me, { name = "Fulano" }, place),
        ns.DeathMessage(me, { name = "Beltrano", classFile = "WARRIOR", level = me.level }, place)
end

----------------------------------------------------------------------
-- Canais
----------------------------------------------------------------------

-- O reino recusa linhas de chat mandadas por addons?
function ns.ChatRestricted()
    local f = C_ChatInfo and C_ChatInfo.AreOutgoingAddonChatMessagesRestricted
    if type(f) ~= "function" then return false end
    return Safe(f) == true
end

-- O jogo esta segurando as mensagens de addons agora (encontros, chaves)?
local function Lockdown()
    local f = C_ChatInfo and C_ChatInfo.InChatMessagingLockdown
    if type(f) ~= "function" then return false end
    return Safe(f) == true
end
ns.ChatLockdown = Lockdown

-- Canais em que o jogador esta: { id, name, disabled }.
function ns.JoinedChannels()
    local out = {}
    if type(GetChannelList) ~= "function" then return out end
    local ok, list = pcall(function() return { GetChannelList() } end)
    if not ok or type(list) ~= "table" then return out end
    -- cliente moderno: id, nome, desativado; os antigos davam so id, nome
    local step = type(list[3]) == "number" and 2 or 3
    local i = 1
    while list[i] ~= nil and i < 300 do
        local id, name = Plain(list[i]), Text(list[i + 1])
        local disabled = step == 3 and Plain(list[i + 2]) == true
        if type(id) == "number" and id > 0 and name then
            out[#out + 1] = { id = id, name = name, disabled = disabled }
        end
        i = i + step
    end
    return out
end

-- Canal proprio pelo nome (sem diferenca de maiusculas; "/clad" e "clad" dao
-- no mesmo). Devolve o numero, o nome como o jogo o escreve e se o jogo tirou
-- a voz da conta nele; nil se o jogador nao esta no canal.
function ns.FindChannel(wanted)
    wanted = Text(wanted)
    if not wanted then return nil end
    wanted = wanted:gsub("^/+", "")
    if wanted == "" then return nil end
    local lower = wanted:lower()
    local number = tonumber(wanted)
    for _, c in ipairs(ns.JoinedChannels()) do
        if c.name:lower() == lower or (number and c.id == number) then
            return c.id, c.name, c.disabled
        end
    end
    if type(GetChannelName) == "function" then
        local id, name = Safe(GetChannelName, number or wanted)
        if type(id) == "number" and id > 0 then return id, Text(name) or wanted, false end
    end
    return nil
end

----------------------------------------------------------------------
-- Fila e caixa de chat
----------------------------------------------------------------------

local queue = {}   -- linhas esperando: { body, kind, name, id, at, what, direct, kills }
local current      -- a linha que esta na caixa: { line, box, openedAt, seen, goneAt, echoAt }
local unconfirmed = {} -- linhas mandadas direto que ainda nao voltaram no chat: { line, at }
local DIRECT_ECHO_WAIT = 5 -- s: sem o eco ate la, o envio direto nao vale mais nesta sessao
local ticker
local directBlocked = false -- o jogo bloqueou um envio direto nesta sessao
local sending, blocked = false, false
local warned = {}  -- avisos locais ja dados nesta sessao
local hints = 0
local stats = { queued = 0, merged = 0, direct = 0, box = 0, sent = 0, dropped = 0, expired = 0 }
ns.NoticeStats = stats
-- Avisos escondidos, de addon para addon: as funcoes ficam na secao propria,
-- mais abaixo (a tabela existe desde ja para a fila poder chamar por elas).
local Hidden = {}

local function Warn(key, msg)
    if warned[key] then return end
    warned[key] = true
    ns.Print(msg)
end

local function LabelOf(line)
    if line.kind == "GUILD" then return "guilda" end
    if line.id then return format("canal %s (/%d)", line.name or "?", line.id) end
    return "canal " .. tostring(line.name)
end

local function Drop(line, why, show)
    stats.dropped = stats.dropped + 1
    ns.Count("aviso: não saiu - " .. why)
    ns.Trace("AVISO", "não saiu (%s): %s - %s", LabelOf(line), why, line.body)
    if show ~= false then Warn("drop:" .. why, "aviso no chat não saiu: " .. why .. ".") end
end

-- A caixa de chat em que a linha vai entrar (a mesma que OpenChat usa).
local function ChooseBox()
    local chooser = (ChatFrameUtil and ChatFrameUtil.ChooseBoxForSend) or ChatEdit_ChooseBoxForSend
    if type(chooser) == "function" then
        local ok, box = pcall(chooser, DEFAULT_CHAT_FRAME)
        if ok and type(box) == "table" then return box end
    end
    local box = DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.editBox or _G.ChatFrame1EditBox
    return type(box) == "table" and box or nil
end

local function BoxText(box)
    if type(box) ~= "table" or type(box.GetText) ~= "function" then return nil end
    local ok, s = pcall(box.GetText, box)
    s = ok and Plain(s) or nil
    return type(s) == "string" and s or nil
end

-- A caixa de chat aberta agora, se houver.
local function ActiveBox()
    local active = (ChatFrameUtil and ChatFrameUtil.GetActiveWindow) or ChatEdit_GetActiveWindow
    if type(active) ~= "function" then return nil end
    local ok, box = pcall(active)
    return ok and type(box) == "table" and box or nil
end

-- O texto da caixa que tem a linha c (a prevista ou, se a linha caiu em
-- outra janela de chat, a que esta aberta).
local function LineText(c)
    local text = BoxText(c.box)
    if text and text:find(c.line.body, 1, true) then return text end
    local active = ActiveBox()
    if active and active ~= c.box then
        local other = BoxText(active)
        if other and other:find(c.line.body, 1, true) then
            c.box = active
            return other
        end
    end
    return text
end

-- Da para abrir a caixa agora sem atrapalhar o jogador?
local function Ready()
    if Safe(InCombatLockdown) == true or Safe(UnitAffectingCombat, "player") == true then return false, "em combate" end
    if Lockdown() then return false, "chat de addons bloqueado pelo jogo" end
    local speed = Safe(GetUnitSpeed, "player")
    if type(speed) == "number" and speed > 0 and Safe(UnitOnTaxi, "player") ~= true then return false, "andando" end
    if type(GetCurrentKeyBoardFocus) == "function" then
        local ok, focus = pcall(GetCurrentKeyBoardFocus)
        if ok and focus then return false, "caixa de texto em uso" end
    end
    return true
end

local function StopTicker()
    if ticker then
        ticker:Cancel()
        ticker = nil
    end
end

local Tick -- definido mais abaixo

local function StartTicker()
    if ticker or not (C_Timer and C_Timer.NewTicker) then return end
    ticker = C_Timer.NewTicker(TICK, function() ns.Protected("avisos no chat", Tick) end)
end

local function Finish(c, reason)
    current = nil
    ns.Count("aviso: " .. reason)
    ns.Trace("AVISO", "%s (%s): %s", reason, LabelOf(c.line), c.line.body)
    if reason == "enviado" or reason == "enviado (sem eco)" then stats.sent = stats.sent + 1 end
    if queue[1] then queue[1].notBefore = GetTime() + GAP end
end

-- Envio direto, sem a caixa de chat. So onde o reino deixa; o canal proprio
-- so de dentro de um clique (NoticeTest).
local function SendDirect(line)
    local send = (C_ChatInfo and C_ChatInfo.SendChatMessage) or rawget(_G, "SendChatMessage")
    if type(send) ~= "function" then return false, "o jogo não tem SendChatMessage" end
    sending, blocked = true, false
    local ok, err = pcall(send, line.body, line.kind, nil, line.id and tostring(line.id) or nil)
    sending = false
    if blocked then
        directBlocked = true
        return false, "o jogo bloqueou o envio"
    end
    if not ok then return false, tostring(err) end
    return true
end

-- Chamado por Log.lua quando o jogo bloqueia uma acao do addon.
function ns.OnActionBlocked()
    if sending then blocked = true end
end

-- Pode mandar sem a caixa de chat agora? (fora de um clique, so a guilda)
local function DirectAllowed()
    return not directBlocked and not ns.ChatRestricted() and not Lockdown()
end

local function CanSendDirect(line)
    return line.direct == true and line.kind == "GUILD" and DirectAllowed()
end

-- Resolve o destino na hora: guilda ainda existe? numero do canal agora?
local function Resolve(line)
    if line.kind == "GUILD" then
        if Safe(IsInGuild) ~= true then return false, "você não está numa guilda" end
        return true
    end
    local id, name, disabled = ns.FindChannel(line.name)
    if not id then return false, format("você não está no canal '%s'", tostring(line.name)) end
    if disabled then return false, format("o jogo não deixa você falar no canal '%s'", name) end
    line.id, line.name = id, name
    return true
end

-- A linha vai para a caixa de chat; o Enter do jogador a envia.
local function OpenLine(line, now)
    local open = (ChatFrameUtil and ChatFrameUtil.OpenChat) or ChatFrame_OpenChat
    if type(open) ~= "function" then
        Drop(line, "o jogo não tem caixa de chat para o addon usar")
        ns.Print("copie e envie você mesmo: " .. line.body)
        return
    end
    local prefix = line.kind == "GUILD" and ((type(SLASH_GUILD1) == "string" and SLASH_GUILD1) or "/g")
        or ("/" .. line.id)
    local box = ChooseBox()
    current = { line = line, box = box, openedAt = now }
    local ok, err = pcall(open, prefix .. " " .. line.body, DEFAULT_CHAT_FRAME)
    if not ok then
        current = nil
        Drop(line, "a caixa de chat não abriu (" .. tostring(err) .. ")")
        return
    end
    stats.box = stats.box + 1
    ns.Count("aviso: na caixa de chat")
    ns.Trace("AVISO", "na caixa de chat (%s), esperou %.1f s: %s", LabelOf(line), now - line.at, line.body)
    -- abates juntados: quem recebeu todos escondidos fica sabendo a frase, para esconder a repetida
    Hidden.Preview(line)
    if hints < 2 then
        hints = hints + 1
        ns.Print(format("aviso pronto na caixa de chat (%s): |cff40c040Enter|r envia, |cffe05050Esc|r descarta.",
            LabelOf(line)))
    end
end

-- Acompanha a linha que esta na caixa: saiu (eco), foi descartada (Esc) ou some.
local function Follow(c, now)
    if c.echoAt then
        Finish(c, "enviado")
        return
    end
    local text = LineText(c)
    if text == nil then
        if now - c.openedAt > BOX_TTL then Finish(c, "caixa ilegível, desisti de acompanhar") end
        return
    end
    if text:find(c.line.body, 1, true) then
        c.seen, c.goneAt = true, nil
        return
    end
    if not c.seen then
        if now - c.openedAt >= BOX_WAIT then
            -- a caixa nunca mostrou a linha (outro addon mexeu nela?)
            Finish(c, "não apareceu na caixa")
            ns.Print("o aviso não apareceu na caixa de chat; copie e envie você mesmo: " .. c.line.body)
        end
        return
    end
    -- saiu da caixa: espera o eco; sem eco, foi o Esc
    c.goneAt = c.goneAt or now
    if now - c.goneAt >= ECHO_WAIT then Finish(c, "descartado (Esc)") end
end

-- Linha mandada direto que nao voltou no chat: o jogo a recusou sem dizer.
-- Os proximos avisos vao pela caixa de chat, e esta volta para a fila.
local function CheckUnconfirmed(now)
    for i = #unconfirmed, 1, -1 do
        local u = unconfirmed[i]
        if now - u.at >= DIRECT_ECHO_WAIT then
            table.remove(unconfirmed, i)
            directBlocked = true
            u.line.direct = false
            u.line.notBefore = nil
            table.insert(queue, 1, u.line)
            ns.Count("aviso: envio direto sem eco")
            ns.Trace("AVISO", "envio direto sem eco em %d s (%s): vai pela caixa de chat", DIRECT_ECHO_WAIT,
                LabelOf(u.line))
            Warn("direct:noecho", "o aviso mandado direto não apareceu no chat; os próximos vão pela caixa de chat (Enter envia).")
        end
    end
end

function Tick()
    local now = GetTime()
    CheckUnconfirmed(now)
    if current then
        Follow(current, now)
        return
    end
    while queue[1] and now - queue[1].at > QUEUE_TTL do
        local old = table.remove(queue, 1)
        stats.expired = stats.expired + 1
        ns.Count("aviso: expirou na fila")
        ns.Trace("AVISO", "expirou na fila (%s, esperando: %s): %s", LabelOf(old), tostring(old.waitWhy), old.body)
        ns.Print(format("aviso não enviado (esperou %d min você sair de combate e parar): %s",
            math.floor(QUEUE_TTL / 60), old.body))
    end
    local line = queue[1]
    if not line then
        if #unconfirmed == 0 then StopTicker() end
        return
    end
    if line.notBefore and now < line.notBefore then return end
    local ok, why = Resolve(line)
    if not ok then
        table.remove(queue, 1)
        Drop(line, why)
        return
    end
    if CanSendDirect(line) then
        table.remove(queue, 1)
        local sent, err = SendDirect(line)
        if sent then
            stats.direct, stats.sent = stats.direct + 1, stats.sent + 1
            unconfirmed[#unconfirmed + 1] = { line = line, at = now }
            ns.Count("aviso: enviado direto")
            ns.Trace("AVISO", "enviado direto (%s): %s", LabelOf(line), line.body)
            if queue[1] then queue[1].notBefore = now + GAP end
        else
            -- vai pela caixa de chat
            ns.Count("aviso: envio direto falhou")
            ns.Trace("AVISO", "envio direto falhou (%s): %s", LabelOf(line), tostring(err))
            line.direct = false
            table.insert(queue, 1, line)
        end
        return
    end
    local ready, waitWhy = Ready()
    if not ready then
        if line.waitWhy ~= waitWhy then
            line.waitWhy = waitWhy
            ns.TraceLimit("espera:" .. tostring(waitWhy), 5, "AVISO", "esperando para abrir a caixa: %s", tostring(waitWhy))
        end
        return
    end
    table.remove(queue, 1)
    OpenLine(line, now)
end

-- Destinos escolhidos no menu. Devolve a lista e os problemas encontrados.
local function Destinations()
    local o = ns.db.options
    local list, problems = {}, {}
    if o.noticeGuild then
        if Safe(IsInGuild) == true then
            list[#list + 1] = { kind = "GUILD" }
        else
            problems[#problems + 1] = "você não está numa guilda"
        end
    end
    if o.noticeChannel then
        local name = Text(o.channelName)
        if not name then
            problems[#problems + 1] = "falta o nome do canal próprio (/psicopata opcoes)"
        else
            local id, real, disabled = ns.FindChannel(name)
            if not id then
                problems[#problems + 1] = format("você não está no canal '%s'", name)
            elseif disabled then
                problems[#problems + 1] = format("o jogo não deixa você falar no canal '%s'", real)
            else
                list[#list + 1] = { kind = "CHANNEL", name = real, id = id }
            end
        end
    end
    return list, problems
end
ns.NoticeDestinations = Destinations

-- Conjuntos de chaves ({ [chave] = true }): copia e intersecao.
local function CopySet(set)
    if type(set) ~= "table" then return nil end
    local out = {}
    for k in pairs(set) do out[k] = true end
    return out
end

local function Intersect(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return nil end
    local out = {}
    for k in pairs(a) do
        if b[k] then out[k] = true end
    end
    return out
end

-- Uma linha nova para o destino d. kill = { me, victim, place } nas linhas de
-- abate (os dados ficam guardados para outros abates entrarem nela).
-- hiddenTo: quem recebeu a mesma frase escondida (Hidden.Notice); hiddenBody
-- guarda essa frase, para saber depois se a linha mudou (abates juntados).
local function NewLine(body, d, what, kill, now, hiddenTo)
    return {
        body = body, kind = d.kind, name = d.name, id = d.id, at = now, what = what,
        direct = d.kind == "GUILD",
        kills = kill and { me = kill.me, place = kill.place, victims = { kill.victim } } or nil,
        hiddenTo = CopySet(hiddenTo), hiddenBody = body,
    }
end

local function SameDestination(line, d)
    if line.kind ~= d.kind then return false end
    if d.kind == "GUILD" then return true end
    return type(line.name) == "string" and type(d.name) == "string" and line.name:lower() == d.name:lower()
end

-- A linha de list em que um abate novo para o destino d pode entrar: a ultima
-- linha desse destino, se ela for de abate. Uma derrota (ou um teste) depois
-- do abate fecha a linha dele.
local function MergeTarget(list, d)
    for i = #list, 1, -1 do
        local line = list[i]
        if SameDestination(line, d) then
            return line.kills and line or nil
        end
    end
    return nil
end

-- Poe mais um abate na linha. A frase passa a usar o jogador e o lugar do
-- abate novo, e a hora da linha anda (a validade conta do ultimo abate). Dos
-- que receberam os avisos escondidos, ficam so os que receberam todos.
-- Devolve true, ou false e o motivo.
local function MergeInto(line, kill, now, hiddenTo)
    local k = line.kills
    if not k then return false, "a linha não é de abate" end
    if MapOf(k.place) ~= MapOf(kill.place) then return false, "outro mapa" end
    local victims = {}
    for i, v in ipairs(k.victims) do victims[i] = v end
    victims[#victims + 1] = kill.victim
    local s = KillsText(kill.me, victims, kill.place)
    if #s > MAX_BYTES then return false, "a frase passaria do limite do chat" end
    line.body, line.at = s, now
    line.kills = { me = kill.me, place = kill.place, victims = victims }
    line.hiddenTo = Intersect(line.hiddenTo, hiddenTo)
    return true
end

-- Poe a frase na fila de cada destino escolhido. A guilda pode sair direto
-- (onde o reino deixa); o canal proprio vai sempre pela caixa de chat. Um
-- abate (kill) entra, quando da, na linha de abate que ja espera. hiddenTo:
-- quem recebeu a frase escondida (nil com os avisos escondidos desligados).
local function Enqueue(body, what, kill, hiddenTo)
    local list, problems = Destinations()
    for _, p in ipairs(problems) do Warn("dest:" .. p, "aviso no chat: " .. p .. ".") end
    if #list == 0 then
        if #problems == 0 and not hiddenTo then
            Warn("dest:none", "avisos no chat ligados, mas nenhum canal escolhido (/psicopata opcoes).")
        end
        ns.Count("aviso: sem destino")
        ns.Trace("AVISO", "%s sem linha visível: %s", what, body)
        return 0
    end
    local now = GetTime()
    for _, d in ipairs(list) do
        local target = kill and MergeTarget(queue, d)
        local merged, why = false, nil
        if target then merged, why = MergeInto(target, kill, now, hiddenTo) end
        if merged then
            stats.merged = stats.merged + 1
            ns.Count("aviso: abate juntado à linha que espera")
            ns.Trace("AVISO", "abate juntado à linha que espera (%s, %d abates): %s", LabelOf(target),
                #target.kills.victims, target.body)
        else
            if target then ns.Trace("AVISO", "abate não juntado (%s): %s", LabelOf(target), tostring(why)) end
            local line = NewLine(body, d, what, kill, now, hiddenTo)
            if #queue < MAX_QUEUE then
                queue[#queue + 1] = line
                stats.queued = stats.queued + 1
                ns.Count("aviso: " .. what)
                ns.Trace("AVISO", "%s na fila (%s): %s", what, LabelOf(line), body)
            else
                Drop(line, "fila cheia")
            end
        end
    end
    StartTicker()
    return #list
end

-- Abate registrado (Core.lua). victim = { name, classFile, class, level, sex }
function ns.NoticeKill(victim)
    local o = ns.db and ns.db.options
    if not (o and o.killNotice) then return end
    local me, place = ns.MeNow(), ns.WhereNow()
    victim = type(victim) == "table" and victim or {}
    local body = ns.KillMessage(me, victim, place)
    local hiddenTo = Hidden.Notice("K", body) -- escondido: sai agora, sem Enter
    Enqueue(body, "abate", { me = me, victim = victim, place = place }, hiddenTo)
    Tick()
end

-- Derrota registrada (Core.lua). place: onde o jogador estava ao morrer.
function ns.NoticeDeath(killer, place)
    local o = ns.db and ns.db.options
    if not (o and o.deathNotice) then return end
    local body = ns.DeathMessage(ns.MeNow(), killer, place or ns.WhereNow())
    local hiddenTo = Hidden.Notice("D", body)
    Enqueue(body, "derrota", nil, hiddenTo)
    Tick()
end

-- Botao "Testar envio". Roda dentro do clique (um evento de hardware): onde o
-- reino deixa, a linha sai direto agora, ate no canal proprio; o resto vai
-- para a frente da fila, pela caixa de chat.
function ns.NoticeTest()
    if not ns.db then return 0 end
    local body = ns.TestMessage(ns.MeNow(), ns.WhereNow())
    -- escondido, para quem do canal tem o Psicopata: sai agora
    local hiddenTo, hiddenCount = Hidden.Notice("T", body, true)
    if hiddenTo then
        if hiddenCount > 0 then
            ns.Print(format("teste escondido enviado a %d %s com o Psicopata: %s.", hiddenCount,
                hiddenCount == 1 and "jogador" or "jogadores", table.concat(Hidden.PeerNames(hiddenTo), ", ")))
        else
            ns.Print("teste escondido: ainda não achei ninguém do canal com o Psicopata (/psicopata quem procura de novo).")
        end
    end
    local list, problems = Destinations()
    for _, p in ipairs(problems) do ns.Print("teste de aviso: " .. p .. ".") end
    if #list == 0 then
        if #problems == 0 and not hiddenTo then
            ns.Print("teste de aviso: nenhum canal escolhido (marque a guilda, o canal próprio ou os avisos escondidos).")
        end
        return hiddenCount or 0
    end
    ns.Trace("AVISO", "teste pedido (%d destinos): %s", #list, body)
    local direct, boxed = DirectAllowed(), {}
    local now = GetTime()
    for _, d in ipairs(list) do
        local line = { body = body, kind = d.kind, name = d.name, id = d.id, at = now, what = "teste", direct = false,
            hiddenTo = CopySet(hiddenTo), hiddenBody = body }
        local sent = false
        if direct then
            local ok, err = SendDirect(line)
            if ok then
                sent = true
                stats.direct, stats.sent = stats.direct + 1, stats.sent + 1
                unconfirmed[#unconfirmed + 1] = { line = line, at = now }
                ns.Count("aviso: enviado direto")
                ns.Trace("AVISO", "teste enviado direto (%s)", LabelOf(line))
                ns.Print("teste de aviso enviado: " .. LabelOf(line) .. ".")
            else
                ns.Count("aviso: envio direto falhou")
                ns.Trace("AVISO", "teste: envio direto falhou (%s): %s", LabelOf(line), tostring(err))
                direct = DirectAllowed()
            end
        end
        if not sent then boxed[#boxed + 1] = line end
    end
    for i = #boxed, 1, -1 do table.insert(queue, 1, boxed[i]) end
    if #boxed > 0 then
        stats.queued = stats.queued + #boxed
        ns.Print("teste de aviso: a linha vai aparecer na caixa de chat; |cff40c040Enter|r envia, |cffe05050Esc|r descarta.")
    end
    if #boxed > 0 or #unconfirmed > 0 then StartTicker() end
    return #list
end

-- Para o menu e para /psicopata status.
function ns.NoticeStatus()
    local o = ns.db and ns.db.options or {}
    local s = {
        restricted = ns.ChatRestricted(), lockdown = Lockdown(), directBlocked = directBlocked,
        inGuild = Safe(IsInGuild) == true, pending = #queue + (current and 1 or 0),
        hasSend = type((C_ChatInfo and C_ChatInfo.SendChatMessage) or rawget(_G, "SendChatMessage")) == "function",
        hasBox = type((ChatFrameUtil and ChatFrameUtil.OpenChat) or ChatFrame_OpenChat) == "function",
    }
    s.channelId, s.channelName, s.channelDisabled = ns.FindChannel(o.channelName)
    return s
end

-- Ensaio para o autoteste: o que sairia agora, sem por nada na fila.
function ns.NoticeDryRun()
    local list, problems = Destinations()
    local kill, death = ns.NoticeExamples()
    local out = {}
    for _, d in ipairs(list) do
        local direct = d.kind == "GUILD" and DirectAllowed()
        out[#out + 1] = format("%s -> %s", LabelOf(d), direct and "direto" or "caixa de chat")
    end
    return out, problems, kill, death
end

----------------------------------------------------------------------
-- Avisos escondidos: de addon para addon
----------------------------------------------------------------------
-- Os reinos ao vivo recusam linhas de chat mandadas por addons, mas deixam
-- passar mensagens de addon (C_ChatInfo.SendAddonMessage), que nao aparecem
-- no chat: o log do LayerSwap no computador do jogador mostrou sussurros
-- escondidos indo e voltando (29 e 30 nov 2026). Num canal proprio o jogo
-- recusa esse tipo de mensagem (medido pelo LayerSwap), entao o aviso vai por
-- sussurro escondido a cada membro do canal que tem o Psicopata, e o Psicopata
-- dele mostra a frase no chat. Sai na hora, sem Enter, ate em combate.
--
-- Quem tem o Psicopata. Ao entrar no jogo e a cada PEER_SCAN_EVERY, o addon le
-- os membros do canal - o mesmo pedido que a janela Social > Canais faz ao
-- clicar num canal (SetSelectedDisplayChannel e C_ChatInfo.GetChannelRosterInfo;
-- a escolha que estava na janela volta depois) - e manda um "ola" escondido a
-- cada membro, uma vez por sessao. Quem tem o Psicopata responde, e os dois
-- passam a se conhecer. Tambem cumprimenta quem fala no canal ou entra nele e,
-- se o jogo nao mandar a lista, os conhecidos de outras sessoes (guardados no
-- personagem, em peerBook). Sai da lista quem sai do canal e quem o jogo diz
-- que nao esta jogando ("No player named ... is currently playing": essa linha
-- fica escondida quando vem por causa de um sussurro escondido nosso).
--
-- As mensagens (prefixo PEER_PREFIX; campos separados por tab):
--   H <protocolo> <versao> <1/0>  ola: tenho o Psicopata (1: quero ver os avisos)
--   R <protocolo> <versao> <1/0>  resposta ao ola (e aviso de que a opcao mudou)
--   K <frase>  aviso de abate      D <frase>  aviso de derrota
--   T <frase>  teste (botao Testar envio)
--   V <frase>  a linha visivel com abates juntados que vai sair no canal
-- Quem recebe K, D ou T mostra "[Psicopata] Nome Sobrenome: frase" no chat e,
-- se a mesma frase chegar depois como linha visivel (a caixa de chat + o Enter
-- de quem mandou), esconde essa linha; V so avisa a frase juntada.

local PEER_PREFIX = "Psicopata"
local PEER_PROTO = 1
local PEER_TOKENS = 8         -- mensagens escondidas de uma vez; o jogo segura o resto (resposta 3)
local PEER_REFILL = 1         -- s para cada mensagem a mais poder sair
local PEER_TTL = 60           -- s: mensagem escondida que nao saiu ate la e descartada
local PEER_MAX_OUT = 300      -- mensagens esperando na fila de saida
local PEER_SCAN_FIRST = 12    -- s depois de entrar no jogo (os canais ainda estao entrando)
local PEER_SCAN_EVERY = 300   -- s entre as leituras da lista do canal
local PEER_ROSTER_WAIT = 6    -- s: espera a lista pedida ao jogo
local PEER_ROSTER_MAX = 100   -- membros lidos de uma vez
local PEER_REPLY_GAP = 30     -- s: no maximo uma resposta ao ola de cada jogador nesse tempo
local PEER_RECV_MAX = 30      -- mensagens por jogador por minuto; o resto e ignorado
local PEER_EXPECT_TTL = 900   -- s: frase recebida escondida que, vindo como linha visivel, fica escondida
local PEER_GONE_WAIT = 8      -- s: "No player named ..." que vem depois de um sussurro escondido nosso
local PEER_BOOK_MAX = 60      -- conhecidos guardados no personagem
local PEER_BOOK_DAYS = 60     -- dias sem noticia ate sair dos conhecidos

Hidden.peers = {}      -- [chave] = { name, version, wants, at, since }: quem tem o Psicopata
Hidden.greeted = {}    -- [chave] = GetTime do ola desta sessao
Hidden.replied = {}    -- [chave] = GetTime da ultima resposta
Hidden.urgent = {}     -- fila de saida: avisos e respostas...
Hidden.normal = {}     -- ...antes dos olas. Itens: { to, key, kind, text, at }
Hidden.tokens, Hidden.lastPump = PEER_TOKENS, 0
Hidden.sentTo = {}     -- [chave] = GetTime do ultimo sussurro escondido que o jogo aceitou
Hidden.goneAt = {}     -- [chave] = GetTime do "No player named" ja contado
Hidden.recv = {}       -- [chave] = { at, n }: limite de mensagens recebidas
Hidden.expect = {}     -- [chave] = { [frase] = GetTime }: linhas visiveis para esconder
Hidden.hideLine, Hidden.hideCount = {}, 0 -- [lineID] = true: ja escondida (vale para as outras janelas de chat)
Hidden.THROTTLED = { [3] = true, [8] = true } -- respostas do jogo: AddonMessageThrottle, ChannelThrottle
Hidden.stats = { sent = 0, refused = 0, throttled = 0, expired = 0, received = 0, shown = 0, hidden = 0,
    greeted = 0, gone = 0 }

function Hidden.Opt()
    return ns.db and ns.db.options or {}
end

-- Alguma das duas opcoes ligada (mandar ou mostrar): so entao o addon procura e responde.
function Hidden.Active()
    local o = Hidden.Opt()
    return (o.noticeHidden or o.peerNotices) and true or false
end

-- "Fulano Silva" e " fulano silva-Reino" dao a mesma chave: sem o reino e sem maiusculas.
function Hidden.Key(name)
    name = Text(name)
    if not name then return nil end
    name = name:gsub("%-[^%s%-]+$", "")
    if name == "" then return nil end
    return name:lower()
end

-- O nome inteiro do jogador ("Nome Sobrenome") e a chave dele.
function Hidden.MyName()
    return Text(ns.FullName and ns.FullName("player"))
end

function Hidden.MyKey()
    if not Hidden.myKey then Hidden.myKey = Hidden.Key(Hidden.MyName()) end
    return Hidden.myKey
end

function Hidden.SameChannel(a, b)
    a, b = Text(a), Text(b)
    return a ~= nil and b ~= nil and a:lower() == b:lower()
end

-- O canal proprio do menu, se o jogador esta nele: numero e nome. Lido de
-- novo a cada 5 s no maximo (as linhas de todos os canais passam por aqui).
function Hidden.Channel()
    local now, want = GetTime(), Hidden.Opt().channelName
    local c = Hidden.channelCache
    if c and c.want == want and now - c.at < 5 then return c.id, c.name end
    local id, name = ns.FindChannel(want)
    Hidden.channelCache = { at = now, want = want, id = id, name = name }
    return id, name
end

-- A mensagem: o tipo e os campos separados por tab, no maximo 255 bytes.
function Hidden.Build(kind, ...)
    local parts = { kind }
    for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
    return Fit(table.concat(parts, "\t"), 255)
end

-- O tipo (uma letra maiuscula) e o resto; nil se nao for uma mensagem nossa.
function Hidden.Parse(text)
    text = Plain(text)
    if type(text) ~= "string" or #text > 255 then return nil end
    return text:match("^(%u)\t?(.*)$")
end

-- Os campos do ola e da resposta: protocolo, versao e se quer ver os avisos.
function Hidden.HelloFields(rest)
    local proto, version, wants = tostring(rest or ""):match("^(%d+)\t([^\t]*)\t?([01]?)")
    return tonumber(proto), Text(version), wants ~= "0"
end

-- O ola (ou a resposta) deste jogador.
function Hidden.Hello(kind)
    return Hidden.Build(kind, PEER_PROTO, ns.CODE_VERSION or "?", Hidden.Opt().peerNotices and 1 or 0)
end

-- "[Psicopata] Nome Sobrenome: frase" (no teste, sem o "[Psicopata]" repetido).
function Hidden.Line(sender, kind, body)
    if kind == "T" then body = body:gsub("^%[Psicopata%]%s*", "") end
    return format("|cffc41e3a[Psicopata]|r |cffffd100%s|r: %s", sender, body)
end

-- A frase veio escondida ha pouco? (list: { [frase] = GetTime })
function Hidden.Expected(list, text, now)
    local at = type(list) == "table" and type(text) == "string" and list[text] or nil
    return type(at) == "number" and now - at <= PEER_EXPECT_TTL
end

-- O nome em "No player named 'X' is currently playing." (no idioma do cliente).
function Hidden.NotFoundName(text)
    local g = Plain(rawget(_G, "ERR_CHAT_PLAYER_NOT_FOUND_S"))
    text = Plain(text)
    if type(text) ~= "string" or type(g) ~= "string" then return nil end
    if Hidden.notFoundFormat ~= g then
        Hidden.notFoundFormat = g
        Hidden.notFoundPattern = "^" .. g:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0"):gsub("%%%%s", "(.+)") .. "$"
    end
    return text:match(Hidden.notFoundPattern)
end

-- Os conhecidos guardados no personagem: { [chave] = { name, seen = time() } }.
function Hidden.Book()
    local db = ns.db
    if not db then return nil end
    if type(db.peerBook) ~= "table" then db.peerBook = {} end
    local book = db.peerBook
    if not Hidden.bookPruned then
        Hidden.bookPruned = true
        local cutoff, keys = time() - PEER_BOOK_DAYS * 86400, {}
        for key, e in pairs(book) do
            if type(key) ~= "string" or type(e) ~= "table" or type(e.name) ~= "string" or type(e.seen) ~= "number"
                or e.seen < cutoff then
                book[key] = nil
            else
                keys[#keys + 1] = key
            end
        end
        if #keys > PEER_BOOK_MAX then
            table.sort(keys, function(a, b) return book[a].seen > book[b].seen end)
            for i = PEER_BOOK_MAX + 1, #keys do book[keys[i]] = nil end
        end
    end
    return book
end

-- Fulano tem o Psicopata (veio um ola, uma resposta ou um aviso dele).
function Hidden.Learn(name, key, version, wants)
    local now = GetTime()
    local p = Hidden.peers[key]
    local new = p == nil
    if new then
        p = { since = now }
        Hidden.peers[key] = p
    end
    p.name, p.at = name, now
    if version then p.version = version end
    if wants ~= nil then p.wants = wants end
    local book = Hidden.Book()
    if book then book[key] = { name = name, seen = time() } end
    if new then
        ns.Count("escondido: jogador com o Psicopata")
        ns.Trace("ESCONDIDO", "%s tem o Psicopata (versão %s)%s", name, tostring(p.version or "?"),
            p.wants == false and ", sem querer ver os avisos" or "")
        if ns.RefreshOptions then ns.RefreshOptions() end
    end
    return p
end

-- Fulano saiu (do canal ou do jogo): sai da lista e ganha um ola quando voltar.
function Hidden.Forget(key, why)
    Hidden.greeted[key] = nil
    local p = Hidden.peers[key]
    if not p then return end
    Hidden.peers[key] = nil
    ns.Trace("ESCONDIDO", "%s saiu da lista (%s)", tostring(p.name), why)
    if ns.RefreshOptions then ns.RefreshOptions() end
end

-- Os nomes de quem tem o Psicopata (so os de set, se vier), em ordem.
function Hidden.PeerNames(set)
    local list = {}
    for key, p in pairs(Hidden.peers) do
        if not set or set[key] then list[#list + 1] = p.name end
    end
    table.sort(list)
    return list
end

function Hidden.Count(t)
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n
end

-- Poe uma mensagem na fila de saida (urgent: avisos e respostas passam na frente dos olas).
function Hidden.Queue(to, kind, text, urgent)
    to = Text(to)
    if not to then return false end
    if #Hidden.urgent + #Hidden.normal >= PEER_MAX_OUT then
        ns.Count("escondido: fila cheia")
        ns.TraceLimit("escondido:cheia", 3, "ESCONDIDO", "fila de saída cheia: %s para %s descartado", kind, to)
        return false
    end
    local list = urgent and Hidden.urgent or Hidden.normal
    list[#list + 1] = { to = to, key = Hidden.Key(to), kind = kind, text = text, at = GetTime() }
    Hidden.Pump()
    return true
end

-- Tira da fila tudo o que ia para key (o jogador saiu).
function Hidden.DropTo(key)
    for _, list in ipairs({ Hidden.urgent, Hidden.normal }) do
        for i = #list, 1, -1 do
            if list[i].key == key then table.remove(list, i) end
        end
    end
end

-- Uma mensagem para o jogo: "ok", "throttled" (o jogo segurou: vai de novo) ou "refused".
function Hidden.SendNow(item)
    local send = C_ChatInfo and C_ChatInfo.SendAddonMessage
    if type(send) ~= "function" then return "refused" end
    local ok, res = pcall(send, PEER_PREFIX, item.text, "WHISPER", item.to)
    if ok then res = Plain(res) end
    if ok and (res == 0 or res == true or res == nil) then
        if item.key then Hidden.sentTo[item.key] = GetTime() end
        Hidden.stats.sent = Hidden.stats.sent + 1
        ns.Count("escondido: enviado " .. item.kind)
        return "ok"
    end
    if ok and Hidden.THROTTLED[res] then
        Hidden.stats.throttled = Hidden.stats.throttled + 1
        ns.Count("escondido: o jogo segurou (vai de novo)")
        return "throttled"
    end
    Hidden.stats.refused = Hidden.stats.refused + 1
    local why = ok and ("resposta " .. tostring(res)) or "erro"
    Hidden.lastRefusal = why
    ns.Count("escondido: recusado (" .. why .. ")")
    ns.TraceLimit("escondido:recusa:" .. why, 3, "ESCONDIDO", "o jogo recusou %s para %s: %s", item.kind, item.to,
        ok and why or tostring(res))
    return "refused"
end

-- Manda o que der agora: PEER_TOKENS de uma vez e depois uma a cada
-- PEER_REFILL. Em bloqueio de chat de addons (encontros, chaves) espera.
function Hidden.Pump()
    local now = GetTime()
    Hidden.tokens = math.min(PEER_TOKENS, Hidden.tokens + (now - Hidden.lastPump) / PEER_REFILL)
    Hidden.lastPump = now
    if not Lockdown() then
        while Hidden.tokens >= 1 do
            local list = Hidden.urgent[1] and Hidden.urgent or Hidden.normal
            local item = list[1]
            if not item then break end
            if now - item.at > PEER_TTL then
                table.remove(list, 1)
                Hidden.stats.expired = Hidden.stats.expired + 1
                ns.Count("escondido: expirou na fila")
            elseif Hidden.SendNow(item) == "throttled" then
                Hidden.tokens = 0
                break
            else
                table.remove(list, 1)
                Hidden.tokens = Hidden.tokens - 1
            end
        end
    end
    if (Hidden.urgent[1] or Hidden.normal[1]) and not Hidden.waking and C_Timer and C_Timer.After then
        Hidden.waking = true
        C_Timer.After(PEER_REFILL, function()
            Hidden.waking = false
            ns.Protected("avisos escondidos", Hidden.Pump)
        end)
    end
end

-- Um aviso (K, D ou T) para cada jogador com o Psicopata que quer ver: sai
-- agora, sem Enter. Devolve quem vai receber ({ [chave] = true }) e quantos;
-- nil com a opcao desligada ou fora do canal.
function Hidden.Notice(kind, body, quiet)
    local o = Hidden.Opt()
    if not o.noticeHidden or type(body) ~= "string" then return nil, 0 end
    if not Hidden.Channel() then
        ns.TraceLimit("escondido:fora:aviso", 3, "ESCONDIDO", "aviso %s não saiu escondido: você não está no canal '%s'",
            kind, tostring(o.channelName))
        return nil, 0
    end
    local to, n, message = {}, 0, Hidden.Build(kind, body)
    for key, p in pairs(Hidden.peers) do
        if p.wants ~= false and Hidden.Queue(p.name, kind, message, true) then
            to[key] = true
            n = n + 1
        end
    end
    ns.Count("escondido: aviso " .. kind)
    ns.Trace("ESCONDIDO", "aviso %s para %d com o Psicopata: %s", kind, n, body)
    if n > 0 and not quiet and not Hidden.told then
        Hidden.told = true
        ns.Print(format("aviso escondido enviado a %d %s do canal com o Psicopata: sai sozinho, sem Enter.",
            n, n == 1 and "jogador" or "jogadores"))
    end
    return to, n
end

-- A linha visivel que entrou na caixa de chat juntou abates: quem recebeu todos
-- eles escondidos fica sabendo a frase juntada, para esconder a repetida.
function Hidden.Preview(line)
    if type(line) ~= "table" or not line.hiddenTo or line.body == line.hiddenBody then return end
    if line.kind == "CHANNEL" then
        local _, cname = Hidden.Channel()
        if not Hidden.SameChannel(line.name, cname) then return end
    elseif line.kind ~= "GUILD" then
        return
    end
    local message, n = Hidden.Build("V", line.body), 0
    for key in pairs(line.hiddenTo) do
        local p = Hidden.peers[key]
        if p and p.wants ~= false and Hidden.Queue(p.name, "V", message, true) then n = n + 1 end
    end
    if n > 0 then
        ns.Trace("ESCONDIDO", "frase juntada avisada a %d (escondem a linha repetida): %s", n, line.body)
    end
end

-- Ola escondido para quem ainda nao foi cumprimentado nesta sessao.
function Hidden.Greet(name)
    name = Text(name)
    local key = Hidden.Key(name)
    if not key or key == Hidden.MyKey() or Hidden.greeted[key] then return false end
    Hidden.greeted[key] = GetTime()
    Hidden.stats.greeted = Hidden.stats.greeted + 1
    Hidden.Queue(name, "H", Hidden.Hello("H"), false)
    return true
end

-- O lugar do canal na lista do jogo (a da janela Social > Canais) e o numero
-- de membros que ela mostra.
function Hidden.DisplayIndex(cname)
    if type(GetNumDisplayChannels) ~= "function" or type(GetChannelDisplayInfo) ~= "function" then return nil end
    local n = Safe(GetNumDisplayChannels)
    if type(n) ~= "number" then return nil end
    for i = 1, math.min(n, 60) do
        local name, header, _, _, count = Safe(GetChannelDisplayInfo, i)
        if header ~= true and Hidden.SameChannel(name, cname) then
            return i, type(count) == "number" and count or nil
        end
    end
    return nil
end

-- Os membros que o jogo ja mandou; nil se a lista ainda nao chegou.
function Hidden.ReadRoster(index, count)
    local f = C_ChatInfo and C_ChatInfo.GetChannelRosterInfo
    if type(f) ~= "function" or type(count) ~= "number" or count < 1 then return nil end
    local names = {}
    for r = 1, math.min(count, PEER_ROSTER_MAX) do
        local name = Text((Safe(f, index, r)))
        if name then names[#names + 1] = name end
    end
    return #names > 0 and names or nil
end

-- Pede a lista do canal ao jogo, como um clique no canal da janela Social >
-- Canais. Com a janela aberta nao pede (nao mexe no que o jogador esta vendo);
-- a escolha que estava na janela volta depois (RestoreSelection).
function Hidden.RequestRoster(index)
    if type(SetSelectedDisplayChannel) ~= "function" then return false end
    local cf = rawget(_G, "ChannelFrame")
    if type(cf) == "table" and type(cf.IsShown) == "function" and cf:IsShown() then return false end
    local was = Safe(GetSelectedDisplayChannel)
    Hidden.restoreSel = (type(was) == "number" and was > 0 and was ~= index) and was or nil
    return (pcall(SetSelectedDisplayChannel, index))
end

function Hidden.RestoreSelection()
    local was = Hidden.restoreSel
    Hidden.restoreSel = nil
    if was and type(SetSelectedDisplayChannel) == "function" then pcall(SetSelectedDisplayChannel, was) end
end

-- A lista do canal chegou: ola para quem e novo nela.
function Hidden.UseRoster(names, why)
    local new = 0
    for _, name in ipairs(names) do
        if Hidden.Greet(name) then new = new + 1 end
    end
    Hidden.roster = { at = GetTime(), size = #names }
    if new > 0 or not Hidden.rosterTraced then
        Hidden.rosterTraced = true
        ns.Trace("ESCONDIDO", "lista do canal (%s): %d membros, %d olás novos, %d com o Psicopata", tostring(why),
            #names, new, Hidden.Count(Hidden.peers))
    end
end

-- Sem a lista do canal: ola para os conhecidos de outras sessoes.
function Hidden.GreetBook(why)
    local book = Hidden.Book()
    if not book then return end
    local n = 0
    for _, e in pairs(book) do
        if Hidden.Greet(e.name) then n = n + 1 end
    end
    if n > 0 then ns.Trace("ESCONDIDO", "sem a lista do canal (%s): olá para %d conhecidos", tostring(why), n) end
end

-- Procura quem tem o Psicopata: le a lista do canal que o jogo ja tem e pede
-- uma nova (chega em CHANNEL_ROSTER_UPDATE).
function Hidden.Scan(why)
    local now = GetTime()
    for key, at in pairs(Hidden.sentTo) do
        if now - at > PEER_GONE_WAIT then Hidden.sentTo[key] = nil end
    end
    if not (ns.db and Hidden.Active()) then return end
    local id, cname = Hidden.Channel()
    if not id then
        ns.TraceLimit("escondido:fora", 3, "ESCONDIDO", "procura (%s): você não está no canal '%s'", tostring(why),
            tostring(Hidden.Opt().channelName))
        return
    end
    local index, count = Hidden.DisplayIndex(cname)
    local names = index and Hidden.ReadRoster(index, count)
    if names then Hidden.UseRoster(names, why) end
    local w = Hidden.waiting
    if w and now - w.at < PEER_ROSTER_WAIT then return end
    if index and Hidden.RequestRoster(index) then
        Hidden.waiting = { at = now, why = why, had = names ~= nil }
        C_Timer.After(PEER_ROSTER_WAIT, function() ns.Protected("avisos escondidos", Hidden.RosterTimeout) end)
        return
    end
    if not names then
        ns.TraceLimit("escondido:semlista", 3, "ESCONDIDO", "procura (%s): o jogo não deu a lista do canal %s (lugar %s)",
            tostring(why), tostring(cname), tostring(index))
        Hidden.GreetBook(why)
    end
end

-- A lista pedida chegou (ou a do canal mudou).
function Hidden.OnRosterUpdate(index, count)
    if not (ns.db and Hidden.Active()) then return end
    index, count = Plain(index), Plain(count)
    local _, cname = Hidden.Channel()
    if not cname then return end
    local mine, listed = Hidden.DisplayIndex(cname)
    if not mine or index ~= mine then return end
    local names = Hidden.ReadRoster(mine, type(count) == "number" and count or listed)
    if not names then return end
    local w = Hidden.waiting
    Hidden.waiting = nil
    if w then Hidden.RestoreSelection() end
    Hidden.UseRoster(names, w and w.why or "a lista do canal mudou")
end

-- A lista pedida nao chegou a tempo.
function Hidden.RosterTimeout()
    local w = Hidden.waiting
    if not w or GetTime() - w.at < PEER_ROSTER_WAIT - 0.5 then return end
    Hidden.waiting = nil
    Hidden.RestoreSelection()
    if w.had then return end
    local _, cname = Hidden.Channel()
    local index, count
    if cname then index, count = Hidden.DisplayIndex(cname) end
    local names = index and Hidden.ReadRoster(index, count)
    if names then
        Hidden.UseRoster(names, w.why)
    else
        ns.TraceLimit("escondido:semresposta", 3, "ESCONDIDO", "procura (%s): a lista do canal não chegou em %d s",
            tostring(w.why), PEER_ROSTER_WAIT)
        Hidden.GreetBook(w.why)
    end
end

-- Uma mensagem escondida chegou (CHAT_MSG_ADDON).
function Hidden.OnMessage(prefix, text, channel, sender)
    if Plain(prefix) ~= PEER_PREFIX or Plain(channel) ~= "WHISPER" then return end
    sender = Text(sender)
    local key = Hidden.Key(sender)
    if not key or key == Hidden.MyKey() then return end
    local now = GetTime()
    local r = Hidden.recv[key]
    if not r or now - r.at > 60 then
        r = { at = now, n = 0 }
        Hidden.recv[key] = r
    end
    r.n = r.n + 1
    if r.n > PEER_RECV_MAX then
        if r.n == PEER_RECV_MAX + 1 then
            ns.Trace("ESCONDIDO", "mensagens demais de %s: as próximas são ignoradas por um minuto", sender)
        end
        return
    end
    local kind, rest = Hidden.Parse(text)
    if not kind then
        ns.Count("escondido: mensagem que não entendi")
        return
    end
    Hidden.stats.received = Hidden.stats.received + 1
    if not Hidden.Active() then return end
    if kind == "H" or kind == "R" then
        local _, version, wants = Hidden.HelloFields(rest)
        Hidden.Learn(sender, key, version, wants)
        if kind == "H" then
            Hidden.greeted[key] = Hidden.greeted[key] or now -- ele ja se apresentou: nao precisa de ola nosso
            if not Hidden.replied[key] or now - Hidden.replied[key] > PEER_REPLY_GAP then
                Hidden.replied[key] = now
                Hidden.Queue(sender, "R", Hidden.Hello("R"), true)
            end
        end
    elseif kind == "K" or kind == "D" or kind == "T" or kind == "V" then
        local body = Text(rest)
        if not body then return end
        Hidden.Learn(sender, key)
        if not Hidden.Opt().peerNotices then return end
        Hidden.Expect(key, body)
        if kind ~= "V" then Hidden.Show(sender, kind, body) end
    else
        ns.Count("escondido: tipo desconhecido " .. kind)
    end
end

-- Guarda a frase: se ela vier depois como linha visivel desse jogador, fica escondida.
function Hidden.Expect(key, body)
    local list = Hidden.expect[key]
    if not list then
        list = {}
        Hidden.expect[key] = list
    end
    local now = GetTime()
    for text, at in pairs(list) do
        if now - at > PEER_EXPECT_TTL then list[text] = nil end
    end
    list[body] = now
end

-- Mostra no chat um aviso escondido que chegou.
function Hidden.Show(sender, kind, body)
    local line = Hidden.Line(sender, kind, body)
    local frame = DEFAULT_CHAT_FRAME
    if not (type(frame) == "table" and type(frame.AddMessage) == "function"
        and pcall(frame.AddMessage, frame, line, 1, 0.86, 0.86)) then
        print(line)
    end
    Hidden.stats.shown = Hidden.stats.shown + 1
    ns.Count("escondido: mostrado " .. kind)
    ns.Trace("ESCONDIDO", "de %s (%s): %s", sender, kind, body)
end

-- Filtro das janelas de chat (canal e guilda): esconde a linha visivel que
-- repete uma frase que ja veio escondida. Cada janela de chat chama o filtro;
-- o lineID faz a decisao valer para todas.
function Hidden.FilterVisible(_, _, text, sender, _, _, _, _, _, _, _, _, lineID)
    lineID = Plain(lineID)
    if lineID ~= nil and Hidden.hideLine[lineID] then return true end
    if next(Hidden.expect) == nil or not Hidden.Opt().peerNotices then return false end
    text = Plain(text)
    if type(text) ~= "string" then return false end
    local key = Hidden.Key(sender)
    if not (key and Hidden.Expected(Hidden.expect[key], text, GetTime())) then return false end
    if lineID ~= nil then
        if Hidden.hideCount >= 300 then
            wipe(Hidden.hideLine)
            Hidden.hideCount = 0
        end
        Hidden.hideLine[lineID] = true
        Hidden.hideCount = Hidden.hideCount + 1
    end
    Hidden.stats.hidden = Hidden.stats.hidden + 1
    ns.Count("escondido: linha visível repetida escondida")
    ns.Trace("ESCONDIDO", "linha visível de %s escondida (já veio escondida): %s", tostring(Text(sender)), text)
    return true
end

-- Filtro das mensagens do sistema: o "No player named ..." de um sussurro
-- escondido nosso fica escondido, e o jogador sai da lista.
function Hidden.FilterSystem(_, _, text)
    if next(Hidden.sentTo) == nil then return false end
    local key = Hidden.Key(Hidden.NotFoundName(text))
    local at = key and Hidden.sentTo[key]
    local now = GetTime()
    if not (at and now - at <= PEER_GONE_WAIT) then return false end
    if not Hidden.goneAt[key] or now - Hidden.goneAt[key] > PEER_GONE_WAIT then
        Hidden.goneAt[key] = now
        Hidden.stats.gone = Hidden.stats.gone + 1
        ns.Count("escondido: não está jogando")
        Hidden.DropTo(key)
        Hidden.Forget(key, "o jogo disse que não está jogando")
        Hidden.greeted[key] = now -- sem novo ola nesta sessao, a nao ser que ele entre no canal
    end
    return true
end

-- Alguem falou no canal: ola, se ainda nao foi cumprimentado.
function Hidden.OnChannelLine(_, sender, _, _, _, _, _, channelIndex, baseName)
    local id, cname = Hidden.Channel()
    if not id then return end
    if Plain(channelIndex) ~= id and not Hidden.SameChannel(Plain(baseName), cname) then return end
    Hidden.Greet(sender)
end

-- Alguem entrou no canal (ola daqui a pouco) ou saiu (sai da lista).
function Hidden.OnJoinLeave(event, _, sender, _, _, _, _, _, channelIndex, baseName)
    local id, cname = Hidden.Channel()
    if not id then return end
    if Plain(channelIndex) ~= id and not Hidden.SameChannel(Plain(baseName), cname) then return end
    sender = Text(sender)
    local key = Hidden.Key(sender)
    if not key or key == Hidden.MyKey() then return end
    if event == "CHAT_MSG_CHANNEL_LEAVE" then
        Hidden.Forget(key, "saiu do canal")
    else
        Hidden.greeted[key] = nil
        C_Timer.After(3, function() ns.Protected("avisos escondidos", Hidden.Greet, sender) end)
    end
end

-- O proprio jogador entrou no canal: procura quem tem o Psicopata.
function Hidden.OnNotice(kind, _, _, _, _, _, _, _, baseName)
    kind = Plain(kind)
    if kind ~= "YOU_JOINED" and kind ~= "YOU_CHANGED" then return end
    if not (Hidden.Active() and Hidden.SameChannel(Plain(baseName), Hidden.Opt().channelName)) then return end
    Hidden.channelCache = nil
    C_Timer.After(3, function() ns.Protected("avisos escondidos", Hidden.Scan, "você entrou no canal") end)
end

-- Primeira entrada no mundo: a primeira procura e a procura a cada PEER_SCAN_EVERY.
function Hidden.Start()
    if Hidden.started or not (C_Timer and C_Timer.After) then return end
    Hidden.started = true
    C_Timer.After(PEER_SCAN_FIRST, function() ns.Protected("avisos escondidos", Hidden.Scan, "entrada no jogo") end)
    if C_Timer.NewTicker then
        C_Timer.NewTicker(PEER_SCAN_EVERY, function()
            ns.Protected("avisos escondidos", Hidden.Scan, "procura a cada 5 min")
        end)
    end
end

-- Para o menu, /psicopata status, /psicopata quem e o diagnostico.
function ns.HiddenStatus()
    local o = Hidden.Opt()
    local id, cname = Hidden.Channel()
    local index, count
    if cname then index, count = Hidden.DisplayIndex(cname) end
    return {
        send = o.noticeHidden and true or false, show = o.peerNotices and true or false,
        channelId = id, channelName = cname or o.channelName, displayIndex = index, displayCount = count,
        peers = Hidden.PeerNames(), greeted = Hidden.Count(Hidden.greeted),
        roster = Hidden.roster and Hidden.roster.size or nil,
        queue = #Hidden.urgent + #Hidden.normal, prefix = Hidden.prefixResult, filters = Hidden.filters,
        stats = Hidden.stats, refusal = Hidden.lastRefusal,
    }
end

-- O menu mudou algo dos avisos escondidos ("show": mostrar os dos outros;
-- "channel": o canal). Procura de novo daqui a pouco.
function ns.HiddenOptionsChanged(what)
    if not ns.db then return end
    if what == "show" then
        -- quem ja nos conhece fica sabendo se queremos ver os avisos
        local message = Hidden.Hello("R")
        for _, p in pairs(Hidden.peers) do Hidden.Queue(p.name, "R", message, true) end
    elseif what == "channel" then
        wipe(Hidden.peers)
        wipe(Hidden.greeted)
        Hidden.roster, Hidden.channelCache = nil, nil
    end
    if C_Timer and C_Timer.After then
        C_Timer.After(2, function() ns.Protected("avisos escondidos", Hidden.Scan, "opção mudou") end)
    end
end

-- /psicopata quem: quem do canal tem o Psicopata, e procura de novo.
function ns.HiddenWho()
    local s = ns.HiddenStatus()
    if not (s.send or s.show) then
        ns.Print("os avisos escondidos estão desligados (/psicopata opcoes).")
        return
    end
    if not s.channelId then
        ns.Print(format("você não está no canal '%s': entre nele (/join %s) para achar quem tem o Psicopata.",
            tostring(s.channelName), tostring(s.channelName)))
        return
    end
    if #s.peers > 0 then
        ns.Print(format("com o Psicopata no canal %s agora (%d): %s.", tostring(s.channelName), #s.peers,
            table.concat(s.peers, ", ")))
    else
        ns.Print(format("ainda não achei ninguém do canal %s com o Psicopata (%d cumprimentados nesta sessão). Procurando...",
            tostring(s.channelName), s.greeted))
    end
    local before = #s.peers
    Hidden.Scan("comando /psicopata quem")
    C_Timer.After(10, function()
        local names = Hidden.PeerNames()
        if #names ~= before then
            ns.Print(format("agora são %d com o Psicopata: %s.", #names,
                #names > 0 and table.concat(names, ", ") or "ninguém"))
        end
    end)
end

-- O prefixo das mensagens escondidas e os filtros das janelas de chat.
do
    local reg = C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix
    if type(reg) == "function" then
        local ok, res = pcall(reg, PEER_PREFIX)
        Hidden.prefixResult = ok and tostring(Plain(res)) or "erro"
    else
        Hidden.prefixResult = "o jogo não tem RegisterAddonMessagePrefix"
    end
    local add = (ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter) or rawget(_G, "ChatFrame_AddMessageEventFilter")
    if type(add) == "function" then
        local function visible(...)
            local ok, hide = ns.Protected("avisos escondidos: filtro do chat", Hidden.FilterVisible, ...)
            return ok and hide == true
        end
        local function system(...)
            local ok, hide = ns.Protected("avisos escondidos: filtro do sistema", Hidden.FilterSystem, ...)
            return ok and hide == true
        end
        Hidden.filters = pcall(add, "CHAT_MSG_CHANNEL", visible) and pcall(add, "CHAT_MSG_GUILD", visible)
            and pcall(add, "CHAT_MSG_SYSTEM", system)
    else
        Hidden.filters = false
    end
end

-- Para o autoteste (Diag.lua): as pecas puras dos avisos escondidos.
ns.HiddenParts = {
    Build = Hidden.Build, Parse = Hidden.Parse, HelloFields = Hidden.HelloFields, Key = Hidden.Key,
    Line = Hidden.Line, Expected = Hidden.Expected, NotFoundName = Hidden.NotFoundName, MyName = Hidden.MyName,
}

----------------------------------------------------------------------
-- Eventos
----------------------------------------------------------------------

-- O eco da nossa linha no chat: ela saiu. Vale a linha com o mesmo texto, ou
-- (o filtro de palavroes do jogo pode mudar o texto) uma linha do proprio
-- jogador no mesmo canal logo depois de a linha sair da caixa.
local function OnEcho(event, text, channelIndex, guid)
    local c = current
    if not c then return end
    local sameKind = (event == "CHAT_MSG_GUILD" and c.line.kind == "GUILD")
        or (event == "CHAT_MSG_CHANNEL" and c.line.kind == "CHANNEL" and Plain(channelIndex) == c.line.id)
    if not sameKind then return end
    guid = Plain(guid)
    if type(guid) ~= "string" then guid = nil end
    local mine = guid ~= nil and ns.playerGUID ~= nil and guid == ns.playerGUID
    if guid and not mine then return end
    text = Plain(text)
    local same = type(text) == "string" and text:find(c.line.body, 1, true) ~= nil
    if same or (mine and c.goneAt) then
        c.echoAt = GetTime()
        Follow(c, c.echoAt)
    end
end

-- O eco de uma linha mandada direto: ela saiu. Vale o mesmo texto ou (o
-- filtro de palavroes pode mudar o texto) uma linha do proprio jogador no
-- mesmo canal enquanto ela espera o eco.
local function ConfirmDirect(event, text, channelIndex, guid)
    guid = Plain(guid)
    if type(guid) ~= "string" then guid = nil end
    local mine = guid ~= nil and ns.playerGUID ~= nil and guid == ns.playerGUID
    if guid and not mine then return end
    text = Plain(text)
    for i, u in ipairs(unconfirmed) do
        local sameKind = (event == "CHAT_MSG_GUILD" and u.line.kind == "GUILD")
            or (event == "CHAT_MSG_CHANNEL" and u.line.kind == "CHANNEL" and Plain(channelIndex) == u.line.id)
        local same = type(text) == "string" and text:find(u.line.body, 1, true) ~= nil
        if sameKind and (same or mine) then
            table.remove(unconfirmed, i)
            ns.Count("aviso: eco do envio direto")
            return
        end
    end
end

-- Um combate comecou com a linha ainda intocada na caixa: fecha a caixa (o
-- teclado volta para a luta) e a linha espera de novo.
local function OnCombatStart()
    local c = current
    if not c then return end
    local text = LineText(c)
    if text ~= c.line.body then return end -- o jogador ja mexeu na linha: fica com ele
    current = nil
    pcall(c.box.SetText, c.box, "")
    local deactivate = (ChatFrameUtil and ChatFrameUtil.DeactivateChat) or ChatEdit_DeactivateChat
    if type(deactivate) == "function" then
        pcall(deactivate, c.box)
    elseif type(c.box.ClearFocus) == "function" then
        pcall(c.box.ClearFocus, c.box)
    end
    table.insert(queue, 1, c.line)
    ns.Count("aviso: caixa fechada por combate")
    ns.Trace("AVISO", "combate começou com a linha na caixa: fechei, ela espera de novo (%s)", LabelOf(c.line))
end

local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(_, event, ...)
    if not ns.db then return end
    if event == "CHAT_MSG_GUILD" or event == "CHAT_MSG_CHANNEL" then
        if event == "CHAT_MSG_CHANNEL" and Hidden.Active() then
            ns.Protected("avisos escondidos: canal", Hidden.OnChannelLine, ...)
        end
        if not current and #unconfirmed == 0 then return end
        local text = ...
        local channelIndex, guid = select(8, ...), select(12, ...)
        if #unconfirmed > 0 then ns.Protected("eco do envio direto", ConfirmDirect, event, text, channelIndex, guid) end
        if current then ns.Protected("eco do aviso", OnEcho, event, text, channelIndex, guid) end
    elseif event == "CHAT_MSG_ADDON" then
        ns.Protected("avisos escondidos: mensagem", Hidden.OnMessage, ...)
    elseif event == "CHAT_MSG_CHANNEL_JOIN" or event == "CHAT_MSG_CHANNEL_LEAVE" then
        if Hidden.Active() then ns.Protected("avisos escondidos: canal", Hidden.OnJoinLeave, event, ...) end
    elseif event == "CHAT_MSG_CHANNEL_NOTICE" then
        ns.Protected("avisos escondidos: canal", Hidden.OnNotice, ...)
    elseif event == "CHANNEL_ROSTER_UPDATE" then
        ns.Protected("avisos escondidos: lista do canal", Hidden.OnRosterUpdate, ...)
    elseif event == "PLAYER_ENTERING_WORLD" then
        Hidden.Start()
    elseif event == "PLAYER_REGEN_DISABLED" then
        ns.Protected("aviso: combate", OnCombatStart)
    elseif event == "PLAYER_REGEN_ENABLED" then
        if queue[1] then StartTicker() end
    elseif event == "PLAYER_LOGIN" then
        local s = ns.NoticeStatus()
        ns.Trace("AVISO", "reino recusa chat de addons: %s; bloqueio de chat agora: %s; guilda: %s; canal '%s': %s",
            tostring(s.restricted), tostring(s.lockdown), tostring(s.inGuild), tostring(ns.db.options.channelName),
            s.channelId and ("/" .. s.channelId) or "fora dele")
    end
end)
for _, event in ipairs({ "CHAT_MSG_GUILD", "CHAT_MSG_CHANNEL", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED",
    "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "CHAT_MSG_ADDON", "CHAT_MSG_CHANNEL_JOIN", "CHAT_MSG_CHANNEL_LEAVE",
    "CHAT_MSG_CHANNEL_NOTICE", "CHANNEL_ROSTER_UPDATE" }) do
    pcall(events.RegisterEvent, events, event)
end

-- Para o autoteste (Diag.lua): as pecas da frase.
ns.NoticeParts = {
    Text = Text, Who = Who, Place = Place, ClassText = ClassText, Fit = Fit, Ready = Ready,
    NewLine = NewLine, MergeTarget = MergeTarget, MergeInto = MergeInto,
}
