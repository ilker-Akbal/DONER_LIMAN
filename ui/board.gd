extends Control
## The board only interpolates a committed move. It never computes deliveries.
const Art = preload("res://ui/art.gd")
const SHEET = preload("res://assets/board.png")
const Rules = preload("res://core/rules.gd")
const Manifest = preload("res://ui/manifest.gd")
const Locale = preload("res://core/locale.gd")
var reduced := false
var strong := false
const DIR: Array[Vector2] = [Vector2.UP,Vector2.RIGHT,Vector2.DOWN,Vector2.LEFT]
const ORBIT := .291
const TURN_SECONDS := .22
const TRANSFER_SECONDS := .205
var _pulse := 0.0
var _preview_origin := -1
var _preview_point := Vector2.ZERO
var _return_slot := -1
var _return_from := Vector2.ZERO
var _return_age := 0.0
var guidance := "":
	set(value):
		guidance = value
		_pulse = 0
		if value!="" and not reduced:
			set_process(true)
		queue_redraw()
signal requested(action: String)
signal settled
signal feedback(message: String)
var rules: Rules
var ordered := false
var level: Dictionary
var unit := 1.0
var display_state := ""
var _origin := Vector2.ZERO
var _positions: Array[Vector2] = []
var _legal: Array[String] = []
var _motion := ""
var _next := ""
var _delivered: Array[int] = []
var _time := 0.0
var _move_duration := .0
var _delivery_duration := .0
var _note := ""
var _note_slot := 0
var _note_life := 0.0
var _down := -1


func setup(data: Dictionary, model: Rules, initial: String) -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	level = data
	rules = model
	ordered = Manifest.has_orders(model)
	for xy in level.platforms:
		_positions.append(Vector2(xy[0],xy[1]))
	resized.connect(_fit)
	_fit()
	snap(initial)


func _fit() -> void:
	var bounds := Rect2(_positions[0],Vector2.ZERO)
	for p in _positions:
		bounds = bounds.expand(p)
	bounds = bounds.grow(.445)
	for i in rules.goals:
		var point: Vector2 = _positions[i>>2]+DIR[i%4]*.56
		var span := Vector2(.194,.194) - DIR[i%4].abs()*.062
		bounds = bounds.expand(point-span).expand(point+span)
		if ordered:
			var stern := point + (Vector2.DOWN if i%2 else Vector2.LEFT)*.151
			bounds = bounds.expand(stern-Vector2.ONE*.075).expand(stern+Vector2.ONE*.075)
	unit = maxf(1.0,minf(356.0,minf(size.x/bounds.size.x,size.y/bounds.size.y)))
	_origin = size*.5 - bounds.get_center()*unit
	queue_redraw()


func center(platform_id: int) -> Vector2:
	return _origin + _positions[platform_id]*unit


func slot(i: int) -> Vector2:
	return center(i>>2) + DIR[i%4]*unit*ORBIT


func ship(i: int) -> Vector2:
	return center(i>>2) + DIR[i%4]*unit*.56


func ship_number(i: int) -> Vector2:
	return ship(i)+(Vector2.DOWN if i%2 else Vector2.LEFT)*unit*.151


func number_radius() -> float:
	return clampf(unit*.065,10.5,14.0)


func hit_radius() -> float:
	# Neighboring discs are strictly disjoint, with a small neutral gap.
	return minf(maxf(26.0,.138*unit),unit*ORBIT*.486)


func hit_at(pos: Vector2) -> String:
	var radius := hit_radius()
	var limit := radius*radius
	var key := ""
	for i in _positions.size():
		var d := pos.distance_squared_to(center(i))
		if d <= limit:
			limit = d
			key = "R%d" % i
		for k in range(4*i,4*i+4):
			d = pos.distance_squared_to(slot(k))
			if d < limit:
				limit = d
				key = "T%d" % k
	return key


func cancel_touch() -> void:
	_down = -1
	preview_undo(-1,-1,false)


func _gui_input(event: InputEvent) -> void:
	if _motion!="" and event.is_pressed():
		accept_event()
		return
	var p: Vector2
	if event is InputEventScreenTouch:
		if not event.pressed:
			if event.index == _down:
				_down = -1
			return
		if _down >= 0:
			return
		_down = event.index
		p = event.position
	elif event is InputEventMouseButton:
		# Android also emits a synthetic mouse press. Only count the real touch.
		if event.device == InputEvent.DEVICE_ID_EMULATION or not event.pressed or event.button_index != MOUSE_BUTTON_LEFT:
			return
		p = event.position
	else:
		return
	accept_event()
	var key := hit_at(p)
	if key != "":
		requested.emit(key)


func preview_undo(origin: int, current: int, docked: bool) -> void:
	_preview_origin = origin
	if origin>=0:
		_preview_point = ship(current) if docked else slot(current)
	queue_redraw()


func returning() -> bool:
	return _return_slot>=0


func return_cargo(origin: int, destination: int, docked: bool) -> void:
	_return_slot = origin
	_return_from = ship(destination) if docked else slot(destination)
	_return_age = 0.0
	set_process(true)
	queue_redraw()


func snap(state: String) -> void:
	_return_slot = -1
	guidance = ""
	_motion = ""
	_note = ""
	_note_life = 0
	display_state = state
	_legal = rules.actions(state)
	_delivered.clear()
	set_process(false)
	queue_redraw()


func confirm(message: String) -> void:
	feedback.emit(message)
	_note_life = .8
	set_process(true)


func warn(i: int, reason: String) -> void:
	_note_slot = rules.bridge_target(i) if reason == "occupied" else i
	_note = Locale.text({"empty":"ERR_EMPTY","occupied":"ERR_FULL","wrong_way":"ERR_WAY","no_bridge":"ERR_BRIDGE"}.get(reason,"ERR_INVALID"))
	if rules.goals.has(i) and display_state[i] != "-":
		_note = Manifest.message(rules,display_state,i)
		if rules.current(display_state,i)=="":
			_note = Locale.text("SHIP_DONE")
		elif ordered:
			_note = Locale.text("NEED_"+rules.current(display_state,i),{"reason":_note})
	feedback.emit(_note)
	_note_life = 1.25
	set_process(true)
	queue_redraw()


func animate(action: String, change: Dictionary, fast: bool) -> void:
	guidance = ""
	_preview_origin = -1
	_return_slot = -1
	_motion = action
	_note = ""
	_note_life = 0
	_next = change.state
	_delivered.assign(change.deliveries)
	_move_duration = .09 if reduced else (.14 if fast else (TURN_SECONDS if action[0]=="R" else TRANSFER_SECONDS))
	# Docking happens during the last third of the motion. No separate lock.
	_delivery_duration = 0.0
	_time = 0.0
	set_process(true)
	queue_redraw()


func _process(delta: float) -> void:
	if _return_slot>=0:
		_return_age += delta
		if _return_age>=.44:
			_return_slot = -1
	if guidance!="" and not reduced:
		_pulse = fmod(_pulse+delta*1.25,1.0)
	if _motion=="" and _note_life<=0 and _return_slot<0 and (guidance=="" or reduced):
		set_process(false)
		queue_redraw()
		return
	if _note_life > 0:
		_note_life -= delta
		if _note_life <= 0:
			_note = ""
			feedback.emit("")
		queue_redraw()
		return
	if _motion != "":
		_time += delta
		if _time >= _move_duration + _delivery_duration:
			snap(_next)
			settled.emit()
	queue_redraw()


func _bridge(i: int, j: int) -> void:
	var a := slot(i)
	var b := slot(j)
	var d := a.direction_to(b)
	var m := a.lerp(b,.5)
	var u := unit
	var live := _motion=="" and _legal.has("T%d"%i)
	var t := d.orthogonal()
	draw_line(a+Vector2.DOWN*.022*u,b+Vector2.DOWN*.022*u,Color(0,.2,.3,.28),u*.193,true)
	draw_line(a,b,Art.INK,u*.182,true)
	draw_line(a,b,Color("#c37b44"),u*.158,true)
	for k in range(-3,4):
		var p := m+d*u*.049*k
		draw_line(p-t*u*.069,p+t*u*.069,Color("#ffdc94"),u*.043,true)
	var arrow := [-.071,-.021,-.009,-.021,-.009,-.056,.072,0,-.009,.056,-.009,.021,-.071,.021]
	Art.shape(self,m,unit*1.28,arrow,Color("#89ffd9") if live else Art.WHITE,d.angle())
	Art.shape(self,m,unit,arrow,Art.INK,d.angle())


## Reuse the vector drawings baked by tools/bake.gd. Only the moving sockets
## and cargo change position, so the deck and hub never jump at frame end.
func _sprite(p: Vector2, side: float, region: Rect2) -> void:
	var extent := Vector2.ONE*side
	draw_texture_rect_region(SHEET,Rect2(p-extent*.5,extent),region)


func _draw() -> void:
	if display_state == "":
		return
	var idx := int(_motion.substr(1)) if _motion else -1
	var turning := _motion.begins_with("R")
	var progress := clampf(_time/maxf(.001,_move_duration),0,1)
	var q := smoothstep(0.0,.95 if _delivered.is_empty() else .70,progress)
	if reduced:
		q = 0.0 if progress<.36 else 1.0
	var drop := clampf((progress-.68)/.32,0,1) if not _delivered.is_empty() else 0.0
	if reduced and drop>0:
		drop = 0.0 if drop<.6 else 1.0
	var angle := q*PI*.5
	var active_targets := []
	for edge in level.bridges:
		var src := int(edge[0])
		var dst := int(edge[1])
		_bridge(src,dst)
		if _motion=="" and _legal.has("T%d"%src):
			active_targets.append(dst)
	var ship_index := 0
	for k in rules.goals:
		ship_index += 1
		var code := rules.current(display_state,k)
		var complete := code.is_empty()
		if complete:
			code = rules.goals[k].right(1)
		var d: Vector2 = DIR[k%4]
		for offset in [-1,1]:
			var shift: Vector2 = d.orthogonal()*offset*.039*unit
			draw_line(slot(k)+shift,ship(k)+shift,Art.INK,.022*unit,true)
			draw_line(slot(k)+shift,ship(k)+shift,Art.WHITE,.01*unit,true)
		var done: bool = complete or (_delivered.has(k) and drop>.72 and rules.current(_next,k).is_empty())
		var column := (1 if d.y!=0 else 0)+(2 if done else 0)
		_sprite(ship(k),unit*.47,Rect2(898+192*column,2+192*Rules.SYMBOLS.find(code),188,188))
		if strong and not done:
			Art.disc(self,ship(k),unit*.075,Art.WHITE)
			Art.icon(self,code,ship(k),unit*.059,Art.INK)
		if ordered:
			Manifest.badge(self,ship_number(k),ship_index,number_radius())
	for i in _positions.size():
		var spin := angle if turning and i==idx else 0.0
		_sprite(center(i),unit*.896,Rect2(0,0,896,896))
		for k in range(i*4,i*4+4):
			var p := center(i)+DIR[k%4].rotated(spin)*unit*ORBIT
			_sprite(p,unit*256/930,Rect2(1152 if active_targets.has(k) else 896,768,256,256))
	# Colored docking marks are fixed in space as the platform turns.
	for k in rules.goals:
		var code := rules.current(display_state,k)
		if not code.is_empty():
			Art.ring(self,slot(k),unit*.105,Art.WHITE,.031*unit)
			Art.ring(self,slot(k),unit*.105,Art.PALETTE[code],.019*unit)
			if display_state[k]=="-" and _motion=="":
				Art.disc(self,slot(k),unit*.086,Color("#fff4d4"))
				Art.icon(self,code,slot(k),unit*.06,Art.INK if strong else Art.PALETTE[code])
	if _note!="":
		var origin := slot(_note_slot)
		Art.ring(self,origin,unit*.141,Art.INK,5)
		Art.ring(self,origin,unit*.141,Color("#ff7d42"),3)
	for k in rules.slot_count:
		var code := display_state[k]
		if code=="-":
			continue
		var dest := k
		var p := slot(k)
		if k==_return_slot:
			var travel := clampf((_return_age-.095)/.32,0,1)
			if not reduced:
				p = _return_from.lerp(p,smoothstep(0.0,1.0,travel))-Vector2.DOWN*sin(PI*travel)*unit*.16
				draw_dashed_line(_return_from,slot(k),Art.GOLD,4,6,true)
			Art.ring(self,slot(k),unit*.137,Art.GOLD,5)
		var scale_factor := 1.0
		if turning and (k>>2)==idx:
			dest = idx*4+(k+1)%4
			p = center(idx)+DIR[k%4].rotated(angle)*unit*ORBIT
		elif not turning and k==idx:
			dest = rules.bridge_target(k)
			p = p.lerp(slot(dest),q)
			if not reduced:
				scale_factor += sin(q*PI)*.105
		if _motion=="" and _legal.has("T%d"%k):
			Art.box(self,Rect2(p-Vector2.ONE*.131*unit,Vector2.ONE*.262*unit),Color("#7affc5"),.073*unit,Art.INK if strong else Art.WHITE,2)
			var dir := DIR[k%4]
			var tip := p+dir*unit*.13
			var arm := dir.orthogonal()*unit*.043
			Art.stroke(self,[tip+arm,tip+dir*unit*.043,tip-arm],Art.INK,3.4 if strong else 2.6)
		if not reduced and _motion!="" and dest!=k and progress>.72:
			scale_factor -= sin(PI*(progress-.72)/.28)*.095
		if drop>0 and _delivered.has(dest):
			p = p.lerp(ship(dest),smoothstep(0.0,.8,drop))
			scale_factor *= 1.0-smoothstep(.32,.85,drop)
			if drop>.48 and not reduced:
				var wave := (drop-.48)/.52
				for i in 7:
					var spark := ship(dest)+Vector2.RIGHT.rotated(i*TAU/7)*unit*(.07+wave*.103)
					Art.gleam(self,spark,.036*unit*sin(wave*PI),Art.WHITE if i%2 else Art.GOLD)
		if scale_factor>.07:
			_sprite(p,unit*.202*scale_factor*192/152,Rect2(1664,192*Rules.SYMBOLS.find(code),192,192))
		if strong and scale_factor>.07:
			Art.disc(self,p,unit*.086*scale_factor,Art.WHITE)
			Art.icon(self,code,p,unit*.068*scale_factor,Color("#051e35"))
		if _motion=="" and rules.bridge_source(k)>=0 and display_state[rules.bridge_source(k)]!="-":
			var lock := p+DIR[k%4]*unit*.096+DIR[(k+1)%4]*unit*.086
			Art.disc(self,lock,clampf(unit*.054,8,13),Art.INK)
			Art.icon(self,"lock",lock,clampf(unit*.044,6,11),Art.WHITE)
		if ordered and _motion=="" and rules.goals.has(k):
			var note := Manifest.message(rules,display_state,k)
			if note!="":
				var corner := p + (DIR[k%4]+DIR[(k+1)%4])*.086*unit
				Manifest.mark(self,corner,note==Locale.text("SHIP_WAIT"),clampf(.059*unit,9,14))
	if _preview_origin>=0:
		var target := slot(_preview_origin)
		draw_dashed_line(_preview_point,target,Art.INK,8,7,true)
		draw_dashed_line(_preview_point,target,Art.GOLD,4,7,true)
		Art.ring(self,_preview_point,unit*.135,Art.GOLD,5)
		Art.disc(self,target,unit*.112,Art.WHITE)
		Art.icon(self,"undo",target,unit*.08,Art.INK)
	elif guidance!="" and _motion=="" and _note=="" and _legal.has(guidance):
		_beacon()


func _beacon() -> void:
	var marked := int(guidance.substr(1))
	var transfer := guidance[0]=="T"
	var source := marked>>2 if transfer else marked
	var dest := rules.bridge_target(marked) if transfer else -1
	var focus := slot(marked) if transfer else center(source)
	var pulse := .5 if reduced else .5-.5*cos(_pulse*TAU)
	var yellow := Color("#ffff00") if strong else Art.GOLD
	for i in rules.platform_count:
		if i==source or i==(dest>>2):
			Art.ring(self,center(i),unit*.432,Art.INK,7)
			Art.ring(self,center(i),unit*.432,yellow if i==source else Art.WHITE,4)
		else:
			Art.disc(self,center(i),unit*.421,Color(0,.07,.16,.29))
	if not transfer:
		Art.disc(self,focus,unit*.124,yellow)
		Art.icon(self,"turn",focus,unit*.095,Art.INK)
	else:
		var target := slot(dest)
		var dir := focus.direction_to(target)
		draw_dashed_line(focus,target,Art.INK,7,7,true)
		draw_dashed_line(focus,target,yellow,4,7,true)
		Art.ring(self,target,.117*unit,Art.WHITE,4)
		var tip := focus.lerp(target,.52+pulse*.26)
		var wing := dir.orthogonal()*.048*unit
		var base := tip-dir*.05*unit
		Art.stroke(self,[base+wing,tip,base-wing],Art.INK,10)
		Art.stroke(self,[base+wing,tip,base-wing],yellow,6)
	var r := unit*(.134+.018*pulse)
	Art.ring(self,focus,r,Art.INK,9)
	Art.ring(self,focus,r,yellow,5)
	for side in [-1,1]:
		Art.gleam(self,focus+Vector2(.11*side,-.11)*unit,.048*unit,Art.WHITE)
