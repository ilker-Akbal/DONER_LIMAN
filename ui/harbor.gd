extends Control
const Locale = preload("res://core/locale.gd")
const Art = preload("res://ui/art.gd")
const E = preload("res://core/economy.gd")
var theme_id := "home":
	set(value):
		if theme_id!=value:
			theme_id = value
			_update_palette()
			queue_redraw()
var menu := false
var content := Rect2()
var sea := GradientTexture2D.new()
var evening := false:
	set(value):
		if evening!=value:
			evening = value
			_update_palette()
			queue_redraw()


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	sea.gradient = Gradient.new()
	_update_palette()
	sea.width = 4
	sea.height = 256
	sea.fill_to = Vector2.DOWN


func _update_palette() -> void:
	# The header still uses dark ink. Preserve a light horizon above it;
	# no overlay or modulation ever reaches the board, orders or controls.
	if theme_id!="home" and E.SEAS.has(theme_id):
		var row: Array = E.SEAS[theme_id]
		sea.gradient.colors = PackedColorArray([Color(row[1]),Color(row[2]),Color(row[3]),Color(row[4])])
		sea.gradient.offsets = PackedFloat32Array([0.0,.27,.56,1.0])
	elif evening:
		sea.gradient.colors = PackedColorArray([Color("#ffe3ad"),Color("#ffa494"),Color("#92669d"),Color("#354176")])
		sea.gradient.offsets = PackedFloat32Array([0.0,.27,.52,1.0])
	else:
		sea.gradient.colors = PackedColorArray([Color("#92ead8"),Color("#4dcfca"),Color("#229fae"),Color("#0d7295")])
		sea.gradient.offsets = PackedFloat32Array([0.0,.36,.71,1.0])


func _draw() -> void:
	draw_texture_rect(sea,Rect2(Vector2.ZERO,size),false)
	var random := RandomNumberGenerator.new()
	random.seed = 32005
	var ripples := PackedVector2Array()
	for i in int(size.x*size.y/(2340 if menu else 3700)):
		var p := Vector2(random.randf()*size.x, random.randf()*size.y)
		var w := random.randf_range(3,16)
		var color := Color(1,1,.95,random.randf_range(.07,.29)) if i%3 else Color(0,.28,.49,.09)
		if not menu and i%9!=0:
			ripples.append(p-Vector2.RIGHT*w*.65)
			ripples.append(p+Vector2.RIGHT*w*.65)
			if i%3==0:
				ripples.append(p+Vector2(1,6))
				ripples.append(p+Vector2(w*.94,6))
		elif i%9==0:
			Art.gleam(self,p,w*.41,Color(1,1,1,.52))
		elif i%7==0:
			Art.ring(self,p,w*.27,color,1.6)
		else:
			Art.stroke(self,[p-Vector2.RIGHT*w*.65,p+Vector2.RIGHT*w*.65],color,random.randf_range(1.6,4.1))
			if i%3==0:
				Art.stroke(self,[p+Vector2(1,6),p+Vector2(w*.94,6)],color,2.3)
	if menu:
		_pier(Vector2(0,content.position.y+content.size.y*.49),-1.0)
		_pier(Vector2(size.x,content.position.y+content.size.y*.30),1.0)
		_buoy(Vector2(size.x*.92,content.position.y+content.size.y*.61),11)
		_buoy(Vector2(40,content.position.y+content.size.y*.34),8)
		_cover()
		_fronds(Vector2(-20,size.y+7),-1,1.18)
		_fronds(Vector2(size.x+10,size.y+15),1,1.04)
		_fronds(Vector2(-12,-6),-1,.93,true)
	else:
		draw_multiline(ripples,Color(1,1,1,.16),2.3,true)
		_fronds(Vector2(-43,size.y+40),-1,.85)
		_fronds(Vector2(size.x+43,size.y+43),1,.92)


func _cover() -> void:
	var w := minf(content.size.x,480)
	var h := minf(content.size.y,900)
	var middle := content.get_center()
	var top := middle.y-h*.5
	var compact := h<825
	var logo := Vector2(middle.x,top+maxf(184,h*(.258 if compact else .241)))
	var fs := mini(int(w*(.15 if compact else .168)),mini(85,int(h*.085)))
	for i in 2:
		var word := Locale.text("TITLE_TOP" if i==0 else "TITLE_BOTTOM")
		var p := logo+Vector2.DOWN*(i-.5)*fs*.95
		Art.text(self,p+Vector2.DOWN*7,word,fs,Art.INK,Art.BLACK,14)
		Art.text(self,p+Vector2.DOWN*3,word,fs,Color("#7ccacb") if i==0 else Color("#e98b36"),Art.BLACK,12)
		Art.text(self,p,word,fs,Art.WHITE if i==0 else Art.GOLD)
	for i in [-1,1]:
		Art.gleam(self,logo+Vector2(w*.372*i,4),11)
		Art.gleam(self,logo+Vector2(w*.402*i,-12),5)
	var u := minf(w*.685,h*.345)
	var hero := Vector2(middle.x-u*.095,top+h*.491)
	var tilt := -.22
	for j in [0,1]:
		draw_arc(hero,u*(.46+j*.032),.49,2.53-j*.45,36,Color(1,1,1,.55-j*.25),2.5,true)
	draw_arc(hero,u*.455,3.23,4.38,25,Color(1,1,1,.6),2.5,true)
	Art.platform(self,hero,u,tilt)
	for i in 4:
		var p := hero+Vector2.UP.rotated(tilt+i*PI*.5)*u*.261
		Art.socket(self,p,u)
		if i!=3:
			Art.crate(self,p,u*.218,"BAC"[i])
	Art.hub(self,hero,u)
	var boat := hero+Vector2(.551,-.104)*u
	for j in [0,1]:
		draw_arc(boat,u*(.202+j*.038),.78,2.38,18,Color(1,1,1,.62-j*.28),2.4,true)
	Art.vessel(self,boat,1.18*u,"A",Vector2.RIGHT)
	Art.gleam(self,boat+Vector2(.087,-.196)*u,9)
	Art.gleam(self,hero+Vector2(-.245,.326)*u,10,Art.WHITE)
	Art.gleam(self,hero+Vector2(-.302,.36)*u,5,Art.WHITE)


func _pier(p: Vector2, side: float) -> void:
	p.x += side*8
	Art.box(self,Rect2(p+Vector2(-54,0),Vector2(108,95)),Color(0,.25,.38,.27),12)
	for i in 4:
		Art.box(self,Rect2(p+Vector2(-53,i*21-9),Vector2(106,23)),Color("#ffcf83"),4,Color("#b97545"),2)
		draw_line(p+Vector2(-48,i*21-5),p+Vector2(48,i*21-5),Color("#ffeda4"),2)
	for i in 2:
		var q := p+Vector2(-side*39,2+i*61)
		Art.disc(self,q+Vector2.DOWN*3,10,Color("#935437"))
		Art.disc(self,q,9,Color("#ffb755"))
		Art.ring(self,q,6,Color("#bb6c3a"),2)
		Art.disc(self,q,17,Color(1,.76,.28,.25))
		Art.disc(self,q,5,Color("#fff5b1"))
	var ring := p+Vector2(-side*40,34)
	Art.ring(self,ring+Vector2.DOWN*3,14,Art.INK,10)
	for i in 8:
		draw_arc(ring,14,i*PI*.25,(i+1)*PI*.25,8,Art.WHITE if i%2 else Color("#ff644d"),9,true)


func _buoy(p: Vector2, r: float) -> void:
	Art.ring(self,p,r*1.48,Color(1,1,1,.44),2)
	Art.disc(self,p+Vector2.DOWN*3,r,Color("#17647c"))
	Art.disc(self,p,r,Art.WHITE)
	Art.ring(self,p,r*.68,Color("#ff6849"),r*.4)
	Art.disc(self,p,r*.32,Color("#29bfc6"))


func _fronds(p: Vector2, side: float, scale_factor: float, flip := false) -> void:
	for layer in 2:
		for i in 6:
			var theta := -.18+i*.41
			var length := scale_factor*(81+20*cos(4.4*i)+i*4)
			var path := PackedVector2Array()
			for pair in [Vector2(0,0),Vector2(.15,-.15),Vector2(.49,-.19),Vector2(.63,-.15),Vector2(.65,-.055),Vector2(.7,-.122),Vector2(.83,-.06),Vector2(1,.11),Vector2(.61,.075),Vector2(.53,0),Vector2(.53,.091),Vector2(.31,.13)]:
				var delta: Vector2 = pair.rotated(theta)*Vector2(-side,-1 if not flip else 1)
				path.append(p+delta*length+Vector2.DOWN*(1-layer)*8)
			var color := Color("#16785e") if i%2==0 else Color("#229b67")
			draw_colored_polygon(path,Color(0,.26,.32,.34) if layer==0 else color)
			if layer:
				var leaf := PackedVector2Array([path[0],path[1],path[2],path[3],path[4],path[5],path[6],path[7],path[0].lerp(path[7],.46)+Vector2(0,-7)])
				draw_colored_polygon(leaf,Color("#91d552") if i%2 else Color("#51bf5b"))
