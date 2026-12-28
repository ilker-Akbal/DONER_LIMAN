extends RefCounted
## One positive best score per level is also the permanent first-clear receipt.
## Repair receipts keep the price actually paid, even if future prices change.
const E = preload("res://core/economy.gd")
const SCHEMA := 5
const START_COMPASSES := E.START_COMPASSES
var wallet := E.initial(0)
const LEGACY_MAX := 54
const MAX_LEVEL := 162
const CATALOG := "res://levels/repairs.json"
const HEADER := ";Döner Liman SHA256 "
# Version 3 scores and prices are preserved. No credits are incremented during migration.
const DEFAULTS := {"sound":true, "fast":false, "volume":75, "vibration":false,
	"reduced":false, "large":false, "contrast":false, "language":"", "evening":false}

var completed := {}
var evening := false
var supporter_receipt := ""
var ad_rewards := {}
var cards := {}
var save_breakdown := {}
var _pending_prefs := {}
var _writer: Thread
var sound: bool = DEFAULTS.sound
var fast: bool = DEFAULTS.fast
var volume: int = DEFAULTS.volume:
	set(value): volume = clampi(value,0,100)
var vibration: bool = DEFAULTS.vibration
var reduced: bool = DEFAULTS.reduced
var large: bool = DEFAULTS.large
var contrast: bool = DEFAULTS.contrast
var language: String = DEFAULTS.language:
	set(value): language = value if value in ["tr","en"] else ""
var file_name: String
var repairs: Array = []
var last_error := OK
var space_issue := ""
var _paid := {}
var _from_backup := false
var _locked := false
var _saved_preferences := DEFAULTS.duplicate()


func _init(path: String) -> void:
	file_name = path
	var catalog: Array = JSON.parse_string(FileAccess.get_file_as_string(CATALOG))
	for entry in catalog:
		entry.id = int(entry.id)
		entry.cost = int(entry.cost)
		repairs.append(entry)
	var cfg: ConfigFile
	for candidate in [path, path+".bak"]:
		if FileAccess.file_exists(candidate):
			cfg = _read(candidate)
			if cfg:
				_from_backup = candidate!=path
				break
			if _locked:
				return
	if not cfg:
		if FileAccess.file_exists(path) or FileAccess.file_exists(path+".bak"):
			# Never replace an unreadable profile with an apparently fresh one.
			_locked = true
			last_error = ERR_FILE_CORRUPT
		return
	for key in DEFAULTS:
		var value = cfg.get_value("preferences",key,DEFAULTS[key])
		if typeof(value)==typeof(DEFAULTS[key]):
			set(key,value)
		_saved_preferences[key] = get(key)
	if _from_backup or cfg.get_value("save","schema",0)!=SCHEMA:
		# Legacy profiles have no purchases. Reopening after migration must
		# not issue any extra reward, even if the original was sparse.
		save()


func _read(path: String) -> ConfigFile:
	var text := FileAccess.get_file_as_string(path)
	var signed_profile := text.begins_with(HEADER)
	if signed_profile:
		var line := text.get_slice("\n",0)
		text = text.substr(line.length()+1)
		if line!=HEADER+text.sha256_text():
			return null
	var cfg := ConfigFile.new()
	if text.is_empty() or cfg.parse(text)!=OK:
		return null
	var legacy := not cfg.has_section("save")
	if legacy:
		if signed_profile or cfg.has_section("repairs"):
			return null
		if not cfg.has_section("completed") and not cfg.has_section("preferences"):
			return null
	else:
		if cfg.get_value("save","schema",0) not in [3, 4, SCHEMA]:
			_locked = true
			last_error = ERR_FILE_UNRECOGNIZED
			return null
		if not signed_profile:
			return null

	var scores := {}
	var version: int = cfg.get_value("save","schema",0)
	var current := version>=4
	var limit := LEGACY_MAX if legacy else (MAX_LEVEL if current else 108)
	for key in cfg.get_section_keys("completed") if cfg.has_section("completed") else []:
		var count = cfg.get_value("completed",key)
		var id: int = key.to_int() if key.is_valid_int() and key.length()<=9 else 0
		if id<1 or id>limit or not count is int or count<=0:
			if legacy:
				continue
			return null
		var canonical := str(id)
		scores[canonical] = mini(count,scores.get(canonical,count))
	var receipts := {}
	var available := scores.size()
	if cfg.has_section("repairs"):
		var n := cfg.get_section_keys("repairs").size()
		if n>repairs.size() or (not current and n>9):
			return null
		# Only a contiguous prefix can be bought. Each key occurs once.
		for i in n:
			var key := str(i+1)
			var cost = cfg.get_value("repairs",key,0)
			if not cost is int or cost<1 or cost>available:
				return null
			receipts[key] = cost
			available -= cost
	var loaded = cfg.get_value("economy","wallet",null) if version==SCHEMA else E.initial(scores.size())
	if not E.valid(loaded):
		return null
	if current:
		var ads = cfg.get_value("compass","ads",{})
		var purchases = cfg.get_value("compass","cards",{})
		var supporter = cfg.get_value("store","verified","")
		if not ads is Dictionary or not purchases is Dictionary or not supporter is String:
			return null
		if supporter!="" and not _hash_ok(supporter):
			return null
		for id in ads:
			if not _hash_ok(id) or ads[id]!=true:
				return null
		for id in purchases:
			if not id is String or not purchases[id] is Array or purchases[id].is_empty():
				return null
			for step in purchases[id]:
				if not step is String:
					return null
		var earned := floori(float(scores.size())/E.COMPASS_EVERY)
		if cfg.get_value("compass","initial",-1)!=START_COMPASSES or cfg.get_value("compass","earned",-1)!=earned:
			return null
		if cfg.get_value("compass","spent",-1)!=purchases.size() or purchases.size()>START_COMPASSES+earned+ads.size()+loaded.compass:
			return null
		cards = purchases
		ad_rewards = ads
		supporter_receipt = supporter
	wallet = loaded
	completed = scores
	_paid = receipts
	return cfg


func compasses() -> int:
	return START_COMPASSES + floori(float(completed.size())/E.COMPASS_EVERY) + int(wallet.compass) + ad_rewards.size() - cards.size()


static func _hash_ok(value: Variant) -> bool:
	return value is String and value.length()==64 and value.is_valid_hex_number() and value==value.to_lower()


func reward_ad(receipt_hash: String) -> bool:
	if not _hash_ok(receipt_hash) or ad_rewards.has(receipt_hash):
		return false
	ad_rewards[receipt_hash] = true
	if _commit(completed,_paid):
		return true
	ad_rewards.erase(receipt_hash)
	return false


func grant_supporter(receipt_hash: String) -> bool:
	if not _hash_ok(receipt_hash):
		return false
	if supporter_receipt==receipt_hash:
		return true
	var old := supporter_receipt
	supporter_receipt = receipt_hash
	if _commit(completed,_paid):
		return true
	supporter_receipt = old
	return false


# Called only after the hint controller verifies the full continuation.
# Each card is its own debit receipt. No separate decrement can be lost.
func store_card(key: String, steps: Array) -> bool:
	if key.is_empty() or steps.is_empty() or cards.has(key) or compasses()<=0:
		return false
	cards[key] = Array(steps).duplicate()
	if _commit(completed,_paid):
		return true
	cards.erase(key)
	return false


func bought() -> int:
	return _paid.size()


func balance() -> int:
	var parts := completed.size()
	for cost in _paid.values():
		parts -= cost
	return parts


## Returns true only for a successfully saved first completion.
func finish(level_id: int, count: int) -> bool:
	if _locked:
		return false
	if level_id<1 or level_id>MAX_LEVEL or count<=0:
		last_error = ERR_INVALID_PARAMETER
		return false
	var key := str(level_id)
	var first := not completed.has(key)
	var scores := completed.duplicate()
	scores[key] = mini(count,completed.get(key,count))
	var next := wallet.duplicate(true)
	next.wins += 1
	if first:
		next.gold += E.CLEAR_GOLD
		if scores.size()%E.GEM_EVERY==0:
			next.gems += 1
	return _save_wallet(next,scores) and first


func _save_wallet(next: Dictionary, scores:=completed) -> bool:
	if not E.valid(next):
		return false
	var before := wallet
	wallet = next
	if _commit(scores,_paid):
		return true
	wallet = before
	return false


func boost(kind: String) -> bool:
	if kind not in ["undo","compass"] or wallet.gems<E.BOOST_COST:
		return false
	var next := wallet.duplicate(true)
	next.gems -= E.BOOST_COST
	next[kind] += 1
	return _save_wallet(next)


func spend_undo() -> bool:
	if wallet.undo<=0:
		return false
	var next := wallet.duplicate(true)
	next.undo -= 1
	return _save_wallet(next)


func sea(key: String) -> bool:
	if not E.SEAS.has(key):
		return false
	var next := wallet.duplicate(true)
	if not next.owned.has(key):
		if next.gold<E.SEAS[key][0]:
			return false
		next.gold -= E.SEAS[key][0]
		next.owned[key] = true
	next.sea = key
	return _save_wallet(next)


# Called only by the StoreKit verification handler. A replay can safely be
# acknowledged even after termination between the disk commit and finish().
func deliver(id: String, product: String, revoked:=false) -> bool:
	if not E.PACKS.has(product) or not id.is_valid_int() or id.is_empty():
		return false
	var next := wallet.duplicate(true)
	if next.transactions.has(id):
		if next.transactions[id]!=product:
			return false
		if product!="removeads" or next.no_ads!=revoked:
			return true
	next.transactions[id] = product
	if product=="removeads":
		next.no_ads = not revoked
	elif not revoked:
		var item: Array = E.PACKS[product]
		next[item[0]] += item[1]
	return _save_wallet(next)


func can_reward(now: int) -> bool:
	return now-wallet.last_reward>=E.REWARD_WAIT and (E.REWARD_DAILY==0 or wallet.day!=floori(now/86400.0) or wallet.today<E.REWARD_DAILY)


func mark_ad(now: int) -> bool:
	var next := wallet.duplicate(true)
	next.last_ad = now
	return _save_wallet(next)


func earn(kind: String, impression: String, now: int) -> bool:
	if not E.REWARDS.has(kind) or impression.is_empty():
		return false
	var receipt := impression.sha256_text()
	if wallet.rewards.has(receipt):
		return wallet.rewards[receipt]==kind
	var next := wallet.duplicate(true)
	next.rewards[receipt] = kind
	next[kind] += E.REWARDS[kind]
	next.last_reward = now
	var day := floori(now/86400.0)
	next.today = next.today+1 if next.day==day else 1
	next.day = day
	return _save_wallet(next)


func buy(id: int) -> bool:
	if _locked:
		return false
	last_error = OK
	if id!=bought()+1 or id>repairs.size():
		return false
	var item: Dictionary = repairs[id-1]
	if item.id!=id or item.cost<1 or balance()<item.cost:
		return false
	var receipts := _paid.duplicate()
	receipts[str(id)] = item.cost
	return _commit(completed,receipts)


func save() -> bool:
	if _commit(completed,_paid):
		return true
	for key in _saved_preferences:
		set(key,_saved_preferences[key])
	return false


# A single writer owns file operations. Preference-only saves can run off
# the render thread. A later operation always joins it before touching disk.
func save_preferences_async() -> bool:
	if _locked:
		return false
	finish_write(false)
	var text := _encode(completed,_paid)
	for k in DEFAULTS:
		_pending_prefs[k] = get(k)
	_writer = Thread.new()
	if _writer.start(_write_pref_snapshot.bind(text))!=OK:
		_writer = null
		return save()
	return true


func _write_pref_snapshot(text: String) -> int:
	var t := Time.get_ticks_usec()
	var error := _replace(text)
	save_breakdown.worker = Time.get_ticks_usec()-t
	if OS.is_debug_build() and OS.has_feature("android"):
		print("DL_PREF ", JSON.stringify(save_breakdown))
	return error


func writing() -> bool:
	return _writer!=null and _writer.is_alive()


func finish_write(rollback:=true) -> bool:
	if not _writer:
		return true
	last_error = _writer.wait_to_finish()
	_writer = null
	if last_error==OK:
		_saved_preferences = _pending_prefs.duplicate()
	elif rollback:
		for k in _saved_preferences:
			set(k,_saved_preferences[k])
	return last_error==OK


func _encode(scores: Dictionary, receipts: Dictionary) -> String:
	var start := Time.get_ticks_usec()
	var cfg := ConfigFile.new()
	cfg.set_value("save","schema",SCHEMA)
	cfg.set_value("economy","wallet",wallet)
	cfg.set_value("compass","initial",START_COMPASSES)
	cfg.set_value("compass","earned",floori(float(scores.size())/E.COMPASS_EVERY))
	cfg.set_value("compass","ads",ad_rewards)
	cfg.set_value("compass","cards",cards)
	cfg.set_value("compass","spent",cards.size())
	cfg.set_value("store","verified",supporter_receipt)
	for key in DEFAULTS:
		cfg.set_value("preferences",key,get(key))
	for id in scores:
		cfg.set_value("completed",id,scores[id])
	for id in receipts:
		cfg.set_value("repairs",id,receipts[id])
	var payload := cfg.encode_to_text()
	var text := HEADER+payload.sha256_text()+"\n"+payload
	save_breakdown = {"encode":Time.get_ticks_usec()-start}
	return text


func _commit(scores: Dictionary, receipts: Dictionary) -> bool:
	if _locked:
		return false
	finish_write(false)
	last_error = _replace(_encode(scores,receipts))
	if OS.is_debug_build() and OS.has_feature("android"):
		print("DL_WRITE ", JSON.stringify(save_breakdown))
	if last_error!=OK:
		return false
	completed = scores
	_paid = receipts
	for key in DEFAULTS:
		_saved_preferences[key] = get(key)
	return true


func _available_for_save(directory: String) -> int:
	# The iOS release checks the volume containing the staged save. Never
	# persist or report its capacity. Other targets keep their original path.
	if not OS.has_feature("ios"):
		return -1
	var dir := DirAccess.open(directory)
	return dir.get_space_left() if dir else 0


## Only the final rename commits. The old profile remains at the main path
## or in .bak throughout. An interrupted .tmp is never treated as a purchase.
func _replace(text: String) -> Error:
	var path := ProjectSettings.globalize_path(file_name)
	space_issue = ""
	var available := _available_for_save(path.get_base_dir())
	if available >= 0 and available < text.to_utf8_buffer().size():
		# Godot returns zero both on query failure and on a full volume.
		space_issue = "CHECK_SPACE" if available == 0 else "LOW_SPACE"
		return ERR_FILE_CANT_WRITE
	var stage := path+".tmp"
	var backup := path+".bak"
	var t := Time.get_ticks_usec()
	var file := FileAccess.open(stage,FileAccess.WRITE)
	if not file:
		return FileAccess.get_open_error()
	var written := file.store_string(text)
	file.close() # Closing flushes the file before verification and rotation.
	save_breakdown.write = Time.get_ticks_usec()-t
	t = Time.get_ticks_usec()
	if not written or FileAccess.get_file_as_string(stage)!=text:
		return ERR_FILE_CANT_WRITE
	save_breakdown.readback = Time.get_ticks_usec()-t
	t = Time.get_ticks_usec()
	var error := OK
	if FileAccess.file_exists(path):
		if _from_backup:
			# A damaged primary must never replace the last good backup.
			error = DirAccess.remove_absolute(path)
		else:
			if FileAccess.file_exists(backup):
				error = DirAccess.remove_absolute(backup)
			if error==OK:
				error = DirAccess.rename_absolute(path,backup)
		if error!=OK:
			return error
	error = DirAccess.rename_absolute(stage,path)
	save_breakdown.rename = Time.get_ticks_usec()-t
	if error==OK:
		_from_backup = false
	return error


## For isolated test profiles only. Never called during normal gameplay.
static func erase_profile(path: String) -> Error:
	var profile := ProjectSettings.globalize_path(path).simplify_path()
	if profile.nocasecmp_to(ProjectSettings.globalize_path("user://liman.cfg").simplify_path())==0:
		return ERR_INVALID_PARAMETER
	for suffix in ["",".tmp",".bak"]:
		if FileAccess.file_exists(profile+suffix):
			var error := DirAccess.remove_absolute(profile+suffix)
			if error!=OK:
				return error
	return OK
