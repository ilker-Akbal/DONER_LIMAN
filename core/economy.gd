extends RefCounted
## A receipt for each distinct clear lives in Progress.completed.
const START_GOLD := 100
const START_GEMS := 5
const START_UNDO := 3
const START_COMPASSES := 3
const CLEAR_GOLD := 20
const GEM_EVERY := 10
const COMPASS_EVERY := 3
const BOOST_COST := 10
const RESCUE_MOVES := 3
const AD_EVERY := 3
const AD_GAP := 90
const REWARD_DAILY := 0
const REWARD_WAIT := 0
const REWARDS := {"gems":1,"gold":100,"undo":1,"compass":1}
const PACKS := {
	"diamonds20":["gems",20], "diamonds60":["gems",60],
	"diamonds150":["gems",150], "diamonds400":["gems",400],
	"gold500":["gold",500], "gold1500":["gold",1500], "gold4000":["gold",4000],
	"removeads":["permanent",1]
}
const PREFIX := "com.donerliman.oyun."
# key, price, horizon, surface, deep water, seabed
const SEAS := {
	"home":[0,"92ead8","4dcfca","229fae","0d7295"],
	"lagoon":[200,"fff0ae","71e8bc","08b29d","006159"],
	"coral":[350,"ffe9bb","ffb99e","e17277","8e345e"],
	"ice":[500,"e8fcff","91ddff","4b92df","26458e"],
	"lavender":[750,"ffe7ff","d4b6ff","9168c5","443681"],
	"amber":[1000,"fff3af","ffca67","ef8650","964459"],
	"aurora":[1500,"d2ffef","67d8bc","4054a5","141841"]
}


static func initial(count: int) -> Dictionary:
	return {"migration":1, "gold":START_GOLD+CLEAR_GOLD*count,
		"gems":START_GEMS+floori(float(count)/GEM_EVERY), "undo":START_UNDO,
		"compass":0, "wins":0, "last_ad":0, "day":0, "today":0, "last_reward":0,
		"owned":{"home":true}, "sea":"home", "transactions":{}, "rewards":{}, "no_ads":false}


static func valid(wallet: Variant) -> bool:
	if not wallet is Dictionary:
		return false
	var sample := initial(0)
	for k in sample:
		if not wallet.has(k) or typeof(wallet[k])!=typeof(sample[k]):
			return false
		if sample[k] is int and wallet[k]<0:
			return false
	if wallet.migration!=1 or not wallet.owned.has("home") or not wallet.owned.has(wallet.sea):
		return false
	for k in wallet.owned:
		if not SEAS.has(k) or wallet.owned[k]!=true:
			return false
	for id in wallet.transactions:
		if not id is String or not id.is_valid_int() or not PACKS.has(wallet.transactions[id]):
			return false
	if wallet.no_ads and not wallet.transactions.values().has("removeads"):
		return false
	for id in wallet.rewards:
		if not id is String or id.length()!=64 or not id.is_valid_hex_number() or not REWARDS.has(wallet.rewards[id]):
			return false
	return true
