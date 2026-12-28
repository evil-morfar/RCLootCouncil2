require "busted.runner" ()

local addon = loadfile(".specs/AddonLoader.lua")(false, "RCLootCouncil", nil, 18).LoadToc("RCLootCouncil.toc")
dofile(".specs/EmulatePlayerLogin.lua")

describe("#VotingFrame #Demo", function()
	local voting = addon:GetModule("RCVotingFrame")
	local ml = addon:GetModule("RCLootCouncilML")
	local recommendation = addon.Require "Services.Recommendation"
	local id = 278228
	local itemString = "item:" .. id
	local link = "|cffa335ee|H" .. itemString .. "|h[Alabarda del pesar]|h|r"
	local item = {
		itemName = "Alabarda del pesar", itemID = id, itemLink = link, itemRarity = 4,
		itemLevel = 70, itemMinLevel = 60, itemType = "Weapon", itemSubType = "Polearms",
		itemStackCount = 1, itemEquipLoc = "INVTYPE_2HWEAPON", itemIcon = 1, icon = 1, itemSellPrice = 1,
		itemClassID = Enum.ItemClass.Weapon, itemSubClassID = Enum.ItemWeaponSubclass.Polearm, bindType = 1,
		expacID = 0, isCraftingReagent = false,
	}

	local function RunCommand(name, argument)
		local command = assert(addon.customChatCmd[name])
		command.module[command.func](command.module, argument)
	end

	local function CellText(key, name)
		local table = voting.frame.st
		local column = voting:GetColumnIndex(key)
		for index, row in ipairs(table.data) do
			if row.name == name then
				local frame = CreateFrame("Frame")
				frame.text = frame:CreateFontString()
				voting:GetColumn(key).DoCellUpdate(CreateFrame("Frame"), frame, table.data, nil, 1, index, column)
				return frame.text:GetText()
			end
		end
	end

	local function Start()
		RunCommand("demo")
		_ADVANCE_TIME(1)
		ml:StartSession()
		_ADVANCE_TIME(2)
	end

	before_each(function()
		addon.db:ResetProfile()
		addon.db.global.guildData = nil
		Items[id], Items[itemString], Items[link] = item, item, item
	end)

	after_each(function()
		if ml.running or addon.testMode then ml:EndSession() end
		_ADVANCE_TIME(5)
		addon:CancelAllTimers()
		ml:CancelAllTimers()
		voting:CancelAllTimers()
		Items[id], Items[itemString], Items[link] = nil, nil, nil
	end)

	it("opens a solo voting session and ranks local demo candidates using the real BiS list", function()
		Start()
		local session = voting:GetLootTable()[1]
		assert.is_table(session.nofameDemo)
		assert.are.equal(5, #voting.frame.st.data)
		local result = recommendation:Get(session)
		assert.is_true(result.info["Demo Oak"].isBis)
		assert.are.equal("BiS", CellText("bis", "Demo Oak"))
		assert.is_truthy(CellText("score", "Demo Oak"):find("|T", 1, true))
		assert.is_false(result.info["Demo Bronze"].isBis)
		assert.is_nil(result.entries["Demo Mist"])
		assert.is_true(result.entries["Demo Ember"].score.total > result.entries["Demo Oak"].score.total)
		assert.are.equal("Demo Oak", result.ranked[1].name)
		assert.is_true(result.recommended["Demo Oak"])
		assert.is_truthy(voting.frame.recommendation:GetText():find("Demo Oak", 1, true))
		assert.is_false(voting.frame.awardRecommended:IsShown())
		assert.is_nil(addon.db.global.guildData)
		assert.is_nil(addon:GetHistoryDB()["Demo Oak"])
		assert.is_nil(ml:GetLootTableForTransmit(true)[1].nofameDemo)
		assert.is_false(ml:Award(1, "Demo Oak", 1))
		assert.is_false(ml.lootTable[1].awarded)
	end)

	it("refuses to start a demo while grouped", function()
		local isInGroup = stub(_G, "IsInGroup").returns(true)
		RunCommand("demo")
		isInGroup:revert()
		assert.is_false(addon.testMode)
		assert.is_false(ml.running == true)
	end)

	it("keeps a prepared demo from starting if the player joins a group", function()
		RunCommand("demo")
		_ADVANCE_TIME(1)
		local isInGroup = stub(_G, "IsInGroup").returns(true)
		ml:StartSession()
		isInGroup:revert()
		assert.is_false(ml.running == true)
	end)

	it("shows no demo candidates in the next regular test", function()
		Start()
		ml:EndSession()
		_ADVANCE_TIME(3)
		-- Use the same item. Only the demo command should introduce fictitious candidates.
		addon:Test(0, true)
		ml:AddItem(id)
		_ADVANCE_TIME(1)
		ml:StartSession()
		_ADVANCE_TIME(2)
		local session = voting:GetLootTable()[1]
		assert.is_nil(session.nofameDemo)
		assert.is_nil(session.candidates["Demo Oak"])
		assert.are.equal(1, #voting.frame.st.data)
	end)

	it("displays old stock responses and item links in English while preserving custom history", function()
		assert.are.equal("Disenchant", addon:GetHistoryDisplayResponse("Desencantar"))
		assert.are.equal("Minor Upgrade", addon:GetHistoryDisplayResponse("Mejora Menor"))
		assert.are.equal("Mainspec/Need", addon:GetHistoryDisplayResponse("Especialización principal / Necesidad"))
		assert.are.equal("Premio de la guild", addon:GetHistoryDisplayResponse("Premio de la guild"))
		local itemUtils = addon.Require "Utils.Item"
		local name = item.itemName
		item.itemName = "Halberd of Regret"
		local display = itemUtils:GetDisplayLink(link)
		item.itemName = name
		assert.are.equal(link:gsub("Alabarda del pesar", "Halberd of Regret"), display)
		assert.are.equal(itemUtils:GetItemStringFromLink(link), itemUtils:GetItemStringFromLink(display))
	end)

	it("shows the requested title and the score breakdown in English", function()
		Start()
		assert.are.equal("N O F A M E Loot Council", voting.frame.title.text:GetText())
		local lines = {}
		local tip = {
			AddLine = function(_, text) tinsert(lines, text) end,
			AddDoubleLine = function(_, left, right) tinsert(lines, left .. " = " .. right) end,
		}
		voting:AddInsights(tip, "Demo Oak")
		local text = table.concat(lines, "\n")
		for _, label in ipairs {
			"Score", "Item: best in slot", "Attendance: 90%", "Time in guild: 72 days",
			"Parses: not applicable", "Simulated candidate",
		} do
			assert.is_truthy(text:find(label, 1, true), label .. " not in:\n" .. text)
		end
	end)
end)
