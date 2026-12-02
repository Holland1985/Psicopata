-- Psicopata: botao no minimapa para abrir o livro de registros.
-- Usa LibDataBroker + LibDBIcon (em Libs), entao o botao tambem aparece em
-- barras de informacao que mostram "launchers" (por exemplo os datatexts
-- do ElvUI).

local ADDON, ns = ...

local NAME = "Psicopata"
local ICON = "Interface\\Icons\\INV_Misc_Bone_HumanSkull_01"

local function Libraries()
    if not LibStub then return nil end
    return LibStub("LibDataBroker-1.1", true), LibStub("LibDBIcon-1.0", true)
end

local function ShowTooltip(tooltip)
    if not tooltip or not tooltip.AddLine or not ns.db or not ns.Summary then return end
    local s = ns.Summary("total")
    tooltip:AddLine(NAME, 0.77, 0.12, 0.23)
    tooltip:AddDoubleLine("Abates", tostring(s.kills), 1, 1, 1, 0.25, 0.75, 0.25)
    tooltip:AddDoubleLine("Golpes fatais", tostring(s.kb), 1, 1, 1, 1, 1, 1)
    tooltip:AddDoubleLine("Derrotas para jogadores", tostring(s.deaths), 1, 1, 1, 0.88, 0.31, 0.31)
    tooltip:AddDoubleLine("Dano causado", ns.FormatAmount(s.damage), 1, 1, 1, 1, 1, 1)
    tooltip:AddLine(" ")
    tooltip:AddLine("Clique para abrir o livro de registros.", 0.6, 0.6, 0.6)
    tooltip:AddLine("Clique direito para as opções (avisos no chat).", 0.6, 0.6, 0.6)
    tooltip:AddLine("Arraste para mover o botão.", 0.6, 0.6, 0.6)
    tooltip:AddLine("Criado por CLAD Holland", 0.5, 0.5, 0.5)
end

function ns.InstallMinimapButton()
    local broker, icon = Libraries()
    if not broker or not icon or not ns.db then return false end
    local options = ns.db.options
    options.minimap = type(options.minimap) == "table" and options.minimap or {}
    if icon:IsRegistered(NAME) then return true end

    local launcher = broker:NewDataObject(NAME, {
        type = "launcher",
        text = NAME,
        icon = ICON,
        OnClick = function(_, button)
            if button == "RightButton" then
                if ns.ToggleOptions then ns.Protected("menu de opções", ns.ToggleOptions) end
            elseif ns.Toggle then
                ns.Toggle()
            end
        end,
        OnTooltipShow = ShowTooltip,
    })
    if not launcher then return false end
    icon:Register(NAME, launcher, options.minimap)
    return true
end

-- Devolve true se o botao ficou visivel, false se ficou oculto, nil se nao ha botao.
function ns.ToggleMinimapButton()
    local _, icon = Libraries()
    if not icon or not ns.db or not icon:IsRegistered(NAME) then return nil end
    local settings = ns.db.options.minimap
    settings.hide = not settings.hide
    if settings.hide then
        icon:Hide(NAME)
    else
        icon:Show(NAME)
    end
    return not settings.hide
end
