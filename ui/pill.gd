extends Button
const Art = preload("res://ui/art.gd")
var caption := ""
var glyph := ""
var style := "light"
var fs := 19
var complete := false
var stock := -1
var strong := false


func _ready() -> void:
	flat = true
	focus_mode = Control.FOCUS_NONE
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	for s in ["normal","hover","pressed","focus","disabled"]:
		add_theme_stylebox_override(s,StyleBoxEmpty.new())
	mouse_entered.connect(queue_redraw)
	mouse_exited.connect(queue_redraw)
	button_down.connect(queue_redraw)
	button_up.connect(queue_redraw)


func _draw() -> void:
	var down := is_pressed()
	var face := Art.WHITE
	var side := Color("#a5d7d9")
	var ink := Art.INK
	if style=="gold":
		face = Art.GOLD
		side = Color("#ee952b")
	elif style=="sea":
		face = Color("#157198")
		side = Color("#0d5271")
		ink = Art.WHITE
	elif style=="done":
		face = Color("#a6f8d3")
		side = Color("#53cfae")
	if is_hovered() and not down:
		face = face.lightened(.13)
	if disabled:
		face = Color("#d1edeb")
		side = Color("#84bec5")
		ink = Color("#598a99")
	if strong:
		ink = Color("#133749") if disabled else (Color.WHITE if style=="sea" else Color("#031c32"))
		if style=="sea" and not disabled:
			face = Color("#073750")
	var r := minf(22.0,size.y*.38)
	var rect := Rect2(Vector2.ZERO,size)
	var lift := 4 if down else 0
	Art.box(self,Rect2(Vector2(0,4),size),Color(0,.23,.35,.25),r)
	Art.box(self,rect.grow_individual(0,-lift,0,0),Art.INK,r)
	Art.box(self,rect.grow(-2.6).grow_individual(0,-lift,0,-1),side,r-2)
	var front := rect.grow(-2.6).grow_individual(0,-lift,0,-5+lift)
	Art.box(self,front,face,r-3)
	var p := front.get_center()
	if style=="gold":
		Art.stroke(self,[front.position+Vector2(18,4),front.position+Vector2(front.size.x-18,4)],Color("#ffef97"),3)
	if caption=="":
		Art.icon(self,glyph,p,minf(size.x,size.y)*.267,ink)
	else:
		if glyph!="":
			var tw := Art.BLACK.get_string_size(caption,HORIZONTAL_ALIGNMENT_LEFT,-1,fs).x
			Art.icon(self,glyph,p-Vector2(tw*.5+7,0),fs*.59,ink)
			p.x += fs*.61+5.5
		Art.text(self,p,caption,fs,ink)
	if stock>=0:
		var point := Vector2(size.x-13,4)
		var width := maxf(24,Art.BLACK.get_string_size(str(stock),HORIZONTAL_ALIGNMENT_LEFT,-1,15).x+10)
		Art.box(self,Rect2(point-Vector2(width*.5,12),Vector2(width,24)),Art.INK,12,Art.WHITE,2)
		Art.text(self,point,str(stock),15,Art.WHITE if stock else Art.GOLD)
	if complete:
		var badge := front.end-Vector2(6,5)
		Art.disc(self,badge,11,Art.INK)
		Art.disc(self,badge,9,Color("#119370"))
		Art.icon(self,"check",badge,6,Art.WHITE)
