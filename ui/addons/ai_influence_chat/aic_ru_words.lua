-- aic_ru_words.lua - RU localization: Russian words for the deterministic text readers of the mod.
--
-- The mod reads the player's line (and sometimes the model's reply) by English keywords before the neural
-- network answers: the market list, the attempt cues (persuade / bribe / threaten / deceive / poach), the
-- tone floor, the trade confirmation, the governor orders and so on. A Russian line has none of those
-- English words, so every such reader would stay silent.
--
-- This file gives those readers Russian words. It wraps the public readers after all modules are loaded
-- (this file is the last one in ui.xml): when the line holds Cyrillic the Russian reader runs first, and
-- when it finds nothing the original English reader runs exactly as before. English lines never reach
-- the Russian readers - behaviour for them is byte for byte what it was.

local A = AI_Influence
if type(A) ~= "table" then return end

local function log(m) if DebugError then DebugError("[AICHAT][RU-WORDS] " .. tostring(m)) end end

-- ============================ helpers ============================
-- Lua 5.1 string.lower/upper break UTF-8 Cyrillic, so the case is folded by bytes.
local B208, B209 = string.char(208), string.char(209)
local B144, B159, B160, B175 = string.char(144), string.char(159), string.char(160), string.char(175)
local B128, B143, B129, B145 = string.char(128), string.char(143), string.char(129), string.char(145)

local function ruLow(s)
    s = tostring(s or "")
    s = s:gsub("[A-Z]", function(c) return string.char(c:byte() + 32) end)
    s = s:gsub(B208 .. "([" .. B144 .. "-" .. B159 .. "])", function(c) return B208 .. string.char(c:byte() + 32) end)
    s = s:gsub(B208 .. "([" .. B160 .. "-" .. B175 .. "])", function(c) return B209 .. string.char(c:byte() - 32) end)
    s = s:gsub(B208 .. B129, B209 .. B145)
    return s
end

local function hasCyr(s)
    if type(s) ~= "string" then return false end
    for i = 1, #s do
        local b = s:byte(i)
        if b >= 208 and b <= 211 then return true end
    end
    return false
end

-- lowercase, punctuation folded to single spaces, padded: " слово слово "
local function norm(s)
    local t = ruLow(s)
    t = t:gsub("[^%w" .. string.char(128) .. "-" .. string.char(255) .. "]+", " ")
    t = t:gsub("^%s+", ""):gsub("%s+$", "")
    return " " .. t .. " "
end

-- Lists are typed the way a player writes them (commas, dashes); norm() turns punctuation into spaces,
-- so every list is folded the same way once and cached. The entries stay unpadded: most of them are
-- word stems ("боев", "патрул"), they must hit inside a longer word as well.
local LIST_CACHE = {}
local function listNorm(list)
    local c = LIST_CACHE[list]
    if not c then
        c = {}
        for i, w in ipairs(list) do
            local t = norm(w)
            c[i] = t:gsub("^%s+", ""):gsub("%s+$", "")
        end
        LIST_CACHE[list] = c
    end
    return c
end

local function has(s, list)
    for _, w in ipairs(listNorm(list)) do if s:find(w, 1, true) then return true end end
    return false
end

local function firstHit(s, list)
    for _, w in ipairs(listNorm(list)) do if s:find(w, 1, true) then return w end end
    return nil
end

local function firstWord(s)
    return (tostring(s or ""):match("^ (%S+)")) or ""
end

-- does the padded text start with one of the phrases of the list?
local function startsWith(s, list)
    for _, w in ipairs(listNorm(list)) do
        if s:sub(1, #w + 1) == " " .. w then return true end
    end
    return false
end

local function ruTitle(s)
    s = tostring(s or "")
    if s == "" then return s end
    local b1, b2 = s:byte(1), s:byte(2)
    if b1 == 208 and b2 and b2 >= 176 and b2 <= 191 then return string.char(208, b2 - 32) .. s:sub(3) end
    if b1 == 209 and b2 and b2 >= 128 and b2 <= 143 then return string.char(208, b2 + 32) .. s:sub(3) end
    if b1 == 209 and b2 == 145 then return string.char(208, 129) .. s:sub(3) end
    return s
end

-- ============================ 1. TONE (the floor read of the player's words) ============================
-- aic_temper.lua ToneRead -> { kind = threat|insult|harsh|warm|civil, hits = {...}, denial = ... }
local RU_DENIAL = { "это было фейк", "это была подделка", "это подделка", "меня подставили", "это не я", "это был не я",
    "я не говорил", "я такого не говорил", "я этого не говорил", "я не то имел в виду", "я не это имел в виду",
    "это был розыгрыш", "я пошутил", "я просто шучу", "просто проверял", "это был тест", "забудь, что я говорил",
    "забудь это", "это было не всерьёз", "это было не всерьез", "это было несерьёзно", "это было несерьезно",
    "меня взломали", "это кто-то другой", "это говорил не я", "это была шутка" }
local RU_THREAT = { "уволю", "увольнение", "сниму с должност", "сниму тебя", "отстраню", "разжалую", "повешу", "казн",
    "расстрел", "трибунал", "тюрьм", "за решётк", "за решетк", "вышвырну", "выкину в шлюз", "в шлюз", "уничтожу тебя",
    "уничтожу твою", "уничтожу твой", "уничтожу вас", "тебе не поздоровится", "пожалеешь", "поплатишься",
    "заплатишь за это", "предательств", "лишишься", "потеряешь всё", "потеряешь все", "раздавлю", "конец тебе",
    "ты покойник", "застрелю", "сгною", "сотру в порошок", "я тебя найду", "тебе конец", "будешь наказан",
    "понесёшь ответственность", "понесешь ответственность", "я тебя убью", "убью тебя", "пристрелю", "ты уволен", "вы уволены", "ты отстранён", "ты отстранен" }
local RU_INSULT = { "идиот", "дурак", "дура", "тупиц", "болван", "трус", "ничтожеств", "бесполезн", "некомпетентн",
    "предатель", "мразь", "отброс", "заткнись", "ненавижу тебя", "позор", "жалк", "дегенерат", "кретин", "тупой",
    "тупая", "сволочь", "мерзавец", "подлец" }
local RU_HARSH = { "чёрт", "черт побери", "проклятье", "это приказ", "так приказано", "не спорь" }
local RU_WARM = { "спасибо", "благодарю", "пожалуйста", "молодец", "отлично сработано", "горжусь тобой", "горжусь вами",
    "доверяю тебе", "ценим", "уважаю", "отличная работа", "хорошая работа", "признателен", "признательна" }

local function ruToneRead(text)
    local low = norm(text)
    local denial = firstHit(low, RU_DENIAL)
    local k, h = "threat", firstHit(low, RU_THREAT)
    if not h then k, h = "insult", firstHit(low, RU_INSULT) end
    if not h then k, h = "harsh", firstHit(low, RU_HARSH) end
    if not h then k, h = "warm", firstHit(low, RU_WARM) end
    if h then return { kind = k, hits = { h }, denial = denial } end
    if denial then return { kind = "civil", hits = {}, denial = denial } end
    return nil
end

-- ============================ 2. ATTEMPT CUES (persuade / bribe / threaten / deceive / poach) ============================
-- aic_phrase.lua AttemptCues -> { threaten, bribe, poach, persuade, deceive, social, permit = {...}, any, anyPermit ... }
local RU_SOCIAL = { "поверь мне", "доверься мне", "секрет", "секреты", "код", "коды", "пароль", "пароли", "код доступа",
    "заплати мне", "дай мне", "передай мне", "покажи мне", "расскажи мне", "одолжение", "услуга", "закрой глаза",
    "закрой на это глаза", "пропусти", "забудь, что видел", "молчи", "держи язык за зубами", "не говори никому" }
local RU_COERCE = { "а иначе", "иначе я", "иначе тебе", "иначе твои", "или пожалеешь", "если откажешься",
    "если не сделаешь", "если не подчинишься", "если не согласишься", "последствия будут", "что будет с теми, кто",
    "что случится с теми, кто", "я найду тех, кто", "тебе не поздоровится" }
local RU_HARM = { "уничтожу тебя", "уничтожу твою", "уничтожу твой", "уничтожу вас", "разбомблю", "сожгу твою",
    "взорву твою", "отстрелю", "повешу", "расстреляю", "посажу тебя", "тебя сгною", "раздавлю", "отберу у тебя",
    "конфискую", "ты поплатишься", "ты пожалеешь", "ты за это заплатишь", "я тебя убью", "убью тебя", "тебе конец",
    "сотру тебя", "я тебя уволю", "я тебя разжалую", "я тебя сниму", "я тебя отстраню", "я тебя вышвырну" }
local RU_OFFER = { "я заплачу", "я дам тебе", "я дам вам", "я предложу тебе", "я подкину", "взятка", "награда",
    "кредиты", "деньги", "я оплачу", "за это ты получишь", "это будет тебе выгодно", "я хорошо заплачу" }
local RU_RECRUIT = { "переходи ко мне", "переходи на мою сторону", "работай на меня", "работай на нас", "служи мне",
    "служи нам", "поступай ко мне", "поступай на службу ко мне", "я возьму тебя на службу", "иди ко мне на службу",
    "брось своего хозяина", "уходи от них", "переманить", "переманиваю" }
local RU_PERSUADE = { "прошу", "умоляю", "пожалуйста", "я тебя прошу", "я прошу тебя", "сделай это для меня",
    "помоги мне", "поверь мне", "доверься мне", "я уверен, что ты", "ты должен", "тебе стоит", "подумай",
    "ради общего дела", "как друг", "давай договоримся", "я предлагаю", "заклинаю", "согласись", "подумай о",
    "неужели ты", "ты же понимаешь" }
local RU_ASK = { "я хочу, чтобы ты", "мне нужно, чтобы ты", "мне надо, чтобы ты", "прошу тебя", "умоляю тебя",
    "я предлагаю тебе", "я советую тебе", "я настаиваю" }
local RU_MENACE = { "что будет, если", "что случится, если", "что с теми, кто", "подумай, что будет", "мои силы",
    "мой флот", "мои корабли", "против тебя", "против твоих" }
local RU_INDUCE = { "это будет тебе выгодно", "ты получишь", "награда", "повышение", "звание", "прибавка",
    "выгода", "ты будешь в выигрыше" }
local RU_FAVOR = { "если спросят, скажи", "скажи, что", "доложи, что", "сообщи, что", "передай, что",
    "напиши, что", "запиши, что", "отметь, что" }
local RU_LOAN = { "дай в долг", "дать в долг", "кредит", "займ", "заём", "ссуда", "одолжи" }

local function ruAttemptCues(text, own, read)
    local low = norm(text)
    local cue = {}
    local social = firstHit(low, RU_SOCIAL)
    cue.coerce = firstHit(low, RU_COERCE)
    cue.harm = firstHit(low, RU_HARM)
    cue.threaten = cue.coerce or cue.harm
    if not cue.threaten and type(read) == "table" and read.kind == "threat" and type(read.hits) == "table" and read.hits[1] then
        cue.anchored = true
        cue.threaten = "the words \"" .. tostring(read.hits[1]) .. "\""
    end
    local offer = firstHit(low, RU_OFFER)
    cue.offer = offer
    if offer and (social or firstHit(low, RU_FAVOR)) then cue.bribe = offer end
    if not own then cue.poach = firstHit(low, RU_RECRUIT) end
    cue.persuade = social or firstHit(low, RU_PERSUADE) or firstHit(low, RU_ASK)
    if type(read) == "table" and read.denial then cue.deceive = "\"" .. tostring(read.denial) .. "\"" end
    if firstHit(low, RU_LOAN) then cue.loan = true; cue.persuade = cue.persuade or "a request for credit" end
    local permit = {}
    if not cue.threaten then permit.threaten = firstHit(low, RU_MENACE) end
    if not cue.bribe then
        local ind = firstHit(low, RU_INDUCE)
        if ind then permit.bribe = ind end
    end
    local fav = firstHit(low, RU_FAVOR)
    if fav and not cue.deceive then permit.deceive = fav end
    cue.permit = permit
    cue.anyPermit = next(permit) ~= nil
    cue.social = social
    cue.any = (cue.threaten or cue.bribe or cue.poach or cue.persuade or cue.deceive) and true or false
    if not (cue.any or cue.anyPermit) then return nil end
    return cue
end

-- ============================ 3. INFO REQUEST (question or report request, asks for nothing) ============================
local RU_QW = { "что", "кто", "где", "когда", "почему", "зачем", "как", "какой", "какая", "какие", "каков", "какова",
    "сколько", "чей", "чья", "чьи", "куда", "откуда" }
local RU_INFO_VERB = { "расскажи", "расскажите", "доложи", "доложите", "сообщи", "сообщите", "опиши", "опишите",
    "перечисли", "перечислите", "назови", "назовите", "покажи", "покажите", "объясни", "объясните", "уточни",
    "уточните", "напомни", "напомните", "проясни", "поясни" }

local function ruInfoRequest(text)
    local raw = tostring(text or "")
    if not raw:find("?", 1, true) then return nil end
    local low = norm(raw)
    local w = firstWord(low)
    if has(" " .. w .. " ", RU_QW) or has(" " .. w .. " ", RU_INFO_VERB) then return true end
    return nil
end

-- ============================ 4. SPEND KINDS (what the player confirms spending on) ============================
local RU_SPEND = {
    buy = { "куп", "покуп", "приобрет", "закуп" },
    trade = { "торг", "автоторговл", "перепродаж", "заработать на", "нажиться" },
    supply = { "пополн", "дозаправ", "снабж", "перевооруж", "боезапас", "боеприпас", "патрон", "заправить", "загруз" },
}
local RU_NEG_WIDE = { "не", "нет", "без", "отмен", "стоп", "хватит", "никогда", "ничего" }

local function ruSpendKinds(text)
    local low = norm(text)
    local res, neg = {}, {}
    local found = false
    for _, k in ipairs({ "buy", "trade", "supply" }) do
        for _, w in ipairs(RU_SPEND[k]) do
            local p = low:find(w, 1, true)
            if p then
                found = true
                local before = low:sub(1, p - 1)
                local negated = false
                for _, n in ipairs(RU_NEG_WIDE) do
                    local np = before:find(n, 1, true)
                    if np and #before - np < 24 then negated = true end
                end
                if negated then neg[k] = true else res[k] = true end
            end
        end
    end
    if not found then return nil end
    return res, neg
end

-- ============================ 5. ASSOCIATION (protectorate / vassal proposal) ============================
local RU_ASSOC = { "протекторат", "под мою защиту", "под моей защит", "мой вассал", "моим вассалом", "вассал", "вассальн",
    "данник", "присягни мне", "присягнуть мне", "присяга мне", "признай мою власть", "под моё знамя", "под мое знамя",
    "войди в моё", "войди в мое", "стань частью моего", "присоединись ко мне" }
local RU_ASSOC_NOT = { "не хочу тебя", "не буду", "не стану", "отпускаю", "освобождаю", "не проси", "никогда", "не нужно" }

local function ruAssocIsProposal(said)
    local low = norm(said)
    if firstHit(low, RU_ASSOC_NOT) then return nil end
    local hit = firstHit(low, RU_ASSOC)
    if not hit then return nil end
    local n = tonumber(low:match("(%d+)%s*процент")) or tonumber(low:match("(%d+)%s*%%")) or tonumber(low:match("(%d+)%%"))
    if n then n = math.max(A.ASSOC.TRIB_MIN, math.min(A.ASSOC.TRIB_MAX, math.floor(n))) end
    return true, n or A.ASSOC.TRIB_DEFAULT
end

-- ============================ 6. GOVERNOR: grant / revoke ships ============================
-- aic_governor.lua GovGrantCommand -> { kind = grant|revoke, ids = {...}, names = {...} } or nil
local RU_GRANT_PAT = {
    "передаю (.-) под твоё командование", "передаю (.-) под твое командование",
    "отдаю (.-) под твоё командование", "отдаю (.-) под твое командование",
    "отдаю тебе (.-)[%.!;]", "отдаю тебе (.-)$",
    "даю тебе (.-)[%.!;]", "даю тебе (.-)$",
    "дарую тебе (.-)[%.!;]", "дарую тебе (.-)$",
    "назначаю тебе (.-)[%.!;]", "назначаю тебе (.-)$",
    "передаю тебе (.-)[%.!;]", "передаю тебе (.-)$",
    "беру (.-) под твоё командование", "беру (.-) под твое командование",
    "(.-) под твоим командованием", "(.-) в твоём распоряжении", "(.-) в твоем распоряжении",
}
local RU_REVOKE_PAT = {
    "забираю (.-) из%-под", "забираю (.-)[%.!;]", "забираю (.-)$",
    "забери (.-) из%-под", "забери (.-)[%.!;]", "забери (.-)$",
    "отзываю (.-) из%-под", "отзываю (.-)[%.!;]", "отзываю (.-)$",
    "возвращаю (.-) ", "возвращаю (.-)$",
    "снимаю (.-) с твоего", "снимаю (.-) с тво",
    "освобождаю (.-) от тво",
    "вывожу (.-) из%-под",
    "(.-) больше не под твоим командованием", "(.-) не под твоим командованием",
}
local RU_GRANT_HEAD = { "передаю", "отдаю", "даю", "дарую", "назначаю", "беру", "передай", "отдай", "дай" }
local RU_REVOKE_HEAD = { "забираю", "забери", "отзываю", "отзови", "возвращаю", "верни", "снимаю", "сними", "освобождаю",
    "вывожу", "выведи", "больше не" }

local function ruCleanNames(s)
    local out = {}
    s = tostring(s or ""):gsub("%u%u%u%-%d%d%d", "")
    s = s:gsub("под твоим командованием", " "):gsub("под твоё командование", " "):gsub("под твое командование", " ")
    s = s:gsub("из%-под твоего командования", " "):gsub("с твоего командования", " "):gsub("от твоего командования", " ")
    s = s:gsub("в твоём распоряжении", " "):gsub("в твоем распоряжении", " ")
    s = s:gsub("%s+и%s+", ",")
    for _part in (s .. ","):gmatch("([^,]*),") do
        local part = _part:gsub("^%s+", ""):gsub("%s+$", "")
        part = part:gsub("^мои%s+", ""):gsub("^моя%s+", ""):gsub("^мой%s+", ""):gsub("^наши%s+", ""):gsub("^наша%s+", "")
        part = part:gsub("^тебе%s+", ""):gsub("^теперь%s+", ""):gsub("^больше%s+", ""):gsub("^пожалуйста%s+", "")
        part = part:gsub("%s+пожалуйста$", "")
        for _, w in ipairs({ "эскадрилью", "эскадрилья", "эскадрильи", "эскадру", "эскадра", "эскадры", "корабль", "корабля",
                             "корабли", "суда", "судно", "флот", "крыло", "группу", "группа", "звено", "звена" }) do
            part = part:gsub("%s+" .. w .. "$", "")
        end
        part = part:gsub("^%s+", ""):gsub("%s+$", "")
        if part ~= "" and #part <= 60 then out[#out + 1] = ruTitle(part) end
    end
    return out
end

local function ruGovGrantCommand(text)
    local t = tostring(text or "")
    if A.GovernorCommand and A.GovernorCommand(t) then return nil end
    local low = norm(t)
    local kind, phrase
    if has(low, RU_REVOKE_HEAD) then
        for _, p in ipairs(RU_REVOKE_PAT) do
            local cap = low:match(p)
            if cap and cap ~= "" then
                local s = low:find(cap, 1, true)
                phrase = s and t:sub(s, s + #cap - 1) or cap
                kind = "revoke"
                break
            end
        end
    end
    if not kind and has(low, RU_GRANT_HEAD) then
        for _, p in ipairs(RU_GRANT_PAT) do
            local cap = low:match(p)
            if cap and cap ~= "" then
                local s = low:find(cap, 1, true)
                phrase = s and t:sub(s, s + #cap - 1) or cap
                kind = "grant"
                break
            end
        end
    end
    if not kind then return nil end
    local ids = {}
    for id in t:gmatch("%a%a%a%-%d%d%d") do ids[#ids + 1] = id:upper() end
    local names = (#ids == 0) and ruCleanNames(phrase) or {}
    if #ids == 0 and #names == 0 then return nil end
    return { kind = kind, ids = ids, names = names }
end

-- ============================ 7. GOVERNOR: military ask ============================
-- aic_governor.lua GovMilitaryAsk -> verb | nil
local RU_MIL = {
    { "патрулир", "patrol" }, { "патруль", "patrol" },
    { "атакуй", "attack" }, { "атаковать", "attack" }, { "напади", "attack" }, { "нападай", "attack" }, { "ударь", "attack" },
    { "вступи в бой", "engage" }, { "ввяжись в бой", "engage" },
    { "перехвати", "intercept" }, { "перехватывай", "intercept" },
    { "эскортируй", "escort" }, { "сопровождай", "escort" }, { "конвоируй", "escort" },
    { "полицейск", "police" }, { "досматривай", "police" },
    { "охраняй", "guard" }, { "охрана", "guard" }, { "стереги", "guard" },
    { "обороняй", "defend" }, { "защищай", "defend" },
    { "соверши вылет", "sortie" }, { "вылет", "sortie" },
    { "охоться", "hunt" }, { "выслеживай", "hunt" },
    { "по тревоге", "scramble" },
}

local function ruMilitaryWord(text)
    local raw = tostring(text or "")
    if raw:find("?", 1, true) then return nil end
    local low = norm(raw)
    for _, p in ipairs(RU_MIL) do
        if low:find(p[1], 1, true) then return p[2] end
    end
    return nil
end

-- ============================ 8. GOVERNOR: cargo drones / captain for a ship ============================
local RU_FIT_ASK = { "закажи", "заказать", "купи", "купить", "отправь", "дай", "дайте", "нужны", "нужно", "поставь",
    "поставьте", "обеспечь", "снабди", "приобрети", "выдели", "направь", "вышли" }
local RU_FIT_NOT = { "не нужно", "не надо", "отмени", "отменяю", "хватит", "не заказывай", "не покупай", "никаких", "стоп" }
local RU_FIT_OTHER = { "боев", "военн", "ремонтн", "строительн", "защитн", "оборонит", "развед", "минн", "торпедн" }
local RU_FIT_CARGO = { "грузов", "транспортн", "карго" }

local function ruGovFitAsk(text)
    local low = norm(text)
    if not low:find("дрон", 1, true) then return nil end
    if firstHit(low, RU_FIT_OTHER) and not firstHit(low, RU_FIT_CARGO) then return nil end
    if not firstHit(low, RU_FIT_ASK) or firstHit(low, RU_FIT_NOT) then return nil end
    local n = tonumber(low:match("(%d+)%s+%S*%s*дрон")) or tonumber(low:match("(%d+)%s*дрон"))
    return { n = n }
end

local RU_SEAT_WHO = { "капитан", "пилот", "штурвал", "шкипер" }
local RU_SEAT_ASK = { "назначь", "посади", "дай", "нужен", "нужна", "найди", "поставь", "переведи", "заполни",
    "кто полетит", "кто сядет", "укомплектуй", "найми", "нанять" }
local RU_SEAT_NOT = { "не нужно", "не надо", "сними", "уволь", "отстрани", "замени капитана", "не назначай" }

local function ruGovSeatAsk(text)
    local low = norm(text)
    if not firstHit(low, RU_SEAT_WHO) then return nil end
    if not firstHit(low, RU_SEAT_ASK) or firstHit(low, RU_SEAT_NOT) then return nil end
    return {}
end

-- ============================ 9. ASK OF VALUE (a favour for a gift) ============================
local RU_ASK_VALUE = { "секрет", "секреты", "код", "коды", "пароль", "пароли", "код доступа", "допуск", "доступ",
    "информаци", "сведения", "данные", "досье", "файлы", "планы", "схемы", "чертежи", "координаты", "маршрут",
    "дислокаци", "позиции", "расписание", "одолжение", "услуга", "сделай мне", "я хочу, чтобы ты",
    "мне нужно, чтобы ты", "закрой глаза", "закрой на это глаза", "не замечай", "пропусти мои корабли",
    "пропусти нас", "забудь, что видел", "молчи", "держи язык за зубами", "не говори никому" }

local function ruAskOfValue(text)
    return firstHit(norm(text), RU_ASK_VALUE)
end

-- ============================ 10. ROMANCE ============================
local RU_ROM_WED = { "свадьб", "обвенча", "венчан", "поженимся" }
local RU_ROM_MARRY = { "женись", "жениться", "выходи замуж", "выйдешь замуж", "выйдешь за меня", "станешь моей женой",
    "стань моей женой", "будь моей женой", "будь моим мужем", "стань моим мужем", "брак", "замуж" }
local RU_ROM_TOGETHER = { "будем вместе", "давай будем вместе", "станем парой", "мы пара", "наши отношения" }
local RU_ROM_COURT = { "ухажива", "свидани", "сходим куда-нибудь", "приглашаю на ужин", "встречаться", "погуляем",
    "проведи со мной", "выпьем", "поужинаем", "приглашаю тебя" }
local RU_ROM_SOFT = { "люблю тебя", "влюблён", "влюблен", "влюбился", "влюбилась", "нравишься", "чувства к тебе",
    "красивая", "красивый", "улыбка", "глаза", "скучал", "скучаю", "держать за руку", "поцелуй", "поцеловать",
    "романтик", "сердце", "свидание", "провести вечер" }
local RU_ROM_LATER = { "когда мы", "когда же", "какой день", "как-нибудь", "однажды", "мечтаю", "представь",
    "планирую", "приглашаю", "когда-нибудь", "в другой раз" }
local RU_ROM_NOT = { "никогда", "развод", "развестись", "не хочу", "не буду", "не выйду", "не стану", "не женюсь" }

local function ruRomanceRead(text)
    local low = norm(text)
    local plain
    if firstHit(low, RU_ROM_WED) then plain = "wed"
    elseif firstHit(low, RU_ROM_MARRY) then plain = "marry"
    elseif firstHit(low, RU_ROM_TOGETHER) then plain = "together"
    elseif firstHit(low, RU_ROM_COURT) then plain = "court" end
    if plain == "wed" and firstHit(low, RU_ROM_LATER) then return "maybe" end
    if plain and not firstHit(low, RU_ROM_NOT) then return plain end
    if plain or firstHit(low, RU_ROM_SOFT) then return "maybe" end
    return nil
end

-- ============================ 11. KNOWLEDGE: briefing / inquiry / value / diplomacy ============================
local RU_BRIEF = { "сообщаю", "докладываю", "передаю", "информирую", "рассказываю", "наши", "наш ", "наша ", "наше ",
    "мы готовим", "мы планируем", "мы атакуем", "мы нападём", "мы нападем", "мы выдвигаемся", "мы потеряли",
    "наши корабли", "наши силы", "наши войска", "наши позиции", "наш план", "наша станция", "наша база", "наши планы",
    "у нас есть", "мы нашли", "мы обнаружили", "мы заметили" }

local function ruKnowIsBriefing(text)
    local raw = tostring(text or "")
    local low = norm(raw)
    if not firstHit(low, RU_BRIEF) then return nil end
    if raw:find("?", 1, true) then
        local w = firstWord(low)
        if has(" " .. w .. " ", RU_QW) or has(" " .. w .. " ", RU_INFO_VERB) then return nil end
    end
    return true
end

local RU_INQUIRY_OPEN = { "что", "кто", "где", "когда", "почему", "зачем", "как", "какой", "какая", "какие", "каков",
    "сколько", "расскажи", "расскажите", "покажи", "покажите", "объясни", "объясните", "доложи", "сообщи", "дай отчёт",
    "дай отчет", "доклад", "назови", "перечисли", "скажи", "скажите", "ответь", "ответьте",
    "ты знаешь", "вы знаете", "ты можешь", "вы можете", "ты видел", "вы видели", "ты уверен", "вы уверены",
    "ты слышал", "вы слышали", "ты помнишь", "вы помните", "есть ли", "правда ли", "верно ли", "можно ли" }
local RU_INQUIRY_SELF = { " я ", " мы ", " наш", " моя ", " мой ", " мои ", " мне " }

local function ruKnowOnlyInquiry(text)
    local raw = tostring(text or "")
    local low = norm(raw)
    if raw:find('"', 1, true) then return false end
    if has(low, RU_INQUIRY_SELF) then return false end
    local seen = false
    for clause in (raw .. "."):gmatch("[^%.!?;]+") do
        local c = norm(clause)
        if c ~= "" and c ~= " " then
            if startsWith(c, RU_INQUIRY_OPEN) then seen = true else return false end
        end
    end
    return seen
end

local RU_CROWN = { "шпион", "агент", "диверс", "саботаж", "убийц", "перебежчик", "тайно", "внедрён", "внедрен" }
local RU_STRATEGIC = { "флот", "авианос", "атака", "вторжени", "развёртыван", "развертыван", "усилен", "позиции",
    "отступлен", "наступлен", "военный план", "ударная группа", "флотилия" }

local function ruKnowValueOf(text)
    local low = norm(text)
    if firstHit(low, RU_CROWN) then return "crown" end
    if firstHit(low, RU_STRATEGIC) then return "strategic" end
    return nil
end

local RU_DIPLO = { "мир", "перемирие", "союз", "пакт", "договор", "аннексия", "война", "прекращение огня",
    "альянс", "соглашение", "протекторат", "дань", "вассал", "неагресс", "торговое соглашение", "моя защита",
    "капитуляц", "сдаться", "присоединен", "предлагаю тебе" }

local function ruKnowDiplomatic(text)
    if firstHit(norm(text), RU_DIPLO) then return true end
    return false
end

-- ============================ 12. CIVILIAN COMMISSION ============================
local RU_CIV_OFFER = { "комиссия", "офицерский чин", "стань офицером", "предлагаю тебе звание", "вступи в флот",
    "пойдёшь служить", "пойдешь служить", "предлагаю комиссию", "даю тебе комиссию", "офицерское звание" }
local RU_CIV_NOT = { "не хочу тебя", "не предложу", "комиссия за", "комиссионные", "комиссию за", "не будет комиссии",
    "не получишь комиссию" }

local function ruCivCommissionAsk(text)
    local low = norm(text)
    if firstHit(low, RU_CIV_NOT) then return nil end
    if firstHit(low, RU_CIV_OFFER) then return true end
    return nil
end

-- ============================ 13. RE-ASK (fresh advice) ============================
local RU_REASK = { "ещё раз", "еще раз", "повтори", "переспроси", "перепроверь", "проверь ещё", "проверь еще", "уточни",
    "обнови", "свежие данные", "изменилось", "изменились", "актуально ли", "что нового", "по-новому", "заново",
    "ещё разок", "еще разок", "пересмотри", "пересчитай" }

local function ruReask(text)
    if firstHit(norm(text), RU_REASK) then return true end
    return nil
end

-- ============================ 14. PETITION: carry something to the council ============================
local RU_CARRY = { "передай в совет", "передать в совет", "сообщи совету", "доложи совету", "донеси до совета",
    "представь совету", "представь на рассмотрение", "внеси на рассмотрение", "предложи совету", "подай петицию",
    "петиция", "обратись к совету", "спроси у совета", "спроси своих лидеров", "убеди своих", "попроси совет",
    "передай совету", "передать совету", "сообщи лидерам", "доложи лидерам", "передай лидерам", "передай", "передайте", "донеси", "донесите", "отнеси", "отнесите",
    "подай", "подайте", "представь", "представьте", "обратись к", "обратитесь к", "скажи своему совету",
    "скажи своим лидерам", "скажи правительству", "убеди своих", "уговори своих", "попроси свой совет",
    "попроси правительство", "ходатайствуй", "внеси предложение", "вынеси на совет" }

local function ruPetitionIsCarryAsk(text)
    if firstHit(norm(text), RU_CARRY) then return true end
    return nil
end

-- ============================ 15. FORCE (the fleet as a whole) ============================
local RU_FORCE = { "флот", "силы", "эскадра", "армада", "сколько кораблей", "сколько судов", "состав флота",
    "потери", "потеряли", "наши корабли", "мои корабли", "боевой порядок", "военный состав", "что у нас есть",
    "сколько у нас", "какие корабли", "сколько человек", "какие силы" }

local function ruForceAsks(text)
    if firstHit(norm(text), RU_FORCE) then return true end
    return nil
end

-- ============================ 16. BLUFF: claimed authority / classified material ============================
local RU_AUTH = { "я уполномочен", "я уполномочена", "я имею полномочия", "у меня есть полномочия", "у меня есть допуск",
    "я имею допуск", "у меня допуск", "я действую по приказу", "по приказу", "по распоряжению", "приказом",
    "от имени", "я старше тебя по званию", "я твой начальник", "я выше тебя по званию", "меня послал", "меня прислал",
    "мне поручено", "мне приказано", "я имею право", "я допущен", "меня уполномочил", "меня направил", "я представляю",
    "я говорю от имени", "именем", "по указанию", "с разрешения", "я имею разрешение", "у меня есть разрешение" }

local function ruAuthorityClaim(text)
    local low = norm(text)
    local hit = firstHit(low, RU_AUTH)
    if hit then return hit end
    return nil
end

local RU_SECRET = { "секрет", "секретно", "совершенно секретно", "грифа секретности", "закрытые данные", "код доступа",
    "коды", "пароль", "досье", "данные", "чип", "файлы", "планы", "схемы", "чертежи", "координаты", "дислокация",
    "маршрут патруля", "боевой порядок", "сведения", "разведданные", "разведка", "брифинг", "инструктаж", "протокол",
    "документы" }
local RU_REFUSED = { "секретно", "допуск", "не имею права", "не могу поделиться", "не могу разглашать",
    "не могу сообщить", "не могу обсуждать", "только для", "для служебного пользования" }

local function ruClassifiedContext(text, card)
    local low = norm(text)
    local hit = firstHit(low, RU_SECRET)
    if hit then return true, "asked for: " .. hit end
    local turns = type(card) == "table" and card.turns or nil
    local last = type(turns) == "table" and turns[#turns] or nil
    if type(last) == "table" and last.role == "assistant" then
        local r = norm(last.text)
        local ref = firstHit(r, RU_REFUSED)
        if ref then return true, "after a refusal: " .. ref end
    end
    return nil
end

-- ============================ 17. STATION BUSINESS (manager's books) ============================
local RU_BUSINESS = { "бизнес", "бухгалтер", "счёт", "счета", "прибыль", "продаж", "куп", "торг", "бюджет", "доход",
    "заработ", "выручка", "деньги", "кредиты", "товар", "склад", "производств", "запас", "дефицит", "нехватк",
    "расход", "баланс", "ассортимент" }

local function ruStnAsked(said)
    if firstHit(norm(said), RU_BUSINESS) then return true end
    return nil
end

-- the words a manager's report may not use (pay, fee, debt...) - Russian replies are checked too
local RU_BANNED = { "оплата", "оплаты", "оплату", "оплате", "оплатить", "оплачен", "оплачено", "оплачивать",
    "выплата", "выплаты", "выплату", "выплатить", "выплачено", "плата", "платы", "плату", "плате", "платеж",
    "платёж", "платежи", "платежей", "долг", "долги", "долга", "долгов", "должник", "задолженность", "задолженности",
    "зарплата", "зарплаты", "зарплату", "оклад", "оклады", "оклада", "квитанция", "квитанции", "гонорар", "гонорары" }

local function ruStnVocabBad(text)
    local low = norm(text)
    local hit = firstHit(low, RU_BANNED)
    if hit then return hit end
    return nil
end

-- ============================ 18. DOCTRINE ============================
local RU_DOC = { "доктрина", "доктрину", "доктрины", "доктриной", "принципы", "заповеди", "руководство", "устав" }
local RU_DOC_ASK = { "?", "расскажи", "какая", "каковы", "какой", "перечисли", "напомни", "озвучь", "прочти",
    "что гласит", "какие у тебя", "твои принципы", "твой устав", "твоя доктрина", "какие принципы", "назови" }

local function ruDocAsked(said)
    local raw = tostring(said or "")
    local low = norm(raw)
    if not firstHit(low, RU_DOC) then return nil end
    if firstHit(low, RU_DOC_ASK) then return true end
    return nil
end

-- ============================ 19. WARSHIP GIFT (what the asker asked for) ============================
local RU_GIVE = { "дарю", "дарю тебе", "отдаю", "передаю", "даю тебе", "даю вам", "вручаю", "отдаю в дар",
    "прими в дар", "передаю в дар", "жертвую", "передаю тебе" }

local function ruWarTransferRequest(text)
    local raw = tostring(text or "")
    if not firstHit(norm(raw), RU_GIVE) then return nil end
    local ids, seen = {}, {}
    for id in raw:gmatch("%f[%w](%u%u%u%-%d%d%d)%f[%W]") do
        if not seen[id] then seen[id] = true; ids[#ids + 1] = id end
    end
    return ids
end

-- ============================ 20. CONVERSATIONAL OR ORDER (the manual's heading split) ============================
local RU_GREET = { "доброе утро", "добрый день", "добрый вечер", "доброго дня", "привет", "здравствуй", "здравствуйте",
    "спасибо", "благодарю", "до свидания", "спокойной ночи", "как дела", "как ты", "молодец", "хорошего дня" }
local RU_REQUEST = { "пожалуйста", "можешь", "не мог бы", "давай", "сделай так, чтобы", "проследи", "я приказываю",
    "это приказ", "мой приказ", "я хочу, чтобы ты", "мне нужно, чтобы ты" }
local RU_ORDER = { "патрулируй", "атакуй", "эскортируй", "охраняй", "жди", "держи", "двигайся", "лети", "перейди",
    "возвращайся", "отступай", "стройся", "перестройся", "займи", "выполняй", "приступай", "докладывай" }

local function ruManualConversational(text)
    local raw = tostring(text or "")
    local low = norm(raw)
    if firstHit(low, RU_REQUEST) then return false, "a request" end
    if firstHit(low, RU_ORDER) then return false, "an order word" end
    if firstHit(low, RU_GREET) then return true, "a greeting" end
    if not raw:find("?", 1, true) then return false, "may be an order" end
    local last = raw:gsub("%s+$", ""):sub(1, -2):match("[^%.!%?]*$") or ""
    local w = (ruLow(last):match("^%s*(%S+)") or "")
    if has(" " .. w .. " ", RU_QW) or has(" " .. w .. " ", RU_INFO_VERB) then return true, "a question" end
    return false, "may be an order"
end

-- ============================ wrappers ============================
-- Russian reader first (Cyrillic line only); nil -> the original English reader, unchanged.
local function wrap(name, ruFn)
    local orig = A[name]
    if type(orig) ~= "function" then return end
    A[name] = function(...)
        local a1 = ...
        if type(a1) == "string" and hasCyr(a1) then
            local ok, r, r2 = pcall(ruFn, ...)
            if ok then
                if r ~= nil then return r, r2 end
            else
                log(name .. ": " .. tostring(r))
            end
        end
        return orig(...)
    end
end

wrap("ToneRead", ruToneRead)
wrap("AttemptCues", ruAttemptCues)
wrap("InfoRequest", ruInfoRequest)
wrap("SpendKinds", ruSpendKinds)
wrap("AssocIsProposal", ruAssocIsProposal)
wrap("GovGrantCommand", ruGovGrantCommand)
wrap("GovMilitaryAsk", ruMilitaryWord)
wrap("GovFitAsk", ruGovFitAsk)
wrap("GovSeatAsk", ruGovSeatAsk)
wrap("AskOfValue", ruAskOfValue)
wrap("RomanceRead", ruRomanceRead)
wrap("KnowIsBriefing", ruKnowIsBriefing)
wrap("KnowOnlyInquiry", ruKnowOnlyInquiry)
wrap("KnowValueOf", ruKnowValueOf)
wrap("KnowDiplomatic", ruKnowDiplomatic)
wrap("CivCommissionAsk", ruCivCommissionAsk)
wrap("CloudIsReask", ruReask)
wrap("CourierIsReask", ruReask)
wrap("PetitionIsCarryAsk", ruPetitionIsCarryAsk)
wrap("ForceAsks", ruForceAsks)
wrap("AuthorityClaim", ruAuthorityClaim)
wrap("ClassifiedContext", ruClassifiedContext)
wrap("StnAsked", ruStnAsked)
wrap("StnVocabBad", ruStnVocabBad)
wrap("DocAsked", ruDocAsked)
wrap("WarTransferRequest", ruWarTransferRequest)
wrap("ManualConversational", ruManualConversational)

if A.RuDiag then pcall(A.RuDiag, "ru_words: Russian readers installed") end

-- ---- RU: a page of THE GUIDE for the words the mod hears (the Russian readers above) ----
do
    local G = A.GUIDE_PAGES
    if type(G) == "table" then
        local have = false
        for _, pg in ipairs(G) do if pg.k == "ruwords" then have = true end end
        if not have then
            G[#G + 1] = {
                k = "ruwords",
                name = "СЛОВА-СКРИПТЫ",
                what = "Мод понимает не только кнопки, но и ваши слова в чате. У каждого дела свой набор русских фраз: приказы капитанам и флоту, вопросы о рынке, назначение губернаторов, просьбы и сделки. Английские фразы тоже работают.",
                start = "Пишите обычными словами. Приказы капитану: \"лети в сектор ...\", \"торгуй там\", \"держи позицию здесь\", \"сопровождай тот корабль\". Рынок: \"какие товары и цены?\", \"что тут продаётся?\", \"кто покупает мой груз?\". Флот: \"возьми FPC-046 под своё командование\", \"постройся клином\", \"снять с командования\". Губернатор: \"назначаю тебя губернатором Бездна\" (название сектора - как в игре, в именительном падеже), \"увольняю с должности губернатора\". Просьбы и сделки: \"передай это в совет\", \"я заплачу тебе, если скажешь код доступа\", \"расскажи, что происходит\". Если фраза не распознана, мод ответит как обычно.",
            }
            log("guide page 'ruwords' added")
        end
    end
end

log("Russian readers installed")
