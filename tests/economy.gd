extends SceneTree
## Run with --headless --script res://tests/economy.gd. The game profile
## is never opened. Failure tests operate on a disposable private directory.
const Progress = preload("res://core/progress.gd")
const Hints = preload("res://core/hints.gd")
const Rules = preload("res://core/rules.gd")
const QA := "res://build/qa/v0.6.0"
const V4_PATH := QA+"/android/migration-040.cfg"
# Exact schema-3 profile from the 0.3.0 Android campaign test (UTF-8 and LF).
const V3_PROFILE := ";Döner Liman SHA256 e7eecc9255fecd5cbceaccd1be76dc4fc4433413ae06f38036ac9dc8de44549e\n" + \
	"[save]\n\nschema=3\n\n[preferences]\n\nsound=false\nfast=true\n\n" + \
	"[completed]\n\n1=1\n19=4\n2=2\n3=2\n\n[repairs]\n\n1=3\n"
const BASE_COSTS := [3,6,9,12,12,15,15,18,18]
const COSTS := [3,6,9,12,12,15,15,18,18,18,18,18]
var folder: String
var failures := []
var checks := []
var purchases := []
var failure_modes := {}


func _initialize() -> void:
	folder = "user://economy-%s-%s/" % [OS.get_process_id(),Time.get_ticks_usec()]
	if DirAccess.make_dir_absolute(ProjectSettings.globalize_path(folder))!=OK:
		quit(2)
		return
	_migrations()
	_preferences()
	_complete_v4()
	_economy()
	_interruptions()
	_card_recovery()
	_async_preferences()
	_check(DirAccess.remove_absolute(ProjectSettings.globalize_path(folder))==OK,"Test files removed")
	var result := {"engine":Engine.get_version_info().string,"os":OS.get_name(),
		"schema":Progress.SCHEMA,"catalog_sha256":FileAccess.get_sha256(Progress.CATALOG),
		"source_sha256":FileAccess.get_sha256("res://core/progress.gd"),"purchases":purchases,
		"v040_fixture_sha256":FileAccess.get_sha256(V4_PATH),
		"simulated_file_conditions":failure_modes,"checks":checks,"failures":failures,
		"passed":failures.is_empty()}
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(QA))
	var output := FileAccess.open(QA+"/economy.json",FileAccess.WRITE)
	if not output:
		quit(2)
		return
	output.store_string(JSON.stringify(result,"  "))
	output.close()
	print("Economy: ",checks.size()," checks, ",failures.size()," failures. ",QA,"/economy.json")
	quit(0 if failures.is_empty() else 1)


func _check(ok: bool, label: String) -> void:
	if ok:
		checks.append(label)
	else:
		failures.append(label)
		printerr("FAIL ",label)


func _old_profile(path: String, scores: Dictionary) -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("preferences","sound",false)
	cfg.set_value("preferences","fast",true)
	for id in scores:
		cfg.set_value("completed",id,scores[id])
	_check(cfg.save(path)==OK,"Wrote old profile %s"%path.get_file())


func _migrations() -> void:
	var path := folder+"old.cfg"
	for n in [0,18,54]:
		var scores := {}
		for i in range(1,n+1):
			scores[str(i)] = 3+i
		_old_profile(path,scores)
		var old := FileAccess.get_sha256(path)
		var p := Progress.new(path)
		_check(p.balance()==n and p.completed==scores and p.bought()==0,"Legacy score set %d"%n)
		_check(not p.sound and p.fast,"Legacy preferences %d"%n)
		_check(FileAccess.get_sha256(path+".bak")==old,"Original backed up %d"%n)
		var cfg := ConfigFile.new()
		_check(cfg.load(path)==OK and cfg.get_value("save","schema")==Progress.SCHEMA,"Schema persisted %d"%n)
		_check(p.compasses()==3+floori(n/3.0),"Legacy entitlement from unique IDs %d"%n)
		var after := FileAccess.get_sha256(path)
		p = Progress.new(path)
		_check(p.balance()==n and p.completed==scores and after==FileAccess.get_sha256(path),
			"Reopening makes no new migration or reward %d"%n)
		if n==54:
			_check(p.buy(1) and p.buy(2) and p.buy(3) and p.buy(4) and p.buy(5),
				"54 old receipts fund the first five repairs")
			p = Progress.new(path)
			_check(p.bought()==5 and p.balance()==12 and not p.buy(6),
				"Five repairs cost 42 and leave a deficit of 3")
		Progress.erase_profile(path)
	_old_profile(path,{"1":1,"19":4})
	var sparse := Progress.new(path)
	_check(sparse.balance()==2 and sparse.completed=={"1":1,"19":4},"Only 1 and 19 means two parts")
	_check(sparse.finish(55,18) and sparse.buy(1) and sparse.balance()==0,"Old and new receipts together")
	sparse = Progress.new(path)
	_check(sparse.completed=={"1":1,"19":4,"55":18} and sparse.bought()==1 and sparse.balance()==0,
		"Purchase and sparse receipts survive repeated migration")
	Progress.erase_profile(path)
	_old_profile(path,{"1":4,"01":1,"19":4,"bad":1,"0":1,"-5":1,"55":5,"108":10,"11":0,
		"22":false,"12":-1,"7":"30","8":2.5,"111111111111111111":3})
	var dirty := Progress.new(path)
	_check(dirty.completed=={"1":1,"19":4} and dirty.balance()==2 and dirty.compasses()==3,
		"Unique canonical IDs only, keep best valid legacy score and reject impossible old IDs")
	Progress.erase_profile(path)


func _preferences() -> void:
	var path := folder+"from-v3.cfg"
	_write(path,V3_PROFILE)
	var before := FileAccess.get_sha256(path)
	var p := Progress.new(path)
	var scores := {"1":1,"19":4,"2":2,"3":2}
	_check(p.completed==scores and p.bought()==1 and p.balance()==1,
		"Actual 0.3.0 scores, cost receipt and unspent part")
	_check(not p.sound and p.fast and p.volume==75 and not p.vibration and not p.large and
		not p.contrast and not p.reduced and p.language.is_empty(),"No forced language, audio or motion migration")
	_check(before==FileAccess.get_sha256(path+".bak") and p.compasses()==4,"0.3.0 backed up with four distinct first clears")
	var migrated := FileAccess.get_sha256(path)
	p.volume = 37
	p.large = true
	p.vibration = true
	p.reduced = true
	p.contrast = true
	p.language = "en"
	_check(p.save() and FileAccess.get_sha256(path+".bak")==migrated,"Settings backup contains migrated save")
	p = Progress.new(path)
	_check(p.volume==37 and p.large and p.vibration and p.reduced and p.contrast and p.language=="en"
		and not p.sound and p.fast and p.balance()==1 and p.completed==scores and p.bought()==1,
		"All settings survive with old scores and repair")
	var stage := ProjectSettings.globalize_path(path+".tmp")
	_check(DirAccess.make_dir_absolute(stage)==OK,"Block new settings write")
	p.volume = 100
	p.sound = true
	p.fast = false
	p.language = "tr"
	p.vibration = false
	p.large = false
	p.contrast = false
	p.reduced = false
	_check(not p.save() and p.volume==37 and p.large and p.vibration and p.reduced and p.contrast
		and p.language=="en" and not p.sound and p.fast,"Rollback all settings on disk failure")
	_check(DirAccess.remove_absolute(stage)==OK,"Unblock settings write")
	p.language = "tr"
	p.volume = 0
	p.sound = true
	_check(p.finish(108,39),"New completion after settings change")
	p = Progress.new(path)
	_check(p.language=="tr" and p.volume==0 and p.sound and p.balance()==2 and p.bought()==1 and
		p.completed["108"]==39,"Saving new score preserves settings and existing purchases")
	p.language = "invalid"
	p.volume = 101
	_check(p.language=="" and p.volume==100,"Guard locale and volume bounds")
	Progress.erase_profile(path)


func _complete_v4() -> void:
	# Read the signed profile produced by the 0.4.0 PCK, migrate only a copy.
	var cfg := ConfigFile.new()
	if cfg.load(V4_PATH)!=OK:
		_check(false,"Missing 0.4.0 migration fixture")
		return
	var path := folder+"from-v4.cfg"
	_write(path,FileAccess.get_file_as_string(V4_PATH))
	var before := FileAccess.get_sha256(path)
	var p := Progress.new(path)
	_check(cfg.get_value("save","schema")==3 and cfg.get_section_keys("completed").size()==108,
		"0.4.0 fixture is a full schema-3 profile")
	var retained := p.completed.size()==108 and p.bought()==9 and p.balance()==0
	for i in range(1,109):
		retained = retained and cfg.get_value("completed",str(i))==p.completed.get(str(i))
	for key in cfg.get_section_keys("preferences"):
		retained = retained and cfg.get_value("preferences",key)==p.get(key)
	var snapshot := ConfigFile.new()
	_check(snapshot.load(path)==OK and snapshot.get_value("save","schema")==Progress.SCHEMA,"Signed 0.4.0 migrated to current schema")
	for i in range(1,10):
		retained = retained and cfg.get_value("repairs",str(i))==snapshot.get_value("repairs",str(i))
	_check(retained and FileAccess.get_sha256(path+".bak")==before,"Every earlier score, preference and paid price retained")
	_check(p.compasses()==39 and p.cards.is_empty() and p.ad_rewards.is_empty() and p.supporter_receipt.is_empty(),
		"108 unique legacy victories yield exactly 39 compasses")
	var migrated := FileAccess.get_sha256(path)
	p = Progress.new(path)
	_check(p.compasses()==39 and migrated==FileAccess.get_sha256(path),"No second ledger grant or rewrite after migration")
	_check(not p.finish(108,1) and p.compasses()==39 and p.balance()==0,"Improving an old best earns nothing")
	_check(p.finish(109,20) and p.finish(110,21) and p.compasses()==39 and p.finish(111,22) and p.compasses()==40,
		"Third unique post-migration clear earns the next compass")
	_check(p.bought()==9 and not p.buy(10) and p.balance()==3,"Old harbor remains complete while saving for extension")
	Progress.erase_profile(path)


func _economy() -> void:
	var path := folder+"all.cfg"
	var p := Progress.new(path)
	var prices := []
	var total := 0
	var ids := []
	for item in p.repairs:
		prices.append(item.cost)
		ids.append(item.id)
		total += item.cost
	_check(prices.slice(0,9)==BASE_COSTS and BASE_COSTS.reduce(func(a,b): return a+b,0)==108,"First nine prices total 108")
	_check(prices==COSTS and total==162 and ids==range(1,13),"12 ordered repairs costing 162")
	_check(p.compasses()==3 and p.ad_rewards.is_empty() and p.cards.is_empty(),"Three starter compasses before any win")
	_check(not p.buy(0) and not p.buy(1) and not p.buy(10) and not FileAccess.file_exists(path),
		"Empty profile cannot buy or create a save")
	_check(not p.finish(0,8) and not p.finish(163,1) and not p.finish(1,0) and p.balance()==0,
		"Invalid completions do not count")
	_check(p.finish(1,8) and p.balance()==1,"First win equals one part")
	var before := FileAccess.get_sha256(path)
	_check(not p.finish(1,8) and not p.finish(1,9) and p.balance()==1 and
		p.wallet.wins==3 and p.wallet.gold==120 and Progress.new(path).wallet.wins==3,"Replays count towards cadence but never duplicate rewards")
	_check(not p.finish(1,1) and p.last_error==OK and p.balance()==1 and p.completed["1"]==1,
		"Best score improved without paying a second reward")
	p = Progress.new(path)
	_check(p.balance()==1 and p.completed["1"]==1 and not p.finish(1,1),
		"Repeated completion after restart is not another win")
	before = FileAccess.get_sha256(path)
	_check(not p.buy(1) and p.bought()==0 and p.balance()==1 and FileAccess.get_sha256(path)==before,
		"Insufficient funds do not mutate disk or memory")
	var unique := true
	for level in range(2,163):
		if not p.finish(level,level+4) or p.balance()!=level or p.compasses()!=3+floori(level/3.0):
			unique = false
		if level==108:
			_check(p.balance()==108 and p.compasses()==39,"108 first wins without a compulsory repair")
	_check(unique and p.balance()==162 and p.compasses()==57,"162 first wins, one part per unique level and one compass per three")
	p = Progress.new(path)
	_check(p.completed.size()==162 and p.balance()==162 and p.bought()==0 and p.compasses()==57,"All first wins retained on load")
	var expected := 162
	for i in COSTS.size():
		var id := i+1
		before = FileAccess.get_sha256(path)
		_check(not p.buy(id+1) and FileAccess.get_sha256(path)==before,"Cannot skip repair %d"%id)
		expected -= COSTS[i]
		_check(p.buy(id) and p.bought()==id and p.balance()==expected,"Bought repair %d"%id)
		before = FileAccess.get_sha256(path)
		_check(not p.buy(id) and p.balance()==expected and FileAccess.get_sha256(path)==before,
			"Duplicate purchase of %d has no effect"%id)
		p = Progress.new(path)
		_check(p.balance()==expected and p.bought()==id and p.completed.size()==162 and p.compasses()==57,
			"Repair and balance committed together %d"%id)
		if id==9:
			_check(p.balance()==54,"Main harbor complete with exactly three optional upgrades left")
		purchases.append({"id":id,"cost":COSTS[i],"balance_after_reopen":p.balance(),"bought":p.bought()})
	_check(p.balance()==0 and p.bought()==12 and not p.buy(13) and not p.finish(108,4) and
		p.completed["108"]==4 and p.balance()==0 and p.compasses()==57,"Restored harbor remains complete after faster replay")
	Progress.erase_profile(path)


func _interruptions() -> void:
	var path := folder+"fault.cfg"
	var stage := ProjectSettings.globalize_path(path+".tmp")
	var backup := ProjectSettings.globalize_path(path+".bak")
	var p := Progress.new(path)
	_check(p.finish(1,8) and p.finish(2,8) and p.finish(3,8),"Prepared funded test profile")
	var before := FileAccess.get_sha256(path)
	# Blocking the exact path gives a real filesystem failure even as administrator.
	_check(DirAccess.make_dir_absolute(stage)==OK,"Blocked temporary file creation with directory")
	_check(not p.finish(4,8) and p.last_error!=OK and not p.completed.has("4") and p.balance()==3,
		"Failed completion awards nothing")
	failure_modes["stage_open"] = error_string(p.last_error)
	p.sound = false
	p.fast = true
	_check(not p.save() and p.last_error!=OK and p.sound and not p.fast,
		"Failed preferences save rolled back")
	_check(not p.finish(1,1) and p.last_error!=OK and p.completed["1"]==8,"Failed best-score write rolled back")
	_check(not p.buy(1) and p.last_error!=OK and p.bought()==0 and p.balance()==3,
		"Failed purchase spends nothing")
	_check(FileAccess.get_sha256(path)==before,"Primary unchanged after write failures")
	_check(DirAccess.remove_absolute(stage)==OK,"Unblocked staging file")
	p = Progress.new(path)
	_check(p.balance()==3 and p.bought()==0 and p.completed["1"]==8,"Original state recovered on reopen")
	_check(DirAccess.remove_absolute(backup)==OK and DirAccess.make_dir_absolute(backup)==OK,
		"Blocked primary-to-backup rename")
	_check(not p.buy(1) and p.last_error!=OK and FileAccess.get_sha256(path)==before and
		p.balance()==3 and p.bought()==0,"Backup failure aborts purchase")
	failure_modes["backup_rename"] = error_string(p.last_error)
	_check(DirAccess.remove_absolute(backup)==OK,"Unblocked backup file")
	p = Progress.new(path)
	_check(p.balance()==3 and p.bought()==0,"Old primary beats complete but uncommitted staging file")
	# Reconstruct the disk state between the two renames. The valid candidate is
	# already at .tmp but cannot be treated as a committed purchase.
	_check(FileAccess.file_exists(stage) and DirAccess.rename_absolute(ProjectSettings.globalize_path(path),backup)==OK,
		"Simulated interruption following backup rename")
	p = Progress.new(path)
	_check(p.balance()==3 and p.bought()==0 and p.last_error==OK and FileAccess.file_exists(path),
		"Backup restored when no primary exists")
	failure_modes["between_renames"] = {"balance":p.balance(),"bought":p.bought()}
	_check(p.buy(1) and p.balance()==0 and p.bought()==1,"Can retry failed purchase once")
	before = FileAccess.get_sha256(path)
	_write(stage,";partial")
	p = Progress.new(path)
	_check(p.balance()==0 and p.bought()==1 and FileAccess.get_sha256(path)==before,
		"Truncated staging file ignored after a committed repair")
	_check(p.finish(4,8) and p.balance()==1,"New win following purchase")
	var text := FileAccess.get_file_as_string(path)
	_write(path,text.left(text.length()-9))
	p = Progress.new(path)
	_check(p.bought()==1 and p.balance()==0 and p.completed.size()==3 and p.last_error==OK,
		"Truncated primary falls back to previous committed state")
	failure_modes["truncated_primary"] = {"balance":p.balance(),"bought":p.bought(),"scores":p.completed.size()}
	_check(FileAccess.get_sha256(backup)==before and FileAccess.get_sha256(path)==before,
		"Recovery did not rotate damaged data over good backup")
	_write(path,";broken")
	_write(backup,";broken")
	before = FileAccess.get_sha256(path)
	p = Progress.new(path)
	_check(p.last_error!=OK and not p.finish(1,1) and not p.save() and FileAccess.get_sha256(path)==before,
		"Two unusable snapshots are never silently overwritten")
	Progress.erase_profile(path)


func _write(path: String, text: String) -> void:
	var f := FileAccess.open(path,FileAccess.WRITE)
	f.store_string(text)
	f.close()


func _card_recovery() -> void:
	# The progress layer stores opaque card IDs. Verify the debit and the
	# corresponding route at the same rename boundaries as normal purchases.
	var path := folder+"card.cfg"
	var stage := ProjectSettings.globalize_path(path+".tmp")
	var backup := ProjectSettings.globalize_path(path+".bak")
	var first: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://levels/levels.json"))[0]
	var rules := Rules.new(first)
	var key := Hints.key(1,rules.initial)
	var steps := Hints.verified_group(rules,rules.initial,first.solution)
	var p := Progress.new(path)
	_check(p.finish(1,1) and p.reward_ad("simulated-display".sha256_text()),"Set up separate ledgers")
	_check(DirAccess.make_dir_absolute(stage)==OK,"Block card staging")
	_check(not p.store_card(key,steps) and p.compasses()==4 and p.cards.is_empty(),"No card or debit on failed write")
	_check(DirAccess.remove_absolute(stage)==OK,"Unblock card staging")
	_check(DirAccess.remove_absolute(backup)==OK and DirAccess.make_dir_absolute(backup)==OK,"Block card commit")
	_check(not p.store_card(key,steps) and p.cards.is_empty() and p.compasses()==4,"Uncommitted card leaves balance intact")
	_check(DirAccess.remove_absolute(backup)==OK and FileAccess.file_exists(stage) and
		DirAccess.rename_absolute(ProjectSettings.globalize_path(path),backup)==OK,"Interrupt card write between renames")
	p = Progress.new(path)
	_check(p.cards.is_empty() and p.compasses()==4 and p.balance()==1 and p.ad_rewards.size()==1,
		"Recover previous completed transaction before card debit")
	_check(p.store_card(key,steps) and p.compasses()==3 and p.balance()==1 and p.save(),"Retry card once without spending a part")
	_write(path,";damaged")
	p = Progress.new(path)
	_check(Hints.unlocked(p,1,rules,rules.initial)==steps and p.compasses()==3 and p.ad_rewards.size()==1 and not p.store_card(key,steps),
		"Committed card and charge survive primary corruption and repeated request")
	_check(not p.reward_ad("simulated-display".sha256_text()) and p.compasses()==3,"Duplicate video reward remains blocked after recovery")
	Progress.erase_profile(path)


func _async_preferences() -> void:
	# Android uses this same writer for noncritical preference changes.
	# A real score, card, purchase or callback must wait for the prior snapshot.
	var path := folder+"preferences.cfg"
	var stage := ProjectSettings.globalize_path(path+".tmp")
	var p := Progress.new(path)
	p.volume = 45
	p.language = "tr"
	_check(p.save_preferences_async(),"Start first preference save")
	p.language = "en"
	p.reduced = true
	_check(p.save_preferences_async() and p.finish(1,1),"Score can follow two back-to-back preference snapshots")
	p = Progress.new(path)
	_check(p.language=="en" and p.reduced and p.volume==45 and p.balance()==1,"Newest preferences never overwrite a later score")
	p.fast = true
	_check(p.save_preferences_async() and p.reward_ad("late-reward".sha256_text()),"Reward can arrive after asynchronous settings change")
	p = Progress.new(path)
	_check(p.fast and p.compasses()==4 and p.ad_rewards.size()==1,"Reward and settings durable after joining the writer")
	p.large = true
	_check(p.save_preferences_async() and p.store_card(Hints.key(1,"A---"),["R0"]),"Card debit joins previous writer")
	p = Progress.new(path)
	_check(p.large and p.cards.size()==1 and p.compasses()==3,"No preference snapshot rolls back a paid card")
	_check(p.finish(2,2) and p.finish(3,2),"Third clear with paid hint and recorded ad")
	p.contrast = true
	_check(p.save_preferences_async() and p.buy(1),"Repair joins preceding preference write")
	p = Progress.new(path)
	_check(p.contrast and p.balance()==0 and p.bought()==1 and p.compasses()==4,"All receipts durable after repair")
	p.volume = 15
	_check(p.save_preferences_async() and p.finish_write(),"Wait for a preference write on application pause")
	var before := FileAccess.get_sha256(path)
	_check(DirAccess.make_dir_absolute(stage)==OK,"Block asynchronous preference file")
	p.volume = 99
	p.language = "tr"
	var started := p.save_preferences_async()
	_check(started and not p.finish_write() and p.volume==15 and p.language=="en" and not p.writing(),
		"Failed preference worker restores last committed settings")
	_check(DirAccess.remove_absolute(stage)==OK and FileAccess.get_sha256(path)==before,"Older committed snapshot unaffected")
	Progress.erase_profile(path)
