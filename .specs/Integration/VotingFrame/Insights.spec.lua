require "busted.runner" ()

--- @type RCLootCouncil
local addon = dofile(".specs/AddonLoader.lua").LoadToc("RCLootCouncil.toc")
dofile(".specs/EmulatePlayerLogin.lua")

describe("#VotingFrame #Insights", function()
	--- @type RCVotingFrame
	local VotingFrame = addon.modules.RCVotingFrame
	local GuildData = addon.Require "Data.GuildData"
	local LibDialog = LibStub("LibDialog-1.0")
	local originalPrint, originalRanks = addon.Print, addon.GetGuildRanks

	--- The text and value a cell would show for a player
	local function Cell(colName, name)
		for realrow, row in ipairs(VotingFrame.frame.st.data) do
			if row.name == name then
				local column = VotingFrame:GetColumnIndex(colName)
				local frame = CreateFrame("Button")
				frame.text = frame:CreateFontString()
				local rowFrame = CreateFrame("Frame")
				VotingFrame:GetColumn(colName).DoCellUpdate(rowFrame, frame, VotingFrame.frame.st.data, nil, 1, realrow,
					column, true, VotingFrame.frame.st)
				return frame.text:GetText(), row.cols[column].value, rowFrame, frame
			end
		end
		error("No row for " .. name)
	end

	local function Respond(name, response, diff)
		VotingFrame:SetCandidateData(1, name, "response", response)
		VotingFrame:SetCandidateData(1, name, "diff", diff or 0)
		VotingFrame:SetCandidateData(1, name, "rank", "Raider")
	end

	setup(function()
		addon.Print = addon.noop
		addon.GetGuildRanks = function() return { Raider = 1, Trial = 2, } end
	end)

	teardown(function()
		addon.Print, addon.GetGuildRanks = originalPrint, originalRanks
	end)

	before_each(function()
		dofile(".specs/Helpers/SetupRaid.lua")(6)
		addon.player = addon.Require "Data.Player":Get("player")
		addon.db.global.guildData = nil
		addon:Test(1, true)
		_ADVANCE_TIME(1)
		RCLootCouncilML:StartSession()
		_ADVANCE_TIME(2)
		for i = 1, 6 do Respond("Player" .. i .. "-Realm1", "PASS") end
		local now = GetServerTime()
		GuildData:Import(table.concat({
			"NOFAME;1;" .. now .. ";2",
			"Player2;WARRIOR;Fury;DAMAGER;" .. now - 864000 .. ";95;88;100",
			"Player3;WARRIOR;Fury;DAMAGER;" .. now - 86400 .. ";20;15;0",
			"END",
		}, "\n"))
	end)

	after_each(function()
		RCLootCouncilML:EndSession()
		_ADVANCE_TIME(5)
		addon:CancelAllTimers()
		RCLootCouncilML:CancelAllTimers()
		VotingFrame:CancelAllTimers()
	end)

	it("adds columns with the players' data", function()
		Respond("Player2-Realm1", 1, 5)
		VotingFrame:Update(true)
		assert.are.equal("88", (Cell("parse", "Player2-Realm1")))
		assert.are.equal("95%", (Cell("attendance", "Player2-Realm1")))
		assert.are.equal("100%", (Cell("consumables", "Player2-Realm1")))
		assert.are.equal("0", (Cell("recentItems", "Player2-Realm1")))
	end)

	it("shows a dash for unknown data", function()
		VotingFrame:Update(true)
		assert.are.equal("-", (Cell("parse", "Player5-Realm1")))
		assert.are.equal("-", (Cell("score", "Player5-Realm1")))
	end)

	it("marks and highlights the recommended player only", function()
		Respond("Player2-Realm1", 1, 5)
		Respond("Player3-Realm1", 1, 5)
		VotingFrame:Update(true)
		local best, _, bestRow = Cell("score", "Player2-Realm1")
		local other, _, otherRow = Cell("score", "Player3-Realm1")
		assert.is_truthy(best:find("|T", nil, true))
		assert.is_falsy(other:find("|T", nil, true))
		assert.is_true(bestRow.recommendedTexture:IsShown())
		assert.is_false(otherRow.recommendedTexture:IsShown())
	end)

	it("sorts by recommendation, with those who passed last", function()
		Respond("Player3-Realm1", 1, 5)
		Respond("Player2-Realm1", 1, 5)
		VotingFrame:SwitchSession(1)
		local st = VotingFrame.frame.st
		assert.are.equal(1, st.cols[VotingFrame:GetColumnIndex("score")].sort)
		assert.are.equal("Player2-Realm1", st:GetRow(st.sorttable[1]).name)
		assert.are.equal("Player3-Realm1", st:GetRow(st.sorttable[2]).name)
	end)

	it("sorts the players it's best in slot for first", function()
		local isBis = stub(addon.Require "Services.Recommendation", "IsBis")
		isBis.invokes(function(_, class) return class == "TEST" end)
		VotingFrame:SetCandidateData(1, "Player4-Realm1", "class", "TEST")
		VotingFrame:Update(true)
		local st, column = VotingFrame.frame.st, VotingFrame:GetColumnIndex("bis")
		local rows = {}
		for i, row in ipairs(st.data) do rows[row.name] = i end
		assert.is_true(st.cols[column].comparesort(st, rows["Player4-Realm1"], rows["Player1-Realm1"], column))
		assert.is_false(st.cols[column].comparesort(st, rows["Player1-Realm1"], rows["Player4-Realm1"], column))
		isBis:revert()
	end)

	it("names the recommended player, and lets the master looter award them", function()
		Respond("Player2-Realm1", 1, 5)
		VotingFrame:Update(true)
		local frame = VotingFrame.frame
		assert.is_truthy(frame.recommendation:GetText():find("Player2", nil, true))
		assert.is_true(frame.awardRecommended:IsShown())
		local spawn = stub(LibDialog, "Spawn")
		frame.awardRecommended:GetScript("OnClick")(frame.awardRecommended)
		assert.stub(spawn).was_called(1)
		assert.are.equal("RCLOOTCOUNCIL_CONFIRM_AWARD", spawn.calls[1].vals[2])
		assert.are.equal("Player2-Realm1", spawn.calls[1].vals[3].winner)
		spawn:revert()
	end)

	it("lets the council decide when there's a tie", function()
		Respond("Player5-Realm1", 1)
		Respond("Player6-Realm1", 1)
		VotingFrame:Update(true)
		assert.is_truthy(VotingFrame.frame.recommendation:GetText():find("Player5", nil, true))
		assert.is_truthy(VotingFrame.frame.recommendation:GetText():find("Player6", nil, true))
		assert.is_false(VotingFrame.frame.awardRecommended:IsShown())
	end)

	it("hides the recommendation when nobody is interested or the item is awarded", function()
		VotingFrame:Update(true)
		assert.is_false(VotingFrame.frame.recommendation:IsShown())
		Respond("Player2-Realm1", 1, 5)
		VotingFrame:Update(true)
		assert.is_true(VotingFrame.frame.recommendation:IsShown())
		VotingFrame:GetLootTable()[1].awarded = "Player2-Realm1"
		VotingFrame:Update(true)
		assert.is_false(VotingFrame.frame.recommendation:IsShown())
		assert.is_false(VotingFrame.frame.awardRecommended:IsShown())
	end)

	it("doesn't show anything to observers", function()
		Respond("Player2-Realm1", 1, 5)
		addon.isCouncil, addon.isMasterLooter = false, false
		VotingFrame:Update(true)
		assert.are.equal("", (Cell("score", "Player2-Realm1")))
		assert.are.equal("", (Cell("parse", "Player2-Realm1")))
		assert.is_false(VotingFrame.frame.recommendation:IsShown())
		addon.isMasterLooter = true
	end)

	it("explains the score", function()
		Respond("Player2-Realm1", 1, 5)
		VotingFrame:Update(true)
		local lines = {}
		local tip = {
			AddLine = function(_, text) tinsert(lines, text) end,
			AddDoubleLine = function(_, left, right) tinsert(lines, left .. " = " .. right) end,
		}
		VotingFrame:AddInsights(tip, "Player2-Realm1")
		local text = table.concat(lines, "\n")
		for _, expected in ipairs { "Score", "Attendance: 95%", "Parses: 88", "Consumables: 100%", "Time in guild: 10 days", } do
			assert.is_truthy(text:find(expected, nil, true), expected .. " not in:\n" .. text)
		end
	end)
end)
