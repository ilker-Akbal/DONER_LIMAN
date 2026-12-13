extends Control
## One fixed berth number on each ship and on its matching row of orders.
## UI reads only committed progress. No order pointer is stored in the view.
const Rules = preload("res://core/rules.gd")
const Art = preload("res://ui/art.gd")
const DONE := Color("#87f0bd")
const EARLY := Color("#ffdf81")
const WRONG := Color("#ffb1a0")
const Locale = preload("res://core/locale.gd")
var big := false
var strong := false
var rules: Rules
var displayed := ""
var slots: Array = []


static func has_orders(model: Rules) -> bool:
	for sequence in model.goals.values():
		if sequence.length()>1:
			return true
	return false


static func message(model: Rules, state: String, k: int) -> String:
	var next := model.remaining(state,k)
	if state[k]=="-" or state[k]==next.left(1):
		return ""
	if next.contains(state[k]):
		return Locale.text("SHIP_WAIT")
	return Locale.text("SHIP_WRONG")


static func badge(c: CanvasItem, point: Vector2, number: int, radius: float) -> void:
	Art.disc(c,point,radius,Art.WHITE)
	Art.disc(c,point,radius-1.5,Art.INK)
	Art.text(c,point,str(number),roundi(radius*1.24),Art.WHITE)


static func mark(c: CanvasItem, point: Vector2, early: bool, radius: float) -> void:
	Art.disc(c,point,radius,Art.INK)
	Art.disc(c,point,radius*.83,EARLY if early else WRONG)
	var t := maxf(1.65,radius*.2)
	if early:
		Art.stroke(c,[point-Vector2.DOWN*radius*.5,point,point+Vector2(.35,.17)*radius],Art.INK,t)
	else:
		for side in [-1,1]:
			var arm := Vector2(1,side)*radius*.34
			Art.stroke(c,[point-arm,point+arm],Art.INK,t)


func setup(model: Rules, initial: String) -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	rules = model
	slots = rules.goals.keys()
	sync(initial)


func sync(state: String) -> void:
	if state==displayed:
		return
	# A move elsewhere on the board does not change the order cards.
	# Retain the exact state for captions and undo, even on a cache hit.
	var previous := displayed
	displayed = state
	if previous.is_empty():
		queue_redraw()
		return
	for k in slots:
		if rules.progress(previous,k)!=rules.progress(state,k) or previous[k]!=state[k]:
			queue_redraw()
			return


func card(i: int) -> Rect2:
	var w := (size.x+6)/slots.size()
	return Rect2(w*i,0,w-6,size.y)


func spacing(i: int) -> float:
	if slots.size()==1:
		return 51.0
	var length: int = rules.goals[slots[i]].length()
	return minf(46.0,(card(i).size.x-28.0)/length)


func radius(i: int) -> float:
	if slots.size()==1:
		return 16.5
	return minf(13.3,spacing(i)*.334)


func point(i: int, j: int) -> Vector2:
	var r := card(i)
	var length: int = rules.goals[slots[i]].length()
	var single := slots.size()==1
	var mid := r.size.x*.29+12.0 if single else r.get_center().x+12.0
	var x := mid+spacing(i)*(j-(length-1)*.5)
	return Vector2(x,31 if single else 20)


func caption(i: int) -> String:
	var k: int = slots[i]
	var next := rules.current(displayed,k)
	if next.is_empty():
		return Locale.text("SHIP_COMPLETE")
	var note := message(rules,displayed,k)
	if note!="":
		return note
	return Locale.text("SHIP_NEXT_"+next)


func label_position(i: int) -> Vector2:
	if slots.size()==1:
		return Vector2(size.x*.766,31)
	return Vector2(card(i).get_center().x,50 if big else 48)


func _draw() -> void:
	if not rules:
		return
	for i in slots.size():
		var k: int = slots[i]
		var sequence: String = rules.goals[k]
		var index := rules.progress(displayed,k)
		var done := index==sequence.length()
		var frame := card(i)
		var r := radius(i)
		var single := slots.size()==1
		var alert := message(rules,displayed,k)
		var tint := Art.FOAM
		if done:
			tint = DONE
		elif not alert.is_empty():
			tint = EARLY if alert==Locale.text("SHIP_WAIT") else WRONG
		Art.box(self,frame,Color("#12655f") if done else (Color("#052137") if strong else Art.INK),17)
		badge(self,Vector2(frame.position.x+(26 if single else 14),31 if single else 20),i+1,13 if single else 10.7)
		if single:
			draw_line(Vector2(size.x*.54,11),Vector2(size.x*.54,51),Color("#548292"),1.6,true)
		for j in sequence.length():
			var p := point(i,j)
			if j>0:
				var m := p-Vector2(spacing(i)*.5,0)
				var half := minf(4.0,spacing(i)*.085)
				Art.stroke(self,[m+Vector2(-.6,-1)*half,m+Vector2(.4,0)*half,m+Vector2(-.6,1)*half],Art.FOAM,1.7)
			if j<index:
				Art.disc(self,p,r*.86,DONE)
				Art.icon(self,"check",p,r*.56,Art.INK)
				continue
			if j==index:
				Art.disc(self,p,r+3,Art.GOLD)
				Art.disc(self,p,r+.5,Art.INK)
			var scale_r := r if j==index else r*.87
			Art.disc(self,p,scale_r,Art.PALETTE[sequence[j]].lightened(.44) if strong else Art.PALETTE[sequence[j]])
			Art.icon(self,sequence[j],p,scale_r*.74,Color("#061c2e") if strong else Art.INK)
		var label := caption(i)
		var fs := (21 if single else 18) if big else (17 if single else 14)
		var width := frame.size.x*.44 if single else frame.size.x-10
		while Art.BOLD.get_string_size(label,HORIZONTAL_ALIGNMENT_LEFT,-1,fs).x>width and fs>11:
			fs-=1
		Art.text(self,label_position(i),label,fs,tint,Art.BOLD)
