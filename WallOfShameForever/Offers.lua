-- Wall of Shame Forever: direct gifts (« Dons » view of the « Demandes » tab, v0.10.0).
-- A player gives an item to a guildmate without any request: drop the item on the slot (or Shift+click it),
-- set the quantity, pick the guildmate in the guild roster (online first), by mail or in person, an optional
-- note. The guildmate is told in chat (live when online, else at login) and confirms: received / not received;
-- without an answer the bot counts it as received after 14 days.
-- Same road as the requests (Requests.lua): the companion takes « 2|R|… » events to the bot
--   action offer: request = the gift's id, item, qty, reward = mode (mail | hand), note = « recipient;note »
--   action ogot / onotgot: the recipient confirms; request = the gift's id
-- and, live, the « Q » guild message: Q|offer|id|item|qty|mode|recipient;note and Q|ogot|id|||| (older addons
-- ignore these actions). The bot sends back hub.offers = { toMe = {…}, fromMe = {…} } in the companion's file.
-- Loaded after Requests.lua.

local ADDON_NAME, ns = ...
local UI = ns.UI
local Requests = ns.Requests
local Offers = {}
ns.Offers = Offers

local NOTE_MAX = 60
local LOCAL_DAYS = 7
local LIVE_MARGIN = 120
local MIN_COMPANION = "0.9.1"   -- the first companion that takes the gifts to the bot
local ROW_H = 52
local PICK_ROW_H = 22
local UNKNOWN_ICON = "Interface\\Icons\\INV_Misc_QuestionMark"

local function L(...) return ns.L(...) end

local db
local view                     -- the frame inside the Requests panel
local form = {}                -- item, to, toClass, mode

-------------------------------------------------------------------------------
-- Data: no frames here (tested with lupa)
-------------------------------------------------------------------------------

local function Store(key)
    if not db then return {} end
    if type(db[key]) ~= "table" then db[key] = {} end
    return db[key]
end

local function Lower(name) return tostring(name or ""):lower() end

local function MyName() return (ns.Identity()) end

local function File()
    local file = _G.WallOfShameForever_Orders
    return type(file) == "table" and file or nil
end

-- The bot's lists (nil without a companion that brings them)
local function Bot()
    local file = File()
    local hub = file and type(file.hub) == "table" and file.hub
    return hub and type(hub.offers) == "table" and hub.offers or nil
end

local function BotList(key)
    local bot = Bot()
    return bot and type(bot[key]) == "table" and bot[key] or {}
end

-- A live or local entry the bot's list now accounts for (see Requests.lua)
local function Stale(at)
    local file = File()
    local updated = file and tonumber(file.updated) or 0
    at = at or 0
    return updated > at + LIVE_MARGIN or time() - at > LOCAL_DAYS * 86400
end

local function Copy(o)
    return { id = tostring(o.id), item = tonumber(o.item), qty = tonumber(o.qty) or 1,
        mode = o.mode == "hand" and "hand" or "mail", note = tostring(o.note or ""), from = tostring(o.from or "?"),
        fromClass = o.fromClass ~= "" and o.fromClass or nil, to = tostring(o.to or "?"), at = tonumber(o.at) or 0,
        status = (o.status == "r" or o.status == "x") and o.status or "p" }
end

-- The gifts made to me, still to confirm: the bot's, the ones received live, minus what I confirmed here
function Offers.ToMe()
    local out, seen = {}, {}
    local confirms = Store("offerConfirms")
    for _, o in ipairs(BotList("toMe")) do
        if type(o) == "table" and o.id and tonumber(o.item) then
            local c = Copy(o)
            seen[c.id] = true
            if c.status == "p" and not confirms[c.id] then out[#out + 1] = c end
        end
    end
    local live, me = Store("offersLive"), Lower(MyName())
    for id, o in pairs(live) do
        if seen[id] or Stale(o.at) or Lower(o.to) ~= me then
            live[id] = nil
        elseif not confirms[id] then
            local c = Copy(o)
            c.id = id
            table.insert(out, 1, c)
        end
    end
    for id, c in pairs(confirms) do
        if time() - (c.at or 0) > LOCAL_DAYS * 86400 or (Bot() and not seen[id] and not live[id]) then confirms[id] = nil end
    end
    table.sort(out, function(a, b) return a.at > b.at end)
    return out
end

-- My gifts: the bot's (last 30 days), the ones sent from here not there yet, with the confirmations heard live
function Offers.FromMe()
    local out, byId = {}, {}
    for _, o in ipairs(BotList("fromMe")) do
        if type(o) == "table" and o.id and tonumber(o.item) then
            local c = Copy(o)
            out[#out + 1], byId[c.id] = c, c
        end
    end
    local mine = Store("offersLocal")
    for id, o in pairs(mine) do
        if byId[id] or time() - (o.at or 0) > LOCAL_DAYS * 86400 then
            mine[id] = nil
        else
            local c = Copy(o)
            c.id, c.pending = id, true
            table.insert(out, 1, c)
            byId[id] = c
        end
    end
    local heard = Store("offersHeard")
    for id, h in pairs(heard) do
        local c = byId[id]
        if not c or Stale(h.at) then
            heard[id] = nil
        elseif c.status == "p" and Lower(h.by) == Lower(c.to) then
            c.status = h.action == "ogot" and "r" or "x"
        end
    end
    return out
end

-- The payload for the companion and the live message: the note starts with « recipient; »
local function Send(action, id, item, qty, mode, to, note)
    local prefix = to and (ns.Clean(to) .. ";") or nil
    local payload = Requests.Payload(action, id, item, qty, mode, note, prefix)
    ns.AddToOutbox(payload)
    if ns.QueueStrip then ns.QueueStrip(payload) end
    if ns.Send then ns.Send(Requests.LiveMessage(action, id, item, qty, mode, note, prefix)) end
    return payload
end

-- A new gift. Returns its id, or nil and why
function Offers.Give(item, qty, to, mode, note)
    if not db then return nil, "no db" end
    item, qty = tonumber(item), math.floor(tonumber(qty) or 0)
    if not item or item <= 0 then return nil, "req_err_item" end
    if qty < 1 or qty > 999 then return nil, "req_err_qty" end
    to = Requests.Short(to, 40)
    if to == "" or Lower(to) == Lower(MyName()) then return nil, "off_err_to" end
    if mode ~= "mail" and mode ~= "hand" then return nil, "req_err_give_mode" end
    local id = "o" .. string.format("%x%03d", time(), math.random(0, 999))
    note = Requests.Short(note, NOTE_MAX)
    local _, classFile = UnitClass("player")
    Store("offersLocal")[id] = { item = item, qty = qty, to = to, mode = mode, note = note, at = time(),
        from = MyName(), fromClass = classFile }
    Send("offer", id, item, qty, mode, to, note)
    return id
end

-- I confirm a gift made to me: received (got = true) or not
function Offers.Confirm(offer, got)
    if not db or not offer then return nil end
    local action = got and "ogot" or "onotgot"
    Store("offerConfirms")[offer.id] = { action = action, at = time() }
    Store("offersLive")[offer.id] = nil
    return Send(action, offer.id, "", "", "", nil, "")
end

local function ItemTitle(item)
    local name, _, hex = Requests.ItemInfo(item)
    return hex .. (name or ("#" .. tostring(item))) .. "|r"
end

local function Via(mode) return L("req_via_" .. (mode == "hand" and "hand" or "mail")) end

-- A guildmate's action, received live (« Q », through Requests.OnLive)
function Offers.OnLive(sender, class, action, id, item, qty, mode, note)
    if not db or type(sender) ~= "string" or sender == "" or type(id) ~= "string" or not id:match("^o%w+$") then return end
    if action == "offer" then
        item, qty = tonumber(item), tonumber(qty)
        local to, text = tostring(note or ""):match("^([^;]*);?(.*)$")
        if not item or item <= 0 or not qty or qty < 1 or qty > 999 or (mode ~= "mail" and mode ~= "hand") then return end
        if Lower(to) ~= Lower(MyName()) then return end -- not for me
        local live = Store("offersLive")
        if live[id] then return end
        live[id] = { item = item, qty = math.floor(qty), mode = mode, note = Requests.Short(text, NOTE_MAX), from = sender,
            fromClass = class ~= "" and class or nil, to = to, at = time() }
        Store("offersTold")[id] = time()
        ns.Print(L("off_notice", ns.ClassColored and ns.ClassColored(sender, class) or sender, math.floor(qty), ItemTitle(item), Via(mode)))
        if PlaySound then pcall(PlaySound, 8959) end
    elseif action == "ogot" or action == "onotgot" then
        local mine
        for _, o in ipairs(Offers.FromMe()) do
            if o.id == id then mine = o end
        end
        if not mine or Lower(mine.to) ~= Lower(sender) then return end
        Store("offersHeard")[id] = { action = action, by = sender, at = time() }
        ns.Print(L(action == "ogot" and "off_heard_got" or "off_heard_notgot", sender, ItemTitle(mine.item)))
    else
        return
    end
    if Offers.Refresh then Offers.Refresh() end
    if Requests.Refresh then Requests.Refresh() end
    if ns.Hub then ns.Hub.Refresh() end
end

-- At login: a chat line per gift made to me, once
function Offers.Notice()
    local told, now, current = Store("offersTold"), time(), {}
    for _, o in ipairs(Offers.ToMe()) do
        current[o.id] = true
        if not told[o.id] then
            told[o.id] = now
            ns.Print(L("off_notice", ns.ClassColored and ns.ClassColored(o.from, o.fromClass) or o.from, o.qty, ItemTitle(o.item), Via(o.mode)))
        end
    end
    for id, at in pairs(told) do
        if not current[id] and now - at > 30 * 86400 then told[id] = nil end
    end
end

-- The guild roster, online first then by name, without me: { name, class, level, online }
function Offers.Roster()
    local out, me = {}, Lower(MyName())
    local count = GetNumGuildMembers and GetNumGuildMembers() or 0
    for i = 1, count do
        local name, _, _, level, _, _, _, _, online, _, classFile = GetGuildRosterInfo(i)
        local short = name and ns.ShortName(name)
        if short and short ~= "" and Lower(short) ~= me then
            out[#out + 1] = { name = short, class = classFile, level = tonumber(level) or 0, online = online and true or false }
        end
    end
    table.sort(out, function(a, b)
        if a.online ~= b.online then return a.online end
        return Lower(a.name) < Lower(b.name)
    end)
    return out
end

-- The companion is too old to take the gifts to the bot
function Offers.OldCompanion()
    local file = File()
    local version = file and type(file.companion) == "string" and file.companion or "0.8.3"
    return ns.Updates ~= nil and ns.Updates.Newer(MIN_COMPANION, version) == true
end

-------------------------------------------------------------------------------
-- The view (inside the « Demandes » tab)
-------------------------------------------------------------------------------

local picker

local function StatusText(o)
    local s = L("off_status_" .. o.status)
    if o.status == "r" then s = "|cff7fd07f" .. s .. "|r" elseif o.status == "x" then s = "|cffe06060" .. s .. "|r" end
    if o.pending then s = s .. "  |cff8f8f8f" .. L("req_pending") .. "|r" end
    return s
end

function Offers.Refresh()
    if not (view and view:IsShown()) then return end
    local f = view.form
    f.cap:SetText(L("off_new"))
    f.hint:SetText(form.item and "" or L("req_drop_hint"))
    if form.item then
        local name, icon, hex = Requests.ItemInfo(form.item)
        f.slotIcon:SetTexture(icon or UNKNOWN_ICON)
        f.itemName:SetText(hex .. (name or ("#" .. form.item)) .. "|r")
    else
        f.slotIcon:SetTexture(nil)
        f.itemName:SetText("")
    end
    f.qtyLabel:SetText(L("req_qty"))
    f.toLabel:SetText(L("off_to"))
    f.to:SetLabel(form.to and (ns.ClassColored and ns.ClassColored(form.to, form.toClass) or form.to) or L("off_pick"))
    f.to:SetVariant(form.to and "gold" or "dark")
    for mode, b in pairs(f.modes) do
        b:SetLabel(L("req_mode_" .. mode))
        b:SetVariant(form.mode == mode and "gold" or "dark")
    end
    f.noteLabel:SetText(L("req_note"))
    f.give:SetLabel(L("off_give"))
    if form.item and form.to and form.mode then f.give:Enable() else f.give:Disable() end

    local toMe, fromMe = Offers.ToMe(), Offers.FromMe()
    view.listCap:SetText(L("off_list", #toMe, #fromMe))
    view.warn:SetText(Offers.OldCompanion() and L("off_old_companion") or "")
    for _, r in ipairs(view.rows) do r:Hide() end
    local rows = {}
    for _, o in ipairs(toMe) do rows[#rows + 1] = { offer = o, mine = false } end
    for _, o in ipairs(fromMe) do rows[#rows + 1] = { offer = o, mine = true } end
    for i, entry in ipairs(rows) do
        local o = entry.offer
        local r = view.rows[i] or view.NewRow()
        view.rows[i] = r
        r.offer = o
        local name, icon, hex = Requests.ItemInfo(o.item)
        r.icon:SetTexture(icon or UNKNOWN_ICON)
        r.name:SetText(hex .. (name or ("#" .. o.item)) .. "|r  |cffffffff\195\151" .. o.qty .. "|r")
        local who = entry.mine and L("off_to_line", o.to)
            or L("off_from_line", ns.ClassColored and ns.ClassColored(o.from, o.fromClass) or o.from)
        local parts = { who, Via(o.mode) }
        if o.note ~= "" then parts[#parts + 1] = "\194\171 " .. o.note .. " \194\187" end
        r.line:SetText(table.concat(parts, "  "))
        r.status:SetText(entry.mine and StatusText(o) or L("off_to_confirm"))
        r.yes:SetShown(not entry.mine)
        r.no:SetShown(not entry.mine)
        r.yes:SetLabel(L("req_got"))
        r.no:SetLabel(L("req_notgot"))
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", view.scroll.child, "TOPLEFT", 0, -(i - 1) * ROW_H)
        r:SetPoint("RIGHT", view.scroll.child, "RIGHT", -10, 0)
        r:Show()
    end
    view.empty:SetText(#rows == 0 and L("off_empty") or "")
    view.scroll:SetContentHeight(#rows * ROW_H)
end

function Offers.SetItem(item)
    form.item = item
    Offers.Refresh()
end

function Offers.SetRecipient(name, class)
    form.to, form.toClass = name, class
    if picker then picker:Hide() end
    Offers.Refresh()
end

function Offers.Form() return form end
function Offers.View() return view end

local function RefreshPicker()
    local w = picker
    if not (w and w:IsShown()) then return end
    w.ribbon:SetText(L("off_picker_title"))
    w.item:SetText(form.item and ItemTitle(form.item) or "")
    w.info:SetText(L("off_picker_hint"))
    local filter = Lower(w.filter:GetText())
    local list = {}
    for _, m in ipairs(Offers.Roster()) do
        if filter == "" or Lower(m.name):find(filter, 1, true) then list[#list + 1] = m end
    end
    for _, b in ipairs(w.rows) do b:Hide() end
    for i, m in ipairs(list) do
        local b = w.rows[i]
        if not b then
            b = CreateFrame("Button", nil, w.scroll.child)
            b:SetHeight(PICK_ROW_H)
            b.text = UI.Text(b, "GameFontHighlight")
            b.text:SetPoint("LEFT", 6, 0)
            b.text:SetPoint("RIGHT", -6, 0)
            b.text:SetWordWrap(false)
            b.hl = b:CreateTexture(nil, "HIGHLIGHT")
            b.hl:SetAllPoints()
            b.hl:SetColorTexture(1, 0.82, 0.2, 0.12)
            b:SetScript("OnClick", function(self) Offers.SetRecipient(self.member.name, self.member.class) end)
            w.rows[i] = b
        end
        b.member = m
        local name = ns.ClassColored and ns.ClassColored(m.name, m.class) or m.name
        local info = (m.level > 0 and (" |cff8f8f8f" .. m.level .. "|r") or "")
            .. (m.online and ("  |cff7fd07f" .. L("off_online") .. "|r") or "")
        b.text:SetText(name .. info)
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", w.scroll.child, "TOPLEFT", 0, -(i - 1) * PICK_ROW_H)
        b:SetPoint("RIGHT", w.scroll.child, "RIGHT", -10, 0)
        b:Show()
    end
    w.empty:SetText(#list == 0 and L("off_picker_empty") or "")
    w.scroll:SetContentHeight(#list * PICK_ROW_H)
end
Offers.RefreshPicker = RefreshPicker

function Offers.ShowPicker()
    if not db then return end
    if not picker then
        local w = Requests.SmallWindow("WallOfShameForeverOfferPicker", 380, 460, "offerPickerPosition")
        w.filterLabel = UI.Text(w, "GameFontHighlightSmall", UI.MUTED)
        w.filterLabel:SetPoint("TOPLEFT", 34, -96)
        w.filter = Requests.Edit(w, 200, 30)
        w.filter:SetPoint("LEFT", w.filterLabel, "RIGHT", 10, 0)
        w.filter:SetScript("OnTextChanged", function() RefreshPicker() end)
        w.scroll = UI.Scroll(w)
        w.scroll:SetPoint("TOPLEFT", 30, -126)
        w.scroll:SetPoint("BOTTOMRIGHT", -30, 30)
        w.empty = UI.Text(w, "GameFontHighlight", UI.MUTED)
        w.empty:SetPoint("TOPLEFT", 34, -134)
        w.empty:SetPoint("RIGHT", -34, 0)
        w.rows = {}
        w:SetScript("OnShow", function() RefreshPicker() end)
        picker = w
    end
    -- the roster is asked again: the game answers with GUILD_ROSTER_UPDATE
    if C_GuildInfo and C_GuildInfo.GuildRoster then C_GuildInfo.GuildRoster() elseif GuildRoster then GuildRoster() end
    picker.filterLabel:SetText(L("off_picker_filter"))
    picker.filter:SetText("")
    picker:Show()
    RefreshPicker()
end

function Offers.Picker() return picker end

-- Built by Requests.lua inside its panel, under the view buttons
function Offers.Build(parent, anchor)
    view = CreateFrame("Frame", nil, parent)
    view:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -10)
    view:SetPoint("BOTTOMRIGHT", 0, 0)

    local f = CreateFrame("Frame", nil, view)
    view.form = f
    f:SetPoint("TOPLEFT", 0, 0)
    f:SetPoint("RIGHT", 0, 0)
    f:SetHeight(150)
    UI.Panel(f)
    f.cap = UI.Caption(f, 15)
    f.cap:SetPoint("TOPLEFT", 16, -12)
    Requests.ItemSlot(f, function(item) Offers.SetItem(item) end, function() return form.item end)

    f.qtyLabel = UI.Text(f, "GameFontHighlightSmall", UI.MUTED)
    f.qtyLabel:SetPoint("TOPLEFT", 420, -36)
    f.qty = Requests.Edit(f, 56, 3, true)
    f.qty:SetPoint("TOPLEFT", f.qtyLabel, "BOTTOMLEFT", 6, -2)
    f.qty:SetText("1")
    f.toLabel = UI.Text(f, "GameFontHighlightSmall", UI.MUTED)
    f.toLabel:SetPoint("TOPLEFT", 490, -36)
    f.to = UI.Button(f, { width = 190, height = 22, size = 12, variant = "dark", onClick = function() Offers.ShowPicker() end })
    f.to:SetPoint("TOPLEFT", f.toLabel, "BOTTOMLEFT", 0, -2)

    f.modes = {}
    local prev
    for _, mode in ipairs({ "mail", "hand" }) do
        local b = UI.Button(f, { width = 110, height = 22, size = 12, onClick = function()
            form.mode = mode
            Offers.Refresh()
        end })
        if prev then b:SetPoint("LEFT", prev, "RIGHT", 6, 0) else b:SetPoint("TOPLEFT", 80, -88) end
        f.modes[mode] = b
        prev = b
    end
    f.noteLabel = UI.Text(f, "GameFontHighlightSmall", UI.MUTED)
    f.noteLabel:SetPoint("TOPLEFT", 80, -120)
    f.note = Requests.Edit(f, 380, NOTE_MAX)
    f.note:SetPoint("LEFT", f.noteLabel, "RIGHT", 10, 0)
    f.give = UI.Button(f, { width = 130, onClick = function()
        local to = form.to
        local id, err = Offers.Give(form.item, f.qty:GetText(), to, form.mode, f.note:GetText())
        if not id then
            ns.Print(L(err or "req_err_item"))
            return
        end
        form.item, form.to, form.toClass, form.mode = nil, nil, nil, nil
        f.qty:SetText("1")
        f.note:SetText("")
        ns.Print(L("off_sent", to))
        Offers.Refresh()
        if Requests.Refresh then Requests.Refresh() end
        if ns.Hub then ns.Hub.Refresh() end
    end })
    f.give:SetPoint("BOTTOMRIGHT", -16, 14)

    local list = CreateFrame("Frame", nil, view)
    view.listFrame = list
    list:SetPoint("TOPLEFT", f, "BOTTOMLEFT", 0, -12)
    list:SetPoint("BOTTOMRIGHT", 0, 0)
    UI.Panel(list)
    view.listCap = UI.Caption(list, 15)
    view.listCap:SetPoint("TOPLEFT", 16, -12)
    view.warn = UI.Text(list, "GameFontHighlightSmall", { 1, 0.55, 0.35 })
    view.warn:SetPoint("TOPRIGHT", -16, -14)
    view.warn:SetPoint("LEFT", view.listCap, "RIGHT", 16, 0)
    view.warn:SetJustifyH("RIGHT")
    view.scroll = UI.Scroll(list)
    view.scroll:SetPoint("TOPLEFT", 12, -36)
    view.scroll:SetPoint("BOTTOMRIGHT", -8, 8)
    view.empty = UI.Text(list, "GameFontHighlight", UI.MUTED)
    view.empty:SetPoint("TOPLEFT", 16, -44)
    view.empty:SetPoint("RIGHT", -16, 0)
    view.rows = {}
    function view.NewRow()
        local r = CreateFrame("Frame", nil, view.scroll.child)
        r:SetHeight(ROW_H)
        r:EnableMouse(true)
        r.iconFrame = CreateFrame("Frame", nil, r)
        r.iconFrame:SetSize(36, 36)
        r.iconFrame:SetPoint("LEFT", 4, 0)
        r.icon = r.iconFrame:CreateTexture(nil, "ARTWORK")
        r.icon:SetAllPoints()
        for _, key in ipairs({ "name", "line", "status" }) do
            r[key] = UI.Text(r, key == "name" and "GameFontNormal" or "GameFontHighlightSmall", key == "status" and UI.MUTED or nil)
            r[key]:SetPoint("RIGHT", -200, 0)
            r[key]:SetWordWrap(false)
        end
        r.name:SetPoint("TOPLEFT", r.iconFrame, "TOPRIGHT", 10, -1)
        r.line:SetPoint("TOPLEFT", r.name, "BOTTOMLEFT", 0, -3)
        r.status:SetPoint("TOPLEFT", r.line, "BOTTOMLEFT", 0, -3)
        local function Answer(self, got)
            local o = self:GetParent().offer
            if not o then return end
            Offers.Confirm(o, got)
            ns.Print(L(got and "off_did_got" or "off_did_notgot", o.from))
            Offers.Refresh()
            if Requests.Refresh then Requests.Refresh() end
            if ns.Hub then ns.Hub.Refresh() end
        end
        r.no = UI.Button(r, { width = 96, height = 22, size = 12, variant = "red", onClick = function(self) Answer(self, false) end })
        r.no:SetPoint("RIGHT", -4, 0)
        r.yes = UI.Button(r, { width = 90, height = 22, size = 12, onClick = function(self) Answer(self, true) end })
        r.yes:SetPoint("RIGHT", r.no, "LEFT", -6, 0)
        r.sep = UI.Line(r, 0.12)
        r.sep:SetPoint("BOTTOMLEFT", 0, 0)
        r.sep:SetPoint("BOTTOMRIGHT", 0, 0)
        r:SetScript("OnEnter", function(self)
            if not (self.offer and GameTooltip.SetItemByID) then return end
            GameTooltip:SetOwner(self.iconFrame, "ANCHOR_RIGHT")
            pcall(GameTooltip.SetItemByID, GameTooltip, self.offer.item)
            GameTooltip:Show()
        end)
        r:SetScript("OnLeave", function() GameTooltip:Hide() end)
        return r
    end
    view:SetScript("OnShow", function() Offers.Refresh() end)
    view:Hide()
    return view
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("GUILD_ROSTER_UPDATE")
events:RegisterEvent("GET_ITEM_INFO_RECEIVED")
events:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LOGIN" then
        db = ns.GetDB and ns.GetDB()
        if db then Offers.Notice() end
    elseif event == "GUILD_ROSTER_UPDATE" then
        RefreshPicker()
    elseif event == "GET_ITEM_INFO_RECEIVED" then
        Offers.Refresh()
    end
end)
