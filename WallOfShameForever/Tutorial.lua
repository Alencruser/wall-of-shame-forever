-- Wall of Shame Forever: the install guide (v0.9.5), a small calm window in 5 steps shown at the first launch
-- of the addon on this account (« Plus tard »: again at the next login), and with /wos tuto. Addon only: in a
-- guild, the guild is already the group; without one, a player invents a code (swf1. then at least 6 letters,
-- digits, - or _) and the others type the same one. The guide never blocks: what is missing is listed at the
-- end. Its look is its own (dark slate, thin rim, quiet gold), not the forge kit of UI.lua: easy to read.
-- db.tutorial: "new" (never shown), "later", "done". Players who had the addon before this version: "done".
-- Loaded after WallOfShameForever.lua, which gives ns.ValidCode, ns.SetConnection, ns.OnlinePeers,
-- ns.PingPeers, ns.TestBanners.

local ADDON_NAME, ns = ...
local Tutorial = {}
ns.Tutorial = Tutorial

local W, H = 440, 410
local PAD = 18
local WHITE = "Interface\\Buttons\\WHITE8X8"
local ICON_OK = "|TInterface\\RaidFrame\\ReadyCheck-Ready:14:14|t"
local ICON_BAD = "|TInterface\\RaidFrame\\ReadyCheck-NotReady:14:14|t"
local ICON_WAIT = "|TInterface\\RaidFrame\\ReadyCheck-Waiting:14:14|t"
local SHOW_DELAY = 6 -- seconds after login (the chat and the rest of the UI first)

local C = {
    panel = { 0.07, 0.078, 0.10, 0.96 },
    head = { 0.12, 0.13, 0.17, 1 },
    rim = { 0.23, 0.25, 0.30, 1 },
    rimHi = { 0.35, 0.38, 0.44, 1 },
    box = { 0.11, 0.12, 0.15, 1 },
    gold = { 0.91, 0.76, 0.35 },
    text = { 0.90, 0.89, 0.84 },
    muted = { 0.60, 0.63, 0.67 },
    ok = { 0.44, 0.82, 0.54 },
    warn = { 0.91, 0.64, 0.29 },
    bad = { 0.90, 0.40, 0.36 },
}

local db, L
local win
local step = 1
local state = { mode = nil, saved = false, error = nil, closing = false }
local STEPS = { "welcome", "group", "code", "check", "done" }

local function inGuild() return IsInGuild and IsInGuild() end
local function hex(c) return string.format("|cff%02x%02x%02x", c[1] * 255, c[2] * 255, c[3] * 255) end

-------------------------------------------------------------------------------
-- Small pieces
-------------------------------------------------------------------------------

local function Fill(frame, c, layer)
    local t = frame:CreateTexture(nil, layer or "BACKGROUND")
    t:SetTexture(WHITE)
    t:SetVertexColor(c[1], c[2], c[3], c[4] or 1)
    t:SetAllPoints()
    return t
end

-- 1-pixel rim around a frame
local function Rim(frame, c)
    for _, side in ipairs({ "TOP", "BOTTOM", "LEFT", "RIGHT" }) do
        local t = frame:CreateTexture(nil, "BORDER")
        t:SetTexture(WHITE)
        t:SetVertexColor(c[1], c[2], c[3], c[4] or 1)
        if side == "TOP" or side == "BOTTOM" then
            t:SetPoint(side .. "LEFT"); t:SetPoint(side .. "RIGHT"); t:SetHeight(1)
        else
            t:SetPoint("TOP" .. side); t:SetPoint("BOTTOM" .. side); t:SetWidth(1)
        end
    end
end

local function Text(parent, template, color, width)
    local fs = parent:CreateFontString(nil, "OVERLAY", template or "GameFontHighlight")
    local c = color or C.text
    fs:SetTextColor(c[1], c[2], c[3])
    fs:SetJustifyH("LEFT")
    fs:SetJustifyV("TOP")
    if width then fs:SetWidth(width) end
    if fs.SetWordWrap then fs:SetWordWrap(true) end
    return fs
end

-- Flat button; primary: gold
local function Button(parent, label, primary, onClick)
    local b = CreateFrame("Button", nil, parent)
    b:SetHeight(24)
    b.bg = Fill(b, primary and { 0.29, 0.24, 0.11, 1 } or { 0.15, 0.17, 0.21, 1 })
    Rim(b, primary and { 0.54, 0.45, 0.20, 1 } or C.rimHi)
    b.label = b:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    b.label:SetPoint("CENTER", 0, 0)
    local c = primary and { 1, 0.91, 0.63 } or C.text
    b.label:SetTextColor(c[1], c[2], c[3])
    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture(WHITE)
    hl:SetVertexColor(1, 1, 1, 0.06)
    hl:SetAllPoints()
    function b:SetLabel(text)
        self.label:SetText(text)
        self:SetWidth(math.max(70, (self.label:GetStringWidth() or 0) + 28))
    end
    b:SetLabel(label)
    b:SetScript("OnClick", function(self)
        if PlaySound then pcall(PlaySound, SOUNDKIT and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON or 856) end
        onClick(self)
    end)
    b:SetScript("OnDisable", function(self) self:SetAlpha(0.45) end)
    b:SetScript("OnEnable", function(self) self:SetAlpha(1) end)
    return b
end

-- Status line in a box: :Set(kind, text), kind "ok", "warn", "bad"
local function Status(parent, width)
    local f = CreateFrame("Frame", nil, parent)
    f:SetWidth(width)
    Fill(f, C.box)
    f.rim = {}
    for _, side in ipairs({ "TOP", "BOTTOM", "LEFT", "RIGHT" }) do
        local t = f:CreateTexture(nil, "BORDER")
        t:SetTexture(WHITE)
        if side == "TOP" or side == "BOTTOM" then
            t:SetPoint(side .. "LEFT"); t:SetPoint(side .. "RIGHT"); t:SetHeight(1)
        else
            t:SetPoint("TOP" .. side); t:SetPoint("BOTTOM" .. side); t:SetWidth(1)
        end
        f.rim[#f.rim + 1] = t
    end
    f.text = Text(f, "GameFontHighlight", C.text, width - 20)
    f.text:SetPoint("TOPLEFT", 10, -7)
    function f:Set(kind, text)
        local icon = kind == "ok" and ICON_OK or kind == "bad" and ICON_BAD or ICON_WAIT
        local c = C[kind] or C.rimHi
        for _, t in ipairs(self.rim) do t:SetVertexColor(c[1] * 0.55, c[2] * 0.55, c[3] * 0.55, 1) end
        self.text:SetText(icon .. " " .. text)
        self:SetHeight((self.text:GetStringHeight() or 14) + 14)
    end
    return f
end

-------------------------------------------------------------------------------
-- Window
-------------------------------------------------------------------------------

local function Close(reason)
    if not win then return end
    state.closing = true
    if reason == "later" then
        db.tutorial = "later"
        ns.Print(L("tuto_later"))
    else
        db.tutorial = "done"
        ns.Print(reason == "finished" and L("tuto_finished") or L("tuto_closed"))
    end
    win:Hide()
    state.closing = false
end

local body = {} -- one frame per step, built once
Tutorial.body = body -- for the tests (companion/tests/test_tutorial.py)
local Render

-- Places the visible regions of a step top-down
local function Stack(frame, items)
    local y = 0
    for _, item in ipairs(items) do
        local region, gap = item[1], item[2] or 9
        if region:IsShown() then
            region:ClearAllPoints()
            region:SetPoint("TOPLEFT", frame, "TOPLEFT", item[3] or 0, -y)
            local h = region.GetStringHeight and region:GetStringHeight() or region:GetHeight()
            y = y + (h or 0) + gap
        end
    end
end

local BW = W - PAD * 2

local function BuildWelcome(f)
    f.title = Text(f, "GameFontNormalLarge", { 1, 1, 1 }, BW)
    f.p1 = Text(f, "GameFontHighlight", C.text, BW)
    f.p2 = Text(f, "GameFontHighlightSmall", C.muted, BW)
    function f:Update()
        self.title:SetText(L("tuto_welcome_title"))
        self.p1:SetText(L("tuto_welcome_text"))
        self.p2:SetText(L("tuto_welcome_note"))
        Stack(self, { { self.title, 10 }, { self.p1, 10 }, { self.p2 } })
    end
end

local function Choice(parent, onClick)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize((BW - 10) / 2, 74)
    b.bg = Fill(b, C.box)
    Rim(b, C.rimHi)
    b.title = Text(b, "GameFontNormal", { 1, 1, 1 }, (BW - 10) / 2 - 20)
    b.title:SetPoint("TOPLEFT", 10, -9)
    b.sub = Text(b, "GameFontHighlightSmall", C.muted, (BW - 10) / 2 - 20)
    b.sub:SetPoint("TOPLEFT", b.title, "BOTTOMLEFT", 0, -4)
    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetTexture(WHITE)
    hl:SetVertexColor(1, 1, 1, 0.05)
    hl:SetAllPoints()
    function b:SetOn(on)
        local c = on and { 0.16, 0.15, 0.09, 1 } or C.box
        self.bg:SetVertexColor(c[1], c[2], c[3], c[4])
    end
    b:SetScript("OnClick", onClick)
    return b
end

local function BuildGroup(f)
    f.title = Text(f, "GameFontNormalLarge", { 1, 1, 1 }, BW)
    f.status = Status(f, BW)
    f.p1 = Text(f, "GameFontHighlight", C.text, BW)
    f.p2 = Text(f, "GameFontHighlightSmall", C.muted, BW)
    f.row = CreateFrame("Frame", nil, f)
    f.row:SetSize(BW, 74)
    local function Pick(mode)
        if state.mode ~= mode then state.saved, state.error = false, nil end
        state.mode = mode
        step = 3
        Render()
    end
    f.create = Choice(f.row, function() Pick("create") end)
    f.create:SetPoint("TOPLEFT")
    f.join = Choice(f.row, function() Pick("join") end)
    f.join:SetPoint("TOPRIGHT")
    function f:Update()
        self.title:SetText(L("tuto_group_title"))
        local guild = inGuild()
        self.status:SetShown(guild)
        self.p2:SetShown(guild)
        self.p1:SetShown(not guild)
        self.row:SetShown(not guild)
        if guild then
            self.status:Set("ok", L("tuto_group_guild"))
            self.p2:SetText(L("tuto_group_guild_note"))
        else
            self.p1:SetText(L("tuto_group_text"))
            self.create.title:SetText(L("tuto_create"))
            self.create.sub:SetText(L("tuto_create_sub"))
            self.join.title:SetText(L("tuto_join"))
            self.join.sub:SetText(L("tuto_join_sub"))
            self.create:SetOn(state.mode == "create")
            self.join:SetOn(state.mode == "join")
        end
        Stack(self, { { self.title, 10 }, { self.status }, { self.p1, 10 }, { self.row }, { self.p2 } })
    end
end

local RULES = {
    { "tuto_rule_prefix", function(c) return c:sub(1, 5) == "swf1." end },
    { "tuto_rule_length", function(c) return #c - 5 >= 6 end },
    { "tuto_rule_chars", function(c) return #c > 5 and c:sub(6):match("^[%w_%-]+$") ~= nil end },
}

local function BuildCode(f)
    f.title = Text(f, "GameFontNormalLarge", { 1, 1, 1 }, BW)
    f.status = Status(f, BW)
    f.p1 = Text(f, "GameFontHighlight", C.text, BW)
    f.p2 = Text(f, "GameFontHighlightSmall", C.muted, BW)
    f.field = CreateFrame("Frame", nil, f)
    f.field:SetSize(BW, 26)
    local boxFrame = CreateFrame("Frame", nil, f.field)
    boxFrame:SetPoint("TOPLEFT")
    boxFrame:SetSize(BW - 96, 26)
    Fill(boxFrame, { 0.04, 0.045, 0.06, 1 })
    Rim(boxFrame, C.rimHi)
    local edit = CreateFrame("EditBox", nil, boxFrame)
    edit:SetPoint("TOPLEFT", 7, -2)
    edit:SetPoint("BOTTOMRIGHT", -7, 2)
    edit:SetFontObject(ChatFontNormal)
    edit:SetAutoFocus(false)
    edit:SetMaxLetters(60)
    f.edit = edit
    local function Validate()
        local code = (edit:GetText() or ""):match("^%s*(.-)%s*$")
        if ns.ValidCode(code) then
            state.saved = ns.SetConnection(code)
            state.error = not state.saved and L("tuto_code_refused") or nil
        else
            state.saved = false
            state.error = state.mode == "create" and L("tuto_code_rules") or L("tuto_code_bad")
        end
        edit:ClearFocus()
        Render()
    end
    f.go = Button(f.field, L("tuto_validate"), false, Validate)
    f.go:SetPoint("TOPRIGHT", 0, -1)
    f.go:SetWidth(86)
    edit:SetScript("OnEnterPressed", Validate)
    edit:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    f.rules = {}
    for i = 1, #RULES do f.rules[i] = Text(f, "GameFontHighlightSmall", C.muted, BW) end
    edit:SetScript("OnTextChanged", function(self, user)
        if not user then return end
        state.saved, state.error = false, nil
        f:UpdateRules()
        f.result:Hide()
        f.share:Hide()
        f.shareNote:Hide()
        f:Layout()
    end)
    f.result = Status(f, BW)
    -- the code, selected so a Ctrl+C copies it, to hand it to friends
    f.share = CreateFrame("EditBox", nil, f)
    f.share:SetSize(BW, 30)
    Fill(f.share, { 0.04, 0.045, 0.06, 1 })
    Rim(f.share, { 0.54, 0.45, 0.20, 1 })
    f.share:SetFontObject(GameFontNormalLarge)
    f.share:SetJustifyH("CENTER")
    f.share:SetAutoFocus(false)
    f.share:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    f.share:SetScript("OnTextChanged", function(self, user) if user then self:SetText(db.connection or "") self:HighlightText() end end)
    f.share:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
    f.shareNote = Text(f, "GameFontHighlightSmall", C.muted, BW)
    function f:UpdateRules()
        local code = (edit:GetText() or ""):match("^%s*(.-)%s*$")
        for i, rule in ipairs(RULES) do
            local ok = rule[2](code)
            self.rules[i]:SetText((ok and ICON_OK or "|cff707070o|r") .. " " .. (ok and hex(C.ok) or "") .. L(rule[1]) .. (ok and "|r" or ""))
        end
    end
    function f:Layout()
        Stack(self, {
            { self.title, 10 }, { self.status }, { self.p1, 6 }, { self.p2, 10 }, { self.field, 8 },
            { self.rules[1], 3 }, { self.rules[2], 3 }, { self.rules[3], 10 }, { self.result, 8 }, { self.share, 4 },
            { self.shareNote },
        })
    end
    function f:Update()
        local guild = inGuild()
        local create = state.mode == "create"
        self.title:SetText(guild and L("tuto_code_title") or create and L("tuto_create_title") or L("tuto_join_title"))
        local asking = not guild and state.mode ~= nil
        self.status:SetShown(not asking)
        if guild then
            self.status:Set("ok", L("tuto_code_guild"))
        elseif not state.mode then
            self.status:Set("warn", L("tuto_code_pick"))
        end
        self.p1:SetShown(asking)
        self.p2:SetShown(asking and create)
        self.field:SetShown(asking)
        for _, r in ipairs(self.rules) do r:SetShown(asking and create) end
        if asking then
            self.p1:SetText(create and L("tuto_create_text") or L("tuto_join_text"))
            self.p2:SetText(L("tuto_create_example"))
            self.go:SetLabel(L("tuto_validate"))
            self.go:SetWidth(86)
            if state.saved and db.connection and (edit:GetText() or "") == "" then edit:SetText(db.connection) end
            self:UpdateRules()
        end
        local done = asking and state.saved
        self.result:SetShown(asking and (state.saved or state.error ~= nil))
        if done then
            self.result:Set("ok", create and L("tuto_code_saved_create") or L("tuto_code_saved_join"))
        elseif state.error then
            self.result:Set("bad", state.error)
        end
        self.share:SetShown(done and create)
        self.shareNote:SetShown(done and create)
        if done and create then
            self.share:SetText(db.connection or "")
            self.shareNote:SetText(L("tuto_share_note"))
        end
        self:Layout()
    end
end

local function BuildCheck(f)
    f.title = Text(f, "GameFontNormalLarge", { 1, 1, 1 }, BW)
    f.status = Status(f, BW)
    f.p1 = Text(f, "GameFontHighlight", C.text, BW)
    f.test = Button(f, L("tuto_test"), false, function()
        if ns.TestBanners then ns.TestBanners() end
    end)
    f.note = Text(f, "GameFontHighlightSmall", C.muted, BW)
    function f:Update()
        self.title:SetText(L("tuto_check_title"))
        local ready = inGuild() or db.connection ~= nil
        local peers = ns.OnlinePeers and ns.OnlinePeers() or {}
        if not ready then
            self.status:Set("bad", L("tuto_check_nocode"))
        elseif #peers > 0 then
            local shown = {}
            for i = 1, math.min(5, #peers) do shown[i] = peers[i] end
            self.status:Set("ok", L(inGuild() and "tuto_check_guild" or "tuto_check_friends", #peers, table.concat(shown, ", ")))
        else
            self.status:Set("warn", L(inGuild() and "tuto_check_guild_none" or "tuto_check_none"))
        end
        self.p1:SetText(L("tuto_check_test"))
        self.test:SetLabel(L("tuto_test"))
        self.note:SetText(L("tuto_check_note"))
        self.note:SetShown(ready and not inGuild())
        Stack(self, { { self.title, 10 }, { self.status, 12 }, { self.p1, 8 }, { self.test, 12 }, { self.note } })
    end
end

local function BuildDone(f)
    f.title = Text(f, "GameFontNormalLarge", { 1, 1, 1 }, BW)
    f.status = Status(f, BW)
    f.p1 = Text(f, "GameFontHighlight", C.text, BW)
    function f:Update()
        self.title:SetText(L("tuto_done_title"))
        if inGuild() then
            self.status:Set("ok", L("tuto_done_guild"))
        elseif db.connection then
            self.status:Set("ok", L("tuto_done_code", db.connection))
        else
            self.status:Set("bad", L("tuto_done_nocode"))
        end
        self.p1:SetText(L("tuto_done_commands"))
        Stack(self, { { self.title, 10 }, { self.status, 12 }, { self.p1 } })
    end
end

local BUILDERS = { welcome = BuildWelcome, group = BuildGroup, code = BuildCode, check = BuildCheck, done = BuildDone }

local function Build()
    win = CreateFrame("Frame", "WallOfShameTutorial", UIParent)
    win:SetSize(W, H)
    win:SetFrameStrata("DIALOG")
    win:SetToplevel(true)
    win:SetPoint("CENTER", 0, 60)
    win:SetMovable(true)
    win:SetClampedToScreen(true)
    win:EnableMouse(true)
    win:RegisterForDrag("LeftButton")
    win:SetScript("OnDragStart", win.StartMoving)
    win:SetScript("OnDragStop", win.StopMovingOrSizing)
    Fill(win, C.panel)
    Rim(win, C.rim)
    -- outer black line, like a shadow
    local shade = CreateFrame("Frame", nil, win)
    shade:SetPoint("TOPLEFT", -1, 1)
    shade:SetPoint("BOTTOMRIGHT", 1, -1)
    shade:SetFrameLevel(math.max(0, win:GetFrameLevel() - 1))
    Rim(shade, { 0, 0, 0, 0.9 })

    local head = CreateFrame("Frame", nil, win)
    head:SetPoint("TOPLEFT", 1, -1)
    head:SetPoint("TOPRIGHT", -1, -1)
    head:SetHeight(32)
    Fill(head, C.head)
    local line = head:CreateTexture(nil, "BORDER")
    line:SetTexture(WHITE)
    line:SetVertexColor(C.rim[1], C.rim[2], C.rim[3], 1)
    line:SetPoint("BOTTOMLEFT"); line:SetPoint("BOTTOMRIGHT"); line:SetHeight(1)
    win.title = head:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    win.title:SetPoint("LEFT", 14, 0)
    win.counter = head:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    win.counter:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
    win.counter:SetPoint("RIGHT", -36, 0)
    local close = CreateFrame("Button", nil, head, "UIPanelCloseButton")
    close:SetSize(26, 26)
    close:SetPoint("RIGHT", -3, 0)
    close:SetScript("OnClick", function() Close("closed") end)

    win.dots = {}
    local dw = (W - PAD * 2 - 6 * (#STEPS - 1)) / #STEPS
    for i = 1, #STEPS do
        local d = win:CreateTexture(nil, "ARTWORK")
        d:SetTexture(WHITE)
        d:SetSize(dw, 3)
        d:SetPoint("TOPLEFT", PAD + (i - 1) * (dw + 6), -44)
        win.dots[i] = d
    end

    for _, id in ipairs(STEPS) do
        local f = CreateFrame("Frame", nil, win)
        f:SetPoint("TOPLEFT", PAD, -60)
        f:SetPoint("BOTTOMRIGHT", -PAD, 50)
        BUILDERS[id](f)
        f:Hide()
        body[id] = f
    end

    local foot = win:CreateTexture(nil, "BORDER")
    foot:SetTexture(WHITE)
    foot:SetVertexColor(C.rim[1], C.rim[2], C.rim[3], 0.7)
    foot:SetPoint("BOTTOMLEFT", 1, 44)
    foot:SetPoint("BOTTOMRIGHT", -1, 44)
    foot:SetHeight(1)
    win.left = Button(win, "", false, function()
        if step == 1 then Close("later") else step = step - 1; Render() end
    end)
    win.left:SetPoint("BOTTOMLEFT", PAD, 11)
    win.right = Button(win, "", true, function()
        if step == #STEPS then Close("finished") else step = step + 1; Render() end
    end)
    win.right:SetPoint("BOTTOMRIGHT", -PAD, 11)

    -- Escape closes it like the cross
    tinsert(UISpecialFrames, "WallOfShameTutorial")
    win:SetScript("OnHide", function()
        if not state.closing and db.tutorial ~= "done" and db.tutorial ~= "later" then
            db.tutorial = "done"
            ns.Print(L("tuto_closed"))
        end
    end)
    -- the check step follows the friends who answer
    local elapsed = 0
    win:SetScript("OnUpdate", function(_, dt)
        elapsed = elapsed + dt
        if elapsed < 2 then return end
        elapsed = 0
        if STEPS[step] == "check" then body.check:Update() end
    end)
end

Render = function()
    if not win then Build() end
    win.title:SetText(L("tuto_window_title"))
    win.counter:SetText(step .. " / " .. #STEPS)
    for i, d in ipairs(win.dots) do
        local c = i < step and { 0.54, 0.48, 0.27 } or i == step and C.gold or { 0.17, 0.19, 0.23 }
        d:SetVertexColor(c[1], c[2], c[3], 1)
    end
    for i, id in ipairs(STEPS) do body[id]:SetShown(i == step) end
    body[STEPS[step]]:Update()
    if STEPS[step] == "check" and ns.PingPeers then ns.PingPeers() end
    win.left:SetLabel(step == 1 and L("tuto_later_button") or L("tuto_back"))
    win.right:SetLabel(step == 1 and L("tuto_start") or step == #STEPS and L("tuto_finish") or L("tuto_next"))
end

-- /wos tuto, and the first launch
function Tutorial.Open()
    step = 1
    state.mode, state.saved, state.error = nil, false, nil
    if db.tutorial ~= "done" then db.tutorial = db.tutorial or "new" end
    Render()
    if body.code then body.code.edit:SetText("") end
    win:Show()
end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", function(_, event, name)
    if event == "ADDON_LOADED" then
        if name ~= ADDON_NAME then return end
        db = ns.GetDB()
        L = ns.L
        -- players who had the addon before the guide: never shown on its own
        if db and db.tutorial == nil then
            db.tutorial = (next(db.members or {}) ~= nil or db.connection) and "done" or "new"
        end
    elseif event == "PLAYER_LOGIN" then
        if db and (db.tutorial == "new" or db.tutorial == "later") then
            C_Timer.After(SHOW_DELAY, function()
                if not InCombatLockdown or not InCombatLockdown() then Tutorial.Open() end
            end)
        end
    end
end)
