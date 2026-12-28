--- GuildOptions.lua Options for the recommendations, found under Master Looter.

--- @type RCLootCouncil
local addon = select(2, ...)

local METRICS = {
	{ "itemGain", "Item", "How much of an upgrade the item is. Best in slot is worth the most." },
	{ "attendance", "Attendance", "Share of the guild's weekly raids the player attended since their first one." },
	{ "recentLoot", "Recent items", "Players who've recently received fewer items score higher." },
	{ "parse", "Parses", "Average of the median parses on Warcraft Logs. Doesn't apply to tanks." },
	{ "consumables", "Consumables",
		"How often the player has a flask or two elixirs, a food buff, and a weapon oil or stone on boss pulls.", },
	{ "tenure", "Time in guild", "Time since the player's first raid with the guild." },
}

local function OnChanged()
	local votingFrame = addon:GetModule("RCVotingFrame")
	if votingFrame:IsEnabled() then votingFrame:Update(true) end
end

local function CreateWeights()
	local args = {}
	for i, metric in ipairs(METRICS) do
		local key, name, desc = unpack(metric)
		args[key] = {
			order = i,
			type = "range",
			name = name,
			desc = desc,
			min = 0,
			max = 100,
			step = 1,
			get = function() return addon.db.profile.guildScore.weights[key] end,
			set = function(_, value)
				addon.db.profile.guildScore.weights[key] = value
				OnChanged()
			end,
		}
	end
	return args
end

local OriginalOptionsFunc = addon.OptionsTable
function addon:OptionsTable()
	local options = OriginalOptionsFunc(addon)
	options.args.mlSettings.args.guildScoreTab = {
		order = 100,
		type = "group",
		name = "Recommendations",
		args = {
			desc = {
				order = 1,
				type = "description",
				name = "Raiders always come before everyone below them. The rest is decided by the weights: "
					.. "a metric with twice the weight is twice as important, and 0 ignores it.\n",
			},
			weights = { order = 2, type = "group", inline = true, name = "Weights", args = CreateWeights(), },
			raiderRank = {
				order = 3,
				type = "input",
				name = "Raider rank",
				desc = "Name of the lowest guild rank that counts as a raider.",
				get = function() return addon.db.profile.guildScore.raiderRank end,
				set = function(_, value)
					addon.db.profile.guildScore.raiderRank = value
					OnChanged()
				end,
			},
			recentDays = {
				order = 4,
				type = "range",
				name = "Recent items (days)",
				desc = "How long a received item counts as recent.",
				min = 1,
				max = 90,
				step = 1,
				get = function() return addon.db.profile.guildScore.recentDays end,
				set = function(_, value)
					addon.db.profile.guildScore.recentDays = value
					OnChanged()
				end,
			},
			reset = {
				order = 5,
				type = "execute",
				name = _G.RESET_TO_DEFAULT,
				func = function()
					addon.db.profile.guildScore = CopyTable(addon.defaults.profile.guildScore)
					OnChanged()
				end,
			},
		},
	}
	return options
end
