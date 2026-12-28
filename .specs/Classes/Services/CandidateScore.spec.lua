require "busted.runner" ()

local addonName, addon = "RCLootCouncil_Test", {}

loadfile(".specs/AddonLoader.lua")(false, addonName, addon).LoadArray {
	[[Classes/Core.lua]],
	[[Classes/Services/CandidateScore.lua]],
}

describe("#CandidateScore", function()
	--- @type Services.CandidateScore
	local CandidateScore
	local NOT_APPLICABLE

	--- Every metric at the same value
	local function Metrics(value, overrides)
		local metrics = {
			itemGain = value,
			attendance = value,
			recentLoot = value,
			parse = value,
			consumables = value,
			tenure = value,
		}
		for k, v in pairs(overrides or {}) do metrics[k] = v end
		return metrics
	end

	local function Candidate(name, overrides)
		local candidate = { name = name, response = 1, isTrial = false, metrics = Metrics(0.5), }
		for k, v in pairs(overrides or {}) do candidate[k] = v end
		return candidate
	end

	local function Names(list)
		local names = {}
		for i, entry in ipairs(list) do names[i] = entry.name end
		return names
	end

	before_each(function()
		CandidateScore = addon.Require "Services.CandidateScore"
		NOT_APPLICABLE = CandidateScore.NOT_APPLICABLE
	end)

	describe("Score", function()
		it("returns 100 when every metric is perfect", function()
			assert.is_near(100, CandidateScore:Score(Metrics(1)).total, 1e-9)
		end)

		it("returns 0 when every metric is the worst", function()
			assert.are.equal(0, CandidateScore:Score(Metrics(0)).total)
		end)

		it("weighs metrics against each other", function()
			local weights = { itemGain = 3, attendance = 1, }
			local result = CandidateScore:Score({ itemGain = 1, attendance = 0, }, weights)
			assert.are.equal(75, result.total)
		end)

		it("counts missing data as neutral, never as zero", function()
			local weights = { itemGain = 1, parse = 1, }
			local result = CandidateScore:Score({ itemGain = 1, }, weights)
			assert.are.equal(75, result.total)
			assert.is_true(result.parts.parse.missing)
			assert.is_falsy(result.parts.itemGain.missing)
		end)

		it("doesn't let a player without data beat a proven one", function()
			local unknown = CandidateScore:Score { itemGain = 1, recentLoot = 1, }
			local proven = CandidateScore:Score(Metrics(0.9))
			assert.is_true(proven.total > unknown.total)
		end)

		it("ignores metrics that don't apply without lowering confidence", function()
			local weights = { itemGain = 1, parse = 1, }
			local result = CandidateScore:Score({ itemGain = 1, parse = NOT_APPLICABLE, }, weights)
			assert.are.equal(100, result.total)
			assert.are.equal(1, result.confidence)
			assert.is_nil(result.parts.parse)
		end)

		it("reports confidence as the share of weight backed by data", function()
			local weights = { itemGain = 3, parse = 1, }
			assert.are.equal(0.75, CandidateScore:Score({ itemGain = 1, }, weights).confidence)
		end)

		it("has no total when there's no data at all", function()
			local result = CandidateScore:Score {}
			assert.is_nil(result.total)
			assert.are.equal(0, result.confidence)
		end)

		it("has no total when every weight is zero", function()
			assert.is_nil(CandidateScore:Score(Metrics(1), { itemGain = 0, }).total)
		end)

		it("clamps values outside 0-1", function()
			local weights = { itemGain = 1, parse = 1, }
			assert.are.equal(50, CandidateScore:Score({ itemGain = 7, parse = -3, }, weights).total)
		end)

		it("ignores negative and non-numeric weights", function()
			local weights = { itemGain = 1, parse = -5, attendance = "lots", }
			assert.are.equal(100, CandidateScore:Score({ itemGain = 1, parse = 0, attendance = 0, }, weights).total)
		end)

		it("treats NaN as missing data", function()
			local result = CandidateScore:Score({ itemGain = 1, parse = 0 / 0, }, { itemGain = 1, parse = 1, })
			assert.are.equal(75, result.total)
			assert.is_true(result.parts.parse.missing)
		end)

		it("has parts that add up to the total", function()
			local result = CandidateScore:Score(Metrics(0.3, { itemGain = 0.9, parse = 0.6, }))
			local sum = 0
			for _, part in pairs(result.parts) do sum = sum + part.points end
			assert.is_near(result.total, sum, 1e-9)
		end)
	end)

	describe("Rank", function()
		it("sorts by score", function()
			local ranked = CandidateScore:Rank {
				Candidate("Low", { metrics = Metrics(0.2), }),
				Candidate("High", { metrics = Metrics(0.9), }),
				Candidate("Mid", { metrics = Metrics(0.5), }),
			}
			assert.are.same({ "High", "Mid", "Low", }, Names(ranked))
		end)

		it("puts a better response above a better score", function()
			local ranked = CandidateScore:Rank {
				Candidate("Greed", { response = 2, metrics = Metrics(1), }),
				Candidate("Need", { response = 1, metrics = Metrics(0.1), }),
			}
			assert.are.same({ "Need", "Greed", }, Names(ranked))
		end)

		it("always puts raiders above trials, whatever the response or score", function()
			local ranked = CandidateScore:Rank {
				Candidate("Trial", { isTrial = true, response = 1, metrics = Metrics(1), }),
				Candidate("Raider", { response = 3, metrics = Metrics(0), }),
			}
			assert.are.same({ "Raider", "Trial", }, Names(ranked))
		end)

		it("leaves out candidates without a valid response", function()
			local passed = Candidate "Passed"
			passed.response = nil
			assert.are.same({ "Need", }, Names(CandidateScore:Rank { passed, Candidate "Need", }))
		end)

		it("puts candidates without any data last within their group", function()
			local ranked = CandidateScore:Rank {
				Candidate("NoData", { metrics = {}, }),
				Candidate("Zero", { metrics = Metrics(0), }),
			}
			assert.are.same({ "Zero", "NoData", }, Names(ranked))
		end)

		it("is deterministic for equal scores", function()
			assert.are.same({ "A", "B", "C", }, Names(CandidateScore:Rank { Candidate "C", Candidate "A", Candidate "B", }))
		end)

		it("doesn't modify its input", function()
			local input = { Candidate("Low", { metrics = Metrics(0), }), Candidate("High", { metrics = Metrics(1), }), }
			CandidateScore:Rank(input)
			assert.are.same({ "Low", "High", }, Names(input))
			assert.is_nil(input[1].score)
		end)
	end)

	describe("Recommend", function()
		it("returns the best candidate", function()
			local best = CandidateScore:Recommend {
				Candidate("Low", { metrics = Metrics(0.2), }),
				Candidate("High", { metrics = Metrics(0.9), }),
			}
			assert.are.same({ "High", }, Names(best))
		end)

		it("returns everyone tied for first", function()
			local best = CandidateScore:Recommend { Candidate "A", Candidate "B",
				Candidate("Low", { metrics = Metrics(0.1), }), }
			assert.are.same({ "A", "B", }, Names(best))
		end)

		it("doesn't tie a raider with a trial", function()
			local best = CandidateScore:Recommend { Candidate "Raider", Candidate("Trial", { isTrial = true, }), }
			assert.are.same({ "Raider", }, Names(best))
		end)

		it("recommends a trial when no raider wants the item", function()
			assert.are.same({ "Trial", }, Names(CandidateScore:Recommend { Candidate("Trial", { isTrial = true, }), }))
		end)

		it("recommends nobody without candidates or data", function()
			assert.are.same({}, CandidateScore:Recommend {})
			assert.are.same({}, CandidateScore:Recommend { Candidate("NoData", { metrics = {}, }), })
		end)
	end)

	describe("metrics", function()
		it("ItemGain: BiS is worth the most", function()
			assert.are.equal(1, CandidateScore:ItemGain { isBis = true, ilvlDiff = -5, })
		end)

		it("ItemGain: a plain upgrade never reaches BiS", function()
			local small = CandidateScore:ItemGain { ilvlDiff = 5, }
			local huge = CandidateScore:ItemGain { ilvlDiff = 500, }
			assert.is_true(small > 0 and small < huge and huge < 1)
		end)

		it("ItemGain: no gain for downgrades or items already owned", function()
			assert.are.equal(0, CandidateScore:ItemGain { ilvlDiff = -3, })
			assert.are.equal(0, CandidateScore:ItemGain { isBis = true, alreadyOwned = true, })
		end)

		it("ItemGain: unknown when nothing is known", function()
			assert.is_nil(CandidateScore:ItemGain {})
			assert.is_nil(CandidateScore:ItemGain { ilvlDiff = "", })
		end)

		it("Parse: doesn't apply to tanks", function()
			assert.are.equal(NOT_APPLICABLE, CandidateScore:Parse(95, "TANK"))
			assert.are.equal(0.95, CandidateScore:Parse(95, "DAMAGER"))
			assert.is_nil(CandidateScore:Parse(nil, "HEALER"))
		end)

		it("Tenure: is relative to the longest standing member", function()
			local day = 24 * 60 * 60
			local now = 100 * day
			assert.are.equal(1, CandidateScore:Tenure(0, 0, now))
			assert.are.equal(0.5, CandidateScore:Tenure(50 * day, 0, now))
			assert.are.equal(0, CandidateScore:Tenure(now, 0, now))
			assert.are.equal(1, CandidateScore:Tenure(now, now, now))
			assert.is_nil(CandidateScore:Tenure(nil, 0, now))
		end)

		it("RecentLoot: drops for each item received", function()
			assert.are.equal(1, CandidateScore:RecentLoot(0))
			assert.are.equal(0.5, CandidateScore:RecentLoot(1))
			assert.is_true(CandidateScore:RecentLoot(3) < CandidateScore:RecentLoot(2))
			assert.is_nil(CandidateScore:RecentLoot(nil))
		end)
	end)
end)
