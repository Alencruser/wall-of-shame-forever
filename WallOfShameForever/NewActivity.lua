-- Wall of Shame Forever: create an activity from the game (« Activités » tab, v0.10.0), like /activite on
-- Discord: a type (dungeon, gold farm, BG, world PvP, levelling), a place from the bot's list (dungeon, BG) or
-- a free title (levelling: zone and levels, both required), the day (today + 6) and time, an optional required
-- level. The bot posts the card in the activities channel set on the site; the organizer can delete it from
-- the game (the activity's window). Until the bot's list has it, the activity shows here « being published ».
--   2|N|id|name|realm|guild|level|class|time|battletag|action|activity|category|title|when|minLevel|levelText
--   action create: activity = an id made here; cancel: activity = its Discord card's id
-- The guildmates online hear it live (« Q|activity|id|when|minLevel|category|title »): a chat line.
-- The list of types and places comes from the bot (hub.activityForm). Needs the companion 0.9.1.
-- Loaded after Hub.lua and Requests.lua.

local ADDON_NAME, ns = ...
local UI = ns.UI
local Hub = ns.Hub
local NewActivity = {}
ns.NewActivity = NewActivity

local MIN_COMPANION = "0.9.1"
local TITLE_MAX, LEVEL_TEXT_MAX = 60, 20
local MINUTES = { 0, 15, 30, 45 }
local PUBLISH_MARGIN = 600     -- s: a created activity not in the bot's list once the file is that much newer is dropped
local PLACE_ROW_H = 22

local function L(...) return ns.L(...) end

local db
local win
local draft = {}               -- category, title, day (0 = today), hour, minute, minLevel, levelText

local function Store(key)
    if not db then return {} end
    if type(db[key]) ~= "table" then db[key] = {} end
    return db[key]
end

local function File()
    local file = _G.WallOfShameForever_Orders
    return type(file) == "table" and file or nil
end

-------------------------------------------------------------------------------
-- Data: no frames here (tested with lupa)
-------------------------------------------------------------------------------

-- The bot's form: { types = { { id, label, manual } }, places = { donjon = { { key, label, min, max } } }, days }
function NewActivity.Form()
    local data = Hub.Data()
    local raw = data and type(data.activityForm) == "table" and data.activityForm
    if not raw or type(raw.types) ~= "table" then return nil end
    local form = { types = {}, places = {}, days = tonumber(raw.days) or 7 }
    for _, line in ipairs(raw.types) do
        local id, label, manual = strsplit(";", tostring(line))
        if id and id ~= "" then
            form.types[#form.types + 1] = { id = id, label = label or id, manual = manual == "1" }
            if type(raw[id]) == "table" then
                local list = {}
                for _, p in ipairs(raw[id]) do
                    local key, plabel, min, max = strsplit(";", tostring(p))
                    if key and key ~= "" then
                        list[#list + 1] = { key = key, label = plabel ~= "" and plabel or key, min = tonumber(min), max = tonumber(max) }
                    end
                end
                form.places[id] = list
            end
        end
    end
    return form
end

local function TypeOf(form, id)
    for _, t in ipairs(form and form.types or {}) do
        if t.id == id then return t end
    end
end

local function PlaceOf(form, category, key)
    for _, p in ipairs(form and form.places[category] or {}) do
        if p.key == key then return p end
    end
end

-- The time chosen: day 0 = today, in this computer's clock
function NewActivity.When(day, hour, minute)
    local t = date("*t", time() + (tonumber(day) or 0) * 86400)
    return time({ year = t.year, month = t.month, day = t.day, hour = tonumber(hour) or 0, min = tonumber(minute) or 0, sec = 0 })
end

-- The companion is too old to take the activity to the bot
function NewActivity.OldCompanion()
    local file = File()
    local version = file and type(file.companion) == "string" and file.companion or "0.8.3"
    return ns.Updates ~= nil and ns.Updates.Newer(MIN_COMPANION, version) == true
end

function NewActivity.Payload(action, id, category, title, when, minLevel, levelText)
    local name, realm, guild, battleTag = ns.Identity()
    local _, classFile = UnitClass("player")
    local now = time()
    return table.concat({ "2", "N", name .. "-" .. realm .. ":N:" .. id .. ":" .. action .. ":" .. now, name, realm, guild,
        UnitLevel("player"), classFile or "", now, battleTag, action, id, category or "",
        ns.Requests.Short(title, TITLE_MAX), when or "", minLevel or "", ns.Requests.Short(levelText, LEVEL_TEXT_MAX) }, "|")
end

local function Queue(payload)
    ns.AddToOutbox(payload)
    if ns.QueueStrip then ns.QueueStrip(payload) end
end

-- Checks the draft like the bot does. Returns the activity { category, title, label, when, minLevel,
-- levelText } or nil and why
function NewActivity.Check(d, form)
    form = form or NewActivity.Form()
    if not form then return nil, "actn_err_form" end
    local t = TypeOf(form, d.category)
    if not t then return nil, "actn_err_type" end
    local title = ns.Requests.Short(d.title, TITLE_MAX)
    local label = title
    if form.places[t.id] then
        local p = PlaceOf(form, t.id, d.title)
        if not p then return nil, "actn_err_place" end
        title, label = p.key, p.label
    end
    local levelText = ns.Requests.Short(d.levelText, LEVEL_TEXT_MAX)
    if t.manual and (title == "" or levelText == "") then return nil, "actn_err_manual" end
    local hour, minute = tonumber(d.hour), tonumber(d.minute)
    if not hour or hour < 0 or hour > 23 or not minute then return nil, "actn_err_time" end
    local when = NewActivity.When(d.day, hour, minute)
    if when <= time() then return nil, "actn_err_past" end
    local minLevel = tonumber(d.minLevel)
    if d.minLevel ~= nil and d.minLevel ~= "" and (not minLevel or minLevel < 1 or minLevel > 60) then return nil, "actn_err_level" end
    if t.manual then minLevel = nil end
    return { category = t.id, typeLabel = t.label, title = title, label = label, when = when,
        minLevel = minLevel and math.floor(minLevel) or nil, levelText = t.manual and levelText or "" }
end

-- Sends a new activity. Returns its id, or nil and why
function NewActivity.Create(d)
    if not db then return nil, "no db" end
    local a, err = NewActivity.Check(d)
    if not a then return nil, err end
    local id = "a" .. string.format("%x%03d", time(), math.random(0, 999))
    Queue(NewActivity.Payload("create", id, a.category, a.title, a.when, a.minLevel, a.levelText))
    Store("activitiesCreated")[id] = { category = a.category, typeLabel = a.typeLabel, label = a.label, when = a.when,
        minLevel = a.minLevel, levelText = a.levelText, at = time() }
    if ns.Send then
        ns.Send(ns.Requests.LiveMessage("activity", id, a.when, a.minLevel or "", a.category, a.label))
    end
    return id
end

-- The organizer deletes an activity (its Discord card)
function NewActivity.Cancel(e)
    if not (db and e and e.id and e.mine) then return nil end
    Store("activitiesCancelled")[e.id] = time()
    local payload = NewActivity.Payload("cancel", e.id, "", "", "", "", "")
    Queue(payload)
    return payload
end

-- The bot's list as shown: without what was deleted here, with what was created here and is not there yet
function NewActivity.Merge(list)
    local out = {}
    local cancelled, created = Store("activitiesCancelled"), Store("activitiesCreated")
    local file = File()
    local updated = file and tonumber(file.updated) or 0
    local seen = {}
    for _, e in ipairs(list) do
        if type(e) == "table" then
            if e.id and cancelled[e.id] then
                if time() - cancelled[e.id] > 86400 then cancelled[e.id] = nil end
            else
                out[#out + 1] = e
                if e.mine then seen[tonumber(e.at) or 0] = true end
            end
        end
    end
    for id, at in pairs(cancelled) do
        local still = false
        for _, e in ipairs(list) do if type(e) == "table" and e.id == id then still = true end end
        if not still and updated > at then cancelled[id] = nil end
    end
    for id, c in pairs(created) do
        if seen[c.when] or c.when <= time() or updated > (c.at or 0) + PUBLISH_MARGIN then
            created[id] = nil
        else
            local name = ns.Identity() or "?"
            out[#out + 1] = { type = c.category, label = c.typeLabel or c.category, title = c.label or "", at = c.when,
                by = name, members = 0, size = 5, level = c.levelText or "", levelMin = c.minLevel or 0, local_ = true }
        end
    end
    table.sort(out, function(a, b) return (tonumber(a.at) or 0) < (tonumber(b.at) or 0) end)
    return out
end

local function DayText(at)
    local days = { strsplit(",", L("hub_days")) }
    local t = date("*t", at)
    return (days[t.wday] or "") .. " " .. date("%d/%m %H:%M", at)
end

-- A guildmate created an activity: a chat line (live « Q », through Requests.OnLive)
function NewActivity.OnLive(sender, class, id, when, minLevel, category, title)
    when = tonumber(when)
    if not db or type(id) ~= "string" or not id:match("^a%w+$") or not when or when <= time() then return end
    local told = Store("activitiesTold")
    if told[id] then return end
    told[id] = time()
    for k, at in pairs(told) do if time() - at > 7 * 86400 then told[k] = nil end end
    local who = ns.ClassColored and ns.ClassColored(sender, class) or sender
    local what = tostring(title or "") ~= "" and title or category or "?"
    ns.Print(L("actn_live", who, what, DayText(when)))
    if Hub.Refresh then Hub.Refresh() end
end

-------------------------------------------------------------------------------
-- The window
-------------------------------------------------------------------------------

local function Choose(key, value)
    draft[key] = value
    if key == "category" then draft.title, draft.levelText = nil, nil end
    NewActivity.Refresh()
end

function NewActivity.Draft() return draft end
function NewActivity.Window() return win end

function NewActivity.Refresh()
    local w = win
    if not (w and w:IsShown()) then return end
    local form = NewActivity.Form()
    w.ribbon:SetText(L("actn_title"))
    w.typeCap:SetText(L("actn_type"))
    for i, b in ipairs(w.types) do
        local t = form and form.types[i]
        b:SetShown(t ~= nil)
        if t then
            b.id = t.id
            b:SetLabel(t.label)
            b:SetVariant(draft.category == t.id and "red" or "gold")
        end
    end
    local t = form and TypeOf(form, draft.category)
    local places = t and form.places[t.id]
    w.placeBox:SetShown(places ~= nil)
    w.textBox:SetShown(t ~= nil and places == nil)
    if places then
        w.placeCap:SetText(L("actn_place"))
        for _, r in ipairs(w.placeRows) do r:Hide() end
        for i, p in ipairs(places) do
            local r = w.placeRows[i] or w.NewPlaceRow()
            w.placeRows[i] = r
            r.place = p
            local levels = p.min and ("  |cff8f8f8f" .. (p.min == p.max and p.min or (p.min .. "-" .. p.max)) .. "|r") or ""
            r.text:SetText((draft.title == p.key and "|cffffd36b> " or "|cfff6deb0") .. p.label .. "|r" .. levels)
            r:ClearAllPoints()
            r:SetPoint("TOPLEFT", w.placeScroll.child, "TOPLEFT", 0, -(i - 1) * PLACE_ROW_H)
            r:SetPoint("RIGHT", w.placeScroll.child, "RIGHT", -10, 0)
            r:Show()
        end
        w.placeScroll:SetContentHeight(#places * PLACE_ROW_H)
    elseif t then
        w.titleLabel:SetText(L(t.manual and "actn_zone" or "actn_free_title"))
        w.levelTextLabel:SetShown(t.manual)
        w.levelText:SetShown(t.manual)
        w.levelTextLabel:SetText(L("actn_level_text"))
    end
    w.whenCap:SetText(L("actn_when"))
    local days = { strsplit(",", L("hub_days")) }
    for i, b in ipairs(w.days) do
        local at = time() + (i - 1) * 86400
        local wday = date("*t", at).wday
        b:SetLabel(i == 1 and L("actn_today") or ((days[wday] or "") .. " " .. date("%d", at)))
        b:SetVariant(draft.day == i - 1 and "red" or "gold")
    end
    for i, b in ipairs(w.minutes) do b:SetVariant(draft.minute == MINUTES[i] and "red" or "gold") end
    w.hourLabel:SetText(L("actn_hour"))
    w.minLevelLabel:SetText(L("actn_min_level"))
    w.minLevelLabel:SetShown(not (t and t.manual))
    w.minLevel:SetShown(not (t and t.manual))
    w.create:SetLabel(L("actn_create"))
    local old = NewActivity.OldCompanion()
    local _, err = NewActivity.Check(NewActivity.Collect())
    if old then
        w.status:SetText("|cffff8c5a" .. L("actn_old_companion") .. "|r")
    elseif not form then
        w.status:SetText(L("actn_err_form"))
    else
        w.status:SetText(err and draft.category and L(err) or "")
    end
    if err or old then w.create:Disable() else w.create:Enable() end
end

-- The draft with what is typed in the boxes
function NewActivity.Collect()
    if win then
        local t = TypeOf(NewActivity.Form(), draft.category)
        if t and not (NewActivity.Form().places[t.id]) then draft.title = win.titleEdit:GetText() end
        if t and t.manual then draft.levelText = win.levelText:GetText() end
        draft.hour = win.hour:GetText()
        draft.minLevel = win.minLevel:GetText()
    end
    return draft
end

local function Edit(parent, width, maxLetters, numeric)
    local e = ns.Requests.Edit(parent, width, maxLetters, numeric)
    e:SetScript("OnTextChanged", function() if win and win:IsShown() then NewActivity.Refresh() end end)
    return e
end

local function CreateWindow()
    local w = ns.Requests.SmallWindow("WallOfShameForeverNewActivity", 600, 560, "newActivityPosition")
    w.item:Hide()
    w.info:Hide()
    w.typeCap = UI.Caption(w, 14)
    w.typeCap:SetPoint("TOPLEFT", 34, -52)
    w.types = {}
    for i = 1, 5 do
        local b = UI.Button(w, { width = 100, height = 24, size = 12, onClick = function(self) Choose("category", self.id) end })
        b:SetPoint("TOPLEFT", 34 + (i - 1) * 106, -74)
        w.types[i] = b
    end
    -- a place from the list (dungeon, BG)
    w.placeBox = CreateFrame("Frame", nil, w)
    w.placeBox:SetPoint("TOPLEFT", 28, -108)
    w.placeBox:SetPoint("TOPRIGHT", -28, -108)
    w.placeBox:SetHeight(190)
    UI.Panel(w.placeBox)
    w.placeCap = UI.Caption(w.placeBox, 14)
    w.placeCap:SetPoint("TOPLEFT", 12, -10)
    w.placeScroll = UI.Scroll(w.placeBox)
    w.placeScroll:SetPoint("TOPLEFT", 8, -30)
    w.placeScroll:SetPoint("BOTTOMRIGHT", -8, 8)
    w.placeRows = {}
    function w.NewPlaceRow()
        local r = CreateFrame("Button", nil, w.placeScroll.child)
        r:SetHeight(PLACE_ROW_H)
        r.text = UI.Text(r, "GameFontHighlight")
        r.text:SetPoint("LEFT", 6, 0)
        r.hl = r:CreateTexture(nil, "HIGHLIGHT")
        r.hl:SetAllPoints()
        r.hl:SetColorTexture(1, 0.82, 0.2, 0.12)
        r:SetScript("OnClick", function(self) Choose("title", self.place.key) end)
        return r
    end
    -- a free title (farm, PvP: optional; levelling: zone and levels, required)
    w.textBox = CreateFrame("Frame", nil, w)
    w.textBox:SetPoint("TOPLEFT", 28, -108)
    w.textBox:SetPoint("TOPRIGHT", -28, -108)
    w.textBox:SetHeight(190)
    w.titleLabel = UI.Text(w.textBox, "GameFontHighlight", UI.MUTED)
    w.titleLabel:SetPoint("TOPLEFT", 6, -14)
    w.titleEdit = Edit(w.textBox, 320, TITLE_MAX)
    w.titleEdit:SetPoint("LEFT", w.titleLabel, "RIGHT", 12, 0)
    w.levelTextLabel = UI.Text(w.textBox, "GameFontHighlight", UI.MUTED)
    w.levelTextLabel:SetPoint("TOPLEFT", 6, -52)
    w.levelText = Edit(w.textBox, 100, LEVEL_TEXT_MAX)
    w.levelText:SetPoint("LEFT", w.levelTextLabel, "RIGHT", 12, 0)
    -- when
    w.whenCap = UI.Caption(w, 14)
    w.whenCap:SetPoint("TOPLEFT", 34, -312)
    w.days = {}
    for i = 1, 7 do
        local b = UI.Button(w, { width = 72, height = 24, size = 11, onClick = function() Choose("day", i - 1) end })
        b:SetPoint("TOPLEFT", 34 + (i - 1) * 76, -334)
        w.days[i] = b
    end
    w.hourLabel = UI.Text(w, "GameFontHighlight", UI.MUTED)
    w.hourLabel:SetPoint("TOPLEFT", 34, -376)
    w.hour = Edit(w, 36, 2, true)
    w.hour:SetPoint("LEFT", w.hourLabel, "RIGHT", 10, 0)
    w.minutes = {}
    for i, m in ipairs(MINUTES) do
        local b = UI.Button(w, { width = 48, height = 24, size = 12, onClick = function() Choose("minute", m) end })
        b:SetLabel(string.format(":%02d", m))
        if i == 1 then b:SetPoint("LEFT", w.hour, "RIGHT", 10, 0) else b:SetPoint("LEFT", w.minutes[i - 1], "RIGHT", 4, 0) end
        w.minutes[i] = b
    end
    w.minLevelLabel = UI.Text(w, "GameFontHighlight", UI.MUTED)
    w.minLevelLabel:SetPoint("TOPLEFT", 34, -414)
    w.minLevel = Edit(w, 36, 2, true)
    w.minLevel:SetPoint("LEFT", w.minLevelLabel, "RIGHT", 10, 0)
    w.status = UI.Text(w, "GameFontHighlight", UI.MUTED)
    w.status:SetPoint("TOPLEFT", 34, -448)
    w.status:SetPoint("RIGHT", -34, 0)
    w.create = UI.Button(w, { width = 240, onClick = function()
        local d = NewActivity.Collect()
        local id, err = NewActivity.Create(d)
        if not id then
            ns.Print(L(err or "actn_err_form"))
            return
        end
        local created = Store("activitiesCreated")[id]
        ns.Print(L("actn_sent", created.label ~= "" and created.label or created.typeLabel, DayText(created.when)))
        draft = {}
        w.titleEdit:SetText("")
        w.levelText:SetText("")
        w.hour:SetText("")
        w.minLevel:SetText("")
        w:Hide()
        Hub.Refresh()
    end })
    w.create:SetPoint("BOTTOM", 0, 34)
    w:SetScript("OnShow", function() NewActivity.Refresh() end)
    win = w
end

function NewActivity.Show()
    if not db then return end
    if not win then CreateWindow() end
    win:Show()
    NewActivity.Refresh()
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", function()
    db = ns.GetDB and ns.GetDB()
end)
