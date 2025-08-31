--[[
DragonRacing
Save your best dragonriding course's times and compete with your friends!
]] --

local addonName, addon = ...;
local L = LibStub("AceLocale-3.0"):GetLocale(addonName, true);

-- DEFAULTS
local dbDefaults = {
    global = {
        options = {
            fallback = true,
        },
        pb = {},
        guildpb = {},
        races = {},
        minimap = {},
    }
};

---@class DRR: AceAddon
---@field version string
local DRR = LibStub("AceAddon-3.0"):NewAddon(addon, addonName, "AceEvent-3.0", "AceConsole-3.0", "AceComm-3.0",
    "AceTimer-3.0");
local MinimapIcon = LibStub("LibDBIcon-1.0");

-- CONFIGURATION
DRR.version = C_AddOns.GetAddOnMetadata(addonName, "Version");
DRR.versionAlertSent = false

DRR.COMM_PREFIX = "DragonRacing";
DRR.COMM_CHANNEL = "GUILD";
DRR.CURRENT_PLAYER = UnitName("player");

-- DEV MODE
---@type LazyConsole-1.0
local Console = nil;
if "dev" == DRR.version then
    Console = LibStub("LazyConsole-1.0");
end

local options = {
    name = addonName,
    desc = L["ADDON_DESCRIPTION"],
    handler = DRR,
    type = "group",
    args = {
        intro = {
            order = 1,
            type = "description",
            name = L["ADDON_DESCRIPTION"],
            cmdHidden = true
        },
        vers = {
            order = 2,
            type = "description",
            name = "|cffffd700    " .. L["ADDON_VERSION"] .. "|r " .. DRR.version,
            cmdHidden = true
        },
        desc = {
            order = 3,
            type = "description",
            name = "|cffffd700    " .. L["ADDON_AUTHOR"] .. "|r lazybobcat\n\n",
            cmdHidden = true
        },
    }
};
LibStub("AceConfig-3.0"):RegisterOptionsTable(addonName, options);
local AceConfigDialog = LibStub("AceConfigDialog-3.0");

local tabLib = LibStub("WorldMapTabsLib-1.0");
local tabData = {
    tooltipText = addonName,
    activeTexture = "Interface\\AddOns\\" .. addonName .. "\\images\\logo_minimap.tga",
}
local newTab = tabLib:CreateTab(tabData);
local contentFrame = tabLib:CreateContentFrameForTab(newTab);
contentFrame.tex = contentFrame:CreateTexture(nil, "ARTWORK")
contentFrame.tex:SetAllPoints(contentFrame)
DRR.contentFrame = contentFrame;

function DRR:OnInitialize()
    -- init database
    DRR.db = LibStub("AceDB-3.0"):New("DRRDB", dbDefaults);

    -- init options
    DRR.optionsFrames = AceConfigDialog:AddToBlizOptions(addonName, L["ADDON_NAME"]);
    -- Register the global variable `DRR_Mainwindow` as a "special frame"
    -- so that it is closed when the escape key is pressed.
    table.insert(UISpecialFrames, "DRR_Mainwindow");

    ---@diagnostic disable-next-line: missing-fields
    local DRRLDB = LibStub("LibDataBroker-1.1"):NewDataObject(addonName, {
        type = "data source",
        label = addonName,
        icon = "Interface\\AddOns\\" .. addonName .. "\\images\\logo_minimap.tga",
        OnClick = function() DRR:OpenPBWindow() end,
        OnTooltipShow = function(tooltip)
            tooltip:AddLine(addonName);
            tooltip:AddLine(L["ADDON_DESCRIPTION_MINIMAP"], 1, 1, 1);
        end,
    });
    MinimapIcon:Register(addonName, DRRLDB, DRR.db.global.minimap);

    DRR:BuildWorldmapTabUI()
end

function DRR:OnEnable()
    -- init commands
    DRR:RegisterChatCommand("drr", "OnSlashCommand");

    -- hook to events
    DRR:RegisterComm(DRR.COMM_PREFIX);
    DRR:RegisterEvent("QUEST_ACCEPTED", "OnQuestAccepted");
    DRR:RegisterEvent("QUEST_REMOVED", "OnQuestRemoved");
    -- DRR:RegisterEvent("PLAYER_ENTERING_WORLD", function()
    -- C_CurrencyInfo.RequestCurrencyDataForAccountCharacters()
    --     DRR:UnregisterEvent("PLAYER_ENTERING_WORLD")
    -- end)
    hooksecurefunc(WorldMapFrame, "OnMapChanged", function()
        -- self:OnMapChanged(WorldMapFrame:GetMapID())
        DRR:Debug("\nMap changed: " .. WorldMapFrame:GetMapID())
        DRR:Debug("\nZone ID: ")
        DRR:Debug(C_Map.GetMapInfo(WorldMapFrame:GetMapID()).name)
    end)

    -- say hello
    DRR:Print(L["ADDON_MOTD"]);

    if "dev" ~= DRR.version then
        DRR:ScheduleTimer("SendPing", 5);
        DRR:ScheduleTimer("SendAskPBS", 5);
        DRR:ScheduleTimer("SendAllPBs", 5);
    end
end

function DRR:OnSlashCommand(input)
    if nil ~= input and "" ~= input then
        local command, nextposition = DRR:GetArgs(input, 1);
        if "ping" == command then
            DRR:SendPing();
        elseif "last" == command then
            local count = table.getn(DRR.db.global.races);
            local max = count - 10;
            if max < 1 then
                max = 1;
            end
            for i = count, max, -1 do
                local data = DRR.db.global.races[i];
                local race = DRR:GetRace(data.race);
                if race then
                    DRR:Print(L["RACE_RECAP_FORMAT"](race.name, data.time));
                end
            end
        end
    else
        -- DRR:OpenPBWindow();
        -- TODO: open world map?
    end
end

function DRR:OnQuestAccepted(event, questId)
    DRR:Debug("Quest accepted: " .. questId);
    -- if questId then
    --     local race = DRR:GetRace(questId);
    --     if race then
    --         DRR:StartRace(race);
    --     end
    -- end
end

function DRR:OnQuestRemoved(event, questId)
    DRR:Debug("Quest over:" .. questId)

    local race = DRR:GetRace(questId);
    local currencyInfo = C_CurrencyInfo.GetCurrencyInfo(race.currency);

    if not currencyInfo then
        return
    end

    local currencyPb = currencyInfo.quantity;
    local savedPb = DRR.db.global.pb[questId];

    -- Normalize currencyPb to a float with 3 decimals
    currencyPb = currencyPb * 0.001;
    currencyPb = string.format("%.3f", currencyPb);
    currencyPb = tonumber(currencyPb);

    if DRR:Failed() then
        DRR:Debug("Quest over - FAILED")
    else
        DRR:Debug("PB Time:" .. currencyPb .. "s, saved:" .. (savedPb or "nil") .. "s")
    end

    if savedPb == 0 then
        savedPb = nil;
    end

    if savedPb ~= nil then
        -- Normalize savedPb to a float with 3 decimals
        savedPb = string.format("%.3f", savedPb);
        savedPb = tonumber(savedPb);
    end

    if not savedPb then
        if DRR.db.global.options.fallback then -- fallback to OnMonsterSay
            DRR.CURRENT_RACE_CURRENCY = nil
        else
            DRR:OnRaceEndedCharacterBest(race, currencyPb);
            DRR:TrySetScoreOnly(currencyPb);
        end
        return
    end

    if currencyPb < savedPb then
        DRR:EndRace(currencyPb);
    else
        if not DRR:Failed() then
            DRR:OnRaceEndedSavedBest(race, currencyPb, savedPb);
            DRR:TrySetScoreOnly(currencyPb);
        end
    end
end

function DRR:Failed()
    local spells = { 394884, 382142 }

    for _, spell in pairs(spells) do
        local name = C_UnitAuras.GetPlayerAuraBySpellID(spell);

        if name then
            return true
        end
    end

    return false
end

function DRR:OnPBReceived(raceTime, character)
    local timeForRace = DRR.db.global.guildpb[raceTime.race];

    if nil == timeForRace then
        DRR:TrySetGuildBest(raceTime);
        return;
    end

    if nil ~= timeForRace and tonumber(timeForRace.time) > tonumber(raceTime.time) then
        --DRR.db.global.guildpb[raceTime.race] = raceTime;
        DRR:TrySetGuildBest(raceTime);

        local race = DRR:GetRace(raceTime.race);
        if nil ~= race then
            DRR:Print(L["GUILD_BEST_BEATEN"](raceTime.time, race.name, character));
        end
        return;
    end
end

function DRR:OnPingReceived(from, version)
    if version > DRR.version and false == DRR.versionAlertSent then
        DRR:Print(L["ADDON_VERSION_OUTDATED"]);
        DRR.versionAlertSent = true;
    end
    DRR:SendPong();
end

function DRR:OnPongReceived(from, version)
    DRR:Debug("> |cffffd700" .. from .. "|r has version |cffffd700" .. version .. "|r");
end

function DRR:PrintError(message)
    if "dev" ~= self.version then
        return;
    end
    Console:Log(message, "FFCC3333", 1);
end

function DRR:Debug(message)
    if "dev" ~= self.version then
        return;
    end
    Console:Log(message, nil, 1);
end

_G[addonName] = DRR;
