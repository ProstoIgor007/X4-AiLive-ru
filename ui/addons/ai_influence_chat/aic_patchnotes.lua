-- aic_patchnotes.lua - WHATSNEW-1 (Ken 2026-11-26: "a cool organized easy to read hype train version of the updated patch
-- information ... only patch notes that the PLAYERS would care about"; "make sure it tells the user what version they are on as
-- well, like a version comparison and release dates"). The words the WHAT'S NEW page shows (aic_whatsnew.lua draws them):
--   A.AILIVE_VERSION / A.AILIVE_RELEASED - the release this install is (the release prep script writes both when an RC is cut)
--   A.PATCH_NOTES - newest first; each release: its name, date, ONE headliner, themed groups of { hook, line }, what is fresh in
--   the build (built, not yet seen in play - the RC notes' "Built, waiting to be seen"), and one line for every fix and speed-up.
-- Player-facing only: no gate, file, build or engine words - those fold into "Plus various bug fixes and performance improvements."
-- Only what has been seen working in game is a headliner or a hook; the rest is FRESH IN THIS BUILD. Pure version helpers below.
-- Gate: tools/whatsnewgate_test.py. ASCII only in every literal.

AI_Influence = AI_Influence or {}
local A = AI_Influence

A.AILIVE_VERSION = "3.8.6-rc.1"
A.AILIVE_RELEASED = "2026-12-22"
A.AILIVE_RELEASES_URL = "github.com/KennyG1990/AiLive/releases"
A.AILIVE_RELEASES_API = "https://api.github.com/repos/KennyG1990/AiLive/releases?per_page=10"
A.PATCH_FIXES_LINE = "Plus various bug fixes and performance improvements."
A.DISCORD_INVITE = "https://discord.gg/DqNxDNwwJ2"   -- 890 (Ken 2026-11-26: "add the discord invite button into the UI")

-- group icons: the hub's own tab icons (libraries/icons.xml), so every one exists
A.PATCH_ICON = { governors = "aic_tab_government", diplomacy = "aic_tab_dossier", hub = "aic_tab_settings", fleet = "aic_tab_fleet",
    officers = "aic_tab_corps", spies = "aic_tab_intel", news = "aic_tab_news", deals = "aic_tab_influence", start = "aic_tab_inbox" }

A.PATCH_NOTES = {
    { ver = "3.8.6-rc.1", name = "Love takes time", date = "2026-12-22",
      head = { title = "Nobody forgets, and love is earned",
               line = "Your people keep everything you say to each other for the whole campaign, and recall it when it fits. Courting"
                   .. " someone means knowing them, earning their trust and finding out what makes them feel loved. Then you ask, and they answer." },
      groups = {
        { title = "ROMANCE", icon = "officers", items = {
            { hook = "Ask them.", line = "Tell one of your own people what you feel, in your own words. They answer for themselves, and it can be no." },
            { hook = "Step by step.", line = "From courting to together to engaged to married. A stranger will not marry you, and saying you are married does not make it so." },
            { hook = "Everyone is someone.", line = "They have their own hearts and their own idea of love. Nobody tells you what that is: you learn it by talking with them." },
            { hook = "Not a secret.", line = "Your crew knows when you are married, and to whom." },
            { hook = "At your pace.", line = "SETTINGS > SOCIAL > CONVERSATION sets how love works and how long it takes, or switches it off." } } },
        { title = "MEMORY", icon = "diplomacy", items = {
            { hook = "Kept for good.", line = "What you say to each other is no longer cleared away. Ask about something from long ago and they can tell you." },
            { hook = "Found by meaning.", line = "They recall what fits the moment, even when you use other words." } } },
        { title = "YOUR CREW", icon = "fleet", items = {
            { hook = "They know each other as people.", line = "Who is a friend, who they work well with, and who gets on their nerves." },
            { hook = "Easier to write.", line = "A crew member's past is now six short openings to finish, or a ready-made past to start from." },
            { hook = "Kindness lands.", line = "Say something meant for them, not for their post, and they hear it, in whatever words you choose." },
            { hook = "A favour is still a favour.", line = "Asking for money or a secret in loving words is judged like any other request." } } },
        { title = "THE WAR", icon = "news", items = {
            { hook = "They know the odds.", line = "Captains of other realms see who is on their scanners before they choose to fight, hold or withdraw, and each has a character of his own." } } },
      },
      fresh = { "Your captains act on real fights only, and count the enemy ships correctly.", "With the regulations off, a promotion you order stands.",
                "An insult leaves its mark, and someone you court while married may well mention it.",
                "Traders and miners move their work to a safer sector when there is fighting, and go back when it is quiet.",
                "A warship at rest may go to escort one of your ships that is attacked.", "Salvage captains can go for a wreck on their own after a battle.",
                "A private conversation with someone you are courting or married to, on your own model. Off by default, in SETTINGS." } },
    { ver = "3.8.5-rc.1", name = "A crew of your own", date = "2026-12-19",
      head = { title = "Name your companions and write their past",
               line = "Anyone in your service can be your wingman, your right hand, a friend, family or a rival. Give them a nature and a past of"
                   .. " your own writing, and they talk to you as who they are. Memories now read like something a person remembers." },
      groups = {
        { title = "COMPANIONS", icon = "officers", items = {
            { hook = "Anyone in your service.", line = "WORLD > YOUR PEOPLE finds your captains and crew by name, post or ship. Pick one and open their file." },
            { hook = "What they are to you.", line = "Name them your wingman, right hand, friend, family or rival, and they speak to you that way from then on." },
            { hook = "Their nature.", line = "Give a companion up to three traits and a line about them." },
            { hook = "Their past, by your hand.", line = "Write up to five lines of where they come from and how you met. Leave a choice open with 'you pick' and FILL THE BLANKS drafts the rest for you to apply or discard." },
            { hook = "A past, never an order.", line = "A line that would bind them to you instead of telling their past is set aside and marked." },
            { hook = "A limit you choose.", line = "SETTINGS > SOCIAL > CONVERSATION sets how many companions you keep, and switches written pasts on or off." } } },
        { title = "CONVERSATIONS", icon = "diplomacy", items = {
            { hook = "Shipmates know each other.", line = "People aboard the same ship or in the same wing know who serves beside them and who leads." },
            { hook = "Personal talk stays personal.", line = "An invitation or a question about a friend is answered as one, not as an order." },
            { hook = "Memories in plain words.", line = "What someone remembers of you reads like a memory, and says how long ago it was." },
            { hook = "Duty apart from memory.", line = "A captain's recent reports are briefed as duty, apart from what they remember of you." } } },
        { title = "FIXES", icon = "hub", items = {
            { hook = "Payments on the books.", line = "AiLive payments show in the game's Transaction Log with what they were for." },
            { hook = "Quicker judgement.", line = "With Player2, quick yes-or-no readings use Player2's own decision service by default." } } },
      },
      fresh = { "Bonds and memories no longer fade with time or SETA.", "What you go through together builds closeness.",
                "A companion can be your beloved, in words and feeling only.", "THEIR FILE on the channel opens the file of whoever you are speaking with." } },
    { ver = "3.8.4-rc.1", name = "Realms that fight back", date = "2026-12-11",
      head = { title = "Other realms defend what they hold",
               line = "Captains of other realms go after the hostiles in their sectors, near or far, and pull back from fights they cannot win."
                   .. " Station managers call on their realm for protection, and your own captains report straight." },
      groups = {
        { title = "A LIVING GALAXY", icon = "news", items = {
            { hook = "They hunt.", line = "Another realm's captain can choose to go after hostiles in his sector, even far across it, and his ship flies to the fight." },
            { hook = "They pull back.", line = "A captain who judges a sector lost can withdraw his ship from it." },
            { hook = "Calls for protection.", line = "A station manager under threat can call on his realm, and his realm sends ships. One call per sector, even after a load." },
            { hook = "Public denunciations.", line = "When a realm denounces another, the news carries it." } } },
        { title = "YOUR CAPTAINS", icon = "officers", items = {
            { hook = "Docked means docked.", line = "A captain berthed at a station says so, instead of claiming to be on approach." },
            { hook = "Honest morale.", line = "A captain whose crew is shaken or strained says so in a general report too, and corrects an earlier rosier claim." },
            { hook = "Told once.", line = "A damaged ship's condition is reported once, then again only when you ask." },
            { hook = "No phantom repairs.", line = "A captain docked at a yard tells you plainly that no repair has been arranged, instead of promising repair crews." },
            { hook = "Orders in words.", line = "Captains name their orders as the game does, such as Dock and Wait." } } },
        { title = "FIXES", icon = "hub", items = {
            { hook = "One order at a time.", line = "A new order from another realm's captain replaces his previous one, so a withdrawn ship does not fly back into the fight." },
            { hook = "Losses read right.", line = "Station managers no longer mistake a lost capital ship for a captured one when they weigh the news." } } },
      },
      fresh = { "A badly damaged captain asks your leave to go for repairs." } },
    { ver = "3.8.3-rc.1", name = "A galaxy that talks back", date = "2026-12-11",
      head = { title = "Other realms' captains act on their own, and the news says so",
               line = "When a captain of another realm acts on his own, the news reports what he did and why, in his own words."
                   .. " Plus station managers who quote their real wares and prices, and pilots who are honest about morale." },
      groups = {
        { title = "A LIVING GALAXY", icon = "news", items = {
            { hook = "Their own initiative.", line = "When another realm's captain holds a sector or answers an event on his own, the news carries it, with his reason in his own words." },
            { hook = "One story per event.", line = "Several pilots acting on the same event make one story, not one each." },
            { hook = "Your call.", line = "SETTINGS > SOCIAL > WORLD 'Hearing of their acts' chooses hails and news, news only, or neither." } } },
        { title = "CONVERSATIONS", icon = "officers", items = {
            { hook = "Real wares, real prices.", line = "Ask a station manager what the station sells and he names its actual wares, stock and price, and nothing it does not make." },
            { hook = "Honest morale.", line = "Ask your pilots, small-craft and civilian crews included, how morale is, and they tell you how it really is." } } },
        { title = "FIXES", icon = "hub", items = {
            { hook = "Production favors are real.", line = "A station manager's favor sets real stock aside for the ship you stand aboard, and creates nothing." },
            { hook = "Seats lost while away.", line = "A governorship lost while you were away now shows in the governor's own log." },
            { hook = "Tabs after a load.", line = "Clearing an AiLive Logbook tab right after loading a save now works." } } },
      },
      fresh = { "A captain of another realm who acts in your sector hails you himself to say what he did and why.",
                "A captain no longer offers an escort class she has no ship for.",
                "Officers' records, long histories and council meetings are spread over many frames, for fewer stutters." } },
    { ver = "3.8.2-rc.1", name = "A logbook of your own", date = "2026-12-10",
      head = { title = "AiLive reports get their own Logbook tabs",
               line = "Reports leave the Messages inbox, which cannot be cleared, for AiLive tabs in your Logbook sorted by subject."
                   .. " Plus governors who send a miner to prospect, and who tell you when a seat is lost." },
      groups = {
        { title = "REPORTS", icon = "news", items = {
            { hook = "A tab for each subject.", line = "The AILIVE button in your Logbook opens government, military, news, economy and personnel tabs, with unread counts." },
            { hook = "Easy to read.", line = "An unread report marks only its title; the text stays readable." },
            { hook = "Your call.", line = "SETTINGS > OTHER > COMMS chooses where reports go: AiLive tabs, the Logbook, or Messages as before." } } },
        { title = "GOVERNORS", icon = "governors", items = {
            { hook = "Prospecting.", line = "A governor sends one of his station's miners to prospect for the ore his stations need, with the probes it carries." },
            { hook = "You come first.", line = "An urgent order of yours replaces his, and once you cancel his prospect he does not send it again for an hour." },
            { hook = "Seats can be lost.", line = "If a governed station is destroyed, captured or left without a manager, you are told the governorship has lapsed." } } },
        { title = "FIXES", icon = "hub", items = {
            { hook = "Smoother replies.", line = "Reply traffic is now spread across frames, so many replies arriving at once no longer stall the game." },
            { hook = "Clean names.", line = "Faction names no longer show stray colour codes in reports and conversations." },
            { hook = "Proper titles.", line = "A governor's reports always carry his name or title, never a blank placeholder." } } },
      },
      fresh = { "Clear a whole AiLive tab with two clicks, and show a report's ship or station on the map.",
                "A prospecting miner deploys its probes, then returns to mining when the field is found or after 45 minutes." } },
    { ver = "3.8.1-rc.1", name = "Ships for hire", date = "2026-12-09",
      head = { title = "Hire a captain's own warship",
               line = "Ask a warship captain for an escort: she checks what is free, quotes a price and sends her own ship."
                   .. " Plus governors who tend your stations, and a game that is ready seconds after a save loads." },
      groups = {
        { title = "DEALS", icon = "deals", items = {
            { hook = "Escort by conversation.", line = "Ask a patrol captain to guard one of your ships; she offers her own ship or a free patrol at a price you confirm." },
            { hook = "Honest from the first word.", line = "She checks what is free as soon as you open the channel and does not promise a ship she has not got." },
            { hook = "Terms up front.", line = "Nothing is charged until the escort is sent. Cancelling keeps a 20% retainer; a recall by her command refunds the unused time." },
            { hook = "Off means off.", line = "With escort charters switched off in SETTINGS, no captain takes your money for one." } } },
        { title = "GOVERNORS", icon = "governors", items = {
            { hook = "Stations put right.", line = "A governor fixes what he can at your stations, such as switching cargo-drone supply on, within the allowance you set." },
            { hook = "Only what was done.", line = "His report says what he actually did, not what he meant to do." },
            { hook = "Your call.", line = "SETTINGS > ECONOMIC > GOVERNORS sets how far he may act and his daily allowance." } } },
        { title = "SPEED", icon = "hub", items = {
            { hook = "Ready in seconds.", line = "After a save loads, your officers, inbox and world state are back in seconds instead of over several minutes." },
            { hook = "A gentler start.", line = "The slowdown in the first minutes after a load is smaller, and idle background checks sleep until something changes." } } },
      },
      fresh = { "Council offensives muster real fleets and strike.",
                "Realm convoys take escorts from their own realm through danger.",
                "Police, pirates and intercepts honour a safe-passage pass; a refund the realm cannot pay at once is paid later.",
                "Your officers are held to what they say they are doing.",
                "Jev, an optional second reader of what you attempt, has its own tab in SETTINGS." } },
    { ver = "3.8.0-rc.1", name = "Their own people", date = "2026-12-08",
      head = { title = "Your crew remember where they come from",
               line = "A Split in your service is a Split: proud, quick to anger, and the life story they tell is of their own"
                   .. " people. Plus safe passage you can buy by talking, and replies you can say with one key." },
      groups = {
        { title = "YOUR OFFICERS", icon = "officers", items = {
            { hook = "Born to it.", line = "Your own crew take the temperament of their race and know what they are by birth - a Teladi of yours counts the profit." },
            { hook = "A story of their own.", line = "Officers you hail from the CORPS board get a life story from their own people." },
            { hook = "Say it with a key.", line = "Type 1, 2 or 3 in the channel to say that suggested line. SETTINGS can turn it off." },
            { hook = "Crew never bill you.", line = "Your own officers and crew never ask you for payment." } } },
        { title = "DEALS", icon = "deals", items = {
            { hook = "Safe passage, by talking.", line = "Agree a safe-passage pact in conversation and pay for it once, to the realm that grants it." } } },
        { title = "MEMORY THAT KEEPS", icon = "hub", items = {
            { hook = "Lost memories come back.", line = "Records the game dropped from a save are restored from the mod's own backup." },
            { hook = "A smaller backup.", line = "The backup journal stays compact instead of growing without end." },
            { hook = "Honours stay put.", line = "Honours, ranks and service history are kept as earned and no longer rewritten after a load." } } },
      },
      fresh = { "Escort charters: hire a warship to guard your ship in conversation (setting on SETTINGS).",
                "Council offensives muster real fleets and strike.",
                "Realm convoys take escorts from their own realm through danger.",
                "Police, pirates and intercepts honour a safe-passage pass; a refund the realm cannot pay at once is paid later.",
                "Your officers are held to what they say they are doing.",
                "Jev, an optional second reader of what you attempt, has its own tab in SETTINGS." } },
    { ver = "3.7.2-rc.1", name = "Honest receipts", date = "2026-11-30",
      head = { title = "What was paid, what was seen, what was said",
               line = "Realm trade deliveries now record what the buyer really paid, officers report only on enemies you have"
                   .. " actually observed, and realms no longer turn a gift into a grievance." },
      groups = {
        { title = "THE REALMS", icon = "diplomacy", items = {
            { hook = "Paid at docking.", line = "A realm's trade delivery records the money the buyer really paid when the freighter docked." },
            { hook = "Gifts are gifts.", line = "No realm denounces anyone for receiving a warship it gave, for a defence or trade pact, or for a peace paid for." },
            { hook = "Councils that sit.", line = "A council called into session over an event really sits; a ruler's binding decree is not taken as refused when the council only waits." },
            { hook = "The right name.", line = "When neighbours draw together against a rising power, the news names the realm that actually spoke out." } } },
        { title = "YOUR OFFICERS", icon = "officers", items = {
            { hook = "Reports from what you know.", line = "An officer's report no longer sizes up an enemy you have never observed." },
            { hook = "Memories that fit.", line = "Characters no longer bring up unrelated memories when nothing they remember bears on what you said." } } },
      },
      fresh = { "Ending a blockade no longer cancels a guard's other orders.",
                "A test tool that could create ships was removed from the release." } },
    { ver = "3.7.1-rc.1", name = "Honest trade", date = "2026-11-30",
      head = { title = "Trade deals that can really be delivered",
               line = "Realms now strike deals only between stations a freighter can actually reach, and a freighter that"
                   .. " reaches a buyer who cannot pay yet waits and tries again before the delivery fails." },
      groups = {
        { title = "THE REALMS", icon = "diplomacy", items = {
            { hook = "Only reachable partners.", line = "A deal between two stations with no route between them is never struck; a pact that cannot ship says why and lapses." },
            { hook = "Blockades listen.", line = "Switching blockades to rivals only stops turning back allies at once, and ending one leaves other operations' orders alone." } } },
        { title = "THE STATIONS", icon = "deals", items = {
            { hook = "Stock set aside.", line = "A station manager's production favour now sets real stock aside for you for two hours instead of creating goods." } } },
      },
      fresh = { "Councils remember their recent spending across a reload.",
                "A test command left in the previous release no longer works for players." } },
    { ver = "3.7.0-rc.1", name = "Real ships, real deals", date = "2026-11-30",
      head = { title = "Trade travels on real freighters",
               line = "When two realms strike a trade deal, a real freighter now loads the goods at the seller's station and"
                   .. " flies them to the buyer, and the deal is paid when they arrive. Nothing moves by itself any more." },
      groups = {
        { title = "THE REALMS", icon = "diplomacy", items = {
            { hook = "Blockades.", line = "A realm can shut a rival out of its richest sector: its warships stand guard and turn back the rival's miners and freighters, and the realm that was shut out takes it as a grievance." },
            { hook = "Deals that make sense.", line = "Realms only bargain between a station that really sells the goods and one that really wants to buy them." },
            { hook = "A deal can fail.", line = "If no freighter can carry it or the seller stops selling, the deal lapses and the news says why." },
            { hook = "Councils meet when it matters.", line = "A realm's council calls itself into session when something big happens to it, and its captains in the sector hold their post and fight." } } },
        { title = "THE HUB", icon = "hub", items = {
            { hook = "Your settings.", line = "POLITICAL > COUNCILS: Realms blockade rich sectors. OTHER > CONNECTION: Send error reports to the author (OFF unless you turn it on)." } } },
      },
      fresh = { "A realm's trade freighters are real ships on the map, with the deal's cargo really aboard." } },
    { ver = "3.6.0-rc.1", name = "The world lives", date = "2026-11-29",
      head = { title = "The galaxy acts on its own",
               line = "Your officers, every realm's council and the station managers who see it now react to what happens without"
                   .. " being asked - each act is real in the game and reported, and one realm's act sets off the next." },
      groups = {
        { title = "YOUR CAPTAINS", icon = "officers", items = {
            { hook = "Under fire, they answer.", line = "When one of your ships comes under attack, nearby officers decide for themselves to engage the attackers, and their ships really do." },
            { hook = "Your word stays yours.", line = "An officer acting on his own never makes a diplomatic move in your name and never appoints anyone in your service." } } },
        { title = "THE REALMS", icon = "diplomacy", items = {
            { hook = "Councils answer each other.", line = "A realm that is sanctioned, raided or wronged can publicly denounce the one who did it, and the denounced council must convene and answer." },
            { hook = "Operations in phases.", line = "Realms send their own warships on multi-step operations - reconnaissance, strike, consolidation - each phase holding its post before the next." },
            { hook = "Weighing a war.", line = "Councils and officers judge a war by five factors - cohesion, timing, terrain, command and supply - from what they really know." } } },
        { title = "THE HUB", icon = "hub", items = {
            { hook = "Your settings.", line = "SETTINGS > SOCIAL > WORLD: Independent initiative and Who acts on events. MILITARY > AI FORCES: Realm military operations." } } },
      },
      fresh = { "Realms that fear a rising power murmur, air grievances and form a named coalition over days, each step in the news.",
                "Station managers of other realms react to events in their sector.",
                "Czech, Polish and other accented letters show in the dashboard and the news pop-up.",
                "Officers who have read The Art of War frame their briefings in its terms." } },
    { ver = "3.5.2-rc.1", name = "Stopped and searched", date = "2026-11-29",
      head = { title = "Traffic stops hold",
               line = "Order a stop under your laws and a patrol leaves its post, halts the freighter, searches it and returns to its post,"
                   .. " and its officer reports what really happened." },
      groups = {
        { title = "YOUR CAPTAINS", icon = "officers", items = {
            { hook = "Stopped and searched.", line = "With stops switched on in SETTINGS, an escort sent to stop a freighter now makes the stop instead of being called back at once, then rejoins its post." },
            { hook = "Told as it happened.", line = "A stop that loses its target says so; a ship sent away for a stop is not reported as having its escort order cancelled." } } },
        { title = "UNDER THE HOOD", icon = "hub", items = {
            { hook = "Quieter, steadier.", line = "Ships on mod orders keep their notes, carrier orders load cleanly, and the workforce scan and other ships' hacks no longer flood the game log." } } },
      },
    },
    { ver = "3.5.1-rc.1", name = "Plainly said", date = "2026-11-28",
      head = { title = "The simple hub says how things stand",
               line = "The simple REALMS page tells you how each realm's wars are going, and TODAY says whether people settle where you are,"
                   .. " what you have banned and what your ships earned this week." },
      groups = {
        { title = "YOUR CAPTAINS", icon = "officers", items = {
            { hook = "On its way means on its way.", line = "Send a ship somewhere while it is escaping a fight and its officer no longer reports the move as cancelled while the ship is in fact under way." },
            { hook = "Understood across the board.", line = "Councils, governors, station managers, spies, exams and appointments now read a clipped or loosely worded answer for what was meant, and ask again rather than guess." } } },
        { title = "AN EASIER HUB", icon = "hub", items = {
            { hook = "How their wars are going.", line = "Pick a realm on the simple REALMS page: winning, bleeding or evenly fought, and against whom." },
            { hook = "Workers, laws and prizes.", line = "TODAY says whether people settle where you are and what you have banned; FLEET names the latest ship that struck its colours to you." } } },
      },
    },
    { ver = "3.5.0-rc.1", name = "Counting the cost", date = "2026-11-28",
      head = { title = "Every loss on the books",
               line = "INFLUENCE > THE LEDGER keeps each side's losses in the wars you know of - warships, stations and freighters -"
                   .. " so you can see who is really winning before you pick a side." },
      groups = {
        { title = "YOUR STATIONS", icon = "deals", items = {
            { hook = "What they earned.", line = "POWER > TRADE shows what your ships and stations earned over the last seven days, what they traded most and which inputs a station is waiting on. Turn it off under ECONOMIC > YOUR STATIONS." },
            { hook = "Workers come and go.", line = "GOVERNMENT > A PLACE YOU HOLD shows how attractive the sector is to settle, the labour policy, who arrived and who left, and what is driving them away." } } },
        { title = "YOUR CAPTAINS", icon = "officers", items = {
            { hook = "Understood the first time.", line = "A captain's short answer that comes back clipped or loosely worded is now read for what he meant, and an answer that names no clear choice is asked again rather than guessed." } } },
        { title = "AN EASIER HUB", icon = "hub", items = {
            { hook = "Your week in one line.", line = "The simple TODAY page sums what your ships and stations earned this week." } } },
      },
    },
    { ver = "3.4.1-rc.1", name = "Know the ground", date = "2026-11-28",
      head = { title = "See where a realm is hard pressed",
               line = "Open a realm on the DOSSIER and THEIR SPACE lists the sectors you know of theirs: critical, contested, border"
                   .. " or core. Their councils, governors and admirals weigh the same map when they decide." },
      groups = {
        { title = "YOUR FLEET", icon = "fleet", items = {
            { hook = "All three means all three.", line = "Tell an admiral that all three ships escort you after a patrol, and the ship on patrol gets its escort too." },
            { hook = "Belay means belay.", line = "Give a new order in the middle of an operation and the steps still waiting from the old one are cancelled, not left hanging." } } },
        { title = "AN EASIER HUB", icon = "hub", items = {
            { hook = "Hard pressed, at a glance.", line = "The simple realm view names the critical and contested sectors you know of." } } },
      },
    },
    { ver = "3.4.0-rc.1", name = "Operations in motion", date = "2026-11-27",
      head = { title = "Give one order, watch it unfold",
               line = "Tell an admiral: scout that sector, once they are there patrol it, when the patrol is done come back and escort"
                   .. " me. Each step waits for the one before it really ends - and FLEET > OPERATION shows every phase as it happens." },
      groups = {
        { title = "YOUR FLEET", icon = "fleet", items = {
            { hook = "Patrols that end on time.", line = "A patrol you time ends when its time is served, even if the ship fights along the way." },
            { hook = "No blind jumps.", line = "Order a scout into a sector nobody has charted and your officer says so before agreeing - nothing flies off to nowhere." },
            { hook = "Your chain of command commands.", line = "A pilot you seat in the chain of command acts as an officer and can delegate, whatever ship they fly." } } },
        { title = "YOUR CREW", icon = "officers", items = {
            { hook = "Two captains, one swap.", line = "Type /swapcaptains with two ship id codes and both captains change ships by shuttle, for real." },
            { hook = "Told what to change.", line = "When an enlisted pilot cannot command a ship, the refusal names the setting that lets them." } } },
        { title = "AN EASIER HUB", icon = "hub", items = {
            { hook = "Your words stay put.", line = "Text you type in a conversation no longer vanishes before you send it." } } },
      },
      fresh = { "Construction sites remember the materials you sold them, and their managers can say so.",
                "Faction talks stay inside what their councils have decided.",
                "A capital ship with no cargo drones is told it cannot buy at a station without them.",
                "Councils no longer offer alliances or peace to realms that cannot answer." } },
    { ver = "3.3.0-rc.1", name = "By their own word", date = "2026-11-27",
      head = { title = "A commission by their own word",
               line = "Offer one of your civilian pilots a commission in conversation. They answer as themselves - accept, decline or ask"
                   .. " for time - and what they say is what happens." },
      groups = {
        { title = "YOUR CREW", icon = "officers", items = {
            { hook = "Civilians stay civilians.", line = "Your miners and traders stay out of every navy system - no officer's conscience, no clearances, no navy duties." } } },
        { title = "AN EASIER HUB", icon = "hub", items = {
            { hook = "A cleaner command bar.", line = "The top of the hub is one band: commander, credits and sector at a glance." },
            { hook = "Simplified, sharper.", line = "Idle ships fold away, TODAY shows what your fleet is doing and the enemies near it, and PEOPLE shows loyalty and character with a GIVE AN ORDER button." },
            { hook = "WHAT'S NEW.", line = "This page - what changed, the version you fly, and a button to check for a newer one." } } },
        { title = "COMMUNITY", icon = "news", items = {
            { hook = "The Discord, one press away.", line = "JOIN THE DISCORD on this page puts the invite on your clipboard." } } },
      },
      fresh = { "Allies who come to your defence when you are attacked.", "Governors seat captains on their own at review.",
                "Warships you sell or give can carry promises - and breaking them has consequences.",
                "Starving equipment docks post supply contracts, and their managers may call you about it.",
                "A partly kept supply contract is graded fairly.", "A newer release's notes shown here before you update." } },
    { ver = "3.2.0-rc.1", name = "Governors at work, civilians at peace", date = "2026-11-26",
      head = { title = "Civilians are civilians",
               line = "Your miners, traders and builders fly outside the navy - no ranks, no medals, no military funerals. They follow"
                   .. " whichever fleet commander you put them under, and they join the navy only by taking a commission." },
      groups = {
        { title = "YOUR GOVERNORS", icon = "governors", items = {
            { hook = "Station drones on your word.", line = "Tell a governor to fit cargo drones to his stations - or let him see to it at his review." },
            { hook = "Your own governor does as you say.", line = "An order to a governor who serves you is carried out - no dice." } } },
        { title = "WAR AND DIPLOMACY", icon = "diplomacy", items = {
            { hook = "Peace on the record.", line = "A realm's dossier now shows the peace you made with them." } } },
      },
      fresh = { "Governors seat a captain from a ship's own crew.", "Drones you ordered arrive at the station.",
                "A friendly realm can pay a supply contract in advance." } },
    { ver = "3.1.0-rc.1", name = "Peace has a price", date = "2026-11-26",
      head = { title = "Buy your way out of a war",
               line = "Offer peace with reparations. A council may name its price - pay it in conversation, and the war is over." },
      groups = {
        { title = "A NEW START", icon = "start", items = {
            { hook = "A welcome for new saves.", line = "Choose how busy the galaxy is, how deep command goes, and Simplified or Classic." } } },
        { title = "AN EASIER HUB", icon = "hub", items = {
            { hook = "Simplified, complete.", line = "REALMS, PEOPLE, FLEET and SETTINGS join TODAY, with counts on the tabs." } } },
        { title = "YOUR FLEET", icon = "fleet", items = {
            { hook = "Break-off lines obeyed.", line = "The retreat lines you set are kept exactly, and your doctrine shows them as standing orders." } } },
        { title = "YOUR GOVERNORS", icon = "governors", items = {
            { hook = "Ship orders and the log.", line = "See what your governors ordered and did, on the GOVERNMENT page." } } },
      },
      fresh = { "A ceasefire follows a peace with you.", "A governor proposes a warship from a yard in his space.",
                "Supply contracts with money in advance." } },
    { ver = "3.0.9-rc.1", name = "A simpler way in", date = "2026-11-25",
      head = { title = "The Simplified interface",
               line = "A calmer hub beside Classic: TODAY shows what needs you, what changed since you looked, and who to talk to." },
      groups = {
        { title = "SPIES", icon = "spies", items = {
            { hook = "Rival spies steal real secrets.", line = "What an enemy agent takes is something you truly know." } } },
        { title = "AT THE TABLE", icon = "deals", items = {
            { hook = "Deals with real money.", line = "The other side knows its real treasury, you can type any sum, and a station can be traded for wares." } } },
        { title = "MESSAGES", icon = "news", items = {
            { hook = "Couriers in their own voice.", line = "A reply carried by ship comes back in the carrier's words." } } },
      },
      fresh = { "Realms bargain with each other over trade.", "Politics news once a day." } },
}

-- pure: "v3.2.0-rc.1" / "3.2.0" -> { 3, 2, 0, rc } (rc = nil for a full release) | nil when it does not parse
function A.PatchParse(tag)
    local s = tostring(tag or ""):gsub("^%s+", ""):gsub("%s+$", ""):gsub("^[vV]", "")
    local a, b, c, rest = s:match("^(%d+)%.(%d+)%.(%d+)(.*)$")
    if not a then return nil end
    local rc = nil
    if rest ~= "" then
        rc = rest:match("^%-[rR][cC]%.?(%d+)$")
        if not rc then return nil end
        rc = tonumber(rc)
    end
    return { tonumber(a), tonumber(b), tonumber(c), rc = rc }
end
-- pure: compare two tags -> -1 / 0 / 1 (an RC is below the full release of the same number) | nil when either does not parse
function A.PatchCompare(x, y)
    local p, q = A.PatchParse(x), A.PatchParse(y)
    if not p or not q then return nil end
    for i = 1, 3 do if p[i] ~= q[i] then return (p[i] < q[i]) and -1 or 1 end end
    local pr, qr = p.rc or math.huge, q.rc or math.huge
    if pr == qr then return 0 end
    return (pr < qr) and -1 or 1
end
-- pure: "3.2.0-rc.1" -> "3.2.0 RC1"
function A.PatchShow(tag)
    local p = A.PatchParse(tag)
    if not p then return tostring(tag or "") end
    return p[1] .. "." .. p[2] .. "." .. p[3] .. (p.rc and (" RC" .. p.rc) or "")
end
local MONTHS = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }
-- pure: "2026-11-26" or "2026-11-26T19:02:11Z" -> "Nov 26, 2026"
function A.PatchDate(d)
    local y, m, dd = tostring(d or ""):match("^(%d%d%d%d)%-(%d%d)%-(%d%d)")
    if not y then return nil end
    return (MONTHS[tonumber(m)] or m) .. " " .. tonumber(dd) .. ", " .. y
end
-- pure: the notes for a tag -> entry, index | nil
function A.PatchEntry(tag, notes)
    for i, e in ipairs(type(notes) == "table" and notes or A.PATCH_NOTES) do
        if A.PatchCompare(e.ver, tag) == 0 then return e, i end
    end
    return nil
end

-- pure: GitHub's releases list (decoded JSON array) -> the newest release that is not a draft, by version
-- -> { tag, name, date, url } | nil. A tag that does not parse is skipped, never guessed. fullOnly skips release candidates.
function A.PatchNewest(list, fullOnly)
    local best
    for _, r in ipairs(type(list) == "table" and list or {}) do
        if type(r) == "table" and r.draft ~= true then
            local p = A.PatchParse(r.tag_name)
            if p and not (fullOnly and p.rc) then
                if not best or A.PatchCompare(r.tag_name, best.tag) == 1 then
                    best = { tag = tostring(r.tag_name), name = tostring(r.name or ""), date = tostring(r.published_at or ""), url = tostring(r.html_url or "") }
                end
            end
        end
    end
    return best
end
-- pure: how many releases in the list are newer than `mine` (drafts and unparsed tags skipped)
function A.PatchBehind(list, mine)
    local n = 0
    for _, r in ipairs(type(list) == "table" and list or {}) do
        if type(r) == "table" and r.draft ~= true and A.PatchCompare(r.tag_name, mine) == 1 then n = n + 1 end
    end
    return n
end

-- ================================================================ 892 GITHUB NOTES, REARRANGED (Ken 2026-11-26: "can we ... have the
-- mod re arrange the text in the whats new panel so it reads the same as your proposed design"). A newer release's published notes
-- (the GitHub body) are rebuilt into the page's shape: the first "New" bullet is THE HEADLINER, the others become hooks under themed
-- groups (by their own words), "Built" becomes FRESH IN THIS BUILD, "Fixed" folds into the fixes line; install steps, settings
-- paths, links and markdown are dropped. Nothing is invented: every hook and line is the release's own text.

-- pure: any text -> ASCII the game's font can draw (dashes, quotes and ellipses spelled out; anything else dropped)
local FOLD = { ["\226\128\148"] = "-", ["\226\128\147"] = "-", ["\226\128\152"] = "'", ["\226\128\153"] = "'", ["\226\128\156"] = '"',
    ["\226\128\157"] = '"', ["\226\128\166"] = "...", ["\194\160"] = " ", ["\226\134\146"] = "->" }
function A.PatchAscii(s)
    s = tostring(s or "")
    for k, v in pairs(FOLD) do s = s:gsub(k, v) end
    return (s:gsub("[\128-\255]", ""))
end
-- pure: one markdown line -> plain text: links to their words, no bold/italic/code marks, no settings paths
local function plain(s)
    s = A.PatchAscii(s)
    s = s:gsub("%[([^%]]+)%]%b()", "%1")                       -- [words](url) -> words
    -- *SETTINGS > ... > "Row"*: the options go ("ON (default) or OFF."); a real sentence after the colon stays
    s = s:gsub("%*[^%*]-SETTINGS%s*>[^%*]-%*%s*:?%s*([^%.]*%.?)", function(after)
        if after:find("default", 1, true) or not after:find("%l%l%l") then return "" end
        return (after:gsub("^%l", string.upper))
    end)
    s = s:gsub("%*%*", ""):gsub("`", ""):gsub("%f[%w%*]%*(%S)", "%1"):gsub("(%S)%*", "%1")
    s = s:gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    return s
end
local function firstSentences(s, n)
    local out, rest = {}, tostring(s or "")
    for _ = 1, n do
        local sent, tail = rest:match("^(.-[%.!%?])%s+(.*)$")
        if not sent then if rest ~= "" then out[#out + 1] = rest end; break end
        out[#out + 1] = sent; rest = tail
    end
    return table.concat(out, " ")
end
-- the themes, tried in order; a bullet joins the first whose words it uses
A.PATCH_THEMES = {
    { "YOUR GOVERNORS", "governors", { "governor" } },
    { "WAR AND DIPLOMACY", "diplomacy", { "war", "peace", "realm", "council", "diplomac", "ally", "allies", "ceasefire", "reparation", "accord", "sworn" } },
    { "YOUR OFFICERS", "officers", { "officer", "corps", "rank", "promot", "commission", "medal" } },
    { "YOUR FLEET", "fleet", { "fleet", "warship", "captain", "pilot", "ship", "crew", "break-off" } },
    { "SPIES", "spies", { "spy", "spies", "agent", "secret", "intel" } },
    { "TRADE AND DEALS", "deals", { "trade", "contract", "supply", "market", "negotiat", "deal", "credits", "money", "price" } },
    { "AN EASIER HUB", "hub", { "interface", "simplified", "classic", "hub", "tab", "screen", "welcome", "settings" } },
    { "NEWS AND MESSAGES", "news", { "news", "courier", "message", "storyline", "press" } },
}
local function themeIn(text)
    local low = " " .. tostring(text):lower() .. " "
    for _, th in ipairs(A.PATCH_THEMES) do
        for _, w in ipairs(th[3]) do if low:find(w, 1, true) then return th end end
    end
end
-- the hook's own words decide first; only a hook with no theme word looks at its sentence
local function themeOf(hook, rest)
    return themeIn(hook) or themeIn(rest) or { "NEW IN THIS RELEASE", "start" }
end
-- pure: a "- **Hook.** rest" bullet -> hook (no trailing period), rest (plain). A hook that runs on into its sentence
-- ("**rolls no dice**, even as ...", "**on its DOSSIER** - the terms ...") leaves the rest as its own sentence.
local function bullet(line)
    local hook, rest = line:match("^%s*%-%s+%*%*(.-)%*%*%s*(.*)$")
    if not hook then return nil, plain((line:gsub("^%s*%-%s+", ""))) end
    rest = plain(rest):gsub("^[,;:%-]+%s*", ""):gsub("^%l", string.upper)
    return (plain(hook):gsub("[%.:]$", "")), rest
end
-- pure: a nested bullet's label - its bold words, or its words up to the first comma
local function label(line)
    local hook, rest = bullet(line)
    if hook and hook ~= "" then return hook, true end
    return ((rest:match("^([^,;%.]+)") or rest):gsub("%s+$", "")), false
end
-- pure: a GitHub release (tag_name, name, published_at, body) -> a notes entry in the page's shape | nil when it has no "New" bullet
function A.PatchFromBody(rel)
    if type(rel) ~= "table" or not A.PatchParse(rel.tag_name) then return nil end
    local sec, new, fresh = nil, {}, {}
    for raw in (tostring(rel.body or "") .. "\n"):gmatch("([^\n]*)\n") do
        local line = raw:gsub("\r$", "")
        local h = line:match("^###%s+(.+)$")
        if h then
            local hl = h:lower()
            sec = (hl:find("^new") and "new") or (hl:find("^built") and "fresh") or "other"
        elseif sec == "new" and line:match("^%s+%-%s") and #new > 0 then   -- a nested bullet: its label, for a line ending in ":"
            local p = new[#new]
            p.subs, p.bold = p.subs or {}, p.bold or {}
            local lb, isBold = label(line)
            if isBold then p.bold[#p.bold + 1] = lb else p.subs[#p.subs + 1] = lb end
        elseif sec and line:match("^%-%s") then   -- a top-level bullet
            local hook, rest = bullet(line)
            if sec == "new" and hook and hook ~= "" then new[#new + 1] = { hook = hook, rest = rest }
            elseif sec == "fresh" then fresh[#fresh + 1] = ((hook and hook ~= "") and hook or firstSentences(rest, 1)):gsub("[%.:]?$", ".") end
        end
    end
    if #new == 0 then return nil end
    -- "Beside TODAY and the talk window:" + its sub-list -> "Beside TODAY and the talk window: REALMS, PEOPLE, FLEET, SETTINGS."
    for _, b in ipairs(new) do
        local lead = firstSentences(b.rest, 1)
        -- bold labels when the sub-list has them (REALMS, PEOPLE ...), else the first three items' opening words
        local src = (b.bold and #b.bold > 0) and b.bold or b.subs
        local cap = (b.bold and #b.bold > 0) and 5 or 3
        if (lead:find(":$") or lead == "") and src and #src > 0 then
            local bold = (src == b.bold)
            local subs = {}
            for i = 1, math.min(cap, #src) do
                local s = src[i]
                if not bold then
                    if #s > 70 then s = s:sub(1, 70):gsub("%s+%S*$", "") .. "..." end
                    if i > 1 or lead ~= "" then s = s:gsub("^(%u)(%l)", function(c, d) return c:lower() .. d end) end   -- "Type a sum" -> "type a sum"
                end
                subs[#subs + 1] = s
            end
            b.rest = ((lead ~= "") and (lead .. " ") or "") .. table.concat(subs, bold and ", " or "; ") .. "."
            b.rest = b.rest:gsub("^%l", string.upper):gsub("%.%.%.%.$", "...")
        end
    end
    local name = plain(tostring(rel.name or "")):gsub("^AiLive%s+%S+%s+RC%d+%s*%-%s*", ""):gsub("^AiLive%s+%S+%s*%-%s*", "")
    local e = { ver = tostring(rel.tag_name):gsub("^[vV]", ""), name = name, date = tostring(rel.published_at or ""):sub(1, 10), fromGitHub = true,
                head = { title = new[1].hook, line = firstSentences(new[1].rest, 2) }, groups = {}, fresh = fresh }
    local byTitle = {}
    for i = 2, #new do
        local th = themeOf(new[i].hook, new[i].rest)
        local g = byTitle[th[1]]
        if not g then g = { title = th[1], icon = th[2], items = {} }; byTitle[th[1]] = g; e.groups[#e.groups + 1] = g end
        g.items[#g.items + 1] = { hook = new[i].hook .. ".", line = firstSentences(new[i].rest, 1) }
    end
    return e
end
-- pure: GitHub's release list -> notes entries for the releases newer than `mine`, newest first (drafts and unparsed skipped)
function A.PatchRemoteNewer(list, mine)
    local out = {}
    for _, r in ipairs(type(list) == "table" and list or {}) do
        if type(r) == "table" and r.draft ~= true and A.PatchCompare(r.tag_name, mine) == 1 then
            local e = A.PatchFromBody(r)
            if e then out[#out + 1] = e end
        end
    end
    table.sort(out, function(a, b) return A.PatchCompare(a.ver, b.ver) == 1 end)
    return out
end

if DebugError then DebugError("[AICHAT][WHATSNEW] aic_patchnotes.lua loaded (" .. tostring(A.AILIVE_VERSION) .. ", " .. #A.PATCH_NOTES .. " releases)") end
