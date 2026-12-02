-- Psicopata: registro de erros e diagnostico, gravado em disco.
-- Criado por CLAD Holland.
--
-- Um addon so consegue gravar em disco pelas SavedVariables, e o jogo so as
-- grava ao sair, ao trocar de personagem ou com /reload (/psicopata salvar);
-- nao grava se o jogo travar. Este arquivo guarda em PsicopataLog (conta
-- inteira), no arquivo WTF\Account\<conta>\SavedVariables\Psicopata.lua:
--   errors    erros de Lua: os do addon com pilha e variaveis locais, os de
--             outros addons resumidos; o mesmo erro repetido vira contador
--   trace     o que o addon viu e fez (abates, derrotas, avisos no chat,
--             caixa de chat, opcoes), no maximo 400 linhas por sessao
--   counts    contadores sem limite, mesmo quando o rastro ja nao repete a linha
--   diag      retrato das APIs do cliente e do addon (Diag.lua)
--   selftest  resultado do autoteste (Diag.lua)
-- Ficam as 5 ultimas sessoes. Este arquivo carrega antes do resto do addon,
-- para pegar ate erros de carregamento. Leitor: Tools\lerlog.py.

local ADDON, ns = ...

-- Versao do codigo (o TOC so e relido ao abrir o jogo; esta e a do arquivo).
ns.CODE_VERSION = "1.4.0"

local MAX_SESSIONS = 5
local MAX_MINE = 60     -- erros diferentes do addon por sessao
local MAX_OTHER = 30    -- erros diferentes de outros addons por sessao
local MAX_TRACE = 400   -- linhas de rastro por sessao

local buffer = { errors = {}, trace = {}, counts = {} } -- antes das SavedVariables carregarem
local session

local function Clock()
    return date("%H:%M:%S")
end

local function Cut(s, max)
    s = tostring(s or "")
    if #s > max then return s:sub(1, max) .. " ...(cortado)" end
    return s
end

-- Pasta do addon citada numa mensagem ou pilha ("Interface/AddOns/X/...").
local function AddonOf(text)
    if type(text) ~= "string" then return nil end
    return text:match("[Ii]nterface[/\\][Aa]dd[Oo]ns[/\\]([^/\\]+)[/\\]")
end

local function Target()
    return session or buffer
end

----------------------------------------------------------------------
-- Erros
----------------------------------------------------------------------

-- kind: "lua" (pego pelo manipulador de erros do jogo), "addon" (pego pelo
-- proprio addon), "bloqueado", "aviso". Devolve o registro e se e novo.
function ns.LogError(kind, msg, stack, locals, where)
    local t = Target()
    msg = tostring(msg)
    local now = time()
    for _, e in ipairs(t.errors) do
        if e.msg == msg then
            e.n = (e.n or 1) + 1
            e.last = now
            return e, false
        end
    end
    local addon = AddonOf(msg) or AddonOf(stack) or "?"
    local mine = kind ~= "lua" or addon == ADDON
    local count = 0
    for _, e in ipairs(t.errors) do
        if (e.mine == true) == mine then count = count + 1 end
    end
    if count >= (mine and MAX_MINE or MAX_OTHER) then return nil, false end
    local e = {
        n = 1, first = now, last = now, at = Clock(), kind = kind, where = where and tostring(where) or nil,
        addon = addon, mine = mine or nil, msg = Cut(msg, 1000), stack = Cut(stack, mine and 4000 or 1200),
    }
    if mine and locals then e.locals = Cut(locals, 2500) end
    t.errors[#t.errors + 1] = e
    return e, true
end

-- Manipulador de erros do jogo: anota e passa adiante para o anterior (a
-- janela de erros do jogo, o ElvUI, outro addon com log, ...). Nunca e
-- reinstalado, para nao entrar em ciclo com outro addon que tambem encadeie.
local previous
local lastMsg, lastAt
local function OnError(msg, ...)
    local text = tostring(msg)
    local now = GetTime and GetTime() or 0
    if text ~= lastMsg or now ~= lastAt then
        lastMsg, lastAt = text, now
        local stack = type(debugstack) == "function" and debugstack(2) or nil
        local locals
        if type(debuglocals) == "function" and not (InCombatLockdown and InCombatLockdown()) then
            locals = debuglocals(2)
        end
        pcall(ns.LogError, "lua", text, stack, locals)
    end
    if previous then return previous(msg, ...) end
end

-- (protegido: se o cliente recusar, o resto do log continua funcionando)
if type(seterrorhandler) == "function" and type(geterrorhandler) == "function" then
    local okGet, current = pcall(geterrorhandler)
    if okGet then
        previous = current
        if not pcall(seterrorhandler, OnError) then previous = nil end
    end
end

function ns.LogHandlerActive()
    if type(geterrorhandler) ~= "function" then return false end
    local ok, current = pcall(geterrorhandler)
    return ok and current == OnError
end

-- Erro pego pelo proprio addon: vai para o log e, na primeira vez, para o chat.
local said = {}
function ns.ReportError(where, err, stack)
    local e, new = ns.LogError("addon", err, stack, nil, where)
    if new and e and not said[e.msg] then
        said[e.msg] = true
        print("|cffc41e3aPsicopata|r: |cffff5050erro em " .. tostring(where)
            .. "|r (anotado no log; /psicopata salvar grava no disco).")
    end
end

-- Chamada protegida: o erro vai para o log com a pilha de onde aconteceu.
local caught
local function CatchStack(err)
    caught = type(debugstack) == "function" and debugstack(2) or nil
    return err
end

-- (o xpcall do Forever repassa os argumentos: medido pelo log do CLAD Assistente)
function ns.Protected(where, fn, ...)
    caught = nil
    local ok, err = xpcall(fn, CatchStack, ...)
    if not ok then
        local stack = caught
        caught = nil
        ns.ReportError(where, err, stack)
    end
    return ok, err
end

----------------------------------------------------------------------
-- Rastro
----------------------------------------------------------------------

local function TraceOn()
    local db = ns.db
    return not (db and db.options and db.options.trace == false)
end

function ns.Trace(cat, fmt, ...)
    if not TraceOn() then return end
    local text
    if select("#", ...) > 0 then
        local ok, s = pcall(format, fmt, ...)
        text = ok and s or (tostring(fmt) .. " [formato inválido]")
    else
        text = tostring(fmt)
    end
    local list = Target().trace
    list[#list + 1] = Clock() .. " " .. tostring(cat) .. " " .. Cut(text, 300)
    if #list > MAX_TRACE then table.remove(list, 1) end
end

-- So as primeiras `max` vezes de cada chave nesta sessao.
local keyCounts = {}
function ns.TraceLimit(key, max, cat, fmt, ...)
    local n = (keyCounts[key] or 0) + 1
    keyCounts[key] = n
    if n > (max or 1) then return false end
    ns.Trace(cat, fmt, ...)
    return true
end

-- Contador sem limite: quantas vezes algo aconteceu nesta sessao.
function ns.Count(key, n)
    local t = Target()
    if type(t.counts) ~= "table" then t.counts = {} end
    t.counts[key] = (t.counts[key] or 0) + (n or 1)
end

----------------------------------------------------------------------
-- Sessoes
----------------------------------------------------------------------

local function StartSession()
    if type(PsicopataLog) ~= "table" then PsicopataLog = {} end
    local L = PsicopataLog
    L.version = 1
    if type(L.sessions) ~= "table" then L.sessions = {} end
    local version, build, _, toc = GetBuildInfo()
    local meta = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
    local addonVersion = meta and meta(ADDON, "Version") or "?"
    session = {
        start = date("%Y-%m-%d %H:%M:%S"),
        addon = addonVersion,
        code = ns.CODE_VERSION,
        build = tostring(version) .. "." .. tostring(build),
        interface = toc,
        locale = GetLocale and GetLocale() or "?",
        errors = buffer.errors,
        trace = buffer.trace,
        counts = buffer.counts,
        diag = {},
    }
    buffer = nil
    table.insert(L.sessions, session)
    while #L.sessions > MAX_SESSIONS do table.remove(L.sessions, 1) end
    ns.Trace("LOG", "sessão iniciada: addon %s (código %s), cliente %s, %s", tostring(session.addon),
        session.code, session.build, session.locale)
end

function ns.LogSession()
    return session
end

-- Apaga as sessoes antigas e zera a atual.
function ns.LogClear()
    if not session then return end
    session.errors, session.trace, session.counts = {}, {}, {}
    if type(PsicopataLog) == "table" then PsicopataLog.sessions = { session } end
    ns.Trace("LOG", "log apagado pelo jogador")
end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("PLAYER_LOGOUT")
for _, event in ipairs({ "ADDON_ACTION_BLOCKED", "ADDON_ACTION_FORBIDDEN", "LUA_WARNING" }) do
    pcall(events.RegisterEvent, events, event)
end
events:SetScript("OnEvent", function(_, event, a, b)
    if event == "ADDON_LOADED" then
        if a == ADDON and not session then StartSession() end
    elseif event == "PLAYER_LOGIN" then
        if not session then StartSession() end
        local name, realm
        if UnitFullName then name, realm = UnitFullName("player") end
        if not name and UnitName then name = UnitName("player") end
        realm = realm or (GetRealmName and GetRealmName()) or "?"
        session.char = tostring(name) .. "-" .. tostring(realm)
        local class
        if UnitClass then class = select(2, UnitClass("player")) end
        session.class, session.level = class, UnitLevel and UnitLevel("player")
        ns.Trace("LOG", "personagem %s (%s, nível %s); manipulador de erros %s", session.char, tostring(class),
            tostring(session.level), ns.LogHandlerActive() and "ativo" or "substituído por outro addon")
    elseif event == "PLAYER_LOGOUT" then
        if session then session.stop = date("%Y-%m-%d %H:%M:%S") end
    elseif event == "ADDON_ACTION_BLOCKED" or event == "ADDON_ACTION_FORBIDDEN" then
        if a == ADDON then
            ns.LogError("bloqueado", event .. ": " .. tostring(b),
                type(debugstack) == "function" and debugstack(2) or nil, nil, event)
            if ns.OnActionBlocked then pcall(ns.OnActionBlocked, event, b) end
        end
    elseif event == "LUA_WARNING" then
        local text = tostring(b or a)
        if text:find(ADDON, 1, true) then ns.LogError("aviso", text, nil, nil, event) end
    end
end)
