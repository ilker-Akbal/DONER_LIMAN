extends Node
## The device bridge and game both run on the main thread. A single in-process
## message per direction, acknowledged by consuming the slot. No files, URLs,
## sockets, receipt bodies or credentials. StoreKit owns unfinished deliveries.
signal changed
signal rescued(context: String)
const E = preload("res://core/economy.gd")
const Progress = preload("res://core/progress.gd")
const OUT := "DL9_COMMAND"
const INBOX := "DL9_EVENT"
var profile: Progress
var prices := {}
var states := {}
var notice := ""
var active := ""
var buying := ""
var pending := {}
var entitled := false
var privacy := false
var online := false
var native_answered := false
var banner_ratio := 0.0
var native := false
var _queue := []
var _displays := {}
var _owed := {}
var _auto := false
var _banner := false
var _session := ""
var _since := 0.0
var _last_ad := 0
var _foreground := true


func setup(user: Progress) -> void:
	profile = user
	set_process(false)


func begin() -> void:
	if not OS.has_feature("ios") or native:
		return
	native = true
	_session = Crypto.new().generate_random_bytes(16).hex_encode()
	OS.unset_environment(INBOX)
	OS.unset_environment(OUT)
	_send("start",{"products":E.PACKS.keys(),"owned":profile.wallet.no_ads})
	set_process(true)


func _send(op: String, fields: Dictionary={}) -> void:
	if native:
		var row := fields.duplicate()
		row.op = op
		row.session = _session
		_queue.append(row)


func _process(delta: float) -> void:
	_since += delta
	if _since<0.05:
		return
	_since = 0
	if OS.has_environment(INBOX):
		var raw := OS.get_environment(INBOX)
		OS.unset_environment(INBOX)
		var message = JSON.parse_string(raw)
		if message is Dictionary and message.get("session","")==_session:
			receive(message)
	if not _queue.is_empty() and not OS.has_environment(OUT):
		OS.set_environment(OUT,JSON.stringify(_queue.pop_front()))


func _notification(what: int) -> void:
	if what in [NOTIFICATION_APPLICATION_PAUSED,NOTIFICATION_APPLICATION_FOCUS_OUT]:
		_foreground = false
	elif what in [NOTIFICATION_APPLICATION_RESUMED,NOTIFICATION_APPLICATION_FOCUS_IN]:
		var was_away := not _foreground
		_foreground = true
		if profile and not _owed.is_empty():
			retry.call_deferred()
		elif was_away and native:
			sync_rewards()
			changed.emit()


func sync_rewards() -> void:
	# Ask for the current state without restarting StoreKit, forcing a new
	# consent form, or skipping the native retry delay.
	if not native or not online or not _foreground or not active.is_empty():
		return
	for row in _queue:
		if row.op=="rewardSync":
			return
	_send("rewardSync")


func automatic() -> bool:
	return entitled and not profile.wallet.no_ads and not _blocks_ads()


func _blocks_ads() -> bool:
	for row in _owed.values():
		if row.get("sku","")=="removeads":
			return true
	return false


func _sync_ads() -> void:
	_auto = automatic()
	if not _auto:
		banner_ratio = 0
		_banner = false
		states.erase("transition")
	_send("auto",{"enabled":_auto})


func banner(show: bool) -> void:
	var enable := show and automatic() and banner_ratio>0 and online
	if enable!=_banner:
		_banner = enable
		_send("banner",{"enabled":enable})


func retry() -> void:
	for id in _owed.keys():
		receive(_owed[id])
	if _owed.is_empty():
		_send("refresh")


func options() -> void:
	if privacy and active.is_empty():
		_send("options")


func purchasable(sku: String) -> bool:
	return online and E.PACKS.has(sku) and not prices.get(sku,"").is_empty() and buying=="" and active=="" and not pending.has(sku) and _owed.is_empty() and not (sku=="removeads" and profile.wallet.no_ads)


func purchase(sku: String, quote: String) -> void:
	if purchasable(sku) and prices[sku]==quote:
		buying = sku
		notice = "WAIT_STORE"
		_send("buy",{"sku":sku,"quote":quote})
		changed.emit()


func restore() -> void:
	if online and buying=="" and active=="":
		buying = "restore"
		notice = "WAIT_STORE"
		_send("restore")
		changed.emit()


func _now() -> int:
	return int(Time.get_unix_time_from_system())


func ready_for(kind: String) -> bool:
	if not _foreground or not online or not active.is_empty() or not buying.is_empty() or states.get(kind,"")!="ready" or not _owed.is_empty():
		return false
	if kind=="transition":
		return automatic() and _now()-maxi(profile.wallet.last_ad,_last_ad)>=E.AD_GAP
	return (E.REWARDS.has(kind) or kind=="rescue") and profile.can_reward(_now())


func show_ad(kind: String, context:="") -> bool:
	if not ready_for(kind) or (kind=="rescue" and context==""):
		return false
	active = Crypto.new().generate_random_bytes(16).hex_encode()
	_displays[active] = {"kind":kind,"context":context,"paid":false,"closed":false}
	states[kind] = "showing"
	notice = "AD_PLAY"
	_send("show",{"id":active,"kind":kind})
	changed.emit()
	return true


func transition() -> bool:
	if profile.wallet.wins>0 and profile.wallet.wins%E.AD_EVERY==0:
		return show_ad("transition")
	return false


func receive(row: Dictionary) -> void:
	var id: String = row.get("id","")
	var kind: String = row.get("kind","")
	var sku: String = row.get("sku","")
	match row.event:
		"online":
			native_answered = true
			online = row.value
			if not online:
				_banner = false
				prices.clear()
				banner_ratio = 0
				states.clear()
				notice = "NO_NET"
			elif notice=="NO_NET":
				notice = ""
		"prices":
			prices.clear()
			for key in row.prices:
				if E.PACKS.has(key) and row.prices[key] is String and not row.prices[key].strip_edges().is_empty():
					prices[key] = row.prices[key]
		"entitlements":
			entitled = row.complete
			_sync_ads()
		"privacy":
			privacy = row.required
		"banner":
			banner_ratio = clampf(row.ratio,0,.3) if automatic() else 0.0
		"state":
			var placements: Array = row.get("placements",[kind])
			for item in placements:
				if item==kind or E.REWARDS.has(item) or item=="rescue":
					states[item] = row.value
		"purchase":
			if buying==sku:
				buying = ""
			if row.value=="ASK_PENDING":
				pending[sku] = true
			notice = row.value
		"verified":
			if not E.PACKS.has(sku):
				return
			if buying==sku:
				buying = ""
			pending.erase(sku)
			var fresh: bool = not profile.wallet.transactions.has(id)
			if not profile.deliver(id,sku,row.get("revoked",false)):
				_owed[id] = row
				if sku=="removeads":
					_sync_ads()
				notice = "SAVE_FAILED"
			else:
				_owed.erase(id)
				if sku=="removeads":
					_sync_ads()
				if fresh or notice=="SAVE_FAILED":
					notice = "ENTITLEMENT_END" if row.get("revoked",false) else "DELIVERED"
				_send("finish",{"id":id,"sku":sku})
		"shown","earned","closed","failed":
			if not _displays.has(id) or _displays[id].kind!=kind:
				return
			var ad: Dictionary = _displays[id]
			if row.event=="shown":
				_last_ad = _now()
				profile.mark_ad(_last_ad)
			elif row.event=="earned":
				if ad.paid or kind=="transition":
					return
				if kind=="rescue":
					ad.paid = true
					rescued.emit(ad.context)
				elif profile.earn(kind,id,_now()):
					ad.paid = true
					_owed.erase(id)
					notice = "EARNED"
				else:
					_owed[id] = row
					notice = "SAVE_FAILED"
			else:
				if ad.closed:
					return
				ad.closed = true
				if active==id:
					active = ""
					states[kind] = "loading"
					if not ad.paid and not _owed.has(id):
						notice = "AD_MISS" if row.event=="failed" else "AD_CLOSED"
				if row.event=="failed" or kind=="transition":
					_displays.erase(id)
			if ad.paid and ad.closed:
				_displays.erase(id)
			if _displays.size()>48:
				for token in _displays.keys():
					if _displays[token].closed and not _owed.has(token):
						_displays.erase(token)
						break
		_:
			return
	changed.emit()
