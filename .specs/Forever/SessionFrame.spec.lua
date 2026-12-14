require "busted.runner"()

local addon = loadfile(".specs/AddonLoader.lua")(false, "RCLootCouncil", nil, 18).LoadToc("RCLootCouncil.toc")
dofile(".specs/EmulatePlayerLogin.lua")

describe("#Forever #SessionFrame", function()
	local L = LibStub("AceLocale-3.0"):GetLocale("RCLootCouncil")
	local SF = addon:GetModule("RCSessionFrame")
	local ML = addon:GetActiveModule("masterlooter")
	local originalGetLootMethod
	local originalLootSlotInfo
	local originalHasReceivedCouncil
	local originalLootTable

	before_each(function()
		addon.db:ResetDB()
		originalGetLootMethod = addon.GetLootMethod
		originalLootSlotInfo = addon.lootSlotInfo
		originalHasReceivedCouncil = addon.hasReceivedCouncil
		originalLootTable = ML.lootTable
		SF:Enable()
		SF.frame = nil
		SF.lastLootMethod = nil
		SF.mlLootToPlayer = nil
	end)

	after_each(function()
		addon.GetLootMethod = originalGetLootMethod
		addon.lootSlotInfo = originalLootSlotInfo
		addon.hasReceivedCouncil = originalHasReceivedCouncil
		ML.lootTable = originalLootTable
		if SF.frame then
			SF.frame:Hide()
			SF.frame = nil
		end
		SF.lastLootMethod = nil
	end)

	it("creates manualTradeToggle on frame", function()
		addon.GetLootMethod = function() return Enum.LootMethod.Masterlooter end
		local frame = SF:GetFrame()
		SF.frame = frame

		assert.is_not_nil(frame.manualTradeToggle)
		assert.are.equal(L.opt_forever_mlLootToPlayer_name, frame.manualTradeToggle.Text:GetText())
		assert.are.equal(L.opt_forever_mlLootToPlayer_desc, frame.manualTradeToggle.tooltip)
	end)

	it("hides manualTradeToggle and disables mlLootToPlayer when not master looter", function()
		addon.GetLootMethod = function() return Enum.LootMethod.Group end

		local frame = SF:GetFrame()
		SF.frame = frame

		assert.is_not_nil(frame.manualTradeToggle)
		assert.is_false(SF.mlLootToPlayer)
		assert.is_false(frame.manualTradeToggle:IsShown())
	end)

	it("shows manualTradeToggle and updates mlLootToPlayer when loot method changes to Masterlooter", function()
		addon.GetLootMethod = function() return Enum.LootMethod.Group end
		local frame = SF:GetFrame()
		SF.frame = frame
		assert.is_false(SF.mlLootToPlayer)

		local sShow = spy.on(frame.manualTradeToggle, "Show")

		-- Change loot method to Masterlooter
		addon.GetLootMethod = function() return Enum.LootMethod.Masterlooter end
		addon:Getdb().mlLootToPlayer = true
		SF:Show({})

		assert.spy(sShow).was.called()
		assert.is_true(frame.manualTradeToggle:IsShown())
		assert.is_true(SF.mlLootToPlayer)

		sShow:revert()
	end)

	it("disables manualTradeToggle and clears mlLootToPlayer when awarding later", function()
		addon.GetLootMethod = function() return Enum.LootMethod.Masterlooter end
		addon:Getdb().mlLootToPlayer = true
		local frame = SF:GetFrame()
		SF.frame = frame

		local sDisable = spy.on(frame.manualTradeToggle, "Disable")
		local sEnable = spy.on(frame.manualTradeToggle, "Enable")

		SF:Show({}, true)

		assert.spy(sDisable).was.called()
		assert.is_false(SF.mlLootToPlayer)

		SF:Show({})

		assert.spy(sEnable).was.called()
		assert.is_true(SF.mlLootToPlayer)

		sDisable:revert()
		sEnable:revert()
	end)

	it("hides manualTradeToggle and sets mlLootToPlayer to false when loot method changes away from Masterlooter", function()
		addon.GetLootMethod = function() return Enum.LootMethod.Masterlooter end
		local frame = SF:GetFrame()
		SF.frame = frame
		frame.manualTradeToggle:Show()
		SF.mlLootToPlayer = true

		local sHide = spy.on(frame.manualTradeToggle, "Hide")

		-- Change loot method to Group
		addon.GetLootMethod = function() return Enum.LootMethod.Group end
		SF:Show({})

		assert.spy(sHide).was.called()
		assert.is_false(frame.manualTradeToggle:IsShown())
		assert.is_false(SF.mlLootToPlayer)

		sHide:revert()
	end)

	it("toggles mlLootToPlayer when clicked", function()
		addon.GetLootMethod = function() return Enum.LootMethod.Masterlooter end
		local frame = SF:GetFrame()
		SF.frame = frame
		SF.mlLootToPlayer = true

		local onClick = frame.manualTradeToggle:GetScript("OnClick")
		assert.is_function(onClick)

		onClick(frame.manualTradeToggle)
		assert.is_false(SF.mlLootToPlayer)

		onClick(frame.manualTradeToggle)
		assert.is_true(SF.mlLootToPlayer)
	end)

	it("updates checkbox state in Update hook", function()
		addon.GetLootMethod = function() return Enum.LootMethod.Masterlooter end
		local frame = SF:GetFrame()
		SF.frame = frame

		SF.mlLootToPlayer = true
		SF:Update()
		assert.is_true(frame.manualTradeToggle:GetChecked())

		SF.mlLootToPlayer = false
		SF:Update()
		assert.is_false(frame.manualTradeToggle:GetChecked())
	end)

	it("starts a manual-only session without trying to loot the added item", function()
		addon.GetLootMethod = function() return Enum.LootMethod.Masterlooter end
		addon.hasReceivedCouncil = true
		local frame = SF:GetFrame()
		SF.frame = frame
		SF.mlLootToPlayer = true
		addon.lootSlotInfo = {}
		ML.lootTable = { { link = "item:12345" } }

		local sGiveLoot = spy.on(ML, "GiveLoot")
		local sStartSession = stub(ML, "StartSession")
		local sPrintLootErrorMsg = stub(ML, "PrintLootErrorMsg")
		frame.startBtn:GetScript("OnClick")(frame.startBtn)
		sGiveLoot:revert()
		sStartSession:revert()
		sPrintLootErrorMsg:revert()

		assert.spy(sGiveLoot).was_not.called()
		assert.spy(sPrintLootErrorMsg).was_not.called()
		assert.spy(sStartSession).was.called()
	end)

	it("skips manually added items when looting boss items for a session", function()
		addon.GetLootMethod = function() return Enum.LootMethod.Masterlooter end
		addon.hasReceivedCouncil = true
		local frame = SF:GetFrame()
		SF.frame = frame
		SF.mlLootToPlayer = true
		addon.lootSlotInfo = { [1] = {} }
		ML.lootTable = {
			{ link = "item:12345", lootSlot = 1 },
			{ link = "item:67890" },
		}

		local lootCalls = {}
		local sGiveLoot = stub(ML, "GiveLoot", function(_, slot, _, callback)
			lootCalls[#lootCalls + 1] = { slot = slot }
			callback(true)
		end)
		local sWatchForItemInBags = stub(addon.ItemStorage, "WatchForItemInBags", function(_, link, onFound)
			onFound({ link = link })
		end)
		local sStartSession = stub(ML, "StartSession")
		frame.startBtn:GetScript("OnClick")(frame.startBtn)
		sGiveLoot:revert()
		sWatchForItemInBags:revert()
		sStartSession:revert()

		assert.same({ { slot = 1 } }, lootCalls)
		assert.spy(sStartSession).was.called()
	end)
end)
