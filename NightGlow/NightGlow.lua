-- NightGlow for WoW / WotLK 3.3.5a
-- Toggles the Full-Screen Glow CVar (ffxGlow) based on in-game/server time.
-- Uses GetGameTime(), not local PC time.
-- v1.02.000 redesigns the standalone GUI with a self-contained dark panel theme.

local ADDON_NAME = "NightGlow";

local defaults = {
    enabled = true,
    nightStart = (19 * 60),       -- 19:00, practical default
    dayStart = (5 * 60) + 30,     -- 05:30, practical default
    checkInterval = 60,           -- seconds
    announceChanges = true,
    overrideMode = "auto"         -- "auto", "force_on", "force_off"
};

local frame = CreateFrame("Frame");
local elapsedSinceCheck = 0;
local lastAppliedGlow = nil;
local lastAnnouncedGlow = nil;
local lastAutomaticEventCheck = -1;
local NightGlow_UpdateGUI;

local function Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cff99ccffNightGlow:|r " .. tostring(msg));
end

local function NormalizeNumber(value)
    local n = tonumber(value);
    if not n or n ~= n or n == math.huge or n == -math.huge then
        return nil;
    end
    return n;
end

local function NormalizeTimeValue(value, fallback)
    local n = NormalizeNumber(value);
    if not n then return fallback; end
    n = math.floor(n);
    if n < 0 or n >= 1440 then return fallback; end
    return n;
end

local function NormalizeIntervalValue(value)
    local n = NormalizeNumber(value);
    if not n then return defaults.checkInterval; end
    n = math.floor(n);
    if n < 5 then return defaults.checkInterval; end
    return n;
end

local function CopyDefaults()
    if type(NightGlowDB) ~= "table" then
        NightGlowDB = {};
    end

    for k, v in pairs(defaults) do
        if NightGlowDB[k] == nil then
            NightGlowDB[k] = v;
        end
    end

    if type(NightGlowDB.enabled) ~= "boolean" then
        NightGlowDB.enabled = defaults.enabled;
    end
    if type(NightGlowDB.announceChanges) ~= "boolean" then
        NightGlowDB.announceChanges = defaults.announceChanges;
    end

    NightGlowDB.nightStart = NormalizeTimeValue(NightGlowDB.nightStart, defaults.nightStart);
    NightGlowDB.dayStart = NormalizeTimeValue(NightGlowDB.dayStart, defaults.dayStart);
    NightGlowDB.checkInterval = NormalizeIntervalValue(NightGlowDB.checkInterval);

    -- An equal ON/OFF time has no meaningful night period. Repair corrupted or
    -- legacy SavedVariables back to the safe defaults instead of silently
    -- behaving as "never night".
    if NightGlowDB.nightStart == NightGlowDB.dayStart then
        NightGlowDB.nightStart = defaults.nightStart;
        NightGlowDB.dayStart = defaults.dayStart;
    end

    if NightGlowDB.overrideMode ~= "auto" and NightGlowDB.overrideMode ~= "force_on" and NightGlowDB.overrideMode ~= "force_off" then
        NightGlowDB.overrideMode = "auto";
    end
end

local function FormatTime(totalMinutes)
    totalMinutes = math.floor(tonumber(totalMinutes) or 0) % 1440;
    local h = math.floor(totalMinutes / 60);
    local m = totalMinutes - (h * 60);
    return string.format("%02d:%02d", h, m);
end

local function ParseTime(text)
    if not text then return nil; end
    text = string.gsub(text, "^%s+", "");
    text = string.gsub(text, "%s+$", "");

    local h, m = string.match(text, "^(%d%d?):(%d%d)$");
    if not h then
        h = string.match(text, "^(%d%d?)$");
        m = "0";
    end

    h = tonumber(h);
    m = tonumber(m);

    if not h or not m or h < 0 or h > 23 or m < 0 or m > 59 then
        return nil;
    end

    return (h * 60) + m;
end

local function ParseInterval(text)
    if not text then return nil; end
    text = string.gsub(text, "^%s+", "");
    text = string.gsub(text, "%s+$", "");

    local digits = string.match(text, "^(%d+)$");
    if not digits then return nil; end

    local seconds = tonumber(digits);
    if not seconds or seconds < 5 then return nil; end
    return math.floor(seconds);
end

local function IsNight(totalMinutes)
    local nightStart = NightGlowDB.nightStart;
    local dayStart = NightGlowDB.dayStart;

    if nightStart == dayStart then
        return false;
    end

    -- Normal case for a night period that crosses midnight, e.g. 19:00 -> 05:30.
    if nightStart > dayStart then
        return totalMinutes >= nightStart or totalMinutes < dayStart;
    end

    -- Also support unusual same-day night ranges, e.g. 01:00 -> 05:00.
    return totalMinutes >= nightStart and totalMinutes < dayStart;
end

local function GetCurrentGameMinutes()
    local hour, minute = GetGameTime();
    return (hour * 60) + minute, hour, minute;
end

local function SetGlowValue(wantedGlow, silent, reason, acknowledgeSilent)
    local wantedValue = wantedGlow and "1" or "0";
    local currentValue = GetCVar("ffxGlow");
    local cvarChanged = currentValue ~= wantedValue;
    local firstApplication = lastAppliedGlow == nil;

    if cvarChanged then
        SetCVar("ffxGlow", wantedValue);
    end

    -- Track announcements separately from applications. This prevents a silent
    -- zone-event check from swallowing a real scheduled transition before the
    -- next normal 60-second check can announce it.
    if NightGlowDB.announceChanges and not silent and lastAnnouncedGlow ~= wantedGlow then
        if reason and reason ~= "" then
            Print("Full-Screen Glow " .. (wantedGlow and "ON" or "OFF") .. " (" .. reason .. ").");
        else
            Print("Full-Screen Glow " .. (wantedGlow and "ON" or "OFF") .. ".");
        end
    end

    lastAppliedGlow = wantedGlow;

    -- A first silent login/world check establishes a baseline without later
    -- producing a delayed login announcement. Explicit user actions also pass
    -- acknowledgeSilent=true because their own confirmation text is enough.
    if not silent or acknowledgeSilent or firstApplication or not NightGlowDB.announceChanges then
        lastAnnouncedGlow = wantedGlow;
    end

    if NightGlow_UpdateGUI then NightGlow_UpdateGUI(); end
    return cvarChanged;
end

local function WantedGlowFromMode(totalMinutes)
    if NightGlowDB.overrideMode == "force_on" then
        return true, "forced on";
    elseif NightGlowDB.overrideMode == "force_off" then
        return false, "forced off";
    end
    return IsNight(totalMinutes), "auto";
end

function NightGlow_Check(silent, allowWhenDisabled, acknowledgeSilent)
    CopyDefaults();
    if not NightGlowDB.enabled and not allowWhenDisabled then
        return false, nil, "disabled", false;
    end

    local totalMinutes = GetCurrentGameMinutes();
    local wantedGlow, reason = WantedGlowFromMode(totalMinutes);
    local cvarChanged = SetGlowValue(wantedGlow, silent, reason, acknowledgeSilent);
    return true, wantedGlow, reason, cvarChanged;
end

local function ManualCheckNow()
    local applied, wantedGlow, reason = NightGlow_Check(true, true, true);
    local _, h, m = GetCurrentGameMinutes();
    local cvar = GetCVar("ffxGlow") or "unknown";

    if applied then
        Print("check now: game time " .. string.format("%02d:%02d", h, m)
            .. ", wanted glow " .. (wantedGlow and "ON" or "OFF")
            .. " (" .. tostring(reason) .. "), ffxGlow=" .. tostring(cvar) .. ".");
    end
end

local function Status()
    CopyDefaults();
    local totalMinutes, h, m = GetCurrentGameMinutes();
    local wantedGlow, reason = WantedGlowFromMode(totalMinutes);
    local night = IsNight(totalMinutes);
    local cvar = GetCVar("ffxGlow") or "unknown";

    Print("status:");
    Print("enabled: " .. tostring(NightGlowDB.enabled));
    Print("mode: " .. tostring(NightGlowDB.overrideMode));
    Print("game time: " .. string.format("%02d:%02d", h, m));
    Print("night: " .. tostring(night));
    Print("wanted: " .. (wantedGlow and "glow on" or "glow off"));
    Print("reason: " .. tostring(reason));
    Print("ffxGlow: " .. tostring(cvar));
    Print("nightStart: " .. FormatTime(NightGlowDB.nightStart));
    Print("dayStart: " .. FormatTime(NightGlowDB.dayStart));
    Print("interval: " .. tostring(NightGlowDB.checkInterval) .. "s");
end

local function Help()
    Print("commands:");
    Print("/nightglow - open/close the standalone control window");
    Print("/nightglow help - list commands");
    Print("/nightglow status");
    Print("/nightglow on  - enable automatic NightGlow checks");
    Print("/nightglow off - disable automatic NightGlow checks, leaving current ffxGlow unchanged");
    Print("/nightglow night 19:00 - set when glow turns ON in auto mode");
    Print("/nightglow day 05:30   - set when glow turns OFF in auto mode");
    Print("/nightglow interval 60 - set check interval in seconds");
    Print("/nightglow announce on/off");
    Print("/nightglow check - one-time check/apply now, even if automatic checks are disabled");
    Print("/nightglow force on  - force glow ON and pause schedule");
    Print("/nightglow force off - force glow OFF and pause schedule");
    Print("/nightglow auto - return to scheduled automatic mode");
end

local GUI = nil;

-- Standalone GUI theme. This is self-contained and does not require Skinner,
-- kgPanels, ElvUI, AceGUI, or any other addon to be installed.
local NG_THEME = {
    bg       = {0.025, 0.030, 0.040, 0.97},
    header   = {0.045, 0.055, 0.070, 0.98},
    panel    = {0.060, 0.070, 0.085, 0.96},
    panel2   = {0.085, 0.095, 0.115, 0.96},
    border   = {0.22, 0.25, 0.30, 1.00},
    borderHi = {0.30, 0.62, 0.92, 1.00},
    accent   = {0.22, 0.62, 0.96, 1.00},
    text     = {0.88, 0.90, 0.94, 1.00},
    muted    = {0.56, 0.60, 0.66, 1.00},
    good     = {0.36, 0.88, 0.52, 1.00},
    bad      = {0.95, 0.39, 0.40, 1.00},
    gold     = {1.00, 0.82, 0.00, 1.00},
};

local function NG_SetTextureColor(texture, color)
    if not texture or not color then return; end
    texture:SetTexture(color[1], color[2], color[3], color[4] or 1);
end

local function NG_SetFontColor(fontString, color)
    if not fontString or not color then return; end
    fontString:SetTextColor(color[1], color[2], color[3], color[4] or 1);
end

local function NG_CreateBorder(frame, color)
    frame.ngBorder = frame.ngBorder or {};
    local b = frame.ngBorder;

    if not b.top then
        b.top = frame:CreateTexture(nil, "ARTWORK");
        b.top:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0);
        b.top:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0);
        b.top:SetHeight(1);

        b.bottom = frame:CreateTexture(nil, "ARTWORK");
        b.bottom:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0);
        b.bottom:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0);
        b.bottom:SetHeight(1);

        b.left = frame:CreateTexture(nil, "ARTWORK");
        b.left:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0);
        b.left:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0);
        b.left:SetWidth(1);

        b.right = frame:CreateTexture(nil, "ARTWORK");
        b.right:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0);
        b.right:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0);
        b.right:SetWidth(1);
    end

    NG_SetTextureColor(b.top, color);
    NG_SetTextureColor(b.bottom, color);
    NG_SetTextureColor(b.left, color);
    NG_SetTextureColor(b.right, color);
end

local function NG_SetBorderColor(frame, color)
    if not frame or not frame.ngBorder then return; end
    NG_SetTextureColor(frame.ngBorder.top, color);
    NG_SetTextureColor(frame.ngBorder.bottom, color);
    NG_SetTextureColor(frame.ngBorder.left, color);
    NG_SetTextureColor(frame.ngBorder.right, color);
end

local function NG_StyleFrame(frame, bgColor, borderColor)
    frame:SetBackdrop({
        bgFile = "Interface\\AddOns\\NightGlow\\Textures\\BFBackdrop.tga",
        tile = true,
        tileSize = 16,
        insets = {left = 0, right = 0, top = 0, bottom = 0}
    });
    frame:SetBackdropColor(bgColor[1], bgColor[2], bgColor[3], bgColor[4] or 1);
    NG_CreateBorder(frame, borderColor or NG_THEME.border);
end

local function NG_CreateLabel(parent, text, point, relativeTo, relativePoint, x, y, width, fontObject, color)
    local fs = parent:CreateFontString(nil, "OVERLAY", fontObject or "GameFontHighlightSmall");
    fs:SetPoint(point or "TOPLEFT", relativeTo or parent, relativePoint or point or "TOPLEFT", x or 0, y or 0);
    if width then fs:SetWidth(width); end
    fs:SetJustifyH("LEFT");
    fs:SetJustifyV("MIDDLE");
    fs:SetText(text or "");
    NG_SetFontColor(fs, color or NG_THEME.text);
    return fs;
end

local function NG_CreateSection(parent, title, x, y, width, height)
    local section = CreateFrame("Frame", nil, parent);
    section:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y);
    section:SetWidth(width);
    section:SetHeight(height);
    NG_StyleFrame(section, NG_THEME.panel, NG_THEME.border);

    local accent = section:CreateTexture(nil, "ARTWORK");
    accent:SetPoint("TOPLEFT", section, "TOPLEFT", 0, 0);
    accent:SetWidth(3);
    accent:SetHeight(26);
    NG_SetTextureColor(accent, NG_THEME.accent);

    local titleText = NG_CreateLabel(section, title, "TOPLEFT", section, "TOPLEFT", 12, -8, width - 24, "GameFontNormal", NG_THEME.gold);
    section.titleText = titleText;
    return section;
end

local function NG_CreateStatCard(parent, x, y, width, label)
    local card = CreateFrame("Frame", nil, parent);
    card:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y);
    card:SetWidth(width);
    card:SetHeight(54);
    NG_StyleFrame(card, NG_THEME.panel2, NG_THEME.border);

    card.label = NG_CreateLabel(card, label, "TOPLEFT", card, "TOPLEFT", 9, -7, width - 18, "GameFontDisableSmall", NG_THEME.muted);
    card.value = NG_CreateLabel(card, "--", "BOTTOMLEFT", card, "BOTTOMLEFT", 9, 8, width - 18, "GameFontNormal", NG_THEME.text);
    return card;
end

local function NG_CreateButton(parent, text, x, y, width, height, onClick, tooltip)
    local b = CreateFrame("Button", nil, parent);
    b:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y);
    b:SetWidth(width or 90);
    b:SetHeight(height or 24);
    NG_StyleFrame(b, NG_THEME.panel2, NG_THEME.border);

    b.text = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall");
    b.text:SetPoint("CENTER", b, "CENTER", 0, 0);
    b.text:SetText(text or "Button");
    NG_SetFontColor(b.text, NG_THEME.text);

    b:SetScript("OnEnter", function(self)
        self:SetBackdropColor(0.11, 0.14, 0.18, 1);
        NG_SetBorderColor(self, NG_THEME.borderHi);
        NG_SetFontColor(self.text, NG_THEME.gold);
        if tooltip and tooltip ~= "" then
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT");
            GameTooltip:SetText(tooltip, 1, 1, 1, 1, 1);
            GameTooltip:Show();
        end
    end);
    b:SetScript("OnLeave", function(self)
        self:SetBackdropColor(NG_THEME.panel2[1], NG_THEME.panel2[2], NG_THEME.panel2[3], NG_THEME.panel2[4]);
        NG_SetBorderColor(self, NG_THEME.border);
        NG_SetFontColor(self.text, NG_THEME.text);
        GameTooltip:Hide();
    end);
    b:SetScript("OnMouseDown", function(self)
        self.text:ClearAllPoints();
        self.text:SetPoint("CENTER", self, "CENTER", 1, -1);
    end);
    b:SetScript("OnMouseUp", function(self)
        self.text:ClearAllPoints();
        self.text:SetPoint("CENTER", self, "CENTER", 0, 0);
    end);
    b:SetScript("OnClick", onClick);
    return b;
end

local function NG_CreateEditBox(parent, x, y, width, maxLetters)
    local e = CreateFrame("EditBox", nil, parent);
    e:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y);
    e:SetWidth(width or 80);
    e:SetHeight(24);
    e:SetAutoFocus(false);
    e:SetFontObject(GameFontHighlightSmall);
    e:SetTextInsets(7, 7, 0, 0);
    if maxLetters then e:SetMaxLetters(maxLetters); end
    NG_StyleFrame(e, NG_THEME.panel2, NG_THEME.border);

    e:SetScript("OnEscapePressed", function(self)
        self:ClearFocus();
        NightGlow_UpdateGUI();
    end);
    e:SetScript("OnEnterPressed", function(self)
        self:ClearFocus();
    end);
    e:SetScript("OnEditFocusGained", function(self)
        self:HighlightText();
        NG_SetBorderColor(self, NG_THEME.borderHi);
    end);
    e:SetScript("OnEditFocusLost", function(self)
        self:HighlightText(0, 0);
        NG_SetBorderColor(self, NG_THEME.border);
    end);
    return e;
end

local function NG_CreateCheck(parent, label, x, y, width, onClick)
    local c = CreateFrame("CheckButton", nil, parent);
    c:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y);
    c:SetWidth(20);
    c:SetHeight(20);
    NG_StyleFrame(c, NG_THEME.panel2, NG_THEME.border);

    c:SetCheckedTexture("Interface\\Buttons\\UI-CheckBox-Check");
    local check = c:GetCheckedTexture();
    if check then
        check:ClearAllPoints();
        check:SetPoint("TOPLEFT", c, "TOPLEFT", -2, 2);
        check:SetPoint("BOTTOMRIGHT", c, "BOTTOMRIGHT", 2, -2);
    end

    c.label = NG_CreateLabel(parent, label, "LEFT", c, "RIGHT", 7, 0, width or 130, "GameFontHighlightSmall", NG_THEME.text);
    c:SetScript("OnEnter", function(self)
        NG_SetBorderColor(self, NG_THEME.borderHi);
        NG_SetFontColor(self.label, NG_THEME.gold);
    end);
    c:SetScript("OnLeave", function(self)
        NG_SetBorderColor(self, NG_THEME.border);
        NG_SetFontColor(self.label, NG_THEME.text);
    end);
    c:SetScript("OnClick", onClick);
    return c;
end

local function NG_SetStat(card, value, color)
    if not card or not card.value then return; end
    card.value:SetText(value or "--");
    NG_SetFontColor(card.value, color or NG_THEME.text);
end

NightGlow_UpdateGUI = function()
    if not GUI or not GUI.frame then return; end
    CopyDefaults();

    local totalMinutes, h, m = GetCurrentGameMinutes();
    local wantedGlow, reason = WantedGlowFromMode(totalMinutes);
    local night = IsNight(totalMinutes);
    local cvar = GetCVar("ffxGlow") or "unknown";
    local glowIsOn = tostring(cvar) == "1";

    if GUI.cardTime then
        NG_SetStat(GUI.cardTime, string.format("%02d:%02d", h, m), NG_THEME.accent);
    end
    if GUI.cardGlow then
        NG_SetStat(GUI.cardGlow, glowIsOn and "ON" or "OFF", glowIsOn and NG_THEME.good or NG_THEME.bad);
    end
    if GUI.cardMode then
        local modeText = "AUTO";
        if NightGlowDB.overrideMode == "force_on" then modeText = "FORCE ON";
        elseif NightGlowDB.overrideMode == "force_off" then modeText = "FORCE OFF"; end
        NG_SetStat(GUI.cardMode, modeText, NightGlowDB.overrideMode == "auto" and NG_THEME.accent or NG_THEME.gold);
    end
    if GUI.cardEnabled then
        NG_SetStat(GUI.cardEnabled, NightGlowDB.enabled and "ACTIVE" or "PAUSED", NightGlowDB.enabled and NG_THEME.good or NG_THEME.bad);
    end

    if GUI.statusDot then
        NG_SetTextureColor(GUI.statusDot, glowIsOn and NG_THEME.good or NG_THEME.bad);
    end
    if GUI.statusText then
        GUI.statusText:SetText((night and "Night window" or "Day window")
            .. "  •  wanted glow " .. (wantedGlow and "ON" or "OFF")
            .. "  •  ffxGlow " .. tostring(cvar));
    end
    if GUI.scheduleSummary then
        GUI.scheduleSummary:SetText("Active schedule  " .. FormatTime(NightGlowDB.nightStart)
            .. "  →  " .. FormatTime(NightGlowDB.dayStart)
            .. "   •   uses game/server time");
    end
    if GUI.enabledCheck then GUI.enabledCheck:SetChecked(NightGlowDB.enabled and true or false); end
    if GUI.announceCheck then GUI.announceCheck:SetChecked(NightGlowDB.announceChanges and true or false); end
    if GUI.nightBox and not GUI.nightBox:HasFocus() then GUI.nightBox:SetText(FormatTime(NightGlowDB.nightStart)); end
    if GUI.dayBox and not GUI.dayBox:HasFocus() then GUI.dayBox:SetText(FormatTime(NightGlowDB.dayStart)); end
    if GUI.intervalBox and not GUI.intervalBox:HasFocus() then GUI.intervalBox:SetText(tostring(NightGlowDB.checkInterval)); end
end

local function NightGlow_CreateGUI()
    if GUI and GUI.frame then return GUI.frame; end

    GUI = {};
    local f = CreateFrame("Frame", "NightGlowFrame", UIParent);
    GUI.frame = f;
    f:SetWidth(568);
    f:SetHeight(558);
    f:SetPoint("CENTER", UIParent, "CENTER", 0, 0);
    f:SetFrameStrata("DIALOG");
    f:SetMovable(true);
    f:EnableMouse(true);
    f:RegisterForDrag("LeftButton");
    f:SetScript("OnDragStart", function(self) self:StartMoving(); end);
    f:SetScript("OnDragStop", function(self) self:StopMovingOrSizing(); end);
    if f.SetClampedToScreen then f:SetClampedToScreen(true); end
    NG_StyleFrame(f, NG_THEME.bg, NG_THEME.borderHi);
    f:Hide();

    -- Header band and accent line.
    local header = CreateFrame("Frame", nil, f);
    header:SetPoint("TOPLEFT", f, "TOPLEFT", 1, -1);
    header:SetPoint("TOPRIGHT", f, "TOPRIGHT", -1, -1);
    header:SetHeight(66);
    NG_StyleFrame(header, NG_THEME.header, NG_THEME.border);
    NG_SetBorderColor(header, NG_THEME.header);

    local accentLine = header:CreateTexture(nil, "ARTWORK");
    accentLine:SetPoint("BOTTOMLEFT", header, "BOTTOMLEFT", 0, 0);
    accentLine:SetPoint("BOTTOMRIGHT", header, "BOTTOMRIGHT", 0, 0);
    accentLine:SetHeight(2);
    NG_SetTextureColor(accentLine, NG_THEME.accent);

    local title = NG_CreateLabel(header, "NightGlow", "TOPLEFT", header, "TOPLEFT", 18, -12, 260, "GameFontNormalLarge", NG_THEME.text);
    local subtitle = NG_CreateLabel(header, "Full-Screen Glow • WotLK 3.3.5a", "TOPLEFT", header, "TOPLEFT", 18, -37, 340, "GameFontDisableSmall", NG_THEME.muted);

    local close = NG_CreateButton(header, "X", 526, -15, 26, 26, function() f:Hide(); end, "Close NightGlow");
    close.text:SetFontObject(GameFontNormal);

    -- STATUS
    local status = NG_CreateSection(f, "LIVE STATUS", 18, -78, 532, 136);
    GUI.cardTime = NG_CreateStatCard(status, 14, -34, 120, "GAME TIME");
    GUI.cardGlow = NG_CreateStatCard(status, 140, -34, 120, "CURRENT GLOW");
    GUI.cardMode = NG_CreateStatCard(status, 266, -34, 120, "MODE");
    GUI.cardEnabled = NG_CreateStatCard(status, 392, -34, 126, "AUTOMATION");

    GUI.statusDot = status:CreateTexture(nil, "ARTWORK");
    GUI.statusDot:SetPoint("BOTTOMLEFT", status, "BOTTOMLEFT", 14, 13);
    GUI.statusDot:SetWidth(8);
    GUI.statusDot:SetHeight(8);
    NG_SetTextureColor(GUI.statusDot, NG_THEME.accent);
    GUI.statusText = NG_CreateLabel(status, "", "LEFT", GUI.statusDot, "RIGHT", 7, 0, 488, "GameFontHighlightSmall", NG_THEME.muted);

    -- SCHEDULE
    local schedule = NG_CreateSection(f, "NIGHT SCHEDULE", 18, -224, 532, 118);
    NG_CreateLabel(schedule, "Glow ON", "TOPLEFT", schedule, "TOPLEFT", 16, -34, 70, "GameFontDisableSmall", NG_THEME.muted);
    GUI.nightBox = NG_CreateEditBox(schedule, 16, -50, 88, 5);

    NG_CreateLabel(schedule, "Glow OFF", "TOPLEFT", schedule, "TOPLEFT", 126, -34, 70, "GameFontDisableSmall", NG_THEME.muted);
    GUI.dayBox = NG_CreateEditBox(schedule, 126, -50, 88, 5);

    NG_CreateButton(schedule, "Apply Schedule", 236, -50, 116, 24, function()
        local nt = ParseTime(GUI.nightBox:GetText());
        local dt = ParseTime(GUI.dayBox:GetText());
        if not nt then Print("invalid Glow ON time. Use 19:00 format."); NightGlow_UpdateGUI(); return; end
        if not dt then Print("invalid Glow OFF time. Use 05:30 format."); NightGlow_UpdateGUI(); return; end
        if nt == dt then
            Print("Glow ON and Glow OFF cannot use the same time.");
            NightGlow_UpdateGUI();
            return;
        end

        NightGlowDB.nightStart = nt;
        NightGlowDB.dayStart = dt;
        NightGlowDB.overrideMode = "auto";
        local applied = NightGlow_Check(true, false, true);
        Print("schedule updated: ON " .. FormatTime(nt) .. ", OFF " .. FormatTime(dt) .. ".");
        if not applied then NightGlow_UpdateGUI(); end
    end, "Apply the Glow ON / Glow OFF schedule using game-server time.");

    GUI.scheduleSummary = NG_CreateLabel(schedule, "", "TOPLEFT", schedule, "TOPLEFT", 16, -88, 490, "GameFontHighlightSmall", NG_THEME.muted);

    -- AUTOMATION
    local automation = NG_CreateSection(f, "AUTOMATION", 18, -352, 532, 82);
    GUI.enabledCheck = NG_CreateCheck(automation, "Enabled", 16, -40, 82, function(self)
        NightGlowDB.enabled = self:GetChecked() and true or false;
        if NightGlowDB.enabled then
            if NightGlowDB.overrideMode ~= "auto" then NightGlowDB.overrideMode = "auto"; end
            local _, wantedGlow = NightGlow_Check(true, false, true);
            Print("automatic toggling enabled; Full-Screen Glow " .. (wantedGlow and "ON" or "OFF") .. ".");
        else
            Print("automatic toggling disabled. Current ffxGlow value was left unchanged.");
            NightGlow_UpdateGUI();
        end
    end);

    GUI.announceCheck = NG_CreateCheck(automation, "Announce changes", 126, -40, 128, function(self)
        NightGlowDB.announceChanges = self:GetChecked() and true or false;
        lastAnnouncedGlow = lastAppliedGlow;
        Print("change announcements " .. (NightGlowDB.announceChanges and "enabled" or "disabled") .. ".");
        NightGlow_UpdateGUI();
    end);

    NG_CreateLabel(automation, "Interval", "TOPLEFT", automation, "TOPLEFT", 300, -46, 54, "GameFontDisableSmall", NG_THEME.muted);
    GUI.intervalBox = NG_CreateEditBox(automation, 356, -40, 54, 6);
    NG_CreateLabel(automation, "sec", "LEFT", GUI.intervalBox, "RIGHT", 8, 0, 28, "GameFontDisableSmall", NG_THEME.muted);
    NG_CreateButton(automation, "Apply", 456, -40, 60, 24, function()
        local seconds = ParseInterval(GUI.intervalBox:GetText());
        if seconds then
            NightGlowDB.checkInterval = seconds;
            elapsedSinceCheck = 0;
            Print("check interval set to " .. seconds .. " seconds.");
        else
            Print("interval must be a whole number of at least 5 seconds.");
        end
        NightGlow_UpdateGUI();
    end, "Set how often NightGlow automatically rechecks the game-server time.");

    -- MANUAL CONTROL
    local manual = NG_CreateSection(f, "MANUAL CONTROL", 18, -444, 532, 82);
    NG_CreateButton(manual, "Auto", 14, -42, 116, 28, function()
        NightGlowDB.enabled = true;
        NightGlowDB.overrideMode = "auto";
        local _, wantedGlow = NightGlow_Check(true, false, true);
        Print("automatic schedule mode enabled; Full-Screen Glow " .. (wantedGlow and "ON" or "OFF") .. ".");
    end, "Resume the scheduled automatic day/night behavior.");

    NG_CreateButton(manual, "Force ON", 140, -42, 116, 28, function()
        NightGlowDB.enabled = true;
        NightGlowDB.overrideMode = "force_on";
        SetGlowValue(true, true, "forced on", true);
        Print("manual override: glow forced ON. Use Auto to resume schedule.");
    end, "Force Full-Screen Glow ON until Auto is selected.");

    NG_CreateButton(manual, "Force OFF", 266, -42, 116, 28, function()
        NightGlowDB.enabled = true;
        NightGlowDB.overrideMode = "force_off";
        SetGlowValue(false, true, "forced off", true);
        Print("manual override: glow forced OFF. Use Auto to resume schedule.");
    end, "Force Full-Screen Glow OFF until Auto is selected.");

    NG_CreateButton(manual, "Check Now", 392, -42, 126, 28, function()
        ManualCheckNow();
    end, "One-time check: read game-server time and apply the wanted glow state, even while automatic checks are disabled.");

    local footer = NG_CreateLabel(f, "Drag anywhere on the window • /nightglow • ESC closes", "BOTTOM", f, "BOTTOM", 0, 13, 500, "GameFontDisableSmall", NG_THEME.muted);
    footer:SetJustifyH("CENTER");

    -- Allow Escape to close the standalone GUI just like other WoW panels.
    if UISpecialFrames then
        local exists = false;
        for i = 1, #UISpecialFrames do
            if UISpecialFrames[i] == "NightGlowFrame" then exists = true; break; end
        end
        if not exists then table.insert(UISpecialFrames, "NightGlowFrame"); end
    end

    f:SetScript("OnShow", NightGlow_UpdateGUI);
    return f;
end

function NightGlow_ShowGUI()
    CopyDefaults();
    local f = NightGlow_CreateGUI();
    f:Show();
    NightGlow_UpdateGUI();
end

function NightGlow_ToggleGUI()
    local f = NightGlow_CreateGUI();
    if f:IsShown() then
        f:Hide();
    else
        NightGlow_ShowGUI();
    end
end

local function LowerTrim(msg)
    msg = string.lower(msg or "");
    msg = string.gsub(msg, "^%s+", "");
    msg = string.gsub(msg, "%s+$", "");
    return msg;
end

SLASH_NIGHTGLOW1 = "/nightglow";
SLASH_NIGHTGLOW2 = "/nglow";

SlashCmdList["NIGHTGLOW"] = function(msg)
    CopyDefaults();
    msg = LowerTrim(msg);

    if msg == "" then
        NightGlow_ToggleGUI();
        return;
    end

    if msg == "help" then
        Help();
        return;
    end

    if msg == "status" then
        Status();
        return;
    end

    if msg == "on" then
        NightGlowDB.enabled = true;
        if NightGlowDB.overrideMode ~= "auto" then NightGlowDB.overrideMode = "auto"; end
        local _, wantedGlow = NightGlow_Check(true, false, true);
        Print("automatic toggling enabled; Full-Screen Glow " .. (wantedGlow and "ON" or "OFF") .. ".");
        return;
    end

    if msg == "off" then
        NightGlowDB.enabled = false;
        Print("automatic toggling disabled. Current ffxGlow value was left unchanged.");
        if NightGlow_UpdateGUI then NightGlow_UpdateGUI(); end
        return;
    end

    if msg == "auto" then
        NightGlowDB.enabled = true;
        NightGlowDB.overrideMode = "auto";
        local _, wantedGlow = NightGlow_Check(true, false, true);
        Print("automatic schedule mode enabled; Full-Screen Glow " .. (wantedGlow and "ON" or "OFF") .. ".");
        return;
    end

    if msg == "check" or msg == "now" then
        ManualCheckNow();
        Status();
        return;
    end

    local forceArg = string.match(msg, "^force%s+(%a+)$");
    if forceArg then
        NightGlowDB.enabled = true;
        if forceArg == "on" then
            NightGlowDB.overrideMode = "force_on";
            SetGlowValue(true, true, "forced on", true);
            Print("manual override: glow forced ON. Use /nightglow auto to resume schedule.");
        elseif forceArg == "off" then
            NightGlowDB.overrideMode = "force_off";
            SetGlowValue(false, true, "forced off", true);
            Print("manual override: glow forced OFF. Use /nightglow auto to resume schedule.");
        else
            Print("use /nightglow force on or /nightglow force off");
        end
        return;
    end

    local nightArg = string.match(msg, "^night%s+(.+)$");
    if nightArg then
        local t = ParseTime(nightArg);
        if not t then
            Print("invalid time. Use /nightglow night 19:00");
        elseif t == NightGlowDB.dayStart then
            Print("night start cannot equal the current day start (" .. FormatTime(NightGlowDB.dayStart) .. ").");
        else
            NightGlowDB.nightStart = t;
            NightGlowDB.overrideMode = "auto";
            NightGlow_Check(true, false, true);
            Print("night start set to " .. FormatTime(t) .. ".");
            if NightGlow_UpdateGUI then NightGlow_UpdateGUI(); end
        end
        return;
    end

    local dayArg = string.match(msg, "^day%s+(.+)$");
    if dayArg then
        local t = ParseTime(dayArg);
        if not t then
            Print("invalid time. Use /nightglow day 05:30");
        elseif t == NightGlowDB.nightStart then
            Print("day start cannot equal the current night start (" .. FormatTime(NightGlowDB.nightStart) .. ").");
        else
            NightGlowDB.dayStart = t;
            NightGlowDB.overrideMode = "auto";
            NightGlow_Check(true, false, true);
            Print("day start set to " .. FormatTime(t) .. ".");
            if NightGlow_UpdateGUI then NightGlow_UpdateGUI(); end
        end
        return;
    end

    local intervalText = string.match(msg, "^interval%s+(.+)$");
    if intervalText then
        local seconds = ParseInterval(intervalText);
        if seconds then
            NightGlowDB.checkInterval = seconds;
            elapsedSinceCheck = 0;
            Print("check interval set to " .. seconds .. " seconds.");
        else
            Print("interval must be a whole number of at least 5 seconds.");
        end
        if NightGlow_UpdateGUI then NightGlow_UpdateGUI(); end
        return;
    end

    local announceArg = string.match(msg, "^announce%s+(%a+)$");
    if announceArg then
        if announceArg == "on" then
            NightGlowDB.announceChanges = true;
            lastAnnouncedGlow = lastAppliedGlow;
            Print("change announcements enabled.");
        elseif announceArg == "off" then
            NightGlowDB.announceChanges = false;
            lastAnnouncedGlow = lastAppliedGlow;
            Print("change announcements disabled.");
        else
            Print("use /nightglow announce on or /nightglow announce off");
        end
        if NightGlow_UpdateGUI then NightGlow_UpdateGUI(); end
        return;
    end

    Help();
end;

frame:RegisterEvent("ADDON_LOADED");
frame:RegisterEvent("PLAYER_LOGIN");
frame:RegisterEvent("PLAYER_ENTERING_WORLD");
frame:RegisterEvent("ZONE_CHANGED");
frame:RegisterEvent("ZONE_CHANGED_INDOORS");
frame:RegisterEvent("ZONE_CHANGED_NEW_AREA");

frame:SetScript("OnEvent", function(self, event, arg1)
    if event == "ADDON_LOADED" and arg1 == ADDON_NAME then
        CopyDefaults();
    elseif event == "PLAYER_LOGIN" or event == "PLAYER_ENTERING_WORLD" or event == "ZONE_CHANGED" or event == "ZONE_CHANGED_INDOORS" or event == "ZONE_CHANGED_NEW_AREA" then
        CopyDefaults();
        elapsedSinceCheck = 0;

        -- WotLK can fire several zone/world events almost back-to-back. One
        -- immediate check is enough; suppress only near-duplicate event checks.
        local now = GetTime and GetTime() or 0;
        if lastAutomaticEventCheck < 0 or (now - lastAutomaticEventCheck) >= 0.5 then
            lastAutomaticEventCheck = now;
            NightGlow_Check(true);
        end
    end
end);

frame:SetScript("OnUpdate", function(self, elapsed)
    if not NightGlowDB or not NightGlowDB.enabled then
        return;
    end

    elapsedSinceCheck = elapsedSinceCheck + elapsed;

    local interval = NormalizeIntervalValue(NightGlowDB.checkInterval);
    if elapsedSinceCheck >= interval then
        elapsedSinceCheck = 0;
        NightGlow_Check();
    end
end);
