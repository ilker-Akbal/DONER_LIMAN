extends RefCounted
## Small vector primitives shared by the harbor, controls and game board.
const BOLD = preload("res://assets/bold.tres")
const BLACK = preload("res://assets/black.tres")
const INK := Color("#103d5a")
const WHITE := Color("#fffef3")
const GOLD := Color("#ffd54a")
const FOAM := Color("#cafdf5")
const PALETTE := {"A": Color("#ff8569"), "B": Color("#ffcb31"), "C": Color("#61bcff"), "D": Color("#cb9aff")}


static func box(c: CanvasItem, rect: Rect2, color: Color, radius: float, border := Color.TRANSPARENT, width := 0) -> void:
	var style := StyleBoxFlat.new()
	style.bg_color = color
	style.corner_detail = 10
	style.set_corner_radius_all(roundi(radius))
	style.border_color = border
	style.set_border_width_all(width)
	c.draw_style_box(style, rect)


static func disc(c: CanvasItem, p: Vector2, r: float, color: Color) -> void:
	c.draw_circle(p, r, color, true, -1.0, true)


static func ring(c: CanvasItem, p: Vector2, r: float, color: Color, thick: float) -> void:
	c.draw_arc(p, r, 0, TAU, 64, color, thick, true)


static func stroke(c: CanvasItem, pts: PackedVector2Array, color: Color, thick: float) -> void:
	c.draw_polyline(pts, color, thick, true)
	for p in pts:
		disc(c, p, thick * 0.5, color)


static func shape(c: CanvasItem, p: Vector2, scale: float, pts: Array, color: Color, angle := 0.0) -> void:
	var path := PackedVector2Array()
	for i in range(0, pts.size(), 2):
		path.append(p + Vector2(pts[i], pts[i+1]).rotated(angle) * scale)
	c.draw_colored_polygon(path, color)
	path.append(path[0])
	c.draw_polyline(path, color, .7, true)


static func text(c: CanvasItem, p: Vector2, s: String, fs: int, color := INK, font: Font = BLACK, outline := 0, edge := INK) -> void:
	var pos := p + Vector2(-font.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x, font.get_ascent(fs)-font.get_descent(fs))*0.5
	if outline > 0:
		c.draw_string_outline(font, pos, s, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, outline, edge)
	c.draw_string(font, pos, s, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, color)


static func gleam(c: CanvasItem, p: Vector2, r: float, color := WHITE) -> void:
	if r < .35:
		return
	shape(c, p, r, [0,-1,.24,-.24,.8,0,.22,.2,0,1,-.24,.25,-.8,0,-.22,-.2], color)


static func icon(c: CanvasItem, key: String, p: Vector2, r: float, color := WHITE) -> void:
	var t := r * 0.24
	match key:
		"A":
			ring(c, p + Vector2(0,-.64)*r, .26*r, color, t*.9)
			stroke(c, [p+Vector2(0,-.36)*r,p+Vector2(0,.86)*r], color,t)
			stroke(c, [p+Vector2(-.48,-.09)*r,p+Vector2(.48,-.09)*r],color,t)
			for sign_x in [-1.0,1.0]:
				var a := Vector2(sign_x,.0)*r
				stroke(c,[p+Vector2(0,.86)*r,p+a*.5+Vector2(0,.68)*r,p+a*.79+Vector2(0,.42)*r],color,t)
				shape(c,p,r,[sign_x*.98,.1,sign_x*.94,.72,sign_x*.42,.28],color)
		"B":
			var pts := PackedVector2Array()
			for i in 10:
				pts.append(p+Vector2.UP.rotated(i*PI/5)*r*(.92 if i%2==0 else .49))
			c.draw_colored_polygon(pts,color)
			pts.append(pts[0])
			stroke(c,pts,color,t*.9)
		"C":
			shape(c,p,r,[-.98,-.64,-.35,-.23,-.35,.23,-.98,.64,-.85,0],color)
			shape(c,p,r,[-.7,0,-.29,-.49,.14,-.65,.57,-.54,.88,-.26,1,0,.88,.26,.57,.54,.14,.65,-.29,.49],color)
			disc(c,p+Vector2(.5,-.11)*r,.145*r,WHITE if color.get_luminance()<.35 else INK)
		"D":
			shape(c,p,r,[-.48,.86,-.44,.57,-.94,-.03,-.89,-.45,-.58,-.5,-.44,-.78,0,-.91,.44,-.78,.58,-.5,.89,-.45,.94,-.03,.44,.57,.48,.86],color)
			for i in [-1,0,1]:
				stroke(c,[p+Vector2(i*.18,.37)*r,p+Vector2(i*.52,-.36 if i else -.56)*r], WHITE if color.get_luminance()<.35 else INK,r*.128)
		"turn","restart","undo":
			var flip := 1.0 if key=="turn" else -1.0
			if key=="undo":
				stroke(c,[p+Vector2(-.78,-.32)*r,p+Vector2(.24,-.32)*r,p+Vector2(.61,-.17)*r,p+Vector2(.8,.16)*r,p+Vector2(.8,.67)*r],color,t*1.2)
				stroke(c,[p+Vector2(-.28,-.81)*r,p+Vector2(-.8,-.32)*r,p+Vector2(-.28,.17)*r],color,t*1.2)
			else:
				c.draw_arc(p,.71*r,.34 if flip>0 else -PI+.34, TAU-.56 if flip>0 else PI-.56,38,color,t*1.15,true)
				shape(c,p,r,[flip*.2,-.23,flip*.99,-.08,flip*.93,-.89],color)
		"check":
			stroke(c,[p+Vector2(-.74,0)*r,p+Vector2(-.2,.54)*r,p+Vector2(.78,-.58)*r],color,t*1.42)
		"play":
			shape(c,p,r,[-.55,-.83,.89,0,-.55,.83],color)
			stroke(c,[p+Vector2(-.55,-.83)*r,p+Vector2(.89,0)*r,p+Vector2(-.55,.83)*r,p+Vector2(-.55,-.83)*r],color,t*1.1)
		"back":
			stroke(c,[p+Vector2(.68,0)*r,p+Vector2(-.75,0)*r],color,t*1.3)
			stroke(c,[p+Vector2(-.14,-.64)*r,p+Vector2(-.78,0)*r,p+Vector2(-.14,.64)*r],color,t*1.3)
		"grid":
			for x in [-.49,.49]:
				for y in [-.49,.49]:
					var s := Vector2.ONE*.77*r
					box(c,Rect2(p+Vector2(x,y)*r-s*.5,s),color,.2*r)
		"straight":
			stroke(c,[p+Vector2(-.82,0)*r,p+Vector2(.82,0)*r],color,t*1.2)
			stroke(c,[p+Vector2(.2,-.6)*r,p+Vector2(.82,0)*r,p+Vector2(.2,.6)*r],color,t*1.2)
		"clock":
			ring(c,p,.82*r,color,t*.75)
			stroke(c,[p+Vector2(0,-.46)*r,p,p+Vector2(.33,.2)*r],color,t*.85)
		"lock":
			ring(c,p-Vector2.DOWN*.26*r,r*.44,color,r*.29)
			box(c,Rect2(p-Vector2(.75,.12)*r,Vector2(1.5,.92)*r),color,r*.19)
		"compass":
			disc(c,p,r,INK)
			disc(c,p,r*.84,WHITE)
			shape(c,p,r,[-.26,-.16,.44,-.79,.26,.16],Color("#ed6045"))
			shape(c,p,r,[.26,.16,-.44,.79,-.26,-.16],INK)
			disc(c,p,r*.12,GOLD)
		"gear":
			for i in 8:
				stroke(c,[p+Vector2.RIGHT.rotated(i*PI*.25)*r*.56,p+Vector2.RIGHT.rotated(i*PI*.25)*r*.84],color,.36*r)
			ring(c,p,.52*r,color,.4*r)


static func crate(c: CanvasItem, p: Vector2, side: float, code: String) -> void:
	var hue: Color = PALETTE[code]
	var rect := Rect2(p-Vector2.ONE*side*.5, Vector2.ONE*side)
	var r := side*.23
	box(c,Rect2(rect.position+Vector2.DOWN*side*.06,rect.size).grow(side*.045),Color("#214056"),r*1.15)
	box(c,rect,hue.darkened(.36),r)
	var top := rect.grow_individual(0,0,0,-side*.08)
	box(c,top,hue.lightened(.47),r)
	box(c,top.grow_individual(side*.025,side*.058,-side*.025,0).grow(-side*.025),hue,r*.86)
	var face := p-Vector2.DOWN*side*.035
	icon(c,code,face+Vector2(0,.03)*side,side*.362,hue.lightened(.62))
	icon(c,code,face,side*.36,Color("#082d48"))


static func platform(c: CanvasItem, p: Vector2, u: float, angle := 0.0) -> void:
	var r := .392*u
	var lower := p+Vector2.DOWN*.045*r
	disc(c,lower+Vector2.DOWN*.07*r,r*1.04,Color(0,.21,.32,.31))
	disc(c,lower,r*1.03,INK)
	disc(c,lower,r*.988,Color("#a95c37"))
	disc(c,p,r*.992,Color("#ce783e"))
	disc(c,p,r*.952,Color("#fff2b4"))
	disc(c,p,r*.90,Color("#db9751"))
	# Individual plank ends follow the circle, including during a turn.
	for k in 7:
		var y1 := -1.0 + 2.0*k/7.0 + .012
		var y2 := -1.0 + 2.0*(k+1)/7.0 - .012
		var pts := PackedVector2Array()
		for j in 18:
			var y := lerpf(y1,y2,(j if j<9 else 17-j)/8.0)
			var x := sqrt(1.0-y*y)*(1.0 if j<9 else -1.0)
			pts.append(p + Vector2(x,y).rotated(angle)*r*.9)
		c.draw_colored_polygon(pts, Color("#ffdb93") if k%2==0 else Color("#ffca7b"))
		for j in [0,1]:
			var y := lerpf(y1,y2,.26+.4*j)
			var span := sqrt(1-y*y)
			var edge: float = (-1 if (k+j)%2==0 else 1)*span*.82
			c.draw_line(p+Vector2(edge,y).rotated(angle)*r*.90,p+Vector2(edge*.47,y).rotated(angle)*r*.90,Color("#ffe9ae"),r*.026,true)
	for i in 4:
		var bolt := p+Vector2.UP.rotated(angle+PI*(.25+.5*i))*r*.8
		disc(c,bolt,r*.049,Color("#c98045"))
		disc(c,bolt-Vector2.DOWN*r*.015,r*.038,Color("#ffe8ab"))


static func socket(c: CanvasItem, p: Vector2, u: float, hue := Color.TRANSPARENT, active := false) -> void:
	disc(c,p+Vector2.DOWN*.007*u,u*.117,Color("#fff3be"))
	disc(c,p,u*.115,Color("#ba7746"))
	disc(c,p+Vector2.DOWN*.009*u,u*.097, Color("#e5a762"))
	if hue.a>0:
		ring(c,p,.104*u,hue,.02*u)
		ring(c,p,.116*u,WHITE,.01*u)
	if active:
		disc(c,p,u*.099,Color("#86f7ca"))
		ring(c,p,.102*u,INK,.012*u)
		ring(c,p,.113*u,WHITE,.012*u)
		disc(c,p,u*.032,Color("#197866"))


static func hub(c: CanvasItem, p: Vector2, u: float) -> void:
	disc(c,p+Vector2.DOWN*.008*u,u*.133,INK)
	disc(c,p,u*.12,Color("#fff9db"))
	disc(c,p,u*.105,Color("#1a5881"))
	disc(c,p-Vector2.DOWN*.009*u,u*.098,Color("#147dac"))
	icon(c,"turn",p-Vector2.DOWN*.006*u,.079*u,WHITE)


static func vessel(c: CanvasItem, p: Vector2, u: float, code: String, dir: Vector2, done := false) -> void:
	var angle := PI*.5 if absf(dir.y)>.5 else 0.0
	var hue: Color = PALETTE[code]
	var hull := [-.103,.128,-.103,-.063,-.08,-.116,-.045,-.15,0,-.179,.045,-.15,.08,-.116,.103,-.063,.103,.128,.082,.163,-.082,.163]
	for i in [-1,1]:
		var stern := p+Vector2(.071*i,.191).rotated(angle)*u
		c.draw_line(stern,stern+Vector2(.034*i,.032).rotated(angle)*u,Color(1,1,1,.55),.008*u,true)
	shape(c,p+Vector2.DOWN*u*.025,u*1.12,hull,Color(0,.19,.32,.32),angle)
	shape(c,p+Vector2.DOWN*u*.006,u*1.075,hull,INK,angle)
	shape(c,p,u,hull,WHITE,angle)
	shape(c,p,u*.88,hull,Color("#b8e2ea"),angle)
	shape(c,p,u,[-.067,-.086,-.043,-.119,0,-.141,.043,-.119,.067,-.086],INK,angle)
	for i in [-1,1]:
		var a := p+Vector2(.052*i,.112).rotated(angle)*u
		stroke(c,[a,a+Vector2(-.032*i,0).rotated(angle)*u],INK,u*.023)
		var b := p+Vector2(.104*i,.045).rotated(angle)*u
		stroke(c,[b,b+Vector2(0,-.088).rotated(angle)*u],hue,u*.022)
	disc(c,p,.092*u,WHITE)
	disc(c,p,.08*u,Color("#11845f") if done else hue)
	icon(c,"check" if done else code,p,.061*u,WHITE if done else INK)
