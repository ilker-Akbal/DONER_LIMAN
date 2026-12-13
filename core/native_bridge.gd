extends Node
## Android v2 singletons only. No mock objects, automatic ad requests or purchases.
## The debug AARs are pinned in android/liman.gradle. All fallbacks fail closed.
signal event(kind: String, data: Dictionary)

const DEMO_REWARD := "ca-app-pub-3940256099942544/5224354917"
const EMULATOR := "B3EEABB8EE11C2BE770B684D95219ECB"
const SUPPORTER := "liman_destekcisi"
const PACKAGE := "com.donerliman.oyun"
# A deployment needs a trusted purchase verification service and a Play test
# track with the matching product. This build does not initiate transactions.
const VERIFY_ENDPOINT := ""
const CHECKOUT_ENABLED := false
var _ump
var _mobile
var _reward
var _play
var _started := false
var _initialized := false
var _initializing := false
var _active_id := ""
var _privacy_id := ""
var _ad_uid := -1
var _stage := ""
var _requests := {}
var _ready_to_buy := false
var _play_initialized := false
var _store_mode := ""
var _store_serial := 0
var _pending_proofs := {}
var _granted := {}

func _post(kind: String, data: Dictionary = {}) -> void:
	# Never log store tokens, user identifiers or consent strings.
	if OS.is_debug_build() and OS.has_feature("android"):
		print("DL_NATIVE ",kind," ",data.get("reason","")," us=",Time.get_ticks_usec())
	event.emit(kind,data)

func _plugin(name: String):
	return Engine.get_singleton(name) if Engine.has_singleton(name) else null

func setup() -> void:
	if _started:
		return
	_started = true
	if OS.is_debug_build() and OS.has_feature("android"):
		_ump = _plugin("LimanPrivacy")
		_mobile = _plugin("PoingGodotAdMob")
		_reward = _plugin("PoingGodotAdMobRewardedAd")
		_play = _plugin("GodotGooglePlayBilling")
	var ads_ok := _ump!=null and _mobile!=null and _reward!=null
	if _ump!=null:
		_ump.connect("privacy_result",_consent,CONNECT_DEFERRED)
		# Consent update only, on the UI thread after the first frame. No ad
		# load or form is triggered here, and the game never waits for UMP.
		RenderingServer.frame_post_draw.connect(_refresh_privacy,CONNECT_ONE_SHOT)
	if ads_ok:
		_mobile.connect("on_initialization_complete",_initialized_ads,CONNECT_DEFERRED)
		_reward.connect("on_rewarded_ad_loaded",_loaded,CONNECT_DEFERRED)
		_reward.connect("on_rewarded_ad_failed_to_load",_load_failure,CONNECT_DEFERRED)
		_reward.connect("on_rewarded_ad_showed_full_screen_content",_shown,CONNECT_DEFERRED)
		_reward.connect("on_rewarded_ad_user_earned_reward",_earned,CONNECT_DEFERRED)
		_reward.connect("on_rewarded_ad_dismissed_full_screen_content",_closed,CONNECT_DEFERRED)
		_reward.connect("on_rewarded_ad_failed_to_show_full_screen_content",_show_failure,CONNECT_DEFERRED)
	if OS.has_feature("android"):
		print("DL_NATIVE ads=",ads_ok," ump=",_ump!=null," billing=",_play!=null," demo_only=true checkout=false")
	_post("capabilities",{"ads":ads_ok,"privacy":_ump!=null,"store":_play!=null})

func _refresh_privacy() -> void:
	if _active_id.is_empty() and _privacy_id.is_empty():
		_ump.refresh("launch","launch")

func privacy() -> void:
	if _ump==null or not _privacy_id.is_empty() or not _active_id.is_empty():
		_post("privacy_failed")
		return
	_privacy_id = "privacy-"+str(Time.get_ticks_usec())
	_ump.refresh(_privacy_id,"privacy")
	_expire(_privacy_id)

func watch(id: String) -> void:
	if id.is_empty() or _ump==null or _mobile==null or _reward==null:
		_post("ad_failed",{"id":id,"reason":"unavailable"})
		return
	if not _active_id.is_empty() or not _privacy_id.is_empty():
		if id!=_active_id:
			_post("ad_failed",{"id":id,"reason":"busy"})
		return
	_active_id = id
	_stage = "watch"
	_post("ad_loading",{"id":id})
	_ump.refresh(id,"watch")
	_expire(id)

func cancel_watch(id: String) -> bool:
	# Once show() was issued the SDK owns its fullscreen surface. Before
	# that point, discard the request even if consent or load finishes late.
	if id.is_empty() or id!=_active_id or _stage in ["showing","shown"]:
		return false
	_ump.cancelRequest(id)
	_reset_ad()
	print("DL_NATIVE ad_canceled before show")
	return true

func _expire(id: String) -> void:
	await get_tree().create_timer(65.0).timeout
	if _privacy_id==id:
		_ump.cancelRequest(id)
		_privacy_id = ""
		_post("privacy_failed")
	elif id==_active_id and _stage not in ["showing","shown"]:
		_ump.cancelRequest(id)
		_fail_ad("timeout")

func _consent(id: String, action: String, status: String) -> void:
	print("DL_NATIVE UMP ",action," ",status," us=",Time.get_ticks_usec())
	if action=="launch":
		return
	if action=="privacy":
		if id==_privacy_id:
			_privacy_id = ""
			_post("privacy_complete" if status in ["optional","updated"] else "privacy_failed",{"status":status})
		return
	if id!=_active_id or id.is_empty() or _stage!=action:
		return
	if status!="allowed":
		_fail_ad("privacy")
		return
	match action:
		"watch":
			if _initialized:
				_check_load()
			else:
				_stage = "initializing"
				if not _initializing:
					_initializing = true
					_mobile.set_request_configuration({"max_ad_content_rating":"G","tag_for_child_directed_treatment":-1,"tag_for_under_age_of_consent":-1},PackedStringArray([EMULATOR]))
					_mobile.initialize()
		"load":
			_stage = "loading"
			_ad_uid = _reward.create()
			_requests[_ad_uid] = {"id":id,"shown":false,"earned":false,"closed":false,"sent":false}
			print("DL_NATIVE request official demo rewarded")
			_reward.load(DEMO_REWARD,{"extras":{},"mediation_extras":{},"google_request_agent":"Godot-PoingStudios-5.1.0"},PackedStringArray(),_ad_uid)
		"show":
			_stage = "showing"
			_requests[_ad_uid].sent = true
			_reward.show(_ad_uid)

func _initialized_ads(_status: Dictionary) -> void:
	_initializing = false
	_initialized = true
	if _stage=="initializing":
		_check_load()

func _check_load() -> void:
	_stage = "load"
	_ump.checkGate(_active_id,"load")

func _loaded(uid: int) -> void:
	if uid==_ad_uid and _stage=="loading":
		_stage = "show"
		_ump.checkGate(_active_id,"show")
	elif uid!=_ad_uid:
		_reward.destroy(uid)

func _load_failure(uid: int, error: Dictionary) -> void:
	if uid==_ad_uid and _stage=="loading":
		print("DL_NATIVE demo load error ",error.get("code",-1))
		_fail_ad("load")

func _show_failure(uid: int, _error: Dictionary) -> void:
	if uid==_ad_uid and _stage=="showing":
		_fail_ad("show")

func _fail_ad(reason: String) -> void:
	var id := _active_id
	_reset_ad()
	_post("ad_failed",{"id":id,"reason":reason})

func _reset_ad() -> void:
	if _ad_uid>=0:
		_requests.erase(_ad_uid)
		_reward.destroy(_ad_uid)
	_active_id = ""
	_ad_uid = -1
	_stage = ""

func _shown(uid: int) -> void:
	if _requests.has(uid) and _requests[uid].sent and not _requests[uid].shown:
		_requests[uid].shown = true
		if uid==_ad_uid:
			_stage = "shown"
		_post("ad_shown",{"id":_requests[uid].id})

func _earned(uid: int, _item: Dictionary) -> void:
	if _requests.has(uid) and _requests[uid].sent and not _requests[uid].earned:
		_requests[uid].earned = true
		_post("ad_earned",{"id":_requests[uid].id})

func _closed(uid: int) -> void:
	if not _requests.has(uid) or not _requests[uid].sent or _requests[uid].closed:
		return
	_requests[uid].closed = true
	_reward.destroy(uid)
	if _ad_uid==uid:
		_stage = ""
		_active_id = ""
		_ad_uid = -1
	_post("ad_closed",{"id":_requests[uid].id})
	# Preserve the SDK ID binding for out-of-order callbacks without assigning
	# the previous impression's late reward to the next watch request.
	await get_tree().create_timer(120.0).timeout
	_requests.erase(uid)

func open_store() -> void:
	_start_store("details")

func restore() -> void:
	_start_store("restore")

func _checkout_configured() -> bool:
	return CHECKOUT_ENABLED and VERIFY_ENDPOINT.begins_with("https://")

func _start_store(mode: String) -> void:
	if _play==null:
		_post("store_unavailable")
		return
	if not _store_mode.is_empty():
		return
	_store_mode = mode
	_ready_to_buy = false
	_store_serial += 1
	_post("store_loading")
	if not _play_initialized:
		_play_initialized = true
		_play.connect("connected",_query_store,CONNECT_DEFERRED)
		_play.connect("disconnected",_play_disconnected,CONNECT_DEFERRED)
		_play.connect("connect_error",_play_error,CONNECT_DEFERRED)
		_play.connect("query_product_details_response",_details,CONNECT_DEFERRED)
		_play.connect("query_purchases_response",_restored,CONNECT_DEFERRED)
		_play.connect("on_purchase_updated",_updated,CONNECT_DEFERRED)
		_play.initPlugin()
	if _play.isReady():
		_query_store()
	else:
		_play.startConnection()
	_store_timeout(_store_serial)

func _store_timeout(serial: int) -> void:
	await get_tree().create_timer(35).timeout
	if serial==_store_serial and not _store_mode.is_empty():
		_store_mode = ""
		_post("store_unavailable",{"reason":"timeout"})

func _play_disconnected() -> void:
	_store_mode = ""
	_ready_to_buy = false
	_post("store_unavailable",{"reason":"disconnect"})

func _play_error(code: int, _message: String) -> void:
	_store_mode = ""
	_ready_to_buy = false
	_post("store_unavailable",{"reason":"Play "+str(code)})

func _query_store() -> void:
	print("DL_NATIVE Play connected ",_store_mode)
	if _store_mode=="details":
		_play.queryProductDetails(PackedStringArray([SUPPORTER]),"inapp")
	elif _store_mode=="restore":
		_play.queryPurchases("inapp",false)

func _details(result: Dictionary) -> void:
	if _store_mode!="details":
		return
	_store_mode = ""
	var code := int(result.get("response_code",-1))
	print("DL_NATIVE Play details response=",code)
	if code==0 and _checkout_configured():
		for item in result.get("product_details",[]):
			if item.get("product_id","")!=SUPPORTER or item.get("product_type","")!="inapp":
				continue
			var offers: Array = item.get("one_time_purchase_offer_details_list",[])
			if offers.size()!=1:
				continue
			var price := str(offers[0].get("formatted_price","")).strip_edges()
			if not price.is_empty() and not str(offers[0].get("price_currency_code","")).is_empty():
				_ready_to_buy = true
				_post("store_ready",{"price":price})
				return
	_post("store_unavailable",{"reason":"product or verifier unavailable"})

func buy() -> void:
	if not _ready_to_buy or not _checkout_configured() or _play==null or not _play.isReady():
		_post("store_unavailable")
		return
	_ready_to_buy = false
	var result: Dictionary = _play.purchase(SUPPORTER,"","",false)
	var code := int(result.get("response_code",-1))
	if code==7:
		restore()
	elif code!=0:
		_post("purchase_canceled" if code==1 else "purchase_error")

func _restored(result: Dictionary) -> void:
	if _store_mode!="restore":
		return
	_store_mode = ""
	print("DL_NATIVE Play restore response=",int(result.get("response_code",-1)))
	_purchases(result,true)

func _updated(result: Dictionary) -> void:
	_purchases(result,false)

func _purchases(result: Dictionary, restored: bool) -> void:
	var code := int(result.get("response_code",-1))
	if code!=0:
		_post("purchase_canceled" if code==1 else "purchase_error")
		return
	for item in result.get("purchases",[]):
		if item.get("package_name","")!=PACKAGE or not SUPPORTER in item.get("product_ids",[]):
			continue
		var status := int(item.get("purchase_state",0))
		if status==2:
			_post("purchase_pending")
			return
		var token := str(item.get("purchase_token",""))
		if status!=1 or token.is_empty() or not _checkout_configured():
			_post("purchase_error")
			return
		if _granted.has(token):
			if restored:
				_post("purchase_verified",{"token":token,"restored":true})
			return
		if not _pending_proofs.has(token):
			_verify(token,restored)
		return
	_post("not_owned" if restored else "purchase_error")

func _verify(token: String, restored: bool) -> void:
	# Verification and acknowledgment are one server operation. Never grant
	# on client JSON alone or call consumePurchase for this non-consumable.
	_pending_proofs[token] = true
	var http := HTTPRequest.new()
	http.timeout = 20
	http.max_redirects = 0
	http.body_size_limit = 16384
	add_child(http)
	var payload := JSON.stringify({"package":PACKAGE,"product":SUPPORTER,"purchase_token":token})
	var ok := false
	if http.request(VERIFY_ENDPOINT,["Content-Type: application/json"],HTTPClient.METHOD_POST,payload)==OK:
		var response: Array = await http.request_completed
		if response[0]==HTTPRequest.RESULT_SUCCESS and response[1]==200:
			var result = JSON.parse_string(response[3].get_string_from_utf8())
			ok = result is Dictionary and result.get("package")==PACKAGE and result.get("product")==SUPPORTER and result.get("purchase_token_sha256")==token.sha256_text() and result.get("state")=="PURCHASED" and result.get("verified")==true and result.get("acknowledged")==true
	http.queue_free()
	_pending_proofs.erase(token)
	if not ok:
		_post("purchase_error")
		return
	_granted[token] = true
	_post("purchase_verified",{"token":token,"restored":restored})

func _notification(what: int) -> void:
	if what==NOTIFICATION_APPLICATION_RESUMED and _checkout_configured() and _play_initialized and _store_mode.is_empty():
		restore()

func _exit_tree() -> void:
	if _play_initialized:
		_play.endConnection()
