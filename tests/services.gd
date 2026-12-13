extends SceneTree
## Simulation of the GDScript provider *boundary*, excluded from exports.
## No network, SDK objects, payment requests, test accounts or player files.
const Services = preload("res://core/services.gd")
const Progress = preload("res://core/progress.gd")
const Port = preload("res://ui/port.gd")
const Harbor = preload("res://ui/harbor.gd")
const OUT := "res://build/qa/v0.6.0"
var errors := []
var checks := []
var ad_path := ""
var restore_path := ""
var locked_path := ""

# The production setup API never accepts an injected provider. This subclass
# exists exclusively in tests and is only given a disposable Progress file.
class TestServices extends Services:
	var fixture: Node

	func _create_provider() -> Node:
		return fixture


class Simulated extends Node:
	signal event(kind: String, data: Dictionary)
	var granted := false
	var display := ""
	var requested := 0
	var orders := 0
	var restores := 0
	var metadata := 0
	var show_started := false

	func setup() -> void:
		event.emit("capabilities",{"store":true,"ads":true,"privacy":true})

	func privacy() -> void:
		event.emit("privacy_complete",{})

	func watch(id: String) -> void:
		display = id
		if not granted:
			event.emit("ad_failed",{"id":id,"reason":"privacy"})
			return
		requested += 1
		event.emit("ad_loading",{"id":id})

	func cancel_watch(id: String) -> bool:
		return display==id and not show_started

	func open_store() -> void:
		metadata += 1
		event.emit("store_loading",{})

	func buy() -> void:
		orders += 1

	func restore() -> void:
		restores += 1
		event.emit("store_loading",{})

	func send(kind: String,id: String="") -> void:
		event.emit(kind,{"id":display if id=="" else id})


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, description: String) -> void:
	checks.append(description)
	if not ok:
		printerr("FAIL ",description)
		errors.append(description)


func _start(progress: Progress, bridge: Node=null) -> Services:
	var services: Services
	if bridge==null:
		services = Services.new()
	else:
		var isolated := TestServices.new()
		isolated.fixture = bridge
		services = isolated
	root.add_child(services)
	services.setup(progress)
	return services


func _ads(progress: Progress, api: Services, sim: Simulated) -> void:
	_check(sim.requested==0 and sim.metadata==0,"No background loads on startup")
	api.watch()
	_check(sim.requested==0 and api.ad_state=="AD_PRIVACY","Denied consent blocks load")
	api.privacy()
	_check(api.privacy_state=="PRIVACY_READY","Privacy options callback reaches service")
	sim.granted = true
	api.watch()
	api.watch()
	_check(not api.can_privacy and sim.requested==1,"One in-flight load on repeated tap")
	sim.send("ad_failed")
	sim.send("ad_earned")
	sim.send("ad_shown")
	_check(progress.compasses()==3 and api.can_watch,"Load error rejects stale callbacks")
	api.watch()
	_check(api.cancel_watch() and api.ad_state=="AD_READY" and api.can_watch,"Leaving hints cancels in-flight load")
	sim.send("ad_shown")
	sim.send("ad_earned")
	sim.send("ad_closed")
	_check(progress.compasses()==3 and api.ad_state=="AD_READY","Canceled display cannot grant on late callbacks")
	api.watch()
	sim.send("ad_shown")
	sim.send("ad_failed")
	sim.send("ad_earned")
	_check(progress.compasses()==3 and api.ad_state=="AD_ERROR","Display failure grants nothing")
	api.watch()
	sim.show_started = true
	_check(not api.cancel_watch() and not api.can_watch,"Preserve native show even before display callback")
	sim.send("ad_shown")
	_check(not api.cancel_watch(),"Do not cancel an already shown ad")
	sim.send("ad_closed")
	sim.show_started = false
	_check(api.ad_state=="AD_CLOSED" and progress.compasses()==3,"Close alone grants nothing")
	var late := sim.display
	api.watch()
	sim.send("ad_earned","unknown")
	_check(progress.compasses()==3,"No reward for unknown display")
	sim.send("ad_earned",late)
	sim.send("ad_earned",late)
	sim.send("ad_closed",late)
	_check(progress.compasses()==4 and api.ad_state=="AD_LOADING" and not api.can_watch,"Late reward credited only to its own display")
	sim.send("ad_shown")
	sim.send("ad_earned")
	sim.send("ad_earned")
	sim.send("ad_closed")
	sim.send("ad_closed")
	sim.send("ad_earned")
	_check(progress.compasses()==5 and api.can_watch and api.ad_state=="AD_EARNED","Duplicate reward and close events are idempotent")
	api.watch()
	sim.send("ad_earned")
	_check(progress.compasses()==5,"Out-of-order reward awaits display confirmation")
	sim.send("ad_shown")
	sim.send("ad_closed")
	_check(progress.compasses()==6 and progress.ad_rewards.size()==3,"Each genuine display credited once")
	var reloaded := Progress.new(ad_path)
	_check(not reloaded.reward_ad(("admob:"+sim.display).sha256_text()) and reloaded.compasses()==6,"Persisted display IDs survive reopening")


func _store(progress: Progress, api: Services, sim: Simulated) -> void:
	api.open_store()
	api.buy()
	_check(not api.can_buy and sim.orders==0 and not api.owned(),"No checkout without localized product metadata")
	sim.event.emit("store_ready",{"price":"<formatted-price-from-provider>"})
	_check(api.price=="<formatted-price-from-provider>" and api.can_buy,"Price passed through verbatim")
	api.buy()
	api.buy()
	_check(api.store_state=="STORE_PURCHASING" and sim.orders==1 and not api.owned(),"Repeated checkout suppressed")
	sim.event.emit("purchase_canceled",{})
	_check(api.store_state=="STORE_CANCELED" and not api.owned() and not api.can_buy,"Canceled checkout does not grant or reuse offer")
	api.open_store()
	sim.event.emit("store_ready",{"price":"<refreshed-product>"})
	api.buy()
	sim.event.emit("purchase_error",{})
	_check(api.store_state=="STORE_ERROR" and not api.owned(),"Store error does not grant")
	api.open_store()
	sim.event.emit("store_ready",{"price":"<refreshed-product>"})
	api.buy()
	sim.event.emit("purchase_pending",{})
	api.buy()
	sim.event.emit("purchase_verified",{"token":""})
	sim.event.emit("purchase_completed",{"token":"unverified"})
	_check(not api.owned() and api.store_state=="STORE_PENDING" and sim.orders==3,"Pending and unverified are not entitlements")
	api.restore()
	sim.event.emit("not_owned",{})
	_check(not api.owned() and api.store_state=="STORE_NOT_OWNED","Empty restore keeps preview only")
	api.open_store()
	sim.event.emit("store_ready",{"price":"<refreshed-product>"})
	api.buy()
	const RECEIPT = "local-simulation-fake-verification-result"
	sim.event.emit("purchase_verified",{"token":RECEIPT,"restored":false})
	var saved := FileAccess.get_file_as_string(ad_path)
	sim.event.emit("purchase_verified",{"token":RECEIPT,"restored":false})
	sim.event.emit("purchase_pending",{})
	_check(api.owned() and not api.can_buy and api.store_state=="STORE_OWNED","Verified grant once despite duplicate or late status")
	_check(not saved.contains(RECEIPT) and progress.supporter_receipt==("google_play:"+RECEIPT).sha256_text(),"No raw purchase token in player file")
	_check(progress.compasses()==6 and progress.balance()==0 and progress.bought()==0 and progress.cards.is_empty(),"Entitlement grants no currency, hints or repairs")
	var port := Port.new()
	var water := Harbor.new()
	port.evening = true
	for stage in range(13):
		port.stage = stage
		water.evening = not water.evening
		port.evening = water.evening
		_check(port.stage==stage and progress.bought()==0,"Cosmetic leaves stage %d intact"%stage)
	port.free()
	water.free()
	progress.evening = true
	_check(progress.save(),"Persist cosmetic preference")
	api.restore()
	sim.event.emit("store_unavailable",{})
	_check(api.owned() and progress.evening,"Store outage retains earlier grant")
	var reload := Progress.new(ad_path)
	var offline := _start(reload)
	_check(offline.owned() and reload.evening and not offline.can_buy and reload.compasses()==6,"Offline relaunch preserves ownership, preference and rewards")
	offline.free()
	var clean := Progress.new(restore_path)
	var second := Simulated.new()
	var fresh := _start(clean,second)
	_check(not fresh.owned(),"Clean profile does not inherit a local grant")
	fresh.restore()
	second.event.emit("purchase_verified",{"token":RECEIPT,"restored":true})
	_check(fresh.owned() and fresh.store_state=="STORE_RESTORED" and second.restores==1,"Restore with verified receipt")
	_check(Progress.new(restore_path).supporter_receipt==reload.supporter_receipt and clean.compasses()==3,"Restore persists without granting currency")
	fresh.free()


func _failed_write() -> void:
	var file := FileAccess.open(locked_path,FileAccess.WRITE)
	file.store_string("invalid save fixture")
	file.close()
	var profile := Progress.new(locked_path)
	var sim := Simulated.new()
	var api := _start(profile,sim)
	sim.granted = true
	api.watch()
	sim.send("ad_shown")
	sim.send("ad_closed")
	sim.send("ad_earned")
	_check(api.ad_state=="SAVE_FAILED" and profile.ad_rewards.is_empty() and profile.compasses()==3,"Failed credit rolls back")
	api.restore()
	sim.event.emit("purchase_verified",{"token":"locked","restored":true})
	_check(api.store_state=="SAVE_FAILED" and not api.owned(),"Failed receipt write does not unlock content")
	api.free()


func _run() -> void:
	if OS.has_feature("android"):
		quit(2)
		return
	var base := "user://services-%d-%d-"%[OS.get_process_id(),Time.get_ticks_usec()]
	ad_path = base+"one.cfg"
	restore_path = base+"two.cfg"
	locked_path = base+"locked.cfg"
	var p := Progress.new(ad_path)
	var fallback := _start(p)
	_check(not ResourceLoader.has_cached("res://core/native_bridge.gd") and fallback.get_child_count()==0,
		"Platform startup does not load or instantiate the Android bridge")
	fallback._on_event("capabilities",{"ads":true,"store":true,"privacy":true})
	fallback._on_event("purchase_verified",{"token":"no-provider"})
	fallback.watch()
	fallback.privacy()
	fallback.open_store()
	fallback.restore()
	fallback.buy()
	_check(not fallback.can_watch and not fallback.can_buy and not fallback.can_restore and not fallback.can_privacy and not fallback.owned() and p.compasses()==3,"Desktop with no SDK and no profile")
	fallback.free()
	var absent := _start(p,load("res://core/native_bridge.gd").new())
	_check(not absent.can_watch and not absent.can_restore and not absent.can_privacy and not absent.can_buy,
		"Native bridge capability check without Android singletons")
	absent.free()
	var sim := Simulated.new()
	var services := _start(p,sim)
	_ads(p,services,sim)
	_store(p,services,sim)
	services.free()
	_failed_write()
	for path in [ad_path,restore_path,locked_path]:
		_check(Progress.erase_profile(path)==OK,"Delete isolated profile")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	var file := FileAccess.open(OUT+"/services.json",FileAccess.WRITE)
	file.store_string(JSON.stringify({"passed":errors.is_empty(),"checks":checks,"errors":errors,
		"method":"Local simulated callbacks and actual Progress file I/O only. No native SDK or network.",
		"engine":Engine.get_version_info().string,"provider_boundary_sha256":FileAccess.get_sha256("res://core/services.gd")}, "  "))
	file.close()
	print("Local services simulation ",checks.size()," checks, ",errors.size()," errors")
	quit(0 if errors.is_empty() else 1)
