-- Psicopata: o menu de opcoes.
-- Criado por CLAD Holland.
--
-- Abre pelo botao "Opções" da janela do livro, pelo clique direito no botao do
-- minimapa, por /psicopata opcoes e pela lista de AddOns nas opcoes do jogo
-- (Esc > Opções > AddOns > Psicopata). As duas montagens mostram as mesmas
-- opcoes; tudo fica salvo em PsicopataCharDB.options (por personagem) assim
-- que muda.

local ADDON, ns = ...

local W, H = 480, 690
local PAD = 18
local SURFACE = { 0.08, 0.08, 0.08 }
local GREEN, RED, GRAY = "ff40c040", "ffe05050", "ff9d9d9d"

local views = {} -- cada montagem do menu (a janela propria e o painel nas opcoes do jogo)
local frame      -- a janela propria

local function O()
    return ns.db.options
end

local function Color(hex, text)
    return "|c" .. hex .. text .. "|r"
end

local function ShowTip(owner, text)
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    GameTooltip:SetText(text, 1, 1, 1, 1, true)
    GameTooltip:Show()
end

local function HideTip()
    GameTooltip:Hide()
end

local function Tip(region, text)
    region:SetScript("OnEnter", function(self) ShowTip(self, text) end)
    region:SetScript("OnLeave", HideTip)
end

local function Below(region, anchor, x, y)
    region:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", x or 0, y or 0)
end

local function Text(parent, font, width)
    local t = parent:CreateFontString(nil, "OVERLAY", font)
    t:SetJustifyH("LEFT")
    if width then t:SetWidth(width) end
    return t
end

local function Header(view, text, anchor, x, y)
    local h = Text(view.parent, "GameFontNormal")
    h:SetText(text)
    Below(h, anchor, x, y)
    return h
end

local function Button(parent, text, width, onClick)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetSize(width, 22)
    b:SetText(text)
    b:SetScript("OnClick", onClick)
    return b
end

-- Caixa de marcar ligada a uma opcao.
local function Check(view, anchor, x, y, label, tip, get, set)
    local parent = view.parent
    local cb = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
    cb:SetSize(24, 24)
    Below(cb, anchor, x, y)
    if cb.Text and cb.Text.SetText then cb.Text:SetText("") end -- o rotulo e o nosso
    local text = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    text:SetPoint("LEFT", cb, "RIGHT", 2, 1)
    text:SetText(label)
    cb.label = text
    local width = tonumber(text:GetStringWidth()) or 0
    cb:SetHitRectInsets(0, -math.min(380, width + 6), 0, 0) -- clicar no rotulo tambem marca
    cb:SetScript("OnClick", function(self)
        local value = self:GetChecked() and true or false
        ns.Protected("opção: " .. label, set, value)
        ns.Trace("OPÇÃO", "%s: %s", label, tostring(get() and true or false))
        ns.RefreshOptions()
    end)
    if tip then Tip(cb, tip) end
    cb.Refresh = function(self) self:SetChecked(get() and true or false) end
    view.checks[#view.checks + 1] = cb
    return cb
end

-- "/clad" -> "clad"; com resolve, "2" -> o nome do canal 2.
local function NormalizeChannel(text, resolve)
    text = tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", ""):gsub("^/+", "")
    if resolve and tonumber(text) and ns.FindChannel then
        local id, name = ns.FindChannel(text)
        if id and name then return name end
    end
    return text
end

local function InfoText(s)
    local text
    if s.restricted then
        text = "Este reino não deixa addons mandarem mensagens no chat. Por isso o aviso aparece pronto na "
            .. "caixa de chat assim que você sai de combate e para de andar: " .. Color(GREEN, "Enter")
            .. " envia, " .. Color(RED, "Esc") .. " descarta."
    else
        text = "A guilda recebe o aviso sozinha. O canal próprio exige uma tecla sua: o aviso aparece pronto "
            .. "na caixa de chat assim que você sai de combate e para de andar (" .. Color(GREEN, "Enter")
            .. " envia, " .. Color(RED, "Esc") .. " descarta)."
    end
    text = text .. " Abates seguidos, enquanto o aviso espera, saem juntos numa linha só."
    if s.lockdown then
        text = text .. " Agora o jogo está segurando o chat de addons (encontro ou chave): os avisos esperam."
    end
    if s.pending and s.pending > 0 then
        text = text .. format(" Avisos esperando: %d.", s.pending)
    end
    return text
end

-- A linha dos avisos escondidos: quem do canal tem o Psicopata.
local function PeerText(o, h)
    if not (o.noticeHidden or o.peerNotices) then return Color(GRAY, "Avisos escondidos desligados.") end
    if not h.channelId then
        return Color(RED, format("Entre no canal '%s' para achar quem tem o Psicopata.", tostring(h.channelName)))
    end
    local n = #h.peers
    if n == 0 then
        return Color(GRAY, format("Ninguém do canal com o Psicopata encontrado ainda (%d cumprimentados nesta sessão; "
            .. "procura de novo a cada 5 min e com /psicopata quem).", h.greeted))
    end
    local shown = {}
    for i = 1, math.min(n, 6) do shown[i] = h.peers[i] end
    return Color(GREEN, format("Com o Psicopata no canal agora (%d): %s%s.", n, table.concat(shown, ", "),
        n > 6 and format(" e mais %d", n - 6) or ""))
end

----------------------------------------------------------------------
-- Montagem
----------------------------------------------------------------------

-- Monta o menu dentro de parent, a partir de startY. Devolve a montagem.
local function Build(parent, startY, width)
    local view = { parent = parent, checks = {} }
    local inner = width - 2 * PAD
    local start = parent:CreateTexture(nil, "ARTWORK")
    start:SetSize(1, 1)
    start:SetColorTexture(0, 0, 0, 0)
    start:SetPoint("TOPLEFT", parent, "TOPLEFT", PAD, startY)

    -- avisos
    local h1 = Header(view, "Avisos no chat", start, 0, 0)
    view.kill = Check(view, h1, -4, -6, "Avisar quando eu abater um jogador",
        "Quando você abate um jogador (fora de campos de batalha e arenas), o Psicopata avisa: "
            .. "\"Seu nome (classe, nível) matou um Fulano no mapa X (coordenadas).\"",
        function() return O().killNotice end, function(v) O().killNotice = v end)
    view.killExample = Text(parent, "GameFontDisableSmall", inner - 30)
    Below(view.killExample, view.kill, 30, -1)
    view.death = Check(view, view.killExample, -30, -6, "Avisar quando eu for derrotado por um jogador",
        "Quando um jogador derrota você (fora de campos de batalha e arenas), o Psicopata avisa: "
            .. "\"Foi derrotado por Fulano (classe, nível) no mapa X (coordenadas).\"",
        function() return O().deathNotice end, function(v) O().deathNotice = v end)
    view.deathExample = Text(parent, "GameFontDisableSmall", inner - 30)
    Below(view.deathExample, view.death, 30, -1)

    -- onde avisar
    local h2 = Header(view, "Onde avisar (pode marcar os dois)", view.deathExample, -26, -14)
    view.guild = Check(view, h2, -4, -6, "Guilda (/g)", "Os avisos vão para o chat da guilda.",
        function() return O().noticeGuild end, function(v) O().noticeGuild = v end)
    view.guildStatus = Text(parent, "GameFontHighlightSmall")
    view.guildStatus:SetPoint("LEFT", view.guild.label, "RIGHT", 10, 0)
    view.channel = Check(view, view.guild, 0, -4, "Canal próprio:",
        "Os avisos vão para o seu canal de chat (por exemplo o /clad). O canal fica guardado pelo nome: "
            .. "o número dele (/2, /3...) é lido na hora de avisar, então tanto faz se ele mudar.",
        function() return O().noticeChannel end, function(v) O().noticeChannel = v end)

    local edit = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
    edit:SetSize(120, 20)
    edit:SetPoint("LEFT", view.channel.label, "RIGHT", 14, 0)
    edit:SetAutoFocus(false)
    edit:SetMaxLetters(40)
    edit:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    edit:SetScript("OnEscapePressed", function(self)
        self:SetText(O().channelName or "")
        self:ClearFocus()
    end)
    edit:HookScript("OnTextChanged", function(self, userInput)
        if not userInput then return end
        O().channelName = NormalizeChannel(self:GetText(), false)
        ns.RefreshOptions()
    end)
    edit:HookScript("OnEditFocusGained", function(self) self.before = O().channelName end)
    edit:HookScript("OnEditFocusLost", function(self)
        local name = NormalizeChannel(self:GetText(), true)
        local changed = (self.before or O().channelName) ~= name
        self.before = nil
        O().channelName = name
        self:SetText(name)
        if changed then
            ns.Trace("OPÇÃO", "canal próprio: '%s'", name)
            if ns.HiddenOptionsChanged then ns.HiddenOptionsChanged("channel") end
        end
        ns.RefreshOptions()
    end)
    Tip(edit, "Nome do canal, por exemplo clad. Também dá para digitar o número (2) ou usar Escolher.")
    view.edit = edit

    view.choose = Button(parent, "Escolher", 84, function()
        local list = ns.JoinedChannels()
        if #list == 0 then
            ns.Print("você não está em nenhum canal de chat.")
            return
        end
        local current = (O().channelName or ""):lower()
        local index = 0
        for i, c in ipairs(list) do
            if c.name:lower() == current then index = i end
        end
        local c = list[index % #list + 1]
        O().channelName = c.name
        edit:ClearFocus()
        edit:SetText(c.name)
        ns.Trace("OPÇÃO", "canal próprio escolhido: '%s' (/%d)", c.name, c.id)
        if ns.HiddenOptionsChanged then ns.HiddenOptionsChanged("channel") end
        ns.RefreshOptions()
    end)
    view.choose:SetPoint("LEFT", edit, "RIGHT", 6, 0)
    Tip(view.choose, "Passa pelos canais em que você está agora (General, o seu canal, ...).")

    view.channelStatus = Text(parent, "GameFontHighlightSmall", inner - 30)
    Below(view.channelStatus, view.channel, 30, -2)
    view.channelList = Text(parent, "GameFontDisableSmall", inner - 30)
    Below(view.channelList, view.channelStatus, 0, -3)

    -- avisos escondidos: de addon para addon, sem Enter
    view.hidden = Check(view, view.channelList, -30, -6, "Avisar em silêncio quem do canal tem o Psicopata",
        "Sai sozinho, na hora e sem Enter, até em combate: o aviso vai escondido (mensagem de addon) para cada "
            .. "jogador do canal acima que também tem o Psicopata, e aparece no chat dele. Quem não tem o Psicopata "
            .. "não vê nada. Funciona mesmo com \"Canal próprio\" desmarcado.",
        function() return O().noticeHidden end,
        function(v)
            O().noticeHidden = v
            if ns.HiddenOptionsChanged then ns.HiddenOptionsChanged("send") end
        end)
    view.peerShow = Check(view, view.hidden, 0, -2, "Mostrar no meu chat os avisos escondidos dos outros",
        "Os avisos de quem tem o Psicopata aparecem no seu chat como \"[Psicopata] Nome: frase\". Se a pessoa mandar "
            .. "a mesma frase depois no canal (pela caixa de chat), essa linha fica escondida, para não aparecer duas vezes.",
        function() return O().peerNotices end,
        function(v)
            O().peerNotices = v
            if ns.HiddenOptionsChanged then ns.HiddenOptionsChanged("show") end
        end)
    view.peerStatus = Text(parent, "GameFontHighlightSmall", inner - 30)
    Below(view.peerStatus, view.peerShow, 30, -2)

    view.info = Text(parent, "GameFontHighlightSmall", inner)
    Below(view.info, view.peerStatus, -26, -10)

    view.test = Button(parent, "Testar envio", 120, function()
        if edit:HasFocus() then edit:ClearFocus() end
        ns.Protected("teste de aviso", ns.NoticeTest)
        ns.RefreshOptions()
    end)
    Below(view.test, view.info, 0, -10)
    Tip(view.test, "Manda uma linha de teste (\"[Psicopata] Teste de aviso: ...\") para a guilda e/ou o canal "
        .. "marcados, com o seu nome, classe, nível, mapa e coordenadas. Com os avisos escondidos ligados, o teste "
        .. "também vai escondido, na hora, para quem do canal tem o Psicopata.")
    view.book = Button(parent, "Abrir o livro de registros", 180, function()
        if ns.Toggle then ns.Toggle() end
    end)
    view.book:SetPoint("LEFT", view.test, "RIGHT", 8, 0)

    -- outras opcoes
    local h3 = Header(view, "Outras opções", view.test, 0, -16)
    view.score = Check(view, h3, -4, -6, "Mostrar no meu chat o placar a cada abate e derrota",
        "Só você vê. É o mesmo que /psicopata avisos.",
        function() return O().announce end, function(v) O().announce = v end)
    view.tooltip = Check(view, view.score, 0, -2, "Placar no tooltip dos jogadores",
        "Quantas vezes você derrotou o jogador e ele derrotou você.",
        function() return O().tooltip end, function(v) O().tooltip = v end)
    view.sound = Check(view, view.tooltip, 0, -2, "Som ao mirar um amigo da facção inimiga", nil,
        function() return O().friendSound end, function(v) O().friendSound = v end)
    view.allHonor = Check(view, view.sound, 0, -2, "Contar todo abate honroso, mesmo sem ter sido o meu alvo", nil,
        function() return O().allHonor end, function(v) O().allHonor = v end)
    view.minimap = Check(view, view.allHonor, 0, -2, "Botão no minimapa", nil,
        function()
            local m = O().minimap
            return not (type(m) == "table" and m.hide)
        end,
        function(v)
            local m = O().minimap
            local visible = not (type(m) == "table" and m.hide)
            if v ~= visible and ns.ToggleMinimapButton then ns.ToggleMinimapButton() end
        end)
    view.last = view.minimap
    return view
end

local function RefreshView(view)
    if not ns.db then return end
    local o = O()
    for _, cb in ipairs(view.checks) do cb:Refresh() end
    local kill, death = ns.NoticeExamples()
    view.killExample:SetText("Exemplo: " .. kill)
    view.deathExample:SetText("Exemplo: " .. death)

    local s = ns.NoticeStatus()
    view.guildStatus:SetText(s.inGuild and "" or Color(RED, "você não está numa guilda"))
    if not view.edit:HasFocus() then view.edit:SetText(o.channelName or "") end
    local name = NormalizeChannel(o.channelName, false)
    local status
    if name == "" then
        status = Color(GRAY, "Digite o nome do canal (por exemplo clad) ou use Escolher.")
    elseif s.channelId and s.channelDisabled then
        status = Color(RED, format("O jogo não deixa você falar no canal %s.", s.channelName or name))
    elseif s.channelId then
        status = Color(GREEN, format("Canal %s: agora é o /%d (o número é lido na hora de avisar).",
            s.channelName or name, s.channelId))
    else
        status = Color(RED, format("Você não está no canal '%s' (entre com /join %s).", name, name))
    end
    view.channelStatus:SetText(status)

    local parts = {}
    for _, c in ipairs(ns.JoinedChannels()) do parts[#parts + 1] = c.id .. ". " .. c.name end
    view.channelList:SetText(#parts > 0 and ("Seus canais agora: " .. table.concat(parts, ", ") .. ".")
        or "Você não está em nenhum canal agora.")
    local h = ns.HiddenStatus and ns.HiddenStatus()
    view.peerStatus:SetText(h and PeerText(o, h) or "")
    view.info:SetText(InfoText(s) .. (o.noticeHidden and " Os avisos escondidos saem na hora, sem Enter." or ""))
    view.test:SetEnabled((o.noticeGuild and s.inGuild) or (o.noticeChannel and s.channelId ~= nil)
        or (o.noticeHidden and s.channelId ~= nil) or false)
end

function ns.RefreshOptions()
    if not ns.db then return end
    for _, view in ipairs(views) do
        if view.parent:IsShown() then ns.Protected("menu de opções", RefreshView, view) end
    end
end

----------------------------------------------------------------------
-- A janela propria
----------------------------------------------------------------------

local function CreateOptionsFrame()
    local f = CreateFrame("Frame", "PsicopataOptionsFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    f:SetSize(W, H)
    f:SetFrameStrata("DIALOG")
    f:SetToplevel(true)
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    f:SetMovable(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local point, _, relativePoint, x, y = self:GetPoint(1)
        O().optionsPos = { point, relativePoint, x, y }
    end)
    if f.SetBackdrop then
        f:SetBackdrop({
            bgFile = "Interface\\Buttons\\WHITE8x8",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            edgeSize = 16,
            insets = { left = 4, right = 4, top = 4, bottom = 4 },
        })
        f:SetBackdropColor(SURFACE[1], SURFACE[2], SURFACE[3], 0.97)
        f:SetBackdropBorderColor(0.6, 0.12, 0.16, 1)
    else
        local bg = f:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints()
        bg:SetColorTexture(SURFACE[1], SURFACE[2], SURFACE[3], 0.97)
    end

    local title = Text(f, "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -16)
    title:SetText("|cffc41e3aPsicopata|r  -  Opções")
    local subtitle = Text(f, "GameFontDisableSmall")
    subtitle:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -36)
    subtitle:SetText("Criado por |cffffffffCLAD Holland|r")
    local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", f, "TOPRIGHT", -2, -2)
    local rule = f:CreateTexture(nil, "ARTWORK")
    rule:SetColorTexture(1, 1, 1, 0.1)
    rule:SetHeight(1)
    rule:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -52)
    rule:SetPoint("TOPRIGHT", f, "TOPRIGHT", -14, -52)

    f.view = Build(f, -64, W)

    local foot = Text(f, "GameFontDisableSmall")
    foot:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", PAD, 14)
    foot:SetText("Tudo fica salvo neste personagem assim que muda.  /psicopata opcoes abre este menu.")

    f:SetScript("OnShow", function(self) ns.Protected("menu de opções", RefreshView, self.view) end)
    -- mantem o estado do canal e da guilda em dia enquanto o menu estiver aberto
    local elapsed = 0
    f:SetScript("OnUpdate", function(self, dt)
        elapsed = elapsed + dt
        if elapsed >= 2 then
            elapsed = 0
            if not self.view.edit:HasFocus() then ns.Protected("menu de opções", RefreshView, self.view) end
        end
    end)
    f:Hide()
    tinsert(UISpecialFrames, "PsicopataOptionsFrame") -- fecha com Esc
    views[#views + 1] = f.view
    return f
end

local function PlaceFrame(f)
    f:ClearAllPoints()
    local pos = O().optionsPos
    if type(pos) == "table" and type(pos[1]) == "string" and type(pos[2]) == "string" then
        f:SetPoint(pos[1], UIParent, pos[2], tonumber(pos[3]) or 0, tonumber(pos[4]) or 0)
    elseif PsicopataFrame and PsicopataFrame:IsShown() then
        f:SetPoint("TOPLEFT", PsicopataFrame, "TOPRIGHT", 6, 0)
    else
        f:SetPoint("CENTER")
    end
end

-- Monta a janela sem mostrar (autoteste).
function ns.EnsureOptions()
    if not ns.db then return nil end
    if not frame then frame = CreateOptionsFrame() end
    return frame
end

function ns.RefreshOptionsView(f)
    if f and f.view then RefreshView(f.view) end
end

function ns.ShowOptions()
    if not ns.db then return end
    local f = ns.EnsureOptions()
    if not f:IsShown() then PlaceFrame(f) end
    f:Show()
    f:Raise()
end

function ns.ToggleOptions()
    if frame and frame:IsShown() then
        frame:Hide()
    else
        ns.ShowOptions()
    end
end

----------------------------------------------------------------------
-- Painel nas opcoes do jogo (Esc > Opções > AddOns)
----------------------------------------------------------------------

function ns.InstallOptions()
    if ns.settingsCategory then return true end
    if not (Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory) then
        ns.Trace("OPÇÃO", "o jogo não tem a lista de AddOns nas opções (Settings): só o menu próprio")
        return false
    end
    local panel = CreateFrame("Frame")
    panel.name = "Psicopata"
    local title = Text(panel, "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD, -16)
    title:SetText("|cffc41e3aPsicopata|r")
    local subtitle = Text(panel, "GameFontDisableSmall")
    subtitle:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD, -36)
    subtitle:SetText("Livro de registros de PvP  -  Criado por |cffffffffCLAD Holland|r")
    panel.view = Build(panel, -64, W)
    panel:SetScript("OnShow", function(self) ns.Protected("opções do jogo", RefreshView, self.view) end)
    views[#views + 1] = panel.view

    local category = Settings.RegisterCanvasLayoutCategory(panel, "Psicopata")
    Settings.RegisterAddOnCategory(category)
    ns.settingsCategory = category
    ns.settingsPanel = panel
    ns.Trace("OPÇÃO", "menu registrado nas opções do jogo (AddOns > Psicopata)")
    return true
end
