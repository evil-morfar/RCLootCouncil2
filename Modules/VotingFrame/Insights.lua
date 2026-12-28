--- Insights.lua Shows the guild's data and the recommended candidate in the Voting Frame.
-- Only visible for the council and the Master Looter, see Recommendation.lua.

--- @type RCLootCouncil
local addon = select(2, ...)
--- @class RCVotingFrame
local RCVotingFrame = addon:GetModule "RCVotingFrame"
local Recommendation = addon.Require "Services.Recommendation"
local CandidateScore = addon.Require "Services.CandidateScore"
local GuildData = addon.Require "Data.GuildData"
local CommsRestrictions = addon.Require "Services.CommsRestrictions"
local LibDialog = LibStub "LibDialog-1.0"
local max, min, floor = math.max, math.min, math.floor

local private = {
	insights = nil, ---@type RecommendationResult?
}

local STAR = "|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_1:14|t"
local UNKNOWN = "-"
local GREY = { 0.5, 0.5, 0.5, }
local GOLD = { 1, 0.82, 0, }
local HIGHLIGHT = { 1, 0.82, 0, 0.18, }
local SECONDS_PER_DAY = 24 * 60 * 60
--- Scores with less data than this behind them are marked with a "?"
local MIN_CONFIDENCE = 0.5

--- Order and names in the score's explanation.
---@type {metric: ScoreMetric, name: string, value: fun(info: CandidateInfo): string?}[]
local EXPLANATION = {
	{ metric = "itemGain", name = "Item", value = function(info)
		if info.alreadyOwned then return "already equipped" end
		if info.isBis then return "best in slot" end
		return info.ilvlDiff and ("%+d ilvl"):format(info.ilvlDiff)
	end, },
	{ metric = "attendance", name = "Attendance", value = function(info)
		return info.attendance and info.attendance .. "%"
	end, },
	{ metric = "recentLoot", name = "Recent items", value = function(info) return tostring(info.recentItems) end, },
	{ metric = "parse", name = "Parses", value = function(info)
		if info.role == "TANK" then return "not applicable" end
		return info.parse and tostring(info.parse)
	end, },
	{ metric = "consumables", name = "Consumables", value = function(info)
		return info.consumables and info.consumables .. "%"
	end, },
	{ metric = "tenure", name = "Time in guild", value = function(info)
		if not info.firstSeen then return end
		local days = floor((GetServerTime() - info.firstSeen) / SECONDS_PER_DAY + 0.5)
		return (days == 1 and "%d day" or "%d days"):format(days)
	end, },
}

--- Recalculates everything for the current session.
function RCVotingFrame:UpdateInsights()
	private.insights = Recommendation:Get(self:GetLootTable()[self:GetCurrentSession()])
	private:UpdateRecommendation(self.frame)
end

--- Creates the text and button above the table.
---@param f DefaultRCLootCouncilFrame
function RCVotingFrame:CreateInsightWidgets(f)
	f.recommendation = f.content:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	f.recommendation:SetPoint("CENTER", f.content, "TOP", 0, -28)
	f.recommendation:Hide()

	f.awardRecommended = addon:CreateButton("Award", f.content)
	f.awardRecommended:SetPoint("TOP", f.recommendation, "BOTTOM", 0, -6)
	f.awardRecommended:SetScript("OnClick", function() private:AwardRecommended() end)
	f.awardRecommended:Hide()

	f.guildDataBtn = addon:CreateButton("Guild Data", f.content)
	f.guildDataBtn:SetPoint("RIGHT", f.disenchant, "LEFT", -10, 0)
	f.guildDataBtn:SetScript("OnClick", function() addon.Require "Services.GuildSync":Show() end)
end

function RCVotingFrame:GetInsightCandidateName(name, size)
	local item = self:GetLootTable()[self:GetCurrentSession()]
	local candidate = item and item.candidates[name]
	if candidate and candidate.simulated then
		return addon:AddClassIconToText(candidate.class, addon:WrapTextInClassColor(candidate.class, name), size)
	end
	return addon:GetClassIconAndColoredName(name, size)
end

--- Adds the explanation of a candidate's score to a tooltip.
---@param tip GameTooltip
---@param name string
function RCVotingFrame:AddInsights(tip, name)
	local insights = private.insights
	local info = insights and insights.info[name]
	if not info then return end
	local entry = insights.entries[name]
	local score = entry and entry.score
	if score and score.total then
		tip:AddDoubleLine("Score", ("%d / 100"):format(private:Round(score.total)), 1, 0.82, 0, 1, 0.82, 0)
	end
	for _, line in ipairs(EXPLANATION) do
		local part = score and score.parts[line.metric]
		local value = line.value(info)
		local points = part and ("%.1f / %.0f"):format(part.points, part.maxPoints) or ""
		local r, g, b = private:GetColor(part and not part.missing and part.value)
		tip:AddDoubleLine(line.name .. ": " .. (value or "no data"), points, 1, 1, 1, r, g, b)
	end
	if info.isTrial then tip:AddLine("Not a raider, so raiders go first.", 1, 0.5, 0.25) end
	if info.simulated then
		tip:AddLine("Simulated candidate", 1, 0.5, 0.25)
	elseif not GuildData:GetGenerated() then
		tip:AddLine("There's no guild data, import it with /rc guild", 1, 0.5, 0.25)
	end
	tip:AddLine(" ")
end

---------------------------------------------
-- Columns
---------------------------------------------

function RCVotingFrame.SetCellScore(rowFrame, frame, data, cols, row, realrow, column)
	local name = data[realrow].name
	local insights = private.insights
	local entry = insights and insights.entries[name]
	local total = entry and entry.score.total
	local recommended = insights ~= nil and insights.recommended[name] == true

	data[realrow].cols[column].value = total or -1
	if total then
		local text = tostring(private:Round(total))
		if entry.score.confidence < MIN_CONFIDENCE then text = text .. "?" end
		frame.text:SetText(recommended and STAR .. " " .. text or text)
		frame.text:SetTextColor(private:GetColor(total / 100))
	else
		frame.text:SetText(insights and UNKNOWN or "")
		frame.text:SetTextColor(unpack(GREY))
	end

	if not rowFrame.recommendedTexture then
		rowFrame.recommendedTexture = rowFrame:CreateTexture(nil, "BACKGROUND")
		rowFrame.recommendedTexture:SetAllPoints()
		rowFrame.recommendedTexture:SetColorTexture(unpack(HIGHLIGHT))
	end
	rowFrame.recommendedTexture:SetShown(recommended)
end

function RCVotingFrame.SetCellBis(_, frame, data, _, _, realrow, column)
	local info = private.insights and private.insights.info[data[realrow].name]
	data[realrow].cols[column].value = info and info.isBis and 1 or 0
	frame.text:SetText(info and info.isBis and (info.alreadyOwned and "Has it" or "BiS") or "")
	frame.text:SetTextColor(unpack(info and info.alreadyOwned and GREY or GOLD))
end

--- Creates a DoCellUpdate function for one of the numbers in `CandidateInfo`.
---@param key string
---@param suffix string
---@param getQuality fun(value: number): number How good the value is, 0-1.
local function CreateInfoCell(key, suffix, getQuality)
	return function(_, frame, data, _, _, realrow, column)
		local info = private.insights and private.insights.info[data[realrow].name]
		local value = info and info[key]
		data[realrow].cols[column].value = value or -1
		frame.text:SetText(value and value .. suffix or info and UNKNOWN or "")
		frame.text:SetTextColor(private:GetColor(value and getQuality(value)))
	end
end

local function Percentage(value) return value / 100 end
RCVotingFrame.SetCellParse = CreateInfoCell("parse", "", Percentage)
RCVotingFrame.SetCellAttendance = CreateInfoCell("attendance", "%", Percentage)
RCVotingFrame.SetCellConsumables = CreateInfoCell("consumables", "%", Percentage)
RCVotingFrame.SetCellRecentItems = CreateInfoCell("recentItems", "", function(value)
	return CandidateScore:RecentLoot(value)
end)

--- lib-st sorts by the values of the cells, which only exist once a row has been shown.
---@param getValue fun(insights: RecommendationResult, name: string): number?
local function CreateSort(getValue)
	return function(table, rowa, rowb, sortbycol)
		local a, b = table:GetRow(rowa), table:GetRow(rowb)
		if not (a and b) then return false end
		local column = table.cols[sortbycol]
		local valueA = private.insights and getValue(private.insights, a.name) or math.huge
		local valueB = private.insights and getValue(private.insights, b.name) or math.huge
		if valueA == valueB then
			local nextcol = table.cols[column.sortnext]
			if not nextcol or nextcol.sort then return false end
			if nextcol.comparesort then return nextcol.comparesort(table, rowa, rowb, column.sortnext) end
			return table:CompareSort(rowa, rowb, column.sortnext)
		end
		if (column.sort or column.defaultsort or 1) == 1 then return valueA < valueB end
		return valueA > valueB
	end
end

--- Best candidate first, and those who don't want the item last.
RCVotingFrame.ScoreSort = CreateSort(function(insights, name) return insights.positions[name] end)

--- Highest value first
---@param key string
function RCVotingFrame.CreateInfoSort(key)
	return CreateSort(function(insights, name)
		local value = insights.info[name] and insights.info[name][key]
		return value and (value == true and -1 or -value)
	end)
end

---------------------------------------------
-- Internal functions
---------------------------------------------

function private:Round(value) return floor(value + 0.5) end

--- From red to green, or grey if there's no value.
---@param quality number|false|nil 0-1
function private:GetColor(quality)
	if not quality then return unpack(GREY) end
	quality = max(0, min(1, quality))
	return min(1, 2 - 2 * quality), min(1, 2 * quality), 0.2
end

---@return RankedCandidate[]
function private:GetRecommended()
	local recommended = {}
	for _, entry in ipairs(self.insights and self.insights.ranked or {}) do
		if self.insights.recommended[entry.name] then tinsert(recommended, entry) end
	end
	return recommended
end

function private:UpdateRecommendation(f)
	local session = RCVotingFrame:GetLootTable()[RCVotingFrame:GetCurrentSession()]
	local recommended = self:GetRecommended()
	if #recommended == 0 or not session or session.awarded or session.baggedInSession then
		f.recommendation:Hide()
		f.awardRecommended:Hide()
		return
	end
	local names = {}
	for i, entry in ipairs(recommended) do
		names[i] = RCVotingFrame:GetInsightCandidateName(entry.name)
	end
	local label = #recommended == 1 and "Recommended" or "Tied"
	if session.nofameDemo then label = "Demo" .. " · " .. label end
	f.recommendation:SetText(("%s %s: %s (%d)"):format(STAR, label,
		table.concat(names, ", "), self:Round(recommended[1].score.total)))
	f.recommendation:Show()
	f.awardRecommended:SetShown(not session.nofameDemo and addon.isMasterLooter == true and #recommended == 1)
end

function private:AwardRecommended()
	local recommended = self:GetRecommended()
	if #recommended ~= 1 then return end
	if CommsRestrictions:IsRestricted() then
		return addon:Print(LibStub("AceLocale-3.0"):GetLocale("RCLootCouncil").chat_restrictions_enabled)
	end
	local session, name = RCVotingFrame:GetCurrentSession(), recommended[1].name
	local item = RCVotingFrame:GetLootTable()[session]
	if not item or item.nofameDemo then return end
	LibDialog:Spawn("RCLOOTCOUNCIL_CONFIRM_AWARD", RCVotingFrame:GetAwardPopupData(session, name, item.candidates[name]))
end
