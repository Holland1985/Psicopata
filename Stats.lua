-- Psicopata: periodos (Total, Semana, Dia) e o resumo que a janela mostra.
--   Total  = tudo o que o addon registrou;
--   Semana = desde segunda-feira, 00:00 (hora do computador);
--   Dia    = desde 00:00 de hoje.

local ADDON, ns = ...

ns.PERIODS = {
    total = { label = "Total", phrase = "no total", tip = "Tudo o que o addon registrou." },
    week = { label = "Semana", phrase = "nesta semana", tip = "Desde segunda-feira, 00:00." },
    day = { label = "Dia", phrase = "hoje", tip = "Desde 00:00 de hoje." },
}
ns.PERIOD_ORDER = { "total", "week", "day" }

-- Hora (como a de time()) em que o periodo comeca; nil para o total.
function ns.PeriodStart(period)
    if period ~= "week" and period ~= "day" then return nil end
    local now = date("*t")
    local back = 0
    if period == "week" then back = (now.wday + 5) % 7 end -- wday: domingo = 1, segunda = 2
    return time({ year = now.year, month = now.month, day = now.day - back, hour = 0, min = 0, sec = 0 })
end

-- Dia do calendario como numero AAAAMMDD (chave dos baldes de dano).
function ns.DayKey(t)
    local d = date("*t", t)
    return d.year * 10000 + d.month * 100 + d.day
end

-- 950 -> "950", 4700 -> "4,7k", 47300 -> "47k", 97400000 -> "97m".
function ns.FormatAmount(n)
    n = tonumber(n) or 0
    if n < 999.5 then return tostring(math.floor(n + 0.5)) end
    local value, suffix
    if n < 999.5e3 then
        value, suffix = n / 1e3, "k"
    elseif n < 999.5e6 then
        value, suffix = n / 1e6, "m"
    else
        value, suffix = n / 1e9, "bi"
    end
    local text
    if value < 9.95 then
        text = (format("%.1f", value):gsub("%.", ","):gsub(",0$", ""))
    else
        text = tostring(math.floor(value + 0.5))
    end
    return text .. suffix
end

local function AddBucket(s, bucket)
    if type(bucket) ~= "table" then return end
    s.damage = s.damage + (tonumber(bucket.all) or 0)
    if type(bucket.race) == "table" then
        for token, v in pairs(bucket.race) do s.dmgRace[token] = (s.dmgRace[token] or 0) + v end
    end
    if type(bucket.class) == "table" then
        for token, v in pairs(bucket.class) do s.dmgClass[token] = (s.dmgClass[token] or 0) + v end
    end
end

-- Tudo o que a janela mostra para um periodo.
function ns.Summary(period)
    local db = ns.db
    local start = ns.PeriodStart(period)
    local s = {
        kills = 0, kb = 0, victims = 0,
        honored = 0, dishonored = 0, unknownHonor = 0,
        deaths = 0, killers = 0, damage = 0,
        killRace = {}, killClass = {}, dmgRace = {}, dmgClass = {},
        recent = {}, favorite = nil,
    }
    if not db then return s end

    -- abates (o historico esta do mais novo ao mais antigo)
    local victims, combos = {}, {}
    for _, e in ipairs(db.recent) do
        local rec = db.players[e.k]
        if rec and (not start or (e.t or 0) >= start) then
            s.kills = s.kills + 1
            if e.kb then s.kb = s.kb + 1 end
            if e.hon == true then
                s.honored = s.honored + 1
            elseif e.hon == false then
                s.dishonored = s.dishonored + 1
            else
                s.unknownHonor = s.unknownHonor + 1
            end
            if not victims[e.k] then
                victims[e.k] = true
                s.victims = s.victims + 1
            end
            local race, class = rec.raceFile or "?", rec.classFile or "?"
            s.killRace[race] = (s.killRace[race] or 0) + 1
            s.killClass[class] = (s.killClass[class] or 0) + 1
            if rec.raceFile and rec.classFile then
                local key = rec.raceFile .. ":" .. rec.classFile
                local c = combos[key]
                if not c then
                    c = { race = rec.raceFile, class = rec.classFile, kills = 0, kb = 0, last = 0 }
                    combos[key] = c
                end
                c.kills = c.kills + 1
                if e.kb then c.kb = c.kb + 1 end
                if (e.t or 0) > c.last then c.last = e.t or 0 end
            end
            if #s.recent < 5 then s.recent[#s.recent + 1] = e end
        end
    end

    -- vitima preferida: a combinacao de raca e classe mais abatida; no empate,
    -- a de mais golpes fatais, depois a abatida mais recentemente
    for _, c in pairs(combos) do
        local best = s.favorite
        if not best or c.kills > best.kills
            or (c.kills == best.kills and (c.kb > best.kb or (c.kb == best.kb and c.last > best.last))) then
            s.favorite = c
        end
    end

    -- derrotas: no total pelos contadores (incluem as anteriores a versao 2),
    -- nos periodos pelo historico
    if start then
        local killers = {}
        for _, d in ipairs(db.deaths) do
            if (d.t or 0) >= start then
                s.deaths = s.deaths + 1
                if not killers[d.k] then
                    killers[d.k] = true
                    s.killers = s.killers + 1
                end
            end
        end
    else
        for _, rec in pairs(db.players) do
            if (rec.deaths or 0) > 0 then
                s.deaths = s.deaths + rec.deaths
                s.killers = s.killers + 1
            end
        end
    end

    -- dano causado
    if not start then
        AddBucket(s, db.damage.total)
    else
        local from = ns.DayKey(start)
        for key, bucket in pairs(db.damage.days) do
            if type(key) == "number" and key >= from then AddBucket(s, bucket) end
        end
    end
    return s
end
