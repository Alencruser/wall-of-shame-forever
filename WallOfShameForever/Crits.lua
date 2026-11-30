-- Wall of Shame Forever: the character's biggest critical hit and biggest critical heal (site « Armurerie »).
-- WoW Forever closes the combat log to addons, and hides chat text during a fight: once the fight is over,
-- the game's own « Combat Log » chat tab is filled again and its lines are read. No language is written here:
-- every word comes from the client (its action words, « (Critical) » and the spellbook's names), e.g. in French
--   « votre Coup touche Loup galeux 102 (Physique). (Critique) »
-- Counted: lines that start with « your », whose spell is the white hit or a spell of the player's spellbook
-- (no quest item, bomb, trinket or weapon proc), with a direct hit (not a damage over time) or a heal.
-- A new personal record goes to the bot (outbox, for the site) and to the guildmates (banner):
--   2|C|id|name|realm|guild|level|class|time|battletag|kind|amount|spell|target|zone   kind: d damage, h heal
--   addon message C|kind|amount|spell|zone
-- Loaded after WallOfShameForever.lua, which gives ns.GetDB, ns.Identity, ns.Clean, ns.AddToOutbox, ns.Send.

local ADDON_NAME, ns = ...
local Crits = {}
ns.Crits = Crits

local SCAN_LINES = 300 -- the latest lines of the tab, enough for one fight
local READ_DELAY, READ_AGAIN = 1, 5 -- seconds after the fight
local MAX_AMOUNT = 10000000

local db

local function Secret(v)
    return issecretvalue ~= nil and issecretvalue(v) == true
end

local function Call(fn, ...)
    if type(fn) ~= "function" then return end
    local results = { pcall(fn, ...) }
    if not results[1] then return end
    return select(2, unpack(results))
end

-- Without colours and links, and without the chat timestamp the tab writes at the start of each line
-- (« 11:16 votre Coup touche… », also « [11:16:02] » or « 11:16 PM »)
local function PlainText(text)
    text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|H.-|h%[?(.-)%]?|h", "%1")
    return (text:gsub("^%s*%[?%d%d?:%d%d[:%d]*%s*[AaPp]?%.?[Mm]?%.?%]?%s+", ""))
end

local function Word(v)
    return type(v) == "string" and v ~= "" and v or nil
end

-- The client's words, read once: { your, you = {…}, damage = {…}, heal = {…}, crit, swing }
local words
local function Words()
    if words then return words end
    local function set(...)
        local out = {}
        for i = 1, select("#", ...) do
            local w = Word((select(i, ...)))
            if w then out[w:lower()] = true end
        end
        return out
    end
    words = {
        your = set(UNIT_YOU_SOURCE_POSSESSIVE),
        you = set(UNIT_YOU_DEST, UNIT_YOU, UNIT_YOU_SOURCE),
        damage = set(ACTION_SWING_DAMAGE, ACTION_SPELL_DAMAGE, ACTION_RANGE_DAMAGE),
        heal = set(ACTION_SPELL_HEAL),
        crit = Word(TEXT_MODE_A_STRING_RESULT_CRITICAL),
        swing = Word(ACTION_SWING),
    }
    return words
end

-- Names of the player's spellbook (and the white hit), longest first
function Crits.SpellNames()
    local names, seen = {}, {}
    local function add(name)
        if type(name) == "string" and name ~= "" and not Secret(name) and not seen[name] then
            seen[name] = true
            names[#names + 1] = name
        end
    end
    add(Words().swing)
    local book = C_SpellBook
    local lines = book and Call(book.GetNumSpellBookSkillLines)
    if lines then
        local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player or 0
        for i = 1, lines do
            local info = Call(book.GetSpellBookSkillLineInfo, i)
            if type(info) == "table" and info.itemIndexOffset and info.numSpellBookItems then
                for j = info.itemIndexOffset + 1, info.itemIndexOffset + info.numSpellBookItems do
                    add((Call(book.GetSpellBookItemName, j, bank)))
                end
            end
        end
    elseif GetNumSpellTabs then
        for i = 1, (Call(GetNumSpellTabs) or 0) do
            local _, _, offset, count = Call(GetSpellTabInfo, i)
            for j = (offset or 0) + 1, (offset or 0) + (count or 0) do
                add((Call(GetSpellBookItemName, j, BOOKTYPE_SPELL or "spell")))
            end
        end
    end
    table.sort(names, function(a, b) return #a > #b end)
    return names
end

local function StartsWith(text, prefix)
    return text:sub(1, #prefix + 1) == prefix .. " "
end

-- The first word of text (lower case) if it is in the set, and the rest
local function Leading(text, set)
    local first, rest = text:match("^(%S+)%s+(.*)$")
    if first and set[first:lower()] then return rest end
end

-- One line of the tab: kind ("d" or "h"), amount, spell, target; nil if it is not one of the player's crits
function Crits.ParseLine(text, names)
    local w = Words()
    if type(text) ~= "string" or Secret(text) or not w.crit then return nil end
    text = PlainText(text)
    if not text:find(w.crit, 1, true) then return nil, "no crit" end
    local rest = Leading(text, w.your)
    if not rest then return nil, "not yours" end
    local spell
    for _, name in ipairs(names) do
        if StartsWith(rest, name) then spell = name break end
    end
    if not spell then return nil, "not in the spellbook" end -- an item, a proc, a pet…
    rest = rest:sub(#spell + 2)
    local target
    local afterYou = Leading(rest, w.you) -- « your Healing Wave heals you 300 » in some languages
    if afterYou then rest, target = afterYou, UnitName and UnitName("player") end
    local kind
    local afterAction = Leading(rest, w.damage)
    if afterAction then kind = "d" else
        afterAction = Leading(rest, w.heal)
        if afterAction then kind = "h" end
    end
    if not kind then return nil, "not a direct hit nor a heal" end -- damage over time, a miss…
    local who, amount = afterAction:match("^(.-)%s*(%d+)")
    amount = tonumber(amount)
    if not amount or amount <= 0 or amount > MAX_AMOUNT then return nil, "no amount" end
    if not target then target = who ~= "" and who or nil end
    if target and w.you[target:lower()] then target = UnitName and UnitName("player") end
    return kind, amount, spell, target
end

-- The best crit of each kind in the tab's latest lines: { d = {…}, h = {…} }
function Crits.Scan()
    local f = COMBATLOG or ChatFrame2
    if type(f) ~= "table" or not (f.GetNumMessages and f.GetMessageInfo) then return {} end
    local okN, n = pcall(f.GetNumMessages, f)
    if not okN or type(n) ~= "number" then return {} end
    local names = Crits.SpellNames()
    local best = {}
    for i = n, math.max(1, n - SCAN_LINES + 1), -1 do
        local ok, text = pcall(f.GetMessageInfo, f, i)
        if ok then
            local okP, kind, amount, spell, target = pcall(Crits.ParseLine, text, names)
            if okP and kind and (not best[kind] or amount > best[kind].amount) then
                best[kind] = { amount = amount, spell = spell, target = target }
            end
        end
    end
    return best
end

local function Key()
    local name, realm = ns.Identity()
    return name .. "-" .. realm
end

-- Keeps the new records: outbox for the bot, message for the guildmates, own banner
function Crits.Check()
    if not db then return end
    db.crits = type(db.crits) == "table" and db.crits or {}
    local key = Key()
    local mine = db.crits[key] or {}
    db.crits[key] = mine
    local zone = GetRealZoneText and GetRealZoneText() or ""
    for kind, c in pairs(Crits.Scan()) do
        if c.amount > (mine[kind] and mine[kind].amount or 0) then
            mine[kind] = { amount = c.amount, spell = c.spell, target = c.target, zone = zone, time = time() }
            local name, realm, guild, battleTag = ns.Identity()
            local _, classFile = UnitClass("player")
            if db.discord and db.connection then
                ns.AddToOutbox(table.concat({ "2", "C", name .. "-" .. realm .. ":C:" .. kind .. ":" .. c.amount, name,
                    realm, guild, UnitLevel("player"), classFile or "", time(), battleTag, kind, c.amount,
                    ns.Clean(c.spell), ns.Clean(c.target or ""), ns.Clean(zone) }, "|"))
            end
            ns.Send(table.concat({ "C", kind, c.amount, ns.Clean(c.spell), ns.Clean(zone) }, "|"))
            ns.Print(ns.L(kind == "h" and "crit_own_heal" or "crit_own", c.amount, c.spell))
            if ns.ShowOwnCrit then ns.ShowOwnCrit(kind, c.amount, c.spell, zone) end
        end
    end
end

-- After a fight: the tab fills itself (seen in game, v0.9.9; asking the game to fill it again emptied it for a
-- while, so the crit was not there yet), read a moment later, and again a few seconds after for late lines
local pending
function Crits.AfterFight()
    if pending then return end
    pending = true
    for _, delay in ipairs({ READ_DELAY, READ_AGAIN }) do
        C_Timer.After(delay, function()
            if delay == READ_AGAIN then pending = nil end
            if InCombatLockdown and InCombatLockdown() then return end -- another fight: read after it
            Crits.Check()
        end)
    end
end

-- /wos crit: the spellbook and why each crit line of the tab counts or not
function Crits.Debug()
    local w = Words()
    local names = Crits.SpellNames()
    ns.Print(("crit: %d spell names, crit word %s, your %s"):format(#names, tostring(w.crit),
        tostring(UNIT_YOU_SOURCE_POSSESSIVE)))
    local f = COMBATLOG or ChatFrame2
    local ok, n = pcall(f.GetNumMessages, f)
    if not ok or type(n) ~= "number" then return ns.Print("crit: no Combat Log tab") end
    local shown = 0
    for i = n, math.max(1, n - SCAN_LINES + 1), -1 do
        local okM, text = pcall(f.GetMessageInfo, f, i)
        if okM and type(text) == "string" and not Secret(text) and w.crit and text:find(w.crit, 1, true) then
            local okP, kind, amount, spell = pcall(Crits.ParseLine, text, names)
            local result = not okP and ("error " .. tostring(kind))
                or kind and ("OK " .. kind .. " " .. amount .. " " .. spell) or tostring(amount)
            DEFAULT_CHAT_FRAME:AddMessage("  " .. PlainText(text):sub(1, 90) .. "  |cffffd36b-> " .. result .. "|r")
            shown = shown + 1
            if shown >= 6 then break end
        end
    end
    if shown == 0 then ns.Print(("crit: no crit line in the last %d lines (%d in the tab)"):format(SCAN_LINES, n)) end
end

local events = CreateFrame("Frame")
for _, event in ipairs({ "PLAYER_LOGIN", "PLAYER_REGEN_ENABLED" }) do
    pcall(events.RegisterEvent, events, event)
end
events:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LOGIN" then
        db = ns.GetDB and ns.GetDB()
    else
        Crits.AfterFight()
    end
end)
