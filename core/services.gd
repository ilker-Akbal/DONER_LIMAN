extends Node
## Optional storefront and rewarded video. No SDK work is awaited by gameplay.
## Each callback is associated with its original display, regardless of order.
## Only the native provider verifies Play purchases and acknowledges the product.
signal changed

const MAX_DISPLAYS := 32

var ad_state := "AD_UNAVAILABLE"
var store_state := "STORE_UNAVAILABLE"
var privacy_state := "PRIVACY_UNAVAILABLE"
var price := ""
var offers_ads: bool:
	get: return _ads
var can_watch: bool:
	get: return _ads and _active.is_empty() and privacy_state!="PRIVACY_LOADING"
var can_privacy: bool:
	get: return _privacy and _active.is_empty() and privacy_state!="PRIVACY_LOADING"
var can_buy: bool:
	get: return can_restore and not owned() and not price.is_empty() and store_state!="STORE_PENDING"
var can_restore: bool:
	get: return _store and store_state not in ["STORE_LOADING","STORE_PURCHASING"]

var _progress: RefCounted
var _provider: Node
var _ads := false
var _privacy := false
var _store := false
var _displays := {}
var _active := ""
var _recent := ""


func _create_provider() -> Node:
	# Keep platform SDKs out of the desktop and iOS resource dependency tree.
	# Only the Android demo APK includes the test ad and billing plugins.
	if OS.get_name()!="Android" or not OS.has_feature("android") or not OS.is_debug_build():
		return null
	var bridge := load("res://core/native_bridge.gd") as Script
	if bridge==null or not bridge.can_instantiate():
		return null
	return bridge.new()


func setup(progress: RefCounted) -> void:
	if _progress!=null:
		return
	_progress = progress
	if owned():
		store_state = "STORE_OWNED"
	var provider := _create_provider()
	if provider==null or not provider.has_signal("event"):
		return
	_provider = provider
	add_child(_provider)
	_provider.connect("event",_on_event)
	# Only a local capability check on the critical path. The bridge may
	# refresh UMP after the first draw. Loading a video or product is opt-in.
	_provider.setup()


func owned() -> bool:
	return _progress!=null and not _progress.supporter_receipt.is_empty()


func watch() -> void:
	if not can_watch:
		return
	# IDs are independent of time, the app version and the player's identity.
	_active = Crypto.new().generate_random_bytes(16).hex_encode()
	if _active.length()!=32:
		_active = ""
		ad_state = "AD_ERROR"
		changed.emit()
		return
	while _displays.size()>=MAX_DISPLAYS:
		_displays.erase(_displays.keys().front())
	_recent = _active
	_displays[_active] = {"shown":false,"earned":false,"closed":false,"saved":false}
	ad_state = "AD_LOADING"
	changed.emit()
	_provider.watch(_active)


func cancel_watch() -> bool:
	# Leaving the hint page cancels a load. Once native show() has been
	# called, its real SDK reward/close events must still be accepted.
	var id := _active
	if id.is_empty() or _displays[id].shown:
		return false
	if _provider.has_method("cancel_watch") and not _provider.cancel_watch(id):
		return false
	_displays.erase(id)
	_active = ""
	_recent = ""
	ad_state = "AD_READY"
	call_deferred("emit_signal","changed")
	return true


func privacy() -> void:
	if not can_privacy:
		return
	privacy_state = "PRIVACY_LOADING"
	changed.emit()
	_provider.privacy()


func open_store() -> void:
	if not can_restore or store_state=="STORE_PENDING":
		return
	store_state = "STORE_LOADING"
	price = ""
	changed.emit()
	_provider.open_store()


func buy() -> void:
	if not can_buy:
		return
	# A Play offer can expire. Use each metadata response only once.
	price = ""
	store_state = "STORE_PURCHASING"
	changed.emit()
	_provider.buy()


func restore() -> void:
	if not can_restore:
		return
	price = ""
	store_state = "STORE_LOADING"
	changed.emit()
	_provider.restore()


func _on_event(kind: String, data: Dictionary={}) -> void:
	if _provider==null:
		return
	match kind:
		"capabilities":
			_ads = data.get("ads",false)==true
			_privacy = data.get("privacy",false)==true
			_store = data.get("store",false)==true
			if _ads:
				ad_state = "AD_READY"
			if _privacy:
				privacy_state = "PRIVACY_READY"
		"privacy_complete","privacy_failed":
			if not _privacy:
				return
			privacy_state = "PRIVACY_READY" if kind=="privacy_complete" else "PRIVACY_ERROR"
			if _ads and ad_state=="AD_PRIVACY" and kind=="privacy_complete":
				ad_state = "AD_READY"
		"ad_loading","ad_shown","ad_earned","ad_closed","ad_failed":
			if not _ads or not _ad_event(kind,data):
				return
		_:
			if not _store or not _store_event(kind,data):
				return
	changed.emit()


func _ad_event(kind: String, data: Dictionary) -> bool:
	var id: String = data.get("id","")
	if not _displays.has(id):
		return false
	var display: Dictionary = _displays[id]
	var current := id==_recent
	match kind:
		"ad_failed":
			# Never accept a late 'earned' callback from a failed request.
			_displays.erase(id)
			if id==_active:
				_active = ""
			if current and not display.saved:
				ad_state = "AD_PRIVACY" if data.get("reason","")=="privacy" else "AD_ERROR"
			return current
		"ad_closed":
			display.closed = true
			if id==_active:
				_active = ""
			if current and not display.saved:
				ad_state = "AD_CLOSED"
		"ad_shown":
			display.shown = true
			if current and not display.saved and not display.closed:
				ad_state = "AD_SHOWING"
		"ad_earned":
			display.earned = true
		_:
			return false
	if display.shown and display.earned and not display.saved:
		var hash_id := ("admob:"+id).sha256_text()
		if _progress.reward_ad(hash_id) or _progress.ad_rewards.has(hash_id):
			display.saved = true
			if current:
				ad_state = "AD_EARNED"
		elif current:
			ad_state = "SAVE_FAILED"
		# A closed ad may earn late. Refresh the balance without displacing
		# the status of a different video the player has since selected.
		return true
	return current


func _store_event(kind: String, data: Dictionary) -> bool:
	match kind:
		"purchase_verified":
			var token: String = data.get("token","")
			if token.strip_edges().is_empty():
				return false
			# Raw purchase tokens are neither persisted nor printed.
			var receipt := ("google_play:"+token).sha256_text()
			if _progress.supporter_receipt!=receipt and not _progress.grant_supporter(receipt):
				store_state = "SAVE_FAILED"
			else:
				store_state = "STORE_RESTORED" if data.get("restored",false)==true else "STORE_OWNED"
		"store_loading":
			store_state = "STORE_LOADING"
		"store_ready":
			if store_state not in ["STORE_LOADING","STORE_UNAVAILABLE","STORE_READY"]:
				return false
			var formatted = data.get("price","")
			price = formatted.strip_edges() if formatted is String else ""
			if owned():
				store_state = "STORE_OWNED"
			else:
				store_state = "STORE_READY" if not price.is_empty() else "STORE_UNAVAILABLE"
		"store_unavailable":
			price = ""
			store_state = "STORE_OWNED" if owned() else "STORE_UNAVAILABLE"
		"purchase_pending","purchase_canceled","purchase_error","not_owned":
			if owned():
				# A transient store outage or a duplicate status never replaces
				# proof of purchase. Restore can still refresh the receipt.
				if store_state=="STORE_LOADING":
					store_state = "STORE_OWNED"
				return true
			match kind:
				"purchase_pending": store_state = "STORE_PENDING"
				"purchase_canceled": store_state = "STORE_CANCELED"
				"purchase_error": store_state = "STORE_ERROR"
				"not_owned": store_state = "STORE_NOT_OWNED"
		_:
			return false
	return true
