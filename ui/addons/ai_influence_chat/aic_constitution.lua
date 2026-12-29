-- aic_constitution.lua - #161 Slice 2: per-faction constitution table.
-- Seeded from vanilla 9.00 encyclopedia t/0001-l044.xml page 20203 (with page/id cited per row;
-- inferred from AI_Influence.STRAT_LEADERS where page 20203 is silent). Pure data and getters;
-- consumers read A.FactionConstitution(fac), A.ConstitutionCouncilBlock(fac), and A.ConstitutionCommitment(...).
-- Design rules unchanged: the model chooses intent; dice decide applicable attempts; validated
-- engine lanes execute supported moves; no fleet or treaty materialises from dialogue alone.

AI_Influence = AI_Influence or {}
local A = AI_Influence

A.CONSTITUTION_CFG = A.CONSTITUTION_CFG or { councilPrompt = true }

A.CONSTITUTION_CHECKS = {
    parliament = true,
    board = true,
    synod = true,
    clans = true,
    none = true,
}

A.CONSTITUTION_BINDS = {
    now = true,
    pending_ratification = true,
}

-- Vanilla 9.00 encyclopedia page 20203 descriptions mapped via libraries/factions.xml.
-- Every row cites its page 20203 description id; inferred = true marks governance inferred
-- from STRAT_LEADERS where page 20203 describes history rather than internal constitution.
A.CONSTITUTIONS = {
    boron = { -- page 20203 id 1302 ("Queendom of Boron"); story_boron.xml {30253,610}
        government = "democratic monarchy",
        ruler_title = "Queen",
        ruler_holder = "Queen Polypheides",
        decides_war_peace = "the elected Boron Parliament",
        commits_fleets = "Parliament through the Royal Boron Navy",
        check = "parliament",
        check_body = "the Boron Parliament",
        binds = "pending_ratification",
        fleets = false,
        cite = "page 20203 id 1302; story_boron {30253,610}",
        inferred = false,
    },
    split = { -- page 20203 id 2002 ("Zyarth Patriarchy")
        government = "autocratic patriarchy",
        ruler_title = "High Patriarch",
        ruler_holder = "Patriarch Zyarth",
        decides_war_peace = "the High Patriarch",
        commits_fleets = "the High Patriarch directly",
        check = "none",
        check_body = "none (subordinate families obey the High Patriarch)",
        binds = "now",
        fleets = true,
        cite = "page 20203 id 2002",
        inferred = false,
    },
    freesplit = { -- page 20203 id 1602 ("Free Families")
        government = "confederation of autonomous families",
        ruler_title = "Family Patriarch",
        ruler_holder = "autonomous Family Patriarchs",
        decides_war_peace = "the council of Family Patriarchs",
        commits_fleets = "autonomous Family Patriarchs by clan consensus",
        check = "clans",
        check_body = "the autonomous Split families",
        binds = "pending_ratification",
        fleets = false,
        cite = "page 20203 id 1602",
        inferred = false,
    },
    court = { -- page 20203 id 1802 ("Court of Curbs")
        government = "matriarchal council of Curbs",
        ruler_title = "High Curb",
        ruler_holder = "the Court of Curbs",
        decides_war_peace = "the Court of Curbs",
        commits_fleets = "the Court of Curbs",
        check = "clans",
        check_body = "the assembly of Curbs",
        binds = "pending_ratification",
        fleets = false,
        cite = "page 20203 id 1802",
        inferred = false,
    },
    fallensplit = { -- page 20203 id 1702 ("Fallen Families")
        government = "nomadic warbands",
        ruler_title = "Warband Captain",
        ruler_holder = "independent warband captains",
        decides_war_peace = "each warband captain independently",
        commits_fleets = "each warband captain for their own ships",
        check = "clans",
        check_body = "no central authority; rival warbands",
        binds = "pending_ratification",
        fleets = false,
        cite = "page 20203 id 1702",
        inferred = false,
    },
    argon = { -- page 20203 id 202 ("Argon Federation"); inferred from STRAT_LEADERS
        government = "federal democracy",
        ruler_title = "President",
        ruler_holder = "the Federal President",
        decides_war_peace = "the Federal Government and Senate",
        commits_fleets = "the Federal Government through Argon High Command",
        check = "parliament",
        check_body = "the Federal Senate",
        binds = "pending_ratification",
        fleets = false,
        cite = "page 20203 id 202; inferred from STRAT_LEADERS",
        inferred = true,
    },
    antigone = { -- page 20203 id 302 ("Antigone Republic")
        government = "representative republic",
        ruler_title = "Chancellor",
        ruler_holder = "the Republic's elected representatives",
        decides_war_peace = "the Antigone Senate and sector representatives",
        commits_fleets = "the Antigone Senate through Republic Command",
        check = "parliament",
        check_body = "the Antigone Senate",
        binds = "pending_ratification",
        fleets = false,
        cite = "page 20203 id 302",
        inferred = false,
    },
    teladi = { -- page 20203 id 602 ("Teladi Company")
        government = "corporate oligarchy",
        ruler_title = "CEO",
        ruler_holder = "the Company CEO",
        decides_war_peace = "the CEO and Board of Directors",
        commits_fleets = "the Board of Directors and division Chairmen",
        check = "board",
        check_body = "the Board of Directors",
        binds = "pending_ratification",
        fleets = false,
        cite = "page 20203 id 602",
        inferred = false,
    },
    ministry = { -- page 20203 id 702 ("Ministry of Finance"); inferred from STRAT_LEADERS
        government = "bureaucratic ministry",
        ruler_title = "Minister of Finance",
        ruler_holder = "the Ministry Directorate",
        decides_war_peace = "the Ministry of Finance directorate",
        commits_fleets = "the Ministry fleet command under directorate approval",
        check = "board",
        check_body = "the Ministry directorate",
        binds = "pending_ratification",
        fleets = false,
        cite = "page 20203 id 702; inferred from STRAT_LEADERS",
        inferred = true,
    },
    paranid = { -- page 20203 id 402 ("Godrealm of the Paranid")
        government = "theocratic feudal monarchy",
        ruler_title = "Pontifex",
        ruler_holder = "Priest Emperor Xaar",
        decides_war_peace = "the Pontifex and High Synod of Priest Dukes",
        commits_fleets = "the Pontifex through the Priest Dukes",
        check = "synod",
        check_body = "the High Synod of Priest Dukes",
        binds = "pending_ratification",
        fleets = false,
        cite = "page 20203 id 402",
        inferred = false,
    },
    holyorder = { -- page 20203 id 502 ("Holy Order of the Pontifex")
        government = "zealot theocracy",
        ruler_title = "True Pontifex",
        ruler_holder = "the True Pontifex",
        decides_war_peace = "the True Pontifex",
        commits_fleets = "the True Pontifex directly",
        check = "none",
        check_body = "none (decrees of the True Pontifex)",
        binds = "now",
        fleets = true,
        cite = "page 20203 id 502",
        inferred = false,
    },
    holyorderfanatic = { -- page 20203 id 2602 ("Holy Order Faithful")
        government = "clandestine zealot order",
        ruler_title = "High Zealot",
        ruler_holder = "the Faithful's secret backers",
        decides_war_peace = "the Faithful's high-ranking backers",
        commits_fleets = "clandestine cells backed by anonymous donors",
        check = "synod",
        check_body = "the Faithful's high-ranking backers",
        binds = "pending_ratification",
        fleets = false,
        cite = "page 20203 id 2602",
        inferred = false,
    },
    trinity = { -- page 20203 id 2302 ("Realm of the Trinity")
        government = "unified theocratic triumvirate",
        ruler_title = "Trinity of Pontifices",
        ruler_holder = "the Trinity of Pontifices",
        decides_war_peace = "the Trinity of Pontifices in conclave",
        commits_fleets = "the Trinity of Pontifices jointly",
        check = "synod",
        check_body = "the Sacrosanct Conclave and Trinity of Pontifices",
        binds = "pending_ratification",
        fleets = false,
        cite = "page 20203 id 2302",
        inferred = false,
    },
    alliance = { -- page 20203 id 802 ("Alliance of the Word"); inferred from STRAT_LEADERS
        government = "scholarly council",
        ruler_title = "Senior Archivist",
        ruler_holder = "the Council of Scholars",
        decides_war_peace = "the Council of Scholars",
        commits_fleets = "the Council of Scholars (defensive forces only)",
        check = "board",
        check_body = "the Council of Scholars",
        binds = "pending_ratification",
        fleets = false,
        cite = "page 20203 id 802; inferred from STRAT_LEADERS",
        inferred = true,
    },
    hatikvah = { -- page 20203 id 902 ("Hatikvah Free League"); inferred from STRAT_LEADERS
        government = "free trade league",
        ruler_title = "League Representative",
        ruler_holder = "the Hatikvah Free League council",
        decides_war_peace = "the League's council of captains",
        commits_fleets = "the League's council",
        check = "board",
        check_body = "the League's council",
        binds = "pending_ratification",
        fleets = false,
        cite = "page 20203 id 902; inferred from STRAT_LEADERS",
        inferred = true,
    },
    terran = { -- page 20203 id 3002 ("Terran Protectorate")
        government = "militarized protectorate",
        ruler_title = "Commander of High Command",
        ruler_holder = "Terran High Command",
        decides_war_peace = "Terran High Command and the Terran government",
        commits_fleets = "Terran High Command",
        check = "parliament",
        check_body = "Terran High Command and the Terran government",
        binds = "pending_ratification",
        fleets = false,
        cite = "page 20203 id 3002",
        inferred = false,
    },
    pioneers = { -- page 20203 id 2902 ("Segaris Pioneers")
        government = "frontier charter republic",
        ruler_title = "Chief Magistrate",
        ruler_holder = "the Segaris Pioneers Directorate",
        decides_war_peace = "the Pioneer Directorate (reliant on Terran support)",
        commits_fleets = "the Pioneer Directorate",
        check = "board",
        check_body = "the Pioneer Directorate",
        binds = "pending_ratification",
        fleets = false,
        cite = "page 20203 id 2902",
        inferred = false,
    },
    buccaneers = { -- page 20203 id 2402 ("Duke's Buccaneers")
        government = "pirate duchy",
        ruler_title = "Pirate Duke",
        ruler_holder = "the Pirate Duke",
        decides_war_peace = "the Pirate Duke",
        commits_fleets = "the Pirate Duke and Buccaneer admiralty",
        check = "none",
        check_body = "none (absolute oath to the Pirate Duke)",
        binds = "now",
        fleets = true,
        cite = "page 20203 id 2402",
        inferred = false,
    },
    scaleplate = { -- page 20203 id 1002 ("Scale Plate Pact")
        government = "pirate pact",
        ruler_title = "Pact Boss",
        ruler_holder = "fractious Pact captains",
        decides_war_peace = "loose agreement among Pact bosses",
        commits_fleets = "individual Pact raiders",
        check = "clans",
        check_body = "rival Pact captains",
        binds = "pending_ratification",
        fleets = false,
        cite = "page 20203 id 1002",
        inferred = false,
    },
    loanshark = { -- page 20203 id 3302 ("Vigor Syndicate")
        government = "criminal syndicate",
        ruler_title = "Syndicate Boss",
        ruler_holder = "syndicate bosses (no single identifiable leader)",
        decides_war_peace = "the Vigor Syndicate's inner bosses",
        commits_fleets = "syndicate enforcer crews",
        check = "clans",
        check_body = "rival syndicate bosses",
        binds = "pending_ratification",
        fleets = false,
        cite = "page 20203 id 3302",
        inferred = false,
    },
    scavenger = { -- page 20203 id 3202 ("Riptide Rakers")
        government = "salvage collective",
        ruler_title = "Salvage Elder",
        ruler_holder = "loose collective of Riptide Rakers",
        decides_war_peace = "informal collective consensus (non-military)",
        commits_fleets = "none (no organised military)",
        check = "clans",
        check_body = "local salvage crews",
        binds = "pending_ratification",
        fleets = false,
        cite = "page 20203 id 3202",
        inferred = false,
    },
    yaki = { -- page 20203 id 2802 ("Yaki")
        government = "splintered pirate clans",
        ruler_title = "Clan Boss",
        ruler_holder = "fragmented Yaki clan leaders",
        decides_war_peace = "individual Yaki clans",
        commits_fleets = "individual Yaki raiders",
        check = "clans",
        check_body = "splintered Yaki clans",
        binds = "pending_ratification",
        fleets = false,
        cite = "page 20203 id 2802",
        inferred = false,
    },
    kaori = { -- page 20203 id 3602 ("Quettanauts")
        government = "decentralised barter collective",
        ruler_title = "Exchange Speaker",
        ruler_holder = "decentralised Quettanaut communities",
        decides_war_peace = "decentralised community consensus",
        commits_fleets = "local self-defence vessels",
        check = "clans",
        check_body = "decentralised barter communities",
        binds = "pending_ratification",
        fleets = false,
        cite = "page 20203 id 3602",
        inferred = false,
    },
}

local function normFac(fac)
    if fac == nil then return "" end
    return tostring(fac):lower():gsub("^%s+", ""):gsub("%s+$", "")
end

function A.FactionConstitution(fac)
    local id = normFac(fac)
    local row = id ~= "" and A.CONSTITUTIONS[id] or nil
    if type(row) ~= "table" then return nil end
    local copy = { fac = id }
    for k, v in pairs(row) do copy[k] = v end
    return copy
end

function A.FactionConstitutionKeys()
    local keys = {}
    for k in pairs(A.CONSTITUTIONS) do keys[#keys + 1] = tostring(k) end
    table.sort(keys)
    return keys
end

local REQ_STR = {
    "government", "ruler_title", "ruler_holder",
    "decides_war_peace", "commits_fleets", "check_body", "cite",
}

function A.ConstitutionValidateRow(fac, row)
    if type(fac) ~= "string" or fac == "" then return false, "missing faction id" end
    if type(row) ~= "table" then return false, "row not a table" end
    for _, field in ipairs(REQ_STR) do
        if type(row[field]) ~= "string" or row[field] == "" then
            return false, "missing or empty " .. field
        end
    end
    if not A.CONSTITUTION_CHECKS[row.check] then
        return false, "invalid check '" .. tostring(row.check) .. "'"
    end
    if not A.CONSTITUTION_BINDS[row.binds] then
        return false, "invalid binds '" .. tostring(row.binds) .. "'"
    end
    if type(row.fleets) ~= "boolean" then
        return false, "fleets must be boolean"
    end
    if type(row.inferred) ~= "boolean" then
        return false, "inferred must be boolean"
    end
    local cite = row.cite:lower()
    if not (cite:find("page 20203", 1, true) or cite:find("inferred", 1, true)) then
        return false, "citation must name 'page 20203' or 'inferred'"
    end
    return true
end

function A.ConstitutionCouncilBlock(fac)
    if A.CONSTITUTION_CFG and A.CONSTITUTION_CFG.councilPrompt == false then return nil end
    local c = A.FactionConstitution(fac)
    if not c then return nil end
    if c.binds == "now" then
        return "\nCONSTITUTION (" .. c.government .. "): " .. c.ruler_title .. " (" .. c.ruler_holder
            .. ") holds direct authority. Decisions: " .. c.decides_war_peace
            .. " decides war, peace and treaties; " .. c.commits_fleets
            .. " commits fleets (check: " .. c.check_body
            .. "). A direct ruling binds now through this validated council lane."
    end
    return "\nCONSTITUTION (" .. c.government .. "): " .. c.ruler_title .. " (" .. c.ruler_holder
        .. ") reigns under check (" .. c.check_body .. "). Decisions: " .. c.decides_war_peace
        .. " decides war, peace and treaties; " .. c.commits_fleets
        .. " commits fleets. A ruler's personal word is a pledge pending ratification until this council or realm decision lane carries it."
end

function A.ConstitutionCommitment(fac, role, stage)
    local c = A.FactionConstitution(fac)
    if not c then return nil end
    local r = normFac(role)
    local st = normFac(stage ~= nil and stage or "proposed")
    if st == "executed" or (r == "head of state" and c.binds == "now") then
        local label = (st == "executed")
            and ("bound (executed - " .. c.decides_war_peace .. ")")
            or "bound (sovereign decree - dispatched to realm decision lane)"
        return {
            status = "bound",
            binds = c.binds,
            check = c.check,
            check_body = c.check_body,
            label = label,
        }
    end
    return {
        status = "pending_ratification",
        binds = c.binds,
        check = c.check,
        check_body = c.check_body,
        label = "pending ratification (" .. c.check_body .. ")",
    }
end

if DebugError then DebugError("[AICHAT][CONSTITUTION] aic_constitution.lua loaded") end
