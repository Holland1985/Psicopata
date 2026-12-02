-- Psicopata: diagnostico e autoteste (resultado no log em disco, Log.lua).
-- Criado por CLAD Holland.
--
-- Diagnose: retrato do cliente e do addon - APIs que existem, se o reino deixa
-- addons falarem no chat, canais em que o jogador esta, o jogador e o lugar
-- como o addon os le agora, exemplos das frases, opcoes e quantidade de dados.
-- SelfTest: exercita o addon sem mostrar nada nem mandar nada para o chat: as
-- frases dos avisos com tudo, com partes faltando e com lixo no lugar dos
-- dados; o jogador, o lugar e os canais de agora; o ensaio dos avisos; o menu
-- de opcoes e a janela do livro montados escondidos, em todas as vistas. Cada
-- passo roda protegido: um erro vai para o log com a pilha e o teste continua.
-- Os dois rodam sozinhos alguns segundos depois de entrar no jogo (opcao
-- autoTest) e com /psicopata diag.

local ADDON, ns = ...

local Safe = ns.Safe

local API_PATHS = {
    "C_ChatInfo.SendChatMessage", "SendChatMessage", "C_ChatInfo.AreOutgoingAddonChatMessagesRestricted",
    "C_ChatInfo.InChatMessagingLockdown", "ChatFrameUtil.OpenChat", "ChatFrame_OpenChat",
    "ChatFrameUtil.ChooseBoxForSend", "ChatEdit_ChooseBoxForSend", "ChatFrameUtil.GetActiveWindow",
    "ChatEdit_GetActiveWindow", "ChatFrameUtil.DeactivateChat", "ChatEdit_DeactivateChat", "GetChannelList",
    "GetChannelName", "IsInGuild", "GetCurrentKeyBoardFocus", "GetUnitSpeed", "UnitOnTaxi", "UnitSex",
    "C_Map.GetBestMapForUnit", "C_Map.GetPlayerMapPosition", "C_Map.GetMapInfo", "GetRealZoneText",
    "C_DeathRecap.GetRecapEvents", "GetPlayerInfoByGUID", "C_DamageMeter", "issecretvalue", "debugstack",
    "debuglocals", "seterrorhandler", "LibStub", "Settings.RegisterCanvasLayoutCategory",
    "Settings.RegisterAddOnCategory", "BackdropTemplateMixin", "SLASH_GUILD1",
    -- avisos escondidos
    "C_ChatInfo.SendAddonMessage", "C_ChatInfo.RegisterAddonMessagePrefix", "C_ChatInfo.GetChannelRosterInfo",
    "GetNumDisplayChannels", "GetChannelDisplayInfo", "SetSelectedDisplayChannel", "GetSelectedDisplayChannel",
    "ERR_CHAT_PLAYER_NOT_FOUND_S", "ChatFrameUtil.AddMessageEventFilter", "ChatFrame_AddMessageEventFilter",
}

local function Resolve(path)
    local value = _G
    for part in path:gmatch("[^%.]+") do
        if type(value) ~= "table" then return nil end
        value = value[part]
    end
    return value
end

local function Count(t)
    local n = 0
    for _ in pairs(t or {}) do n = n + 1 end
    return n
end

local function ChannelList()
    local parts = {}
    for _, c in ipairs(ns.JoinedChannels()) do
        parts[#parts + 1] = c.id .. ". " .. c.name .. (c.disabled and " (sem voz)" or "")
    end
    return #parts > 0 and table.concat(parts, ", ") or "nenhum"
end

local function PlaceText(p)
    if type(p) ~= "table" then return "?" end
    return format("%s%s (mapa %s)", tostring(p.map),
        (p.x and p.y) and format(" %.1f, %.1f", p.x, p.y) or " sem coordenadas", tostring(p.mapID))
end

----------------------------------------------------------------------
-- Diagnostico
----------------------------------------------------------------------

function ns.Diagnose(reason)
    local session = ns.LogSession and ns.LogSession()
    if not session or not ns.db then return end
    local d = { at = date("%Y-%m-%d %H:%M:%S"), reason = reason }

    d.api = {}
    for _, path in ipairs(API_PATHS) do
        local v = Resolve(path)
        d.api[path] = v == nil and "AUSENTE" or type(v)
    end
    d.errorHandler = (ns.LogHandlerActive and ns.LogHandlerActive()) and "ativo" or "substituído por outro addon"

    local s = ns.NoticeStatus()
    d.chat = {
        restricted = s.restricted, lockdown = s.lockdown, inGuild = s.inGuild, pending = s.pending,
        hasSend = s.hasSend, hasBox = s.hasBox, channels = ChannelList(),
        channel = format("'%s' -> %s", tostring(ns.db.options.channelName),
            s.channelId and format("/%d %s%s", s.channelId, tostring(s.channelName), s.channelDisabled and " (sem voz)" or "")
            or "fora dele"),
    }
    local h = ns.HiddenStatus and ns.HiddenStatus()
    if h then
        d.escondido = {
            send = h.send, show = h.show, prefix = h.prefix, filters = h.filters,
            channel = h.channelId and format("/%d %s (lugar %s na lista, %s membros)", h.channelId,
                tostring(h.channelName), tostring(h.displayIndex), tostring(h.displayCount))
                or format("fora de '%s'", tostring(h.channelName)),
            peers = #h.peers > 0 and table.concat(h.peers, ", ") or "nenhum ainda",
            greeted = h.greeted, queue = h.queue, roster = h.roster or "não lida",
        }
    end
    local me = ns.MeNow()
    d.me = format("%s, %s, nível %s, sexo %s", tostring(me.name), tostring(me.class), tostring(me.level), tostring(me.sex))
    d.place = PlaceText(ns.WhereNow())
    local kill, death = ns.NoticeExamples()
    d.examples = { kill = kill, death = death }
    local inInstance, instanceType = Safe(IsInInstance)
    d.instance = format("%s %s", tostring(inInstance), tostring(instanceType))

    d.options = {}
    for k, v in pairs(ns.db.options) do
        if type(v) ~= "table" then d.options[k] = v end
    end
    local kills, deaths = 0, 0
    for _, rec in pairs(ns.db.players) do
        kills = kills + (rec.kills or 0)
        deaths = deaths + (rec.deaths or 0)
    end
    d.data = { players = Count(ns.db.players), kills = kills, deaths = deaths, recent = #ns.db.recent,
        deathLog = #ns.db.deaths, version = ns.db.version }
    d.addons = {}
    local isLoaded = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
    if isLoaded then
        for _, name in ipairs({ "ElvUI", "LayerSwap", "CLADAssistente", "DBM-Core", "Prat-3.0", "Chattynator",
            "WIM", "BadBoy", "SpeakinSpell" }) do
            local ok, loaded = pcall(isLoaded, name)
            d.addons[name] = ok and loaded and true or false
        end
    end
    d.settings = ns.settingsCategory ~= nil
    session.diag = d
    ns.Trace("DIAG", "diagnóstico (%s): reino recusa chat de addons %s, guilda %s, canal %s, lugar %s",
        tostring(reason), tostring(s.restricted), tostring(s.inGuild), d.chat.channel, d.place)
end

----------------------------------------------------------------------
-- Autoteste
----------------------------------------------------------------------

local running, afterCombat = false, false

function ns.SelfTest(manual)
    if running then
        if manual then ns.Print("o autoteste já está rodando.") end
        return
    end
    if InCombatLockdown and InCombatLockdown() then
        afterCombat = true
        if manual then ns.Print("o autoteste roda quando o combate acabar.") end
        return
    end
    local session = ns.LogSession and ns.LogSession()
    if not session or not ns.db then return end
    running = true
    if manual then ns.Print("autoteste rodando...") end

    local o = ns.db.options
    local saved = { period = o.period, metric = o.metric, chart = o.chart }
    local steps, results, ok, fail = {}, {}, 0, 0
    local note
    local function Note(text) note = text end
    local function step(name, fn) steps[#steps + 1] = { name, fn } end
    local function expect(cond, msg)
        if not cond then error(msg or "condição falhou", 2) end
    end
    local function same(got, want)
        if got ~= want then error(format("esperava [%s], veio [%s]", tostring(want), tostring(got)), 2) end
        Note(got)
    end

    -- as frases
    local ME = { name = "Ravel", class = "Sacerdote", level = 39, sex = 2 }
    local HERE = { map = "Arathi Highlands", x = 45.21, y = 60.08 }
    local K, D = ns.KillMessage, ns.DeathMessage
    step("frase: abate completo", function()
        same(K(ME, { name = "Fulano Silva", sex = 2 }, HERE),
            "Ravel (Sacerdote, nível 39) matou um Fulano Silva no mapa Arathi Highlands (45.2, 60.1).")
    end)
    step("frase: abate sem coordenadas", function()
        same(K(ME, { name = "Fulano" }, { map = "Arathi Highlands" }),
            "Ravel (Sacerdote, nível 39) matou um Fulano no mapa Arathi Highlands.")
    end)
    step("frase: abate sem mapa", function()
        same(K(ME, { name = "Fulano" }, {}), "Ravel (Sacerdote, nível 39) matou um Fulano.")
        same(K(ME, { name = "Fulano" }, nil), "Ravel (Sacerdote, nível 39) matou um Fulano.")
    end)
    step("frase: abate sem classe e sem nível do jogador", function()
        same(K({ name = "Ravel" }, { name = "Fulano" }, HERE),
            "Ravel matou um Fulano no mapa Arathi Highlands (45.2, 60.1).")
        same(K({ name = "Ravel", level = 39 }, { name = "Fulano" }, HERE),
            "Ravel (nível 39) matou um Fulano no mapa Arathi Highlands (45.2, 60.1).")
    end)
    step("frase: abate sem o nome do jogador", function()
        same(K({ class = "Sacerdote", level = 39 }, { name = "Fulano" }, HERE),
            "Matou um Fulano no mapa Arathi Highlands (45.2, 60.1).")
    end)
    step("frase: abate de uma jogadora sem nome", function()
        same(K(ME, { classFile = "MAGE", sex = 3 }, HERE),
            "Ravel (Sacerdote, nível 39) matou uma Maga no mapa Arathi Highlands (45.2, 60.1).")
    end)
    step("frase: abate sem nada do oponente", function()
        same(K(ME, {}, HERE), "Ravel (Sacerdote, nível 39) matou um inimigo no mapa Arathi Highlands (45.2, 60.1).")
        same(K(ME, nil, nil), "Ravel (Sacerdote, nível 39) matou um inimigo.")
    end)
    step("frase: derrota completa", function()
        same(D(ME, { name = "Beltrano Souza", classFile = "WARRIOR", level = 40 }, HERE),
            "Foi derrotado por Beltrano Souza (Guerreiro, nível 40) no mapa Arathi Highlands (45.2, 60.1).")
    end)
    step("frase: derrota sem classe", function()
        same(D(ME, { name = "Beltrano", level = 40 }, HERE),
            "Foi derrotado por Beltrano (nível 40) no mapa Arathi Highlands (45.2, 60.1).")
    end)
    step("frase: derrota sem nível (caveira)", function()
        same(D(ME, { name = "Beltrano", classFile = "WARRIOR", level = -1 }, HERE),
            "Foi derrotado por Beltrano (Guerreiro) no mapa Arathi Highlands (45.2, 60.1).")
    end)
    step("frase: derrota só com o nome", function()
        same(D(ME, { name = "Beltrano" }, {}), "Foi derrotado por Beltrano.")
    end)
    step("frase: derrota sem o nome", function()
        same(D(ME, { classFile = "ROGUE", level = 40 }, HERE),
            "Foi derrotado por um Ladino de nível 40 no mapa Arathi Highlands (45.2, 60.1).")
        same(D(ME, {}, nil), "Foi derrotado por um jogador.")
    end)
    step("frase: personagem feminina", function()
        same(D({ name = "Ravel", class = "Sacerdotisa", level = 39, sex = 3 },
            { name = "Maria", classFile = "PRIEST", level = 40, sex = 3 }, HERE),
            "Foi derrotada por Maria (Sacerdotisa, nível 40) no mapa Arathi Highlands (45.2, 60.1).")
    end)
    step("frase: classe que o addon não conhece", function()
        same(D(ME, { name = "Beltrano", classFile = "NOVACLASSE", class = "Novaclasse", level = 40 }, {}),
            "Foi derrotado por Beltrano (Novaclasse, nível 40).")
    end)
    step("frase: lixo no lugar dos dados", function()
        same(K(ME, { name = 123, level = "40", sex = "x" }, { map = 5, x = "1", y = 2 }),
            "Ravel (Sacerdote, nível 39) matou um inimigo.")
        same(K(ME, { name = "  Fu|lano  " }, { map = " Arathi Highlands ", x = 45.21 }),
            "Ravel (Sacerdote, nível 39) matou um Fulano no mapa Arathi Highlands.")
        same(D(ME, { name = "", classFile = 7, level = 0 }, { map = "" }), "Foi derrotado por um jogador.")
    end)
    step("frase: corte no limite do chat", function()
        local s = K(ME, { name = "Fulano" }, { map = string.rep("ã", 200) })
        expect(#s <= 250, "passou de 250 bytes: " .. #s)
        local last = s:byte(#s)
        expect(last < 0x80 or s:sub(-2):byte(1) >= 0xC0, "cortou um caractere ao meio")
        Note(#s .. " bytes")
    end)
    step("frase: teste do menu", function()
        same(ns.TestMessage(ME, HERE),
            "[Psicopata] Teste de aviso: Ravel (Sacerdote, nível 39) está no mapa Arathi Highlands (45.2, 60.1).")
    end)
    local KS = ns.KillsMessage
    step("frase: dois abates numa linha", function()
        same(KS(ME, { { name = "Fulano", sex = 2 }, { name = "Beltrana", sex = 3 } }, HERE),
            "Ravel (Sacerdote, nível 39) matou um Fulano e uma Beltrana no mapa Arathi Highlands (45.2, 60.1).")
    end)
    step("frase: quatro abates, um repetido", function()
        same(KS(ME, { { name = "Fulano" }, { name = "Beltrano" }, { name = "Fulano" }, { name = "Ciclana", sex = 3 } },
            HERE),
            "Ravel (Sacerdote, nível 39) matou um Fulano (2x), um Beltrano e uma Ciclana no mapa Arathi Highlands (45.2, 60.1).")
    end)
    step("frase: abates sem nome e sem mapa", function()
        same(KS(ME, { { classFile = "MAGE", sex = 3 }, {} }, nil), "Ravel (Sacerdote, nível 39) matou uma Maga e um inimigo.")
        same(KS(ME, {}, nil), "Ravel (Sacerdote, nível 39) matou um inimigo.")
        same(KS(ME, nil, HERE), "Ravel (Sacerdote, nível 39) matou um inimigo no mapa Arathi Highlands (45.2, 60.1).")
    end)

    -- abates seguidos numa linha so, com linhas de mentira (a fila de verdade
    -- e o chat nao sao tocados)
    step("avisos: juntar abates (nada é enviado)", function()
        local P = ns.NoticeParts
        local clad, guild = { kind = "CHANNEL", name = "CLAD", id = 1 }, { kind = "GUILD" }
        local function kill(name, sex, map)
            return { me = ME, victim = { name = name, sex = sex }, place = { map = map or HERE.map, x = HERE.x, y = HERE.y } }
        end
        local a = P.NewLine("primeira", clad, "abate", kill("Fulano"), 10)
        local ok, why = P.MergeInto(a, kill("Beltrana", 3), 20)
        expect(ok, "não juntou: " .. tostring(why))
        expect(a.at == 20, "a hora da linha não andou: " .. tostring(a.at))
        expect(#a.kills.victims == 2, "abates na linha: " .. #a.kills.victims)
        ok, why = P.MergeInto(a, kill("Ciclano", 2, "Hillsbrad Foothills"), 30)
        expect(not ok and why == "outro mapa", "abate de outro mapa: " .. tostring(why))
        expect(#a.kills.victims == 2 and a.at == 20, "a linha mudou sem juntar")
        local d = P.NewLine("derrota", clad, "derrota", nil, 10)
        expect(not P.MergeInto(d, kill("Fulano"), 30), "juntou abate numa linha de derrota")
        expect(P.MergeTarget({ a }, { kind = "CHANNEL", name = "clad" }) == a, "não achou a linha do canal (maiúsculas)")
        expect(P.MergeTarget({ a, d }, clad) == nil, "passou por cima de uma derrota")
        expect(P.MergeTarget({ a }, guild) == nil, "juntou guilda com canal")
        expect(P.MergeTarget({ a, P.NewLine("g", guild, "abate", kill("Beltrano"), 10) }, clad) == a,
            "a linha da guilda atrapalhou a do canal")
        local long = P.NewLine("longa", guild, "abate", kill(string.rep("x", 100)), 10)
        ok, why = P.MergeInto(long, kill(string.rep("y", 100)), 20)
        expect(not ok and why == "a frase passaria do limite do chat", "limite do chat: " .. tostring(why))
        expect(long.body == "longa", "a linha longa mudou")
        -- quem recebeu os avisos escondidos: so fica quem recebeu todos os da linha
        local h1 = P.NewLine("h", clad, "abate", kill("Fulano"), 10, { a = true, b = true })
        ok = P.MergeInto(h1, kill("Beltrano"), 20, { a = true, c = true })
        expect(ok and h1.hiddenTo and h1.hiddenTo.a and not h1.hiddenTo.b and not h1.hiddenTo.c,
            "quem recebeu todos os avisos escondidos")
        expect(h1.hiddenBody == "h" and h1.body ~= h1.hiddenBody, "a frase escondida devia continuar a da primeira")
        local h2 = P.NewLine("h2", clad, "abate", kill("Fulano"), 10, nil)
        P.MergeInto(h2, kill("Beltrano"), 20, { a = true })
        expect(h2.hiddenTo == nil, "sem aviso escondido no primeiro abate, ninguém recebeu todos")
        Note(a.body)
        expect(a.body == "Ravel (Sacerdote, nível 39) matou um Fulano e uma Beltrana no mapa Arathi Highlands (45.2, 60.1).",
            "frase juntada: " .. a.body)
    end)

    -- avisos escondidos: as pecas puras (nada e enviado)
    local Hd = ns.HiddenParts
    step("escondido: mensagens (montar e ler)", function()
        expect(Hd, "sem as peças dos avisos escondidos")
        local m = Hd.Build("K", "Ravel matou um Fulano.")
        expect(m == "K\tRavel matou um Fulano.", "montou: " .. tostring(m))
        local kind, rest = Hd.Parse(m)
        expect(kind == "K" and rest == "Ravel matou um Fulano.", format("leu [%s] [%s]", tostring(kind), tostring(rest)))
        local proto, version, wants = Hd.HelloFields(select(2, Hd.Parse(Hd.Build("H", 1, "1.4.0", 0))))
        expect(proto == 1 and version == "1.4.0" and wants == false,
            format("olá: %s %s %s", tostring(proto), tostring(version), tostring(wants)))
        local _, _, wants2 = Hd.HelloFields("1\t1.4.0")
        expect(wants2 == true, "olá sem o último campo devia querer os avisos")
        expect(Hd.Parse("k\tminúscula") == nil and Hd.Parse(nil) == nil and Hd.Parse(string.rep("x", 300)) == nil,
            "aceitou mensagem ruim")
        expect(#Hd.Build("K", string.rep("ã", 200)) <= 255, "passou de 255 bytes")
        Note(m)
    end)
    step("escondido: nomes", function()
        expect(Hd.Key("Fulano Silva") == "fulano silva", "simples: " .. tostring(Hd.Key("Fulano Silva")))
        expect(Hd.Key("  FULANO Silva-Reino ") == "fulano silva",
            "maiúsculas e reino: " .. tostring(Hd.Key("  FULANO Silva-Reino ")))
        expect(Hd.Key("") == nil and Hd.Key(nil) == nil and Hd.Key(12) == nil, "nome vazio virou chave")
        Note("eu: " .. tostring(Hd.MyName()))
        expect(Hd.MyName(), "sem o meu nome inteiro")
    end)
    step("escondido: linha no chat", function()
        same(Hd.Line("Fulano Silva", "D", "Foi derrotado por Beltrano."),
            "|cffc41e3a[Psicopata]|r |cffffd100Fulano Silva|r: Foi derrotado por Beltrano.")
        same(Hd.Line("Fulano Silva", "T", "[Psicopata] Teste de aviso: Fulano."),
            "|cffc41e3a[Psicopata]|r |cffffd100Fulano Silva|r: Teste de aviso: Fulano.")
    end)
    step("escondido: esconder a linha repetida", function()
        local list = { ["Ravel matou um Fulano."] = 100 }
        expect(Hd.Expected(list, "Ravel matou um Fulano.", 150), "não reconheceu a frase")
        expect(not Hd.Expected(list, "Ravel matou um Beltrano.", 150), "esconderia outra frase")
        expect(not Hd.Expected(list, "Ravel matou um Fulano.", 100 + 901), "escondeu depois do prazo")
        expect(not Hd.Expected(nil, "x", 1), "lista vazia")
    end)
    step("escondido: 'No player named'", function()
        local g = rawget(_G, "ERR_CHAT_PLAYER_NOT_FOUND_S")
        if type(g) ~= "string" then
            Note("o jogo não tem ERR_CHAT_PLAYER_NOT_FOUND_S")
            return
        end
        same(Hd.NotFoundName(format(g, "Fulano Silva")), "Fulano Silva")
        expect(Hd.NotFoundName("Fulano Silva entrou no canal.") == nil, "pegou outra linha")
    end)
    step("escondido: estado", function()
        local h = ns.HiddenStatus()
        Note(format("mandar %s, mostrar %s, prefixo %s, filtros %s, canal %s (lugar %s, %s membros), lista lida %s, "
            .. "com o Psicopata %d, cumprimentados %d, fila %d", tostring(h.send), tostring(h.show), tostring(h.prefix),
            tostring(h.filters), h.channelId and ("/" .. h.channelId) or "fora dele", tostring(h.displayIndex),
            tostring(h.displayCount), tostring(h.roster), #h.peers, h.greeted, h.queue))
        expect(h.filters == true, "os filtros do chat não foram instalados")
    end)

    -- o jogador, o lugar e os canais de agora
    step("agora: jogador", function()
        local me = ns.MeNow()
        Note(format("%s, %s, nível %s, sexo %s", tostring(me.name), tostring(me.class), tostring(me.level), tostring(me.sex)))
        expect(me.name, "sem o nome do jogador")
    end)
    step("agora: lugar", function()
        Note(PlaceText(ns.WhereNow()))
    end)
    step("agora: exemplos do menu", function()
        local kill, death = ns.NoticeExamples()
        expect(type(kill) == "string" and type(death) == "string", "exemplos vazios")
        Note(kill .. " | " .. death)
    end)
    step("canais: lista", function()
        Note(ChannelList())
    end)
    step("canais: procura pelo nome", function()
        expect(ns.FindChannel("") == nil and ns.FindChannel(nil) == nil, "nome vazio achou canal")
        local list = ns.JoinedChannels()
        local c = list[#list]
        if not c then
            Note("sem canais para conferir")
            return
        end
        local id = ns.FindChannel(c.name)
        expect(id == c.id, "pelo nome: " .. tostring(id))
        expect(ns.FindChannel("/" .. c.name:upper()) == c.id, "com / e maiúsculas")
        expect(ns.FindChannel(tostring(c.id)) == c.id, "pelo número")
        local mine, real = ns.FindChannel(o.channelName)
        Note(format("'%s' -> %s; '%s' -> %s", c.name, tostring(id), tostring(o.channelName),
            mine and ("/" .. mine .. " " .. tostring(real)) or "fora dele"))
    end)
    step("avisos: estado", function()
        local s = ns.NoticeStatus()
        Note(format("reino recusa chat de addons %s, bloqueio %s, guilda %s, SendChatMessage %s, caixa de chat %s",
            tostring(s.restricted), tostring(s.lockdown), tostring(s.inGuild), tostring(s.hasSend), tostring(s.hasBox)))
        expect(s.hasBox, "o jogo não tem ChatFrameUtil.OpenChat nem ChatFrame_OpenChat")
    end)
    step("avisos: ensaio (nada é enviado)", function()
        local out, problems = ns.NoticeDryRun()
        Note((#out > 0 and table.concat(out, "; ") or "nenhum destino")
            .. (#problems > 0 and (" | problemas: " .. table.concat(problems, "; ")) or ""))
    end)
    step("avisos: a caixa de chat abriria agora?", function()
        local ready, why = ns.NoticeParts.Ready()
        Note(ready and "sim" or ("não: " .. tostring(why)))
    end)

    -- menu e janela, montados escondidos
    step("menu: montar e atualizar", function()
        local f = ns.EnsureOptions()
        expect(f and f.view and f.view.kill and f.view.edit, "o menu não foi montado")
        ns.RefreshOptionsView(f)
        Note(tostring(f.view.channelStatus:GetText()))
    end)
    step("menu: opções salvas", function()
        for _, key in ipairs({ "killNotice", "deathNotice", "noticeGuild", "noticeChannel", "noticeHidden", "peerNotices",
            "announce", "tooltip" }) do
            expect(type(o[key]) == "boolean", key .. " não é verdadeiro/falso: " .. tostring(o[key]))
        end
        expect(type(o.channelName) == "string", "channelName: " .. tostring(o.channelName))
        Note(format("abate %s, derrota %s, guilda %s, canal %s '%s'", tostring(o.killNotice), tostring(o.deathNotice),
            tostring(o.noticeGuild), tostring(o.noticeChannel), o.channelName))
    end)
    step("menu: nas opções do jogo", function()
        Note(ns.settingsCategory and "registrado em AddOns > Psicopata" or "não registrado")
    end)
    step("janela: montar", function()
        local f = ns.EnsureFrame()
        expect(f and f.optionsButton, "sem o botão Opções")
    end)
    for _, period in ipairs(ns.PERIOD_ORDER) do
        for _, metric in ipairs({ "kills", "damage" }) do
            for _, chart in ipairs({ "race", "class" }) do
                step(format("janela: %s, %s, %s", period, metric, chart), function()
                    o.period, o.metric, o.chart = period, metric, chart
                    ns.Refresh(true)
                end)
            end
        end
    end
    step("minimapa: botão", function()
        local icon = LibStub and LibStub("LibDBIcon-1.0", true)
        Note(icon and icon:IsRegistered("Psicopata") and "registrado" or "não registrado")
    end)

    local function Finish()
        o.period, o.metric, o.chart = saved.period, saved.metric, saved.chart
        ns.Refresh()
        session.selftest = {
            at = date("%Y-%m-%d %H:%M:%S"), ok = ok, fail = fail, steps = #steps,
            manual = manual or nil, results = results,
        }
        ns.Trace("TEST", "autoteste: %d ok, %d com erro, de %d passos", ok, fail, #steps)
        running = false
        if manual or fail > 0 then
            ns.Print(format("autoteste: %d ok, %d com erro. Resultado no log (/psicopata salvar grava no disco).", ok, fail))
        end
    end

    -- alguns passos por quadro, para nao travar o jogo
    ns.Trace("TEST", "autoteste iniciado (%d passos)", #steps)
    local index = 0
    local ticker
    ticker = C_Timer.NewTicker(0.05, function()
        local start = debugprofilestop()
        while index < #steps and debugprofilestop() - start < 8 do
            index = index + 1
            local s = steps[index]
            note = nil
            local t0 = debugprofilestop()
            local passed = ns.Protected("autoteste: " .. s[1], s[2])
            local ms = debugprofilestop() - t0
            if passed then ok = ok + 1 else fail = fail + 1 end
            results[#results + 1] = format("%s %s (%.1f ms)%s", passed and "ok  " or "ERRO", s[1], ms,
                note and (" - " .. tostring(note)) or "")
        end
        if index >= #steps then
            ticker:Cancel()
            ns.Protected("autoteste: fim", Finish)
            running = false
        end
    end)
end

----------------------------------------------------------------------
-- Ao entrar no jogo
----------------------------------------------------------------------

local started = false
local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_ENTERING_WORLD" then
        if started then return end
        started = true
        C_Timer.After(8, function()
            ns.Protected("diagnóstico", ns.Diagnose, "entrada no jogo")
            if ns.db and ns.db.options.autoTest ~= false then ns.SelfTest(false) end
        end)
    elseif event == "PLAYER_REGEN_ENABLED" and afterCombat then
        afterCombat = false
        C_Timer.After(2, function() ns.SelfTest(false) end)
    end
end)
