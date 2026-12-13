extends SceneTree
## Run with --headless --path . --script res://tools/verify.gd [-- --replay=40]
## Writes a fresh JSON certificate derived from the data, never trusts it as input.

const Rules = preload("res://core/rules.gd")
const Solver = preload("res://core/solver.gd")
const Proof = preload("res://tools/decision_proof.gd")
const LEVELS := "res://levels/levels.json"
const QA_DIR := "res://build/qa/v0.6.0"
# Canonical JSON of the previous campaigns, including their solutions.
const PHASE1_SHA256 := "6297ee45899e1107f957c4c6e7c246573104c607d6781fdbc19bbfcadc242007"
const LEGACY_SHA256 := "30a2e5692a83126841b6298e5ce607dbacc722e9eb47140b8d154534c5e87f32"
const PHASE4_SHA256 := "e3a686e1fbfdc27f40cb1f6cd926fec97f80e03e66787a772279f9d95ff98c70"
const FAMILIES := ["space","park","rotate","route","orders","distance"]
const SLICE_US := 1250

var _failed := false
var _trace := -1
var _report := {
	"format":4, "engine":Engine.get_version_info().string, "levels":[], "decisions":[],
	"new_dead_ends":0, "new_detours":0, "new_order_caused":0, "legacy_decisions":0,
	"phase3_dead_ends":0, "phase3_detours":0, "phase3_order_caused":0,
	"phase1_decisions":0, "phase2_decisions":0, "legacy_order_caused":0,
	"new_order_levels":[], "new_families":{}, "same_geometry_and_occupancy":[],
	"same_geometry_and_queue_lengths":[], "solver_slice_target_us":SLICE_US,
	"state_format":"4*N N,E,S,W slots. For queued boards, one progress digit per goal follows.",
	"cost":"Transfers include the first action of each branch. Rotations cost zero.",
	"timing":"Headless local run, microseconds, one search per initial state. No rendering.",
	"errors":[]
}
var _topology := {}
var _placement := {}


func _initialize() -> void:
	var source := LEVELS
	var destination := QA_DIR+"/verification.json"
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--replay="):
			_trace = arg.trim_prefix("--replay=").to_int()
		if arg.begins_with("--partial="):
			var stem := arg.trim_prefix("--partial=").get_file().get_basename()
			source = QA_DIR+"/"+stem+".json"
			destination = QA_DIR+"/"+stem+"-check.json"
	_test_rules()
	var levels = JSON.parse_string(FileAccess.get_file_as_string(source))
	if not levels is Array:
		printerr("Bölüm verisi okunamadı.")
		quit(1)
		return
	_report.levels_sha256 = FileAccess.get_sha256(source)
	_report.count = levels.size()
	_report.source = source
	var seen := {}
	for i in levels.size():
		if not levels[i] is Dictionary:
			_check(false, "Geçersiz bölüm kaydı: %d" % (i+1))
			continue
		var id: int = i+1 if source==LEVELS else int(levels[i].id)
		_verify_level(id,levels[i],seen)
	for group in _topology.values():
		if group.size()>1:
			_report.same_geometry_and_queue_lengths.append(group)
	for group in _placement.values():
		if group.size()>1:
			_report.same_geometry_and_occupancy.append(group)
	if source==LEVELS:
		_report.phase1_sha256 = JSON.stringify(levels.slice(0,18)).sha256_text()
		_report.legacy_sha256 = JSON.stringify(levels.slice(0,54)).sha256_text()
		_report.phase4_sha256 = JSON.stringify(levels.slice(0,108)).sha256_text()
		_check(_report.phase4_sha256==PHASE4_SHA256, "İlk 108 bölüm veya çözümü değişmiş.")
		_check(_trace==-1 or (_trace>=1 and _trace<=levels.size()),"Tekrar numarası geçersiz.")
		_check(levels.size()==162 and _report.levels.size()==162,"162 oynatılmış çözüm gerekli.")
		_check(_report.phase1_sha256==PHASE1_SHA256, "İlk 18 bölümün verisi veya çözümü değişmiş.")
		_check(_report.legacy_sha256==LEGACY_SHA256, "İlk 54 bölümün verisi veya çözümü değişmiş.")
		_check(_report.phase1_decisions==10 and _report.phase2_decisions==28
			and _report.phase3_dead_ends==32 and _report.phase3_detours==19
			and _report.phase3_order_caused==15 and _report.legacy_order_caused==25, "Eski aktarım kararları doğrulanamadı.")
		for family in FAMILIES:
			_check(_report.new_families.has(family),"Eksik karar ailesi: "+family)
		_check(_report.new_dead_ends+_report.new_detours>=18, "En az 18 yeni aktarım kararı gerekli.")
		_check(_report.new_detours>=6, "En az 6 düzeltilebilir yeni karar gerekli.")
		_check(_report.new_order_caused>=6, "En az 6 yeni sıra bağlantılı karar gerekli.")
	_report.passed = not _failed
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(QA_DIR))
	var out := FileAccess.open(destination,FileAccess.WRITE)
	if _check(out!=null,"Doğrulama çıktısı açılamadı."):
		out.store_string(JSON.stringify(_report,"\t"))
		out.close()
	print("%s | %d bölüm, %d eski karar. Yeni: %d çıkmaz, %d ek aktarım, %d sıra etkisi." % [
		"HATA" if _failed else "TAMAM", levels.size(),_report.legacy_decisions,
		_report.new_dead_ends,_report.new_detours,_report.new_order_caused])
	quit(1 if _failed else 0)


func _check(ok: bool, label: String) -> bool:
	if not ok:
		_failed = true
		_report.errors.append(label)
		printerr("HATA | "+label)
	return ok


func _verify_level(id: int, data: Dictionary, seen: Dictionary) -> void:
	var label := "%02d %s" % [id,str(data.get("name",""))]
	var rules := Rules.new(data)
	if not _check(rules.validate().is_empty(),label+": "+", ".join(rules.validate())):
		return
	_check(data.get("id")==id and not str(data.get("name","")).strip_edges().is_empty()
		and not str(data.get("lesson","")).strip_edges().is_empty(),label+" | Kimlik/ad/ders")
	var queues := 0
	for order in rules.goals.values():
		queues += int(order.length()>1)
	if id>18:
		_check(queues>=1,label+" | Teslimat sırası eksik.")
	if (id>=37 and id<=48) or (id>=67 and id<=78) or (id>=121 and id<=132):
		_check(queues>=2,label+" | En az iki bağımsız sıra gerekli.")
	if id>54:
		_check(rules.platform_count<=6,label+" | Önceki tahta boyutu aşıldı.")
		for field in ["design","difference"]:
			_check(data.get(field) is String and not data[field].strip_edges().is_empty(),
				label+" | Bölüm açıklaması eksik: "+field)
		if _check(data.get("families") is Array and not data.families.is_empty(),
				label+" | Karar ailesi eksik."):
			for family in data.families:
				if not _check(family in FAMILIES,label+" | Tanımsız karar ailesi: "+str(family)):
					continue
				if id<=108:
					continue
				if not _report.new_families.has(family):
					_report.new_families[family] = []
				if _check(id not in _report.new_families[family],label+" | Yinelenen karar ailesi."):
					_report.new_families[family].append(id)
	var signature := _signature(data)
	_check(not seen.has(signature),"%s | %s ile eşdeğer." % [label,seen.get(signature,"")])
	seen[signature] = label
	var topology := _signature(data,true)
	if not _topology.has(topology):
		_topology[topology] = []
	_topology[topology].append(id)
	# Flag near matches for review even if every symbol and queue changed.
	var placement := _signature(data,true,true)
	if not _placement.has(placement):
		_placement[placement] = []
	_placement[placement].append(id)
	if not _check(data.get("solution") is Array,label+" | Çözüm dizisi eksik."):
		return
	if id>108:
		var route := Proof.trace(rules,rules.initial,data.solution)
		if not _check(not route.is_empty(),label+" | Rota geçersiz."):
			return
		var visited := {}
		for key in route.states:
			if not _check(not visited.has(key),label+" | Çözümde gereksiz döngü."):
				return
			visited[key] = true
	if not _replay(rules,rules.initial,data.solution,label,_trace==id):
		return
	var before := Time.get_ticks_usec()
	var solver := Solver.new(rules,rules.initial,12000)
	var init_us := Time.get_ticks_usec()-before
	var longest := 0
	var slices := 0
	while solver.status=="searching":
		var t := Time.get_ticks_usec()
		solver.step(SLICE_US)
		longest = maxi(longest,Time.get_ticks_usec()-t)
		slices += 1
	var total := Time.get_ticks_usec()-before
	if not _check(solver.status=="solved","%s | Arama: %s" % [label,solver.status]):
		return
	if not _replay(rules,rules.initial,solver.solution,label+" | Arama"):
		return
	_report.levels.append({"id":id,"name":data.name,"lesson":data.lesson,"ordered_ships":queues,
		"canonical_sha256":signature.sha256_text(),"layout_sha256":topology.sha256_text(),
		"authored":Proof.trace(rules,rules.initial,data.solution),"found":solver.solution,
		"explored":solver.explored,"solver_us":total,"init_us":init_us,"slices":slices,
		"longest_slice_us":longest})
	if id>54:
		for field in ["design","difference","families"]:
			_report.levels[-1][field] = data.get(field)
	print("%s | %d hamle, %d aktarım | arama: %d durum" % [
		label,data.solution.size(),Proof.transfers(data.solution),solver.explored])
	if data.has("decision"):
		var evidence := Proof.verify(data,rules)
		if not _check(not evidence.has("error"),label+" | "+str(evidence.get("error",""))):
			return
		# Store enough board data to reconstruct both cases from the certificate.
		for field in ["platforms","start","bridges"]:
			evidence[field] = data[field]
		if evidence.order_causal and not _check(_order_control(data,rules,evidence),
				label+" | Sıra dışındaki koşullar eşleşmiyor."):
			return
		_report.decisions.append(evidence)
		if id<=108:
			_report.legacy_decisions += 1
			_report.phase1_decisions += int(id<=18)
			_report.phase2_decisions += int(id>18 and id<=54)
			_report.phase3_dead_ends += int(id>54 and evidence.status=="impossible")
			_report.phase3_detours += int(id>54 and evidence.status=="solved")
			_report.phase3_order_caused += int(id>54 and evidence.order_causal)
			_report.legacy_order_caused += int(evidence.order_causal)
		else:
			if evidence.status=="impossible":
				_report.new_dead_ends += 1
			else:
				_report.new_detours += 1
			_report.new_order_caused += int(evidence.order_causal)
			if evidence.order_causal:
				_report.new_order_levels.append(id)
		var outcome := "çıkmaz" if evidence.status=="impossible" else "en az %d ek aktarım"%evidence.extra_at_least
		print("   %s | %s yerine %s → %s (%s)%s" % [
			evidence.state,data.decision.good,data.decision.bad,outcome,evidence.proof.method,
			" | yalnız sipariş sırası değişince çözüldü" if evidence.order_causal else ""])


## Rebuild the control from the original board, changing only the order at
## the same slots. Require the same transfer after the same played prefix.
func _order_control(data: Dictionary, rules: Rules, certificate: Dictionary) -> bool:
	var alt: Dictionary = certificate.counterfactual
	if alt.goals==data.goals or alt.goals.size()!=data.goals.size():
		return false
	for i in data.goals.size():
		var slot := int(data.goals[i][0])
		if slot!=alt.goals[i][0]:
			return false
		var original: String = data.goals[i][1]
		var changed: String = alt.goals[i][1]
		var consumed := rules.progress(certificate.state,slot)
		if original.left(consumed)!=changed.left(consumed):
			return false
		for symbol in Rules.SYMBOLS:
			if original.count(symbol)!=changed.count(symbol):
				return false
	var control := data.duplicate(true)
	control.goals = alt.goals
	var model := Rules.new(control)
	var route: Dictionary = alt.same_bad_transfer
	if not model.validate().is_empty() or certificate.prefix!=alt.prefix or not route.won:
		return false
	if route.actions[0]!=certificate.bad.actions[0] or route.states[1]!=certificate.bad.states[1]:
		return false
	if certificate.status=="solved" and route.transfers>certificate.good_upper:
		return false
	return _replay(model,model.initial,alt.prefix.actions+route.actions,"%d | Yalnız sıra"%data.id)


func _replay(rules: Rules, state: String, path: Array, label: String, trace := false) -> bool:
	if trace:
		print("Başlangıç  ",state)
	for i in path.size():
		var action = path[i]
		var where := "%s | %d. hamle" % [label,i+1]
		if not _check(action is String and not rules.won(state)
				and rules.actions(state).has(action),where+" geçersiz."):
			return false
		var move := rules.apply(state,action)
		if not _check(move.ok and rules.consistent(move.state),where+": tutarsız durum"):
			return false
		# An entrance cannot share a bridge. In a reachable state only a
		# rotation can bring a new cargo to a ship. Verify ALL progress digits.
		var delivered := ""
		for slot in rules.goals:
			var prev: int = (slot & ~3)+(slot+3)%4
			var expected := rules.current(state,slot)
			var accepted: bool = action=="R%d"%(slot>>2) and state[prev]==expected
			if not _check(move.deliveries.has(slot)==accepted and
					rules.progress(move.state,slot)==rules.progress(state,slot)+int(accepted),
					where+" | Sipariş sırası uyuşmuyor."):
				return false
			if accepted:
				if not _check(move.state[slot]=="-",where+" | Teslimat yuvası dolu."):
					return false
				delivered += expected
		for symbol in Rules.SYMBOLS:
			if not _check(state.count(symbol)==move.state.count(symbol)+delivered.count(symbol),
					where+" | Eksik/fazla yük."):
				return false
		state = move.state
		if trace:
			print("%02d   %-4s  %s  %s" % [
				i+1,action,state,"" if delivered.is_empty() else "Teslim: "+delivered])
	return _check(rules.won(state),label+" | Teslim edilmemiş yük kaldı.")


## Normalize translation, rotation, reflection, platform order and symbol names.
func _signature(data: Dictionary, geometry_only := false, occupancy := false) -> String:
	var forms: Array[String] = []
	for flip in [1, -1]:
		for turns in 4:
			var points: Array[Vector2i] = []
			for pair in data.platforms:
				var point := Vector2i(int(pair[0]) * flip, int(pair[1]))
				for t in turns:
					point = Vector2i(-point.y, point.x)
				points.append(point)
			var origin := points.min() as Vector2i
			var slots: Array[String] = []
			var entries: Array[String] = []
			for point in points:
				var key := str(point - origin)
				entries.append("p" + key)
				for direction in 4:
					slots.append(key + str(posmod(flip * direction + turns, 4)))
			for slot in data.start.length():
				if (not geometry_only or occupancy) and data.start[slot] != "-":
					entries.append("s" + slots[slot] + ("" if occupancy else data.start[slot]))
			for goal in data.goals:
				var queue: String = str(goal[1].length()) if geometry_only else goal[1]
				entries.append("g" + slots[int(goal[0])] + ("" if occupancy else queue))
			for edge in data.bridges:
				entries.append("b" + slots[int(edge[0])] + ">" + slots[int(edge[1])])
			entries.sort()
			var key := "|".join(entries)
			var normalized := ""
			for ch in key:
				if Rules.SYMBOLS.contains(ch) and not normalized.contains(ch):
					key = key.replace(ch, "#" + str(normalized.length()))
					normalized += ch
			forms.append(key)
	return forms.min()


func _test_rules() -> void:
	var simple := Rules.new({"platforms": [[0, 0], [1, 0]], "start": "A-------",
		"bridges": [[1, 7]], "goals": [[4, "A"]]})
	var state := simple.initial
	for turn in 4:
		state = simple.apply(state, "R0").state
	_check(state == simple.initial, "Dört dönüş")
	var invalid := {"T0": "no_bridge", "T1": "occupied", "T7": "wrong_way", "T2": "empty"}
	for action in invalid:
		var move := simple.apply("AA-----A", action)
		_check(not move.ok and move.state == "AA-----A" and move.reason == invalid[action]
			and move.deliveries.is_empty(), "Geçersiz aktarım: " + action)
	_check(Solver.new(simple, state, 0).step() == "unknown", "Arama bütçesi")
	_check(Proof.search(simple, state).status == "solved", "Dönüşle açılan aktarım")
	var dual := Rules.new({"platforms": [[0, 0]], "start": "--AB",
		"bridges": [], "goals": [[3, "A"], [0, "B"]]})
	var simultaneous := dual.apply(dual.initial, "R0")
	_check(simultaneous.state == "----" and simultaneous.deliveries == [3, 0], "İkili teslimat")
	# All ships are reachable in isolation, yet every receiving slot is full.
	var cycle := Rules.new({"platforms": [[0, 0], [1, 0], [1, 1], [0, 1]],
		"start": "AAAABBBBCCCCDDDD", "bridges": [[1, 7], [6, 8], [11, 13], [12, 2]],
		"goals": [[0, "DD"], [3, "DD"], [4, "AA"], [5, "AA"], [9, "BB"], [10, "BB"], [14, "CC"], [15, "CC"]]})
	var search := Proof.search(cycle, cycle.initial)
	_check(search.status == "impossible" and search.proof == "exhausted", "Durum uzayı tüketimi")
	var ordered := Rules.new({"platforms":[[0,0]],"start":"BA--","bridges":[],"goals":[[0,"AB"]]})
	_check(ordered.validate().is_empty() and ordered.current(ordered.initial,0)=="A"
		and ordered.remaining(ordered.initial,0)=="AB","Erken gelen simge")
	var next := ordered.apply(ordered.initial,"R0")
	_check(next.state=="-BA-0" and next.deliveries.is_empty(),"Erken yük kaybolmamalı.")
	_check(not ordered.apply(ordered.initial,"T4").ok,"Sayaç bir yuva olamaz.")
	_check(Proof.search(ordered,ordered.initial).status=="solved","Gelecekteki sipariş erişilebilir.")
	var pair := Rules.new({"platforms":[[0,0]],"start":"BADC","bridges":[],
		"goals":[[2,"AB"],[0,"CD"]]})
	var together := pair.apply(pair.initial,"R0")
	_check(pair.validate().is_empty() and together.state=="-B-D11" and together.deliveries.size()==2,
		"Bağımsız sıralar aynı hamlede ilerlemeli.")
	_check(Proof.search(pair,pair.initial).status=="solved",
		"Dolu platform, sıradaki yüklerle döndürülerek açılabilir.")
	_check(pair.won(pair.apply(together.state,"R0").state) and not pair.won("----11"),
		"Son sipariş olmadan bölüm kazanılamaz.")
	var split := Rules.new({"platforms":[[0,0],[1,0],[0,1]],"start":"AABC--------",
		"bridges":[[1,7],[2,8]],"goals":[[5,"AB"],[9,"AC"]]})
	var east := Proof.trace(split,split.initial,["T1","R1","R1"])
	var south := Proof.trace(split,split.initial,["R0","T2","R2","R0","R0","R0"])
	var a: String = east.states[-1]
	var b: String = south.states[-1]
	_check(a!=b and a.left(split.slot_count)==b.left(split.slot_count)
		and a.ends_with("10") and b.ends_with("01"),"Aynı yük düzeni, farklı sipariş durumu")
	var one := Proof.search(split,a)
	var two := Proof.search(split,b)
	_check(one.status=="solved" and two.status=="solved" and one.solution!=two.solution,
		"Çözücü kalan siparişlere göre ayrışmalı.")
	_check(Solver.new(split,a,0).step()=="unknown" and east.states[-1]==a,
		"Arama bütçesi durumu değiştiremez.")
