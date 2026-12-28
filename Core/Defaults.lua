--- @class RCLootCouncil
local addon = select(2, ...)
--- @type RCLootCouncilLocale
local L = LibStub("AceLocale-3.0"):GetLocale("RCLootCouncil")

---@class ResponseInfo
---@field text string?
---@field color table
---@field sort number

-- Default responses
addon.responses = {
	---@type table<string, ResponseInfo>
	default = {
		AWARDED      = { color = { 1, 1, 1, 1, }, sort = 0.1, text = L["Awarded"], },
		PL           = { color = { 1, 0.6, 0, 1, }, sort = 498, text = L["Personal Loot - Non tradeable"], },
		PL_REJECT    = { color = { 0.2, 0, 0, 1, }, sort = 499, text = L["Personal Loot - Rejected Trade"], },
		NOTANNOUNCED = { color = { 1, 0, 1, 1, }, sort = 501, text = L["Not announced"], },
		ANNOUNCED    = { color = { 1, 0, 1, 1, }, sort = 502, text = L["Loot announced, waiting for answer"], },
		WAIT         = { color = { 1, 1, 0, 1, }, sort = 503, text = L["Candidate is selecting response, please wait"], },
		TIMEOUT      = { color = { 1, 0, 0, 1, }, sort = 504, text = L["Candidate didn't respond on time"], },
		REMOVED      = { color = { 0.8, 0.5, 0, 1, }, sort = 505, text = L["Candidate removed"], },
		NOTHING      = { color = { 0.5, 0.5, 0.5, 1, }, sort = 506, text = L["Offline or RCLootCouncil not installed"], },
		NOTELIGIBLE  = { color = { 0.8, 0.5, 0, 1, }, sort = 507, text = L.response_NOTELIGIBLE, },
		BONUSROLL    = { color = { 1, 0.8, 0, 1, }, sort = 510, text = _G.BONUS_ROLL_TOOLTIP_TITLE, },
		PASS         = { color = { 0.7, 0.7, 0.7, 1, }, sort = 800, text = _G.PASS, },
		AUTOPASS     = { color = { 0.7, 0.7, 0.7, 1, }, sort = 801, text = L["Autopass"], },
		DISABLED     = { color = { 0.3, 0.35, 0.5, 1, }, sort = 802, text = L["Candidate has disabled RCLootCouncil"], },
		NOTINRAID    = { color = { 0.7, 0.6, 0, 1, }, sort = 803, text = L["Candidate is not in the instance"], },
		DEFAULT      = { color = { 1, 0, 0, 1, }, sort = 899,
			text = L["Response isn't available. Please upgrade RCLootCouncil."], },
		--[[1]] { color = { 0, 1, 0, 1, }, sort = 1, text = L["Mainspec/Need"], },
		--[[2]] { color = { 1, 0.5, 0, 1, }, sort = 2, text = L["Offspec/Greed"], },
		--[[3]] { color = { 0, 0.7, 0.7, 1, }, sort = 3, text = L["Minor Upgrade"], },
	},
	["*"] = {
		["*"] = {
			text = L["Response"],
			color = { 1, 1, 1, 1, },
		},
	},
}

-- Option table defaults
addon.defaults = {
	---@class RCLootCouncilGlobalDB
	global = {
		logMaxEntries = 4000,
		log = {}, -- debug log
		verTestCandidates = {}, -- Stores received verTests
		errors = {},
		cache = {},
	},
	---@class RCLootCouncilDB
	profile = {
		skipCombatLockdown = true,

		baggedItems = {}, -- Items that are stored in MLs inventory for award later.
		-- i = { {link=link, winner=winner, addedTime=sec between UTC epoch to when the item is added to lootInBags, }, bop=Item is BOP?}
		itemStorage = {}, -- See ItemStorage.lua

		-- General - General
		ambiguate = false, -- Append realm names to players
		useSlashRC = true, -- Register "/rc" slash command.
		-- General - Response
		autoPass = true,
		autoPassTrinket = true,
		silentAutoPass = false, -- Show autopass message
		autoPassBoE = true,
		autoPassTransmog = true,
		autoPassTransmogSource = true,
		autoPassWeapons = true, -- Auto pass on weapons that can't be used for your class.
		printResponse = false, -- Print response in chat
		autoGroupLootGuildGroupOnly = true,
		-- General - Frame
		autoOpen = true, -- auto open the voting frame
		autoClose = false, -- Auto close voting frame on session end
		minimizeInCombat = false,
		autoTrade = false,
		showSpecIcon = false,
		closeWithEscape = true,
		timeoutFlash = true,
		blockTradesInVoting = false,
		chatFrameName = "DEFAULT_CHAT_FRAME", -- The chat frame to use for :Print()s
		-- General - History
		enableHistory = true,
		sendHistory = true,
		sendHistoryToGuildChannel = false,
		savePersonalLoot = true,
		saveBonusRolls = true,
		saveSessionResponses = true,
		sendSessionResponses = false,

		-- ML - General - Usage
		usage = { -- State of enabledness
			--ml = false,				-- Enable when ML
			--ask_ml = true,			-- Ask before enabling when ML
			never = false, -- Never enable
			gl = false, -- Always enable with group loot
			ask_gl = true, -- Ask before enabling when group loot
			state = "ask_gl", -- Current state
		},
		--neverML = false, -- Never use the addon as ML
		onlyUseInRaids = true,
		outOfRaid = false,
		-- ML - General - Looting
		autoStart = false, -- start a session with all eligible items
		sortItems = true, -- Sort sessions by item type and item level
		autoLoot = true, -- Auto loot equippable items
		autolootBoE = true,
		printCompletedTrades = true, -- Print whenever raiders trade their item to the winner
		rejectTrade = false, -- Can candidates choose not to give loot to the council
		awardLater = false, -- Auto check award later
		autoGroupLoot = true,
		autoGroupLootDecor = false,
		mlLootToPlayer = false, -- ML items directly to the player before starting the session - not used in retail
		-- ML - General - Voting
		selfVote = true,
		multiVote = true,
		anonymousVoting = false,
		showForML = false,
		hideVotes = false, -- Hide the # votes until one have voted
		observe = false, -- observe mode on/off
		autoAddRolls = false,
		-- ML - Awards - Auto Award
		autoAward = false,
		autoAwardLowerThreshold = 2,
		autoAwardUpperThreshold = 3,
		autoAwardTo = {},
		autoAwardReason = 1,
		autoAwardBoE = false,
		autoAwardBoETo = {},
		autoAwardBoEReason = 2,
		-- ML - Awards - Award Reasons
		maxAwardReasons = 10,
		numAwardReasons = 3,
		awardReasons = {
			{ color = { 1, 1, 1, 1, }, disenchant = true, log = true, sort = 401, text = _G.ROLL_DISENCHANT, },
			{ color = { 1, 1, 1, 1, }, disenchant = false, log = true, sort = 402, text = L["Banking"], },
			{ color = { 1, 1, 1, 1, }, disenchant = false, log = false, sort = 403, text = L["Free"], },
		},
		disenchant = true, -- Disenchant enabled, i.e. there's a true in awardReasons.disenchant

		-- ML - Announcements - Award
		announceAward = true,
		awardText = { -- Just max it at 2 channels
			{ channel = "group", text = L["&p was awarded with &i for &r!"], },
			{ channel = "NONE", text = "", },
		},
		-- ML - Announcements - Considerations
		announceItems = false,
		announceText = L["Items under consideration:"],
		announceChannel = "group",
		announceItemString = "&s: &i", -- The message posted for each item, default: "session: itemlink"

		-- ML - Buttons and responses - Buttons and responses
		responses = addon.responses,
		maxButtons = 10,
		buttons = {
			default = {
				{ text = _G.NEED, whisperKey = L["whisperKey_need"], requireNotes = false}, -- 1
				{ text = _G.GREED,           whisperKey = L["whisperKey_greed"], requireNotes = false, }, -- 2
				{ text = L["Minor Upgrade"], whisperKey = L["whisperKey_minor"], requireNotes = false, }, -- 3
				numButtons = 3,
			},
			["*"] = {
				["*"] = {
					text = L["Button"],
					requireNotes = false,
				},
				numButtons = 3,
			},
		},
		enabledButtons = { -- By default all extra buttons are disabled
			["*"] = false,
		},

		-- ML - Buttons and responses - Timeout/Moreinfo/chat
		numMoreInfoButtons = 1,
		moreInfoRaids = {}, -- Specific raids to show in more info, none = all raids
		registeredInstances = {}, -- Instances that are registered for more info
		timeout = 60,
		acceptWhispers = true,

		-- Other
		iLvlDecimal = false,
		showAutoGroupLootWarning = true, -- Show warning OnMLDBReceived if autoGroupLoot is on.
		defaultHistoryExport = "player",

		disableLogging = nil,

		UI = { -- stores window positions and scale
			["**"] = { -- Defaults
				y           = 0,
				x           = 0,
				point       = "CENTER",
				scale       = 1,
			},
			DefaultRCLootFrame = { -- We want the Loot Frame to get a little lower
				y = -200,
			},
			RCDefaultTradeUIFrame = {
				x = -300,
			},
		},

		skins = {
			["**"] = {
				scrollTable = {
					background = "ChatFrameBackground",
					border = "Blizzard Tooltip",
					tileSize = 16,
					edgeSize = 16,
					insets = { left = 3, right = 3, top = 5, bottom = 3, },
					bgColor = { 0.1, 0.1, 0.1, 1, },
					borderColor = { 1, 1, 1, 1, },
				},
			},
			new_blue = {
				name = "Midnight blue",
				bgColor = { 0, 0, 0.2, 1, }, -- Blue-ish
				borderColor = { 0.3, 0.3, 0.5, 1, }, -- More Blue-ish
				border = "Blizzard Tooltip",
				background = "Blizzard Tooltip",
			},
			old_red = {
				name = "Old golden red",
				bgColor = { 0.5, 0, 0, 1, },
				borderColor = { 1, 0.5, 0, 1, },
				border = "Blizzard Tooltip",
				background = "Blizzard Dialog Background Gold",
			},
			minimalGrey = {
				name = "Minimal Grey",
				bgColor = { 0.25, 0.25, 0.25, 1, },
				borderColor = { 1, 1, 1, 0.2, },
				border = "Blizzard Tooltip",
				background = "Blizzard Tooltip",
			},
			legion = {
				name = "Legion Green",
				bgColor = { 0.1, 1, 0, 1, },
				borderColor = { 0, 0.8, 0, 0.75, },
				background = "Blizzard Garrison Background 2",
				border = "Blizzard Dialog Gold",
			},
			bfa = {
				name = "Battle for Azeroth",
				bgColor = { 0.55, 0.84, 1, 1, },
				borderColor = { 0.62, 0.86, 0.87, 0.85, },
				border = "Blizzard Dialog",
				background = "Blizzard Garrison Background 3",
			},
			nofame = {
				name = "NOFAME",
				flat = true, -- Also restyles the buttons
				background = "Solid",
				border = "Pixel",
				edgeSize = 2,
				insets = 2,
				bgColor = { 0.06, 0.06, 0.08, 0.97, },
				borderColor = { 0.3, 0.3, 0.36, 1, },
				titleColor = { 1, 0.82, 0, 1, },
				scrollTable = {
					background = "Solid",
					border = "Pixel",
					tileSize = 16,
					edgeSize = 2,
					insets = { left = 2, right = 2, top = 2, bottom = 2, },
					bgColor = { 0.1, 0.1, 0.13, 1, },
					borderColor = { 0.22, 0.22, 0.27, 1, },
				},
			},
			forever = {
				bgColor = { 0.33,0.85,1,1,},
				edgeSize = 16,
				name = "Forever",
				borderColor = {1,0.86,0.68,0.91,},
				background = "Blizzard Rock",
				border = "Blizzard Tooltip",
				scrollTable = {
					bgColor = {0.93,	1,0.91,0.39,},
					tileSize = 128,
					borderColor = {	1,0.86,	0.68,1},
					background = "Blizzard Dialog Background",
				},
			},
		},
		currentSkin = "bfa",

		modules = { -- For storing module specific data
			["*"] = {
				filters = { -- Default filtering is showed
					["*"] = {
						["*"] = true,
					},
				},
				alwaysShowTooltip = false,
			},
		},

		minRank = -1,
		council = {},

		-- List of items to ignore:
		ignoredItems = {
			[109693] = true, [115502] = true, [111245] = true, [115504] = true, [113588] = true, -- WoD enchant mats
			[124441] = true, [124442] = true, -- Chaos Crystal (Legion), Leylight Shard (Legion)
			[141303] = true, [141304] = true, [141305] = true, -- Essence of Clarity (Emerald Nightmare quest item)
			[143656] = true, [143657] = true, [143658] = true, -- Echo of Time (Nighthold quest item)
			[132204] = true, [151248] = true, [151249] = true, [151250] = true, -- Sticky Volatile Essence, Fragment of the Guardian's Seal (Tomb of Sargeras)
			[152902] = true, [152906] = true, [152907] = true, [155831] = true, -- Rune of Passage (Antorus shortcut item), Pantheon's Blessing
			[152908] = true, [152909] = true, [152910] = true, -- Sigil of the Dark Titan (Another Antorus shortcut item)
			[162461] = true, -- Sanguicell (BfA crafting)
			[213089] = true, -- Antique Bronze Bullion (DF S4 Weapon/Trinket currency)
			[245510] = true, [246727] = true, -- Loombeast Silk + Ethereal Essence Silver (TWW S3 Transmog currency)
		},

		moreInfoClampToScreen = false,
	},
} -- defaults end

-- addon.db = setmetatable({}, {__index = addon.defaults})

-- Register Libst default background
local lsm = LibStub("LibSharedMedia-3.0")
lsm:Register(lsm.MediaType.BACKGROUND, "ChatFrameBackground", "Interface\\ChatFrame\\ChatFrameBackground")
lsm:Register(lsm.MediaType.BORDER, "Pixel", "Interface\\Buttons\\WHITE8X8")