--- GuildSync.lua Window for importing the guild's data, and sharing it with the council.
-- Opened with "/rc guild" or from the Voting Frame.

--- @type RCLootCouncil
local addon = select(2, ...)
local GuildData = addon.Require "Data.GuildData"

---@class Services.GuildSync : Module, AceEvent-3.0
local GuildSync = addon.Init "Services.GuildSync"

local floor, max, min = math.floor, math.max, math.min

local HOUR, DAY = 60 * 60, 24 * 60 * 60
local OLD_AFTER = 7 * DAY
local MAX_MISSING_NAMES = 12
local WIDTH = 420

local private = {}

function GuildSync:OnInitialize()
	LibStub("AceEvent-3.0"):Embed(self)
	addon.customChatCmd.guild = { module = self, func = "Show", }
	tinsert(addon.chatCmdHelp, { cmd = "guild", desc = "Import guild data and share it with the council", })
	self:RegisterMessage("RCGuildDataChanged", "Update")
	self:RegisterMessage("RCSessionChangedPost", function()
		if addon.isMasterLooter then GuildData:ShareIfNeeded() end
	end)
end

function GuildSync:Show()
	self.frame = self.frame or private:CreateFrame()
	self.frame:Show()
	self:Update()
end

--- Refreshes everything that shows guild data.
function GuildSync:Update()
	if self.frame then
		self.frame.status:SetText(self:GetStatus())
		self.frame.missing:SetText(private:GetMissingText())
	end
	local votingFrame = addon:GetModule("RCVotingFrame")
	if votingFrame:IsEnabled() then votingFrame:Update(true) end
end

---@return string
function GuildSync:GetStatus()
	local generated = GuildData:GetGenerated()
	if not generated then return "No guild data yet. Run the sync tool and import its result." end
	local age = max(0, GetServerTime() - generated)
	local text = ("Data of %d players, from %s."):format(GuildData:GetNumPlayers(), private:FormatAge(age))
	if age > OLD_AFTER then text = "|cffff8040" .. text .. " It's old, sync again.|r" end
	return text
end

---@param text string
---@return boolean success
function GuildSync:Import(text)
	local count, reason = GuildData:Import(text)
	if not count then
		addon:Print("|cffff4040Import failed:|r " .. reason)
		return false
	end
	addon:Print(("Imported guild data of %d player%s."):format(count, count == 1 and "" or "s"))
	self:Update()
	return true
end

---------------------------------------------
-- Internal functions
---------------------------------------------

function private:FormatAge(seconds)
	local amount, unit = floor(seconds / DAY), "day"
	if amount < 1 then amount, unit = floor(seconds / HOUR), "hour" end
	if amount < 1 then return "less than an hour ago" end
	return ("%d %s%s ago"):format(amount, unit, amount == 1 and "" or "s")
end

--- Players in the group without data, most likely due to being new.
function private:GetMissingText()
	if not GuildData:GetGenerated() or not IsInGroup() then return "" end
	local names = {}
	for name in addon:GroupIterator() do
		if not GuildData:Get(name) then tinsert(names, addon.Ambiguate(name)) end
	end
	if #names == 0 then return "Everyone in the group has data." end
	table.sort(names)
	local text = "No data for: " .. table.concat(names, ", ", 1, min(#names, MAX_MISSING_NAMES))
	if #names > MAX_MISSING_NAMES then text = text .. (" and %d more"):format(#names - MAX_MISSING_NAMES) end
	return text
end

function private:OpenImport()
	local import = addon.UI:New("RCImportFrame")
	import.label:SetText("Paste the text created by the sync tool, then click Accept.")
	import.edit:SetCallback("OnEnterPressed", function()
		if GuildSync:Import(import.edit.data) then import:Hide() end
	end)
	import:Show()
	import.edit:SetFocus()
end

function private:Share()
	if not GuildData:GetGenerated() then return addon:Print("There's no guild data to share.") end
	if addon.Require "Services.CommsRestrictions":IsRestricted() then
		return addon:Print("Can't share during an encounter, try again afterwards.")
	end
	local count = GuildData:Share()
	addon:Print(count > 0 and ("Sharing guild data with %d council member%s."):format(count, count == 1 and "" or "s")
		or "There are no other council members in the group.")
end

function private:CreateFrame()
	local f = addon.UI:NewNamed("RCFrame", UIParent, "RCGuildSyncFrame", "Guild Data", 150, 170)
	f:SetWidth(WIDTH)

	f.status = f.content:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	f.status:SetPoint("TOPLEFT", f.content, "TOPLEFT", 15, -25)
	f.status:SetWidth(WIDTH - 30)
	f.status:SetJustifyH("LEFT")

	f.missing = f.content:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	f.missing:SetPoint("TOPLEFT", f.status, "BOTTOMLEFT", 0, -10)
	f.missing:SetWidth(WIDTH - 30)
	f.missing:SetJustifyH("LEFT")

	f.importBtn = addon:CreateButton("Import", f.content)
	f.importBtn:SetPoint("BOTTOMLEFT", f.content, "BOTTOMLEFT", 15, 15)
	f.importBtn:SetScript("OnClick", function() self:OpenImport() end)

	f.shareBtn = addon:CreateButton("Share", f.content)
	f.shareBtn:SetPoint("LEFT", f.importBtn, "RIGHT", 10, 0)
	f.shareBtn:SetScript("OnClick", function() self:Share() end)

	f.closeBtn = addon:CreateButton(_G.CLOSE, f.content)
	f.closeBtn:SetPoint("BOTTOMRIGHT", f.content, "BOTTOMRIGHT", -15, 15)
	f.closeBtn:SetScript("OnClick", function() f:Hide() end)
	return f
end
