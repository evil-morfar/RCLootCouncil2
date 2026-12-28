--- A local voting demonstration with fictional candidates and fixed raid data.
local addon = select(2, ...)
local Demo = addon.Init "Services.VotingDemo"
local CommsRestrictions = addon.Require "Services.CommsRestrictions"

-- A Tier 1 BiS for Guardian in BisData.lua. The English name also works with a localized item link.
local ITEM_ID = 278228
local ITEM_NAME = "Halberd of Regret"
local DAY = 24 * 60 * 60

local candidates = {
	{ name = "Demo Oak", class = "DRUID", spec = "Guardian", role = "TANK", diff = 5,
		attendance = 90, consumables = 80, recentItems = 1, days = 72, response = 1, },
	{ name = "Demo Bronze", class = "WARRIOR", spec = "Fury", role = "DAMAGER", diff = 10,
		attendance = 70, parse = 74, consumables = 60, recentItems = 2, days = 50, response = 1, },
	{ name = "Demo Ember", class = "HUNTER", spec = "Marksmanship", role = "DAMAGER", diff = 12,
		attendance = 100, parse = 99, consumables = 100, recentItems = 0, days = 90, trial = true, response = 1, },
	{ name = "Demo Mist", class = "PALADIN", spec = "Retribution", role = "DAMAGER", diff = 3,
		attendance = 68, parse = 62, consumables = 55, recentItems = 2, days = 30, response = "PASS", },
}

function Demo:OnInitialize()
	if WOW_PROJECT_ID == WOW_PROJECT_CAMELOT then
		addon:ModuleChatCmd(self, "Start", nil, "Test NOFAME with simulated candidates while solo", "demo")
	end
end

function Demo:Start()
	if IsInGroup() then return addon:Print("Leave your group before starting the demo.") end
	if InCombatLockdown() or CommsRestrictions:IsRestricted() then
		return addon:Print("Start the demo out of combat.")
	end
	local ml = addon:GetModule("RCLootCouncilML")
	if addon.testMode or ml.running or next(ml.lootTable or {}) then
		return addon:Print("Finish the current loot session before starting the demo.")
	end
	addon:Test(1, true, nil, ITEM_ID)
end

function Demo:Populate(session, item)
	if not addon.testMode or not addon.isMasterLooter or IsInGroup() then return end
	local entry = addon:GetActiveModule("masterlooter").lootTable[session]
	if not entry or not entry.nofameDemo then return end

	item.nofameDemo = { itemName = ITEM_NAME, generated = GetServerTime(), }
	item.nofameDemo.oldest = item.nofameDemo.generated - 90 * DAY
	for _, mock in ipairs(candidates) do
		item.candidates[mock.name] = {
			class = mock.class, rank = mock.trial and "Trial" or addon.db.profile.guildScore.raiderRank,
			role = mock.role, response = mock.response, ilvl = item.ilvl - mock.diff, diff = mock.diff,
			votes = 0, voters = {}, haveVoted = false,
			simulated = {
				spec = mock.spec, attendance = mock.attendance, parse = mock.parse, consumables = mock.consumables,
				recentItems = mock.recentItems, isTrial = mock.trial == true,
				firstSeen = item.nofameDemo.generated - mock.days * DAY,
			},
		}
	end
end
