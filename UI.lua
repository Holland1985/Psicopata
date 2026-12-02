-- Psicopata: a janela do livro de registros.
-- Topo: o periodo (Total, Semana, Dia) e quatro numeros (abates, golpes
-- fatais, derrotas, dano causado). Esquerda: os 5 ultimos abates do periodo e
-- a vitima preferida (a combinacao de raca e classe mais abatida). Direita: o
-- quadro de honra (abates honrados x desonrados) e a pizza de abates ou de
-- dano causado, por raca ou por classe. Tudo segue o periodo escolhido.

local ADDON, ns = ...

local FRAME_W, FRAME_H = 880, 556
local PAD = 18
local TILE_Y, TILE_H, TILE_GAP = -62, 52, 10
local SECTION_Y = -128
local LEFT_X, LEFT_W = PAD, 400
local RIGHT_X = 446
local RIGHT_W = FRAME_W - PAD - RIGHT_X
local LIST_TOP = -150
local ROW_H, ROW_STEP = 50, 54
local ROWS = 5
local FAV_HEADER_Y = -430
local FAV_Y, FAV_H = -452, 60
local HONOR_Y, HONOR_H = -150, 96
local CHART_HEADER_Y = -262
local PIE_TOP = -290
local PIE_R = 88
local SEGMENTS = 360     -- a pizza e feita de 360 raios grossos, um por grau
local MAX_SLICES = 10
local SURFACE = { 0.08, 0.08, 0.08 }
local HONOR_THRESHOLD = 0.95

-- Cor fixa por raca (a cor acompanha a raca, nao a posicao na pizza).
-- Paleta categorica para fundo escuro; as cores de cada faccao foram
-- escolhidas para ficarem o mais distantes possivel entre si.
local RACE_COLORS = {
    Human    = { 0x39, 0x87, 0xe5 }, -- azul
    Dwarf    = { 0xc9, 0x85, 0x00 }, -- amarelo
    Gnome    = { 0xd5, 0x51, 0x81 }, -- magenta
    NightElf = { 0x00, 0x83, 0x00 }, -- verde
    Skyborne = { 0x10, 0xb4, 0xb8 }, -- turquesa (raca nova do Forever)
    Orc      = { 0xe6, 0x67, 0x67 }, -- vermelho
    Tauren   = { 0xd9, 0x59, 0x26 }, -- laranja
    Troll    = { 0x19, 0x9e, 0x70 }, -- agua
    Scourge  = { 0x90, 0x85, 0xe9 }, -- violeta
}
local OTHER_COLOR = { 0x89, 0x87, 0x81 }   -- racas fora da lista acima
local UNKNOWN_COLOR = { 0x5c, 0x5b, 0x57 } -- raca ainda nao identificada
local HONORED_COLOR = { 1, 0.82, 0 }       -- dourado da honra
local DISHONORED_COLOR = { 0.42, 0.42, 0.40 }
local FACTION_COLORS = { Horde = "ffe60d12", Alliance = "ff4a54e8" }
local FACTION_NAMES = { Horde = "a Horda", Alliance = "a Aliança" }
local KILLING_BLOW_ICON = "|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_8:0|t"

local EMPTY_LIST = {
    total = "Nenhum abate registrado ainda.\nDerrote um jogador inimigo e ele aparece aqui.",
    week = "Nenhum abate nesta semana.",
    day = "Nenhum abate hoje.",
}

local frame

----------------------------------------------------------------------
-- Utilidades
----------------------------------------------------------------------

local function Plural(n, one, many)
    return n == 1 and one or many
end

local function Percent(part, whole)
    if not whole or whole <= 0 then return 0 end
    return math.floor(part / whole * 100 + 0.5)
end

local function TimeAgo(t)
    local d = time() - (t or 0)
    if d < 60 then return "agora há pouco" end
    if d < 3600 then return format("há %d min", math.floor(d / 60)) end
    if d < 86400 then return format("há %d h", math.floor(d / 3600)) end
    if d < 86400 * 30 then return format("há %d d", math.floor(d / 86400)) end
    return date("%d/%m/%Y", t)
end

local function ClassColorCode(classFile)
    local c = classFile and RAID_CLASS_COLORS and RAID_CLASS_COLORS[classFile]
    if c then return format("ff%02x%02x%02x", c.r * 255, c.g * 255, c.b * 255) end
    return "ffffffff"
end

local function SetClassIcon(texture, classFile)
    local coords = classFile and CLASS_ICON_TCOORDS and CLASS_ICON_TCOORDS[classFile]
    if coords then
        texture:SetTexture("Interface\\GLUES\\CHARACTERCREATE\\UI-CHARACTERCREATE-CLASSES")
        texture:SetTexCoord(coords[1], coords[2], coords[3], coords[4])
    else
        texture:SetTexture("Interface\\Icons\\INV_Misc_QuestionMark")
        texture:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    end
end

local function RaceColor(raceFile)
    return RACE_COLORS[raceFile] or OTHER_COLOR
end

-- As classes usam as cores que o proprio jogo da a elas.
local function ClassColor(classFile)
    local c = RAID_CLASS_COLORS and RAID_CLASS_COLORS[classFile]
    if c then return { c.r * 255, c.g * 255, c.b * 255 } end
    return OTHER_COLOR
end

local MODES = {
    race = { word = "raça", other = "Outras raças", label = ns.RaceName, color = RaceColor },
    class = { word = "classe", other = "Outras classes", label = ns.ClassName, color = ClassColor },
}

----------------------------------------------------------------------
-- Dados da pizza
----------------------------------------------------------------------

-- map: { [raca ou classe] = valor }
local function BuildSlices(map, mode)
    local list, total = {}, 0
    for token, value in pairs(map) do
        if type(value) == "number" and value > 0 then
            local slice = { token = token, value = value }
            if token == "?" then
                slice.label = "Não identificada"
                slice.color = UNKNOWN_COLOR
            else
                slice.label = mode.label(token)
                slice.color = mode.color(token)
            end
            list[#list + 1] = slice
            total = total + value
        end
    end
    table.sort(list, function(a, b)
        if (a.token == "?") ~= (b.token == "?") then return b.token == "?" end
        if a.value ~= b.value then return a.value > b.value end
        return tostring(a.label) < tostring(b.label)
    end)
    -- fatias demais: as menores viram uma so
    if #list > MAX_SLICES then
        local rest = { token = "+", label = mode.other, color = OTHER_COLOR, value = 0 }
        for i = #list, MAX_SLICES, -1 do
            rest.value = rest.value + list[i].value
            list[i] = nil
        end
        list[MAX_SLICES] = rest
    end
    return list, total
end

----------------------------------------------------------------------
-- Pizza
----------------------------------------------------------------------

local function CreatePie(parent)
    local pie = CreateFrame("Frame", nil, parent)
    pie:SetSize(PIE_R * 2, PIE_R * 2)
    pie.lines, pie.separators, pie.labels = {}, {}, {}
    -- raios vizinhos se sobrepoem na borda, para nao sobrar fresta
    local thickness = math.max(2.5, 2 * math.pi * PIE_R / SEGMENTS * 1.9)
    for i = 1, SEGMENTS do
        local angle = (i - 0.5) / SEGMENTS * 2 * math.pi -- 0 = 12 horas, sentido horario
        local line = pie:CreateLine(nil, "BORDER")
        line:SetColorTexture(0.17, 0.17, 0.16, 1)
        line:SetThickness(thickness)
        line:SetStartPoint("CENTER", pie, 0, 0)
        line:SetEndPoint("CENTER", pie, math.sin(angle) * PIE_R, math.cos(angle) * PIE_R)
        pie.lines[i] = line
    end
    return pie
end

local function Separator(pie, index)
    local line = pie.separators[index]
    if not line then
        line = pie:CreateLine(nil, "ARTWORK")
        line:SetColorTexture(SURFACE[1], SURFACE[2], SURFACE[3], 1)
        line:SetThickness(2)
        pie.separators[index] = line
    end
    return line
end

local function SliceLabel(pie, index)
    local label = pie.labels[index]
    if not label then
        label = pie:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        pie.labels[index] = label
    end
    return label
end

-- fmt: escreve o valor de uma fatia (quantidade de abates ou dano abreviado)
local function UpdatePie(pie, slices, total, fmt)
    for _, line in ipairs(pie.separators) do line:Hide() end
    for _, label in ipairs(pie.labels) do label:Hide() end
    if total <= 0 or #slices == 0 then
        for i = 1, SEGMENTS do pie.lines[i]:SetColorTexture(0.17, 0.17, 0.16, 1) end
        return
    end

    -- raios por fatia: toda fatia ganha pelo menos um; a maior absorve a diferenca
    local counts, used, biggest = {}, 0, 1
    for i, slice in ipairs(slices) do
        counts[i] = math.max(1, math.floor(slice.value / total * SEGMENTS + 0.5))
        used = used + counts[i]
        if slice.value > slices[biggest].value then biggest = i end
    end
    counts[biggest] = math.max(1, counts[biggest] + (SEGMENTS - used))

    local position = 0 -- raios ja pintados
    for i, slice in ipairs(slices) do
        local r, g, b = slice.color[1] / 255, slice.color[2] / 255, slice.color[3] / 255
        local first, last = position + 1, math.min(SEGMENTS, position + counts[i])
        for j = first, last do pie.lines[j]:SetColorTexture(r, g, b, 1) end

        if #slices > 1 then
            -- fresta na cor do fundo entre fatias vizinhas
            local angle = position / SEGMENTS * 2 * math.pi
            local line = Separator(pie, i)
            line:SetStartPoint("CENTER", pie, 0, 0)
            line:SetEndPoint("CENTER", pie, math.sin(angle) * PIE_R, math.cos(angle) * PIE_R)
            line:Show()
        end

        if counts[i] / SEGMENTS >= 0.07 then
            -- valor escrito dentro das fatias que tem espaco para isso
            local middle = (position + counts[i] / 2) / SEGMENTS * 2 * math.pi
            local label = SliceLabel(pie, i)
            label:ClearAllPoints()
            label:SetPoint("CENTER", pie, "CENTER", math.sin(middle) * PIE_R * 0.64, math.cos(middle) * PIE_R * 0.64)
            label:SetText(fmt(slice.value))
            -- texto escuro sobre fatias claras (sacerdote e branco, ladino e amarelo)
            if 0.2126 * r + 0.7152 * g + 0.0722 * b > 0.6 then
                label:SetTextColor(0.05, 0.05, 0.05)
                label:SetShadowColor(0, 0, 0, 0)
            else
                label:SetTextColor(1, 1, 1)
                label:SetShadowColor(0, 0, 0, 1)
            end
            label:Show()
        end
        position = last
    end
    -- sobra de arredondamento: completa com a cor da ultima fatia
    local tail = slices[#slices].color
    for j = position + 1, SEGMENTS do
        pie.lines[j]:SetColorTexture(tail[1] / 255, tail[2] / 255, tail[3] / 255, 1)
    end
end

----------------------------------------------------------------------
-- Pecas da janela
----------------------------------------------------------------------

local function Panel(parent, x, y, w, h)
    local panel = CreateFrame("Frame", nil, parent)
    panel:SetSize(w, h)
    panel:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
    local bg = panel:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(1, 1, 1, 0.04)
    return panel
end

local function Label(parent, font, x, y, width)
    local text = parent:CreateFontString(nil, "OVERLAY", font)
    text:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
    if width then
        text:SetWidth(width)
        text:SetJustifyH("LEFT")
        text:SetWordWrap(false)
    end
    return text
end

local function ShowTip(owner, text)
    GameTooltip:SetOwner(owner, "ANCHOR_BOTTOM")
    GameTooltip:SetText(text, 1, 1, 1, 1, true)
    GameTooltip:Show()
end

-- Botao preso ao canto superior direito da janela.
local function Button(parent, text, width, x, y, onClick, tip)
    local button = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    button:SetSize(width, 20)
    button:SetPoint("TOPRIGHT", parent, "TOPRIGHT", x, y)
    button:SetText(text)
    button:SetScript("OnClick", onClick)
    if tip then
        button:SetScript("OnEnter", function(self) ShowTip(self, tip) end)
        button:SetScript("OnLeave", function() GameTooltip:Hide() end)
    end
    return button
end

local function SetOption(option, value)
    ns.db.options[option] = value
    ns.Refresh()
end

local function CreateTile(parent, index, title)
    local w = math.floor((FRAME_W - 2 * PAD - 3 * TILE_GAP) / 4)
    local tile = Panel(parent, PAD + (index - 1) * (w + TILE_GAP), TILE_Y, w, TILE_H)
    Label(tile, "GameFontDisableSmall", 10, -7):SetText(title)
    tile.value = Label(tile, "GameFontHighlightLarge", 10, -20)
    tile.sub = Label(tile, "GameFontDisableSmall", 10, -38, w - 20)
    return tile
end

local function CreateRow(parent, index)
    local row = Panel(parent, LEFT_X, LIST_TOP - (index - 1) * ROW_STEP, LEFT_W, ROW_H)
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(32, 32)
    row.icon:SetPoint("LEFT", row, "LEFT", 9, 0)

    row.score = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
    row.score:SetPoint("RIGHT", row, "RIGHT", -12, 5)
    row.scoreLabel = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    row.scoreLabel:SetPoint("TOP", row.score, "BOTTOM", 0, -2)
    row.scoreLabel:SetText("você x alvo")

    local textWidth = LEFT_W - 50 - 92
    row.name = Label(row, "GameFontNormal", 50, -5, textWidth)
    row.detail = Label(row, "GameFontHighlightSmall", 50, -21, textWidth)
    row.where = Label(row, "GameFontDisableSmall", 50, -35, textWidth)
    return row
end

local function CreateFavorite(parent)
    local fav = Panel(parent, LEFT_X, FAV_Y, LEFT_W, FAV_H)
    fav.icon = fav:CreateTexture(nil, "ARTWORK")
    fav.icon:SetSize(36, 36)
    fav.icon:SetPoint("LEFT", fav, "LEFT", 12, 0)
    fav.title = Label(fav, "GameFontNormalLarge", 58, -12, LEFT_W - 70)
    fav.sub = Label(fav, "GameFontHighlightSmall", 58, -34, LEFT_W - 70)
    return fav
end

local function CreateHonor(parent)
    local honor = Panel(parent, RIGHT_X, HONOR_Y, RIGHT_W, HONOR_H)
    local barW = RIGHT_W - 20
    honor.barW = barW
    honor.track = honor:CreateTexture(nil, "ARTWORK")
    honor.track:SetColorTexture(1, 1, 1, 0.06)
    honor.track:SetSize(barW, 12)
    honor.track:SetPoint("TOPLEFT", honor, "TOPLEFT", 10, -12)
    honor.good = honor:CreateTexture(nil, "OVERLAY")
    honor.good:SetColorTexture(HONORED_COLOR[1], HONORED_COLOR[2], HONORED_COLOR[3], 0.9)
    honor.good:SetHeight(12)
    honor.good:SetPoint("TOPLEFT", honor.track, "TOPLEFT", 0, 0)
    honor.bad = honor:CreateTexture(nil, "OVERLAY")
    honor.bad:SetColorTexture(DISHONORED_COLOR[1], DISHONORED_COLOR[2], DISHONORED_COLOR[3], 1)
    honor.bad:SetHeight(12)
    honor.bad:SetPoint("TOPRIGHT", honor.track, "TOPRIGHT", 0, 0)

    honor.left = Label(honor, "GameFontHighlightSmall", 10, -32)
    honor.right = honor:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    honor.right:SetPoint("TOPRIGHT", honor, "TOPRIGHT", -10, -32)
    honor.right:SetJustifyH("RIGHT")
    honor.phrase = Label(honor, "GameFontNormalLarge", 10, -52, barW)
    honor.hint = Label(honor, "GameFontDisableSmall", 10, -56, barW)
    honor.note = Label(honor, "GameFontDisableSmall", 10, -76, barW)
    return honor
end

local function CreateLegendRow(parent, index)
    local x = RIGHT_X + PIE_R * 2 + 24
    local y = PIE_TOP - 2 - (index - 1) * 17
    local row = {}
    row.swatch = parent:CreateTexture(nil, "ARTWORK")
    row.swatch:SetSize(10, 10)
    row.swatch:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y - 1)
    row.value = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.value:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -PAD, y)
    row.value:SetJustifyH("RIGHT")
    row.label = Label(parent, "GameFontHighlightSmall", x + 16, y, FRAME_W - PAD - (x + 16) - 74)
    return row
end

local function CreateMainFrame()
    local f = CreateFrame("Frame", "PsicopataFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    f:SetSize(FRAME_W, FRAME_H)
    f:SetFrameStrata("HIGH")
    f:SetToplevel(true)
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    f:SetMovable(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local point, _, relativePoint, x, y = self:GetPoint(1)
        ns.db.options.pos = { point, relativePoint, x, y }
    end)
    local pos = ns.db.options.pos
    if type(pos) == "table" and type(pos[1]) == "string" and type(pos[2]) == "string" then
        f:SetPoint(pos[1], UIParent, pos[2], tonumber(pos[3]) or 0, tonumber(pos[4]) or 0)
    else
        f:SetPoint("CENTER")
    end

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

    -- titulo e creditos
    local title = Label(f, "GameFontNormalLarge", PAD, -16)
    title:SetText("|cffc41e3aPsicopata|r")
    local subtitle = Label(f, "GameFontDisableSmall", PAD, -36)
    subtitle:SetText("Livro de registros de PvP  -  Criado por |cffffffffCLAD Holland|r")

    local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", f, "TOPRIGHT", -2, -2)

    -- periodo
    f.periodButtons = {}
    local periodX = { total = -176, week = -108, day = -40 }
    for _, period in ipairs(ns.PERIOD_ORDER) do
        local def = ns.PERIODS[period]
        f.periodButtons[period] = Button(f, def.label, 64, periodX[period], -16,
            function() SetOption("period", period) end, def.label .. ": " .. def.tip)
    end

    -- menu de opcoes (Options.lua)
    f.optionsButton = Button(f, "Opções", 76, -252, -16, function()
        if ns.ToggleOptions then ns.Protected("menu de opções", ns.ToggleOptions) end
    end, "Avisos de abate e de derrota na guilda ou no seu canal, e as outras opções do Psicopata.")

    local rule = f:CreateTexture(nil, "ARTWORK")
    rule:SetColorTexture(1, 1, 1, 0.1)
    rule:SetHeight(1)
    rule:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -52)
    rule:SetPoint("TOPRIGHT", f, "TOPRIGHT", -14, -52)

    -- os quatro numeros
    f.tiles = {
        kills = CreateTile(f, 1, "Abates"),
        kb = CreateTile(f, 2, "Golpes fatais"),
        deaths = CreateTile(f, 3, "Derrotas"),
        damage = CreateTile(f, 4, "Dano causado"),
    }

    -- ultimos abates
    Label(f, "GameFontNormal", LEFT_X, SECTION_Y):SetText("Últimos 5 abates")
    f.rows = {}
    for i = 1, ROWS do f.rows[i] = CreateRow(f, i) end
    f.empty = Label(f, "GameFontDisable", LEFT_X + 8, LIST_TOP - 14)
    f.empty:SetWidth(LEFT_W - 16)
    f.empty:SetJustifyH("LEFT")

    -- vitima preferida
    Label(f, "GameFontNormal", LEFT_X, FAV_HEADER_Y):SetText("Vítima preferida")
    f.fav = CreateFavorite(f)

    -- honra
    Label(f, "GameFontNormal", RIGHT_X, SECTION_Y):SetText("Honra dos abates")
    f.honor = CreateHonor(f)

    -- pizza
    f.chartHeader = Label(f, "GameFontNormal", RIGHT_X, CHART_HEADER_Y)
    f.metricButtons = {
        kills = Button(f, "Abates", 64, -226, CHART_HEADER_Y + 4, function() SetOption("metric", "kills") end),
        damage = Button(f, "Dano", 64, -160, CHART_HEADER_Y + 4, function() SetOption("metric", "damage") end),
    }
    f.modeButtons = {
        race = Button(f, "Raças", 64, -84, CHART_HEADER_Y + 4, function() SetOption("chart", "race") end),
        class = Button(f, "Classes", 64, -18, CHART_HEADER_Y + 4, function() SetOption("chart", "class") end),
    }
    f.pie = CreatePie(f)
    f.pie:SetPoint("TOPLEFT", f, "TOPLEFT", RIGHT_X, PIE_TOP)
    f.pieTotal = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.pieTotal:SetPoint("TOP", f.pie, "BOTTOM", 0, -10)
    f.legend = {}
    for i = 1, MAX_SLICES do f.legend[i] = CreateLegendRow(f, i) end

    -- rodape
    local note = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    note:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", PAD, 16)
    note:SetText("Campos de batalha e arenas não entram no livro.")
    local hint = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    hint:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -PAD, 16)
    hint:SetText("/psicopata ajuda")

    -- mantem os "ha X min" e os periodos em dia enquanto a janela estiver aberta
    local elapsed = 0
    f:SetScript("OnUpdate", function(_, dt)
        elapsed = elapsed + dt
        if elapsed >= 20 then
            elapsed = 0
            ns.Refresh()
        end
    end)
    f:SetScript("OnShow", function()
        elapsed = 0
        ns.Refresh()
    end)

    f:Hide()
    tinsert(UISpecialFrames, "PsicopataFrame") -- fecha com Esc
    return f
end

----------------------------------------------------------------------
-- Atualizacao
----------------------------------------------------------------------

local function UpdateTiles(s)
    local tiles = frame.tiles
    tiles.kills.value:SetText(tostring(s.kills))
    tiles.kills.sub:SetText(s.kills > 0
        and format("em %d %s", s.victims, Plural(s.victims, "jogador", "jogadores")) or "")
    tiles.kb.value:SetText(tostring(s.kb))
    tiles.kb.sub:SetText(s.kills > 0 and format("%d%% dos abates", Percent(s.kb, s.kills)) or "")
    tiles.deaths.value:SetText(tostring(s.deaths))
    tiles.deaths.sub:SetText(s.deaths > 0
        and format("para %d %s", s.killers, Plural(s.killers, "jogador", "jogadores")) or "")
    tiles.damage.value:SetText(ns.FormatAmount(s.damage))
    local status = ns.DamageStatus and ns.DamageStatus() or "ok"
    local sub = "a jogadores inimigos"
    if s.damage == 0 and (status == "missing" or status == "unavailable") then
        sub = "medidor de dano indisponível"
    elseif s.damage == 0 and status == "off" then
        sub = "ligue o Medidor de Dano nas opções"
    end
    tiles.damage.sub:SetText(sub)
end

local function UpdateRows(s, period)
    local db = ns.db
    for i = 1, ROWS do
        local row, entry = frame.rows[i], s.recent[i]
        local rec = entry and db.players[entry.k]
        if rec then
            SetClassIcon(row.icon, rec.classFile)
            local name = format("|c%s%s|r", ClassColorCode(rec.classFile), rec.name or "Desconhecido")
            if entry.kb then name = name .. "  " .. KILLING_BLOW_ICON .. " |cffccccccGolpe fatal|r" end
            row.name:SetText(name)

            local parts = {}
            if rec.race then parts[#parts + 1] = rec.race end
            if rec.class then parts[#parts + 1] = rec.class end
            local detail = table.concat(parts, " ")
            if rec.level then
                detail = (detail ~= "" and (detail .. ", ") or "") .. "nível " .. rec.level
            end
            if detail == "" then detail = "Raça e classe não identificadas" end
            if entry.hon == true then
                detail = detail .. " - |cffffd100Honrado|r"
                if entry.honor then detail = detail .. format(" |cffffd100(+%s)|r", tostring(entry.honor)) end
            elseif entry.hon == false then
                detail = detail .. " - |cff9d9d9dDesonrado|r"
            end
            row.detail:SetText(detail)

            local where = TimeAgo(entry.t)
            if entry.zone and entry.zone ~= "" then where = entry.zone .. " - " .. where end
            row.where:SetText(where)

            row.score:SetText(format("|cff40c040%d|r x |cffe05050%d|r", rec.kills or 0, rec.deaths or 0))
            row:Show()
        else
            row:Hide()
        end
    end
    frame.empty:SetText(EMPTY_LIST[period])
    frame.empty:SetShown(#s.recent == 0)
end

local function UpdateFavorite(s, period)
    local fav, c = frame.fav, s.favorite
    if c then
        SetClassIcon(fav.icon, c.class)
        fav.title:SetText(format("|c%s%s %s|r", ClassColorCode(c.class), ns.RaceName(c.race), ns.ClassName(c.class)))
        fav.sub:SetText(format("%d %s - %d %s - %d%% dos abates",
            c.kills, Plural(c.kills, "abate", "abates"),
            c.kb, Plural(c.kb, "golpe fatal", "golpes fatais"), Percent(c.kills, s.kills)))
    else
        SetClassIcon(fav.icon, nil)
        fav.title:SetText("|cff9d9d9dNinguém ainda|r")
        if s.kills > 0 then
            fav.sub:SetText("Os abates do período não têm raça e classe identificadas.")
        else
            fav.sub:SetText("Sem abates " .. ns.PERIODS[period].phrase .. ".")
        end
    end
end

local function UpdateHonor(s, period)
    local honor = frame.honor
    local known = s.honored + s.dishonored
    local barW = honor.barW
    if known > 0 then
        local share = s.honored / known
        local good = Percent(s.honored, known)
        if s.honored > 0 and s.dishonored > 0 then
            -- fresta de 2 px entre as duas partes
            local goodW = math.max(1, math.min(barW - 3, math.floor(barW * share + 0.5) - 1))
            honor.good:SetWidth(goodW)
            honor.bad:SetWidth(barW - goodW - 2)
            honor.good:Show()
            honor.bad:Show()
        elseif s.honored > 0 then
            honor.good:SetWidth(barW)
            honor.good:Show()
            honor.bad:Hide()
        else
            honor.bad:SetWidth(barW)
            honor.bad:Show()
            honor.good:Hide()
        end
        honor.left:SetText(format("|cffffd100Honrados|r %d%% (%d)", good, s.honored))
        honor.right:SetText(format("Desonrados %d%% (%d)", 100 - good, s.dishonored))

        local faction = ns.Safe(UnitFactionGroup, "player")
        local factionName = FACTION_NAMES[faction]
        if share > HONOR_THRESHOLD and factionName then
            honor.phrase:SetText(format("|c%sVocê Honra %s|r", FACTION_COLORS[faction], factionName))
            honor.phrase:Show()
            honor.hint:Hide()
        else
            honor.hint:SetText(format("Com mais de 95%% de abates honrados, você honra %s.", factionName or "a sua facção"))
            honor.hint:Show()
            honor.phrase:Hide()
        end
    else
        honor.good:Hide()
        honor.bad:Hide()
        honor.left:SetText("Sem abates com dado de honra " .. ns.PERIODS[period].phrase .. ".")
        honor.right:SetText("")
        honor.phrase:Hide()
        honor.hint:SetText("Honrado: deu honra. Desonrado: não deu (nível baixo ou abatido demais).")
        honor.hint:Show()
    end
    if s.unknownHonor > 0 then
        honor.note:SetText(format("%d %s de antes desta versão sem dado de honra (fora da conta).",
            s.unknownHonor, Plural(s.unknownHonor, "abate", "abates")))
        honor.note:Show()
    else
        honor.note:Hide()
    end
end

local function UpdateChart(s, period)
    local options = ns.db.options
    local metric = options.metric == "damage" and "damage" or "kills"
    local grouping = options.chart == "class" and "class" or "race"
    local mode = MODES[grouping]
    local map
    if metric == "damage" then
        map = grouping == "race" and s.dmgRace or s.dmgClass
    else
        map = grouping == "race" and s.killRace or s.killClass
    end
    local fmt = metric == "damage" and ns.FormatAmount or tostring

    frame.chartHeader:SetText((metric == "damage" and "Dano causado" or "Abates") .. " por " .. mode.word)
    for key, button in pairs(frame.metricButtons) do button:SetEnabled(key ~= metric) end
    for key, button in pairs(frame.modeButtons) do button:SetEnabled(key ~= grouping) end

    local slices, total = BuildSlices(map, mode)
    UpdatePie(frame.pie, slices, total, fmt)
    local phrase = ns.PERIODS[period].phrase
    if total > 0 then
        if metric == "damage" then
            frame.pieTotal:SetText(ns.FormatAmount(total) .. " de dano " .. phrase)
        else
            frame.pieTotal:SetText(format("%d %s %s", total, Plural(total, "abate", "abates"), phrase))
        end
    else
        frame.pieTotal:SetText((metric == "damage" and "Sem dano registrado " or "Sem abates ") .. phrase)
    end
    for i = 1, MAX_SLICES do
        local row, slice = frame.legend[i], slices[i]
        if slice then
            row.swatch:SetColorTexture(slice.color[1] / 255, slice.color[2] / 255, slice.color[3] / 255, 1)
            row.label:SetText(slice.label or slice.token)
            row.value:SetText(format("%s (%d%%)", fmt(slice.value), Percent(slice.value, total)))
            row.swatch:Show()
            row.label:Show()
            row.value:Show()
        else
            row.swatch:Hide()
            row.label:Hide()
            row.value:Hide()
        end
    end
end

-- force: atualiza mesmo com a janela fechada (autoteste).
function ns.Refresh(force)
    if not frame or not ns.db or not (force == true or frame:IsShown()) then return end
    local period = ns.db.options.period
    if not ns.PERIODS[period] then period = "total" end
    for key, button in pairs(frame.periodButtons) do button:SetEnabled(key ~= period) end
    local s = ns.Summary(period)
    UpdateTiles(s)
    UpdateRows(s, period)
    UpdateFavorite(s, period)
    UpdateHonor(s, period)
    UpdateChart(s, period)
end

-- Monta a janela sem mostrar (autoteste).
function ns.EnsureFrame()
    if not ns.db then return nil end
    if not frame then frame = CreateMainFrame() end
    return frame
end

function ns.Toggle()
    if not ns.db then return end
    if not frame then frame = CreateMainFrame() end
    if frame:IsShown() then
        frame:Hide()
    else
        frame:Show()
    end
end
