extends Control
## The harbor uses the same vector palette as the board. Each new layer
## has a fixed footprint in a 360 x 350 illustration, including in preview.
const A = preload("res://ui/art.gd")
const Locale = preload("res://core/locale.gd")
const INK := Color("#144562")
const WOOD := Color("#8c4e35")
const LIGHT := Color("#fff7d4")
const RED := Color("#f55343")
const ROCK := Color("#41627a")
const MARKS := [Vector2(180,280),Vector2(239,262),Vector2(222,311),Vector2(88,204),Vector2(90,172),
	Vector2(94,124),Vector2(281,180),Vector2(281,120),Vector2(281,63),
	Vector2(199,221),Vector2(93,213),Vector2(321,266)]
var stage := 0
var evening := false:
	set(value):
		if evening!=value:
			evening = value
			queue_redraw()
var _glint := 0.0
var _effect: Node2D


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func celebrate() -> void:
	# Keep the complete port's draw list cached while only nine stars change.
	_effect = Node2D.new()
	add_child(_effect)
	_effect.draw.connect(_draw_effect)
	var tween := create_tween()
	tween.tween_method(_spark,1.0,0.0,0.55)


func _spark(t: float) -> void:
	_glint = t
	_effect.queue_redraw()


func _box(x: float,y: float,w: float,h: float,fill: Color,r := 3.0,edge := Color.TRANSPARENT,b := 0) -> void:
	A.box(self,Rect2(x,y,w,h),fill,r,edge,b)


func _poly(points: Array,fill: Color) -> void:
	A.shape(self,Vector2.ZERO,1,points,fill)


func _line(x: float,y: float,u: float,v: float,color: Color,width := 2.0) -> void:
	A.stroke(self,[Vector2(x,y),Vector2(u,v)],color,width)


func _oval(x: float,y: float,w: float,h: float,color: Color) -> void:
	var path := PackedVector2Array()
	for i in 48:
		path.append(Vector2(x,y)+Vector2(w,h)*Vector2.RIGHT.rotated(i*TAU/48))
	draw_colored_polygon(path,color)
	path.append(path[0])
	draw_polyline(path,color,.8,true)


func _set_view(item: CanvasItem) -> void:
	var scale_x := (size.x-10)/360
	var scale_y := minf(scale_x*1.1,(size.y-10)/350)
	var pad := (size.y-10-350*scale_y)*.5
	item.draw_set_transform(Vector2(5,5+pad),0,Vector2(scale_x,scale_y))


func _draw() -> void:
	A.box(self,Rect2(0,5,size.x,size.y),Color(0,.25,.35,.25),23)
	A.box(self,Rect2(Vector2.ZERO,size),A.WHITE,23)
	A.box(self,Rect2(5,5,size.x-10,size.y-10),Color("#354478") if evening else Color("#75d9f4"),19)
	A.box(self,Rect2(5,size.y*.46,size.x-10,size.y*.54-5),Color("#254774") if evening else Color("#168fb0"),19)
	_set_view(self)
	_backdrop()
	_beacon()
	_depot()
	_jetty()
	if stage>=10:
		_buoy_line()
	if stage>=11:
		_shore_lights()
	if stage>=12:
		_lookout()


func _draw_effect() -> void:
	_set_view(_effect)
	if _glint>0 and stage>0:
		for i in 9:
			var p: Vector2 = MARKS[stage-1]+Vector2.RIGHT.rotated(i*TAU/9)*(16+46*(1-_glint))
			p = p.clamp(Vector2(14,14),Vector2(346,336))
			A.gleam(_effect,p,(8+i%3*3)*sin(PI*_glint),LIGHT if i%2 else A.GOLD)


func _backdrop() -> void:
	# Deterministic sea and skyline make the preview directly comparable.
	if evening:
		_box(0,68,360,89,Color("#865285"),0)
		_box(0,91,360,52,Color("#dc7887"),0)
		_box(0,112,360,43,Color("#ffb57d"),0)
		A.disc(self,Vector2(65,39),26,Color(1,.85,.7,.17))
		A.disc(self,Vector2(65,39),19,LIGHT)
		A.disc(self,Vector2(73,33),17,Color("#354478"))
		for point in [Vector2(14,62),Vector2(34,24),Vector2(104,40),Vector2(176,16),Vector2(223,27),Vector2(342,40),Vector2(183,86)]:
			A.gleam(self,point,5,LIGHT)
	else:
		_box(0,68,360,89,Color("#94e5f5"),0)
		_box(0,112,360,43,Color("#b2f2f4"),0)
		A.disc(self,Vector2(66,62),41,Color(1,1,.7,.26))
		A.disc(self,Vector2(66,62),32,Color("#ffef9b"))
	var cloud := Color("#ffc9af") if evening else Color("#f1ffff")
	for i in [Vector2(48,83),Vector2(150,44),Vector2(313,91)]:
		_oval(i.x,i.y,39,7,cloud)
		_oval(i.x-11,i.y-5,18,9,cloud)
		_oval(i.x+6,i.y-7,13,13,cloud)
	for p in [Vector2(189,67),Vector2(211,50),Vector2(137,87)]:
		A.stroke(self,[p+Vector2(-8,-3),p+Vector2(-4,-3),p+Vector2(0,1),p+Vector2(4,-3),p+Vector2(8,-4)],INK,2.2)
	_poly([0,116,35,104,62,114,90,110,139,142,178,126,191,126,209,133,246,100,262,96,320,120,360,105,360,164,0,164],Color("#75558b") if evening else Color("#64bccc"))
	_poly([0,134,30,120,66,121,104,144,164,149,208,140,253,127,302,138,342,121,360,122,360,163,0,163],Color("#493e71") if evening else Color("#3fa3ad"))
	var horizon := Color("#de92a0") if evening else Color("#57e4da")
	var open_water := Color("#254774") if evening else Color("#168fb0")
	_box(0,154,360,172,open_water,0)
	for row in 15:
		_box(0,154+row*10,360,11,horizon.lerp(open_water,row/14.0),0)
	_line(2,155,358,155,Color("#ffcfab") if evening else Color("#a7fff4"),3)
	var rng := RandomNumberGenerator.new()
	rng.seed = 1891
	for i in 80:
		var p := Vector2(rng.randf_range(10,333),rng.randf_range(159,342))
		_line(p.x,p.y,p.x+rng.randf_range(4,18),p.y,Color(.8,1,.98,.36) if i%3 else Color(.05,.4,.6,.2),2.1)
	for p in [Vector2(184,204),Vector2(329,267),Vector2(28,281),Vector2(137,320),Vector2(50,311),Vector2(317,319)]:
		A.gleam(self,p,4.5)
	# A distant sloop in the gap between the two shores.
	_line(200,135,200,176,INK,2)
	_poly([196,140,196,167,180,167],LIGHT)
	_poly([203,144,203,167,217,167],A.GOLD)
	_poly([176,171,222,171,215,179,184,179],INK)
	_line(182,179,215,179,A.WHITE,2)
	if evening:
		# A pennant belongs only to the cosmetic. It exists even before the
		# first pier board has been repaired and never replaces an upgrade.
		_line(200,112,200,137,INK,3)
		_poly([198,110,230,103,223,117,230,125,198,132],INK)
		_poly([201,113,224,108,219,117,224,123,201,128],Color("#f24562"))
		A.gleam(self,Vector2(210,118),7,LIGHT)
		A.disc(self,Vector2(200,108),3.8,A.GOLD)


func _beacon() -> void:
	_oval(281,205,74,17,Color("#93efe0"))
	_oval(281,202,69,16,Color("#216b87"))
	_poly([215,200,225,183,243,180,253,159,318,167,348,198,325,209,257,211],INK)
	for p in [Vector2(236,191),Vector2(321,182),Vector2(338,197),Vector2(311,200),Vector2(266,202)]:
		_oval(p.x,p.y,16,10,ROCK)
		_oval(p.x-2,p.y-4,13,6,Color("#85a6b3"))
	if stage>=7:
		_box(232,175,99,26,INK,9)
		_box(236,171,91,23,Color("#e5be87"),6,INK,2)
		for row in 2:
			for col in 4:
				_box(240+col*21,173+row*10,19,8,Color("#fff2c8") if (col+row)%3 else Color("#f8d798"),2)
		_box(240,159,83,15,Color("#4c8ca2"),5,INK,3)
		_line(246,163,316,163,LIGHT,3)
	else:
		_poly([238,192,245,165,263,160,276,171,288,166,296,175,314,163,328,193],ROCK)
		_poly([248,165,269,152,292,158,313,151,318,167,303,170,273,167],Color("#92b4b7"))
		A.stroke(self,[Vector2(277,160),Vector2(289,174),Vector2(281,182),Vector2(290,192)],INK,4)
		for x in [242,313]:
			_grass(x,197)
	if stage<8:
		_poly([252,161,258,120,266,123,274,115,281,130,298,127,304,143,307,161],ROCK)
		_poly([257,152,262,126,272,135,279,124,286,136,298,133,303,152],Color("#bbd4ca"))
		A.stroke(self,[Vector2(268,152),Vector2(274,143),Vector2(285,151),Vector2(289,147)],ROCK,3)
		return
	_poly([245,160,259,79,303,79,318,160],INK)
	_poly([250,157,263,83,299,83,313,157],LIGHT)
	for row in 2:
		var y := 91+row*38
		var x := 262-6*row
		_poly([x,y,562-x,y,565-x,y+19,x-3,y+19],RED)
	_poly([287,83,299,83,313,157,297,157],Color(0,.16,.34,.16))
	_box(271,132,20,26,INK,8)
	_box(275,136,12,22,Color("#229ab6"),5)
	A.disc(self,Vector2(284,147),1.7,A.GOLD)
	A.disc(self,Vector2(281,103),9,INK)
	A.disc(self,Vector2(281,103),5,Color("#75e4ea"))
	_box(251,75,60,12,Color("#307198"),5,INK,3)
	_box(260,43,42,34,INK,3)
	_box(265,46,32,26,Color("#38728a"),2)
	if stage>=9:
		_poly([281,58,21,25,16,65,281,64,358,91,358,50],Color(1,.97,.58,.54))
		A.disc(self,Vector2(281,60),30,Color(1,1,.5,.28))
		_box(265,46,32,26,A.GOLD,2)
		A.disc(self,Vector2(281,59),11,LIGHT)
		A.gleam(self,Vector2(281,59),19,A.WHITE)
		for p in [Vector2(232,59),Vector2(320,66),Vector2(247,36)]:
			A.gleam(self,p,7,LIGHT)
	else:
		_line(281,49,281,71,INK,3)
		_line(265,59,296,59,INK,3)
	_poly([251,46,254,39,281,19,308,39,311,46],INK)
	_poly([258,42,281,24,304,42],RED)
	_line(281,16,281,24,INK,3)
	A.disc(self,Vector2(281,14),4,A.GOLD)
	_line(256,69,306,69,INK,2.5)
	for x in [256,266,296,306]:
		_line(x,69,x,77,INK,2)


func _grass(x: float,y: float) -> void:
	for i in [-1,0,1]:
		_line(x,y,x+i*7,y-11+absf(i)*4,Color("#237e62"),5)
		_line(x,y-3,x+i*7,y-12+absf(i)*4,Color("#a2d95f"),3)


func _depot() -> void:
	_oval(83,215,82,26,Color("#afeed0"))
	_oval(83,210,82,26,WOOD)
	_oval(83,204,81,26,Color("#ffd996"))
	for p in [Vector2(21,164),Vector2(35,151),Vector2(53,156),Vector2(142,161)]:
		A.disc(self,p,19,Color("#168467"))
		A.disc(self,p+Vector2(0,-6),17,Color("#80c953"))
		A.disc(self,p+Vector2(-4,-13),10,Color("#afe778"))
	if stage>=4:
		_box(19,184,145,38,INK,8)
		_box(19,182,145,34,Color("#c2814e"),6,WOOD,2)
		for i in 9:
			_box(22+i*15.5,184,14,29,Color("#ffe2a1"),2)
		for x in [32,74,116]:
			_box(x,196,34,11,Color("#edb25e"),3,LIGHT,2)
	else:
		for p in [Vector2(37,177),Vector2(120,207),Vector2(136,181),Vector2(78,199)]:
			_line(p.x-12,p.y+5,p.x+13,p.y-5,WOOD,10)
			_line(p.x-12,p.y+3,p.x+13,p.y-7,Color("#d09955"),6)
			_grass(p.x-12,p.y+11)
		for p in [Vector2(63,184),Vector2(105,188)]:
			A.ring(self,p,9,INK,6)
			A.ring(self,p+Vector2(0,-3),9,ROCK,4)
	if stage>=5:
		_box(29,142,123,54,WOOD,4,INK,3)
		for y in [146,171]:
			_box(34,y,111,20,Color("#165777"),2)
			_line(34,y+21,145,y+21,Color("#ffc56e"),3)
		for x in [70,109]:
			_line(x,146,x,193,Color("#f6b36a"),5)
		for i in 6:
			A.crate(self,Vector2(52+i%3*38,155+floori(i/3.0)*25),17,"CABDAC"[i])
	if stage>=6:
		for x in [23,157]:
			_box(x-5,137,11,67,Color("#eaa35e"),3,WOOD,2)
		_poly([12,133,32,99,148,99,168,133,168,140,12,140],INK)
		for i in 9:
			var col := RED if i%2==0 else LIGHT
			var a := 34+i*12.45
			var b := 15+i*16.65
			_poly([a,103,a+12.5,103,b+16.7,132,b,132],col)
			_box(b-1,128,19,16,INK,6)
			_box(b+.3,127,16,13,col,6)
		_line(35,103,145,103,LIGHT,2)
		A.disc(self,Vector2(90,111),17,INK)
		A.disc(self,Vector2(90,111),14,Color("#2589a1"))
		A.icon(self,"A",Vector2(90,111),11,LIGHT)
	_grass(25,221)
	_grass(155,221)


func _jetty() -> void:
	_oval(182,304,134,16,Color(0,.26,.39,.44))
	for x in [67,117]:
		_line(x,231,x,287,WOOD,9)
	for row in 5:
		if stage>=1 or row%3!=1:
			_board(55,223+row*11,74,12)
	for y in [268,296]:
		_line(63,y,293,y,WOOD,9)
	for i in 13:
		if stage>=1 or i not in [2,5,6,9,11]:
			_board(53+i*19,258,20,47)
	if stage>=2:
		for y in [261,303]:
			for i in 4:
				var x := 63+55*i
				if i==0 and y==261:
					continue
				var rope := PackedVector2Array()
				for j in 11:
					rope.append(Vector2(x+5.5*j,y-17+9*sin(j*.1*PI)))
				A.stroke(self,rope,WOOD,5)
				A.stroke(self,rope,LIGHT,2.5)
		for x in [63,118,173,228,283]:
			for y in [261,303]:
				_box(x-6,y-23,12,30,Color("#b86b40"),4,WOOD,2)
				_oval(x,y-22,7,4,WOOD)
				_oval(x,y-23,5,2.5,LIGHT)
	if stage>=3:
		_box(265,225,9,44,WOOD,3)
		_box(237,213,65,31,INK,8)
		_box(240,216,59,24,Color("#168492"),6,LIGHT,2)
		A.text(self,Vector2(269,228),Locale.text("PORT_SIGN"),13,LIGHT)
		A.ring(self,Vector2(83,300),13,INK,10)
		for i in 8:
			draw_arc(Vector2(83,300),13,i*PI/4,(i+1)*PI/4,6,RED if i%2 else LIGHT,7,true)
		_line(173,286,164,314,LIGHT,3)
		_line(283,286,255,313,LIGHT,3)
		_oval(208,331,65,7,Color("#126786"))
		_box(182,293,45,25,LIGHT,6,INK,3)
		_box(187,298,15,13,Color("#37b8ce"),3,INK,2)
		_box(207,298,15,13,Color("#37b8ce"),3,INK,2)
		_poly([147,311,222,311,230,305,269,305,253,330,164,330],INK)
		_poly([154,315,224,315,231,309,261,309,251,326,166,326],RED)
		_line(165,321,249,321,LIGHT,3)
		for x in [233,245]:
			A.disc(self,Vector2(x,315),3,INK)


func _board(x: float,y: float,w: float,h: float) -> void:
	var good := stage>=1
	_box(x,y+3,w,h,WOOD,3)
	_box(x,y,w,h,Color("#ffc76b") if good else Color("#b6a07b"),3,WOOD,1)
	_line(x+4,y+3,x+w-4,y+3,LIGHT if good else Color("#d9c79b"),1.6)
	for p in [Vector2(x+4,y+6),Vector2(x+w-5,y+h-5)]:
		A.disc(self,p,1.3,WOOD)
	if h>w:
		_line(x+7,y+14,x+7,y+30,Color("#d99554") if good else WOOD,1.6)


func _buoy_line() -> void:
	var floats := [Vector2(166,218),Vector2(187,227),Vector2(208,227),Vector2(229,218)]
	for i in floats.size()-1:
		var a: Vector2 = floats[i]
		var b: Vector2 = floats[i+1]
		var rope := PackedVector2Array([a,a.lerp(b,.5)+Vector2.DOWN*4,b])
		draw_polyline(rope,INK,4,true)
		draw_polyline(rope,LIGHT,1.8,true)
	for i in floats.size():
		var p: Vector2 = floats[i]
		_oval(p.x,p.y+5,10,3,Color("#d1fff4"))
		A.disc(self,p,8,INK)
		A.disc(self,p,6.3,RED if i%2==0 else A.GOLD)
		_line(p.x-5,p.y,p.x+5,p.y,LIGHT,3.4)
		A.disc(self,p+Vector2(-1,-4),1.8,LIGHT)


func _shore_lights() -> void:
	for x in [28,91,154]:
		_line(x,216,x,198,WOOD,5)
		A.disc(self,Vector2(x,197),3.5,INK)
	for x in [28,91]:
		var wire := PackedVector2Array()
		for i in 13:
			wire.append(Vector2(x+i*5.25,198+9*sin(i*PI/12)))
		draw_polyline(wire,INK,2.8,true)
		for i in [2,6,10]:
			var p := wire[i]+Vector2.DOWN*6
			A.disc(self,p,12,Color(1,.6,.05,.33))
			A.disc(self,p,8,Color(1,.89,.38,.65))
			A.disc(self,p,5.7,WOOD)
			A.disc(self,p,4.4,A.GOLD)
			A.disc(self,p+Vector2(0,-.6),3,LIGHT)
			_line(p.x-2,p.y-5,p.x+2,p.y-5,INK,3)


func _lookout() -> void:
	# A narrow side deck with a brass viewing scope and a curved railing.
	_oval(320,299,33,7,Color(0,.18,.34,.35))
	for x in [310,340]:
		_line(x,282,x,300,WOOD,7)
		_line(x-1,292,x-1,298,Color("#d48b50"),2)
	_box(296,257,52,36,WOOD,7)
	for i in 3:
		_board(296,255+i*11,52,11)
	for x in [301,345]:
		_line(x,260,x,244,WOOD,5)
		_oval(x,244,3.8,2,LIGHT)
	_line(302,245,344,245,WOOD,4)
	_line(302,244,344,244,LIGHT,2)
	_oval(322,273,13,4,INK)
	_line(322,270,322,243,INK,8)
	_line(321,269,321,243,Color("#46c0bc"),3)
	_line(309,243,339,230,INK,11)
	_line(311,242,338,230,Color("#f59933"),7)
	_line(314,239,334,230,LIGHT,2)
	_line(337,224,342,236,INK,6)
	_line(308,240,311,247,INK,4)
	A.gleam(self,Vector2(344,222),6,LIGHT)
