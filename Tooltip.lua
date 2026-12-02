-- Psicopata: placar no tooltip de jogadores.
-- Ao pousar o mouse sobre um jogador inimigo (ou qualquer jogador que ja
-- esteja no livro), o tooltip ganha uma linha: quantas vezes eu o derrotei
-- (abates) e quantas vezes ele me derrotou; e, se houver, quantos dos meus
-- abates nele foram golpes fatais. Sempre o total, sem periodo.

local ADDON, ns = ...

local Plain, Safe = ns.Plain, ns.Safe

local function TooltipUnit(tooltip)
    if tooltip.GetUnit then
        local ok, _, unit = pcall(tooltip.GetUnit, tooltip)
        unit = ok and Plain(unit) or nil
        if type(unit) == "string" and Safe(UnitExists, unit) == true then return unit end
    end
    if Safe(UnitExists, "mouseover") == true then return "mouseover" end
    return nil
end

local function AddScore(tooltip, data)
    local db = ns.db
    if not db or not db.options.tooltip then return end
    if tooltip ~= GameTooltip then return end
    if tooltip.IsForbidden and tooltip:IsForbidden() then return end

    local unit = TooltipUnit(tooltip)
    local guid, name, hostile
    if unit then
        if Safe(UnitIsPlayer, unit) ~= true then return end
        if Safe(UnitIsUnit, unit, "player") == true then return end
        guid = Safe(UnitGUID, unit)
        name = ns.FullName(unit)
        hostile = Safe(UnitCanAttack, "player", unit) == true or Safe(UnitIsEnemy, "player", unit) == true
    end
    if type(guid) ~= "string" and type(data) == "table" then guid = Plain(data.guid) end
    if type(guid) ~= "string" or guid == "" then guid = nil end
    if guid and guid == ns.playerGUID then return end

    local rec = ns.FindRecord(guid, name)
    if not rec and not hostile then return end

    local kills = rec and rec.kills or 0
    local deaths = rec and rec.deaths or 0
    local kb = rec and rec.kb or 0
    tooltip:AddDoubleLine("|cffc41e3aPsicopata|r",
        format("Você |cff40c040%d|r x |cffe05050%d|r Alvo", kills, deaths), 1, 1, 1, 1, 1, 1)
    if kb > 0 then
        tooltip:AddDoubleLine(" ", format("%d %s", kb, kb == 1 and "golpe fatal" or "golpes fatais"),
            1, 1, 1, 0.7, 0.7, 0.7)
    end
end

local function SafeAddScore(tooltip, data)
    pcall(AddScore, tooltip, data)
end

local installed = false

function ns.InstallTooltip()
    if installed then return end
    installed = true

    -- Clientes de motor moderno avisam pelo TooltipDataProcessor; os de
    -- estilo classico disparam OnTooltipSetUnit. Usa o que existir.
    local viaProcessor = false
    if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall
        and Enum and Enum.TooltipDataType and Enum.TooltipDataType.Unit then
        viaProcessor = pcall(TooltipDataProcessor.AddTooltipPostCall, Enum.TooltipDataType.Unit, SafeAddScore)
    end
    if not viaProcessor and GameTooltip and GameTooltip.HookScript then
        pcall(GameTooltip.HookScript, GameTooltip, "OnTooltipSetUnit", function(self) SafeAddScore(self) end)
    end
end
