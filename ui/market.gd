extends RefCounted
## Two offers per spread keep every action inside a thumb-sized target.
const E = preload("res://core/economy.gd")
const Commerce = preload("res://core/commerce.gd")
const Progress = preload("res://core/progress.gd")
const Art = preload("res://ui/art.gd")
const Locale = preload("res://core/locale.gd")
const TABS := ["TOP_PICKS","UNIT_GEMS","UNIT_GOLD","BOOST_TAB","THEME_TAB","REMOVE_TAB","FREE_TAB"]
const ITEMS := [
	["diamonds60","gold1500","removeads","diamonds150"],
	["diamonds20","diamonds60","diamonds150","diamonds400"],
	["gold500","gold1500","gold4000"],
	["undo","compass"],[],
	["removeads"],["gems","gold","undo","compass"]
]
var g
var p: Progress
var shop: Commerce
var tab := 0
var spread := 0
var preview := ""
var quoted := ""
var product := ""
var kind := ""
var origin := "menu"
var _last := []
var _notice := ""
var _reserved := 0.0
var _before := ""
var _unlock_at := 0


func bind_game(game) -> void:
	g = game
	shop = g.commerce
	p = g.progress
	_last = _counts()


func _counts() -> Array:
	return [p.wallet.gold,p.wallet.gems,p.wallet.undo,p.compasses(),p.wallet.no_ads]


func t(key: String, args: Dictionary={}) -> String:
	return Locale.text(key,args)


func reserve(key: String) -> void:
	# A loaded banner waits for the next navigation. No layout jump on load.
	if _before!=key or shop.banner_ratio==0:
		_reserved = 0
		if key in ["menu","market","levels","port"] and shop.online and shop.automatic() and shop.banner_ratio>0:
			var h: float = ceilf(g.size.y*shop.banner_ratio)+16
			if g._area.size.y-h>=685:
				_reserved = h
	_before = key
	if _reserved>0 and g._area.size.y-_reserved<685:
		_reserved = 0
	g._area.size.y -= _reserved
	shop.banner(_reserved>0)


func balances(x: float,y: float,w: float) -> void:
	var half := (w-7)*.5
	for i in 2:
		var item := "gold" if i==0 else "gems"
		var left := x+i*(half+7)
		g._card(Rect2(left,y,half,35),Art.INK,17)
		_emblem(item,Vector2(left+20,y+17),12,false)
		var label: Label = g._label("Count"+item,Rect2(left+35,y,half-43,35),str(p.wallet[item]),17,Art.WHITE)
		label.accessibility_name = t("UNIT_"+item.to_upper())+" "+label.text


func _emblem(item: String,at: Vector2,r: float,big: bool) -> void:
	var icon := Control.new()
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon.position = at
	g._page.add_child(icon)
	icon.draw.connect(_paint.bind(icon,item,r,big))


func _paint(c: Control,item: String,r: float,big: bool) -> void:
	var z := Vector2.ZERO
	if big:
		Art.disc(c,z,r*1.46,Color("#c4f6ed"))
		Art.ring(c,z,r*1.38,Art.WHITE,2)
		Art.gleam(c,Vector2(.98,-.93)*r,r*.23,Art.GOLD)
		Art.gleam(c,Vector2(-1.13,.57)*r,r*.17,Art.WHITE)
	if E.SEAS.has(item):
		var palette: Array = E.SEAS[item]
		for i in 4:
			Art.box(c,Rect2(-r*1.18,r*(i*.48-.96),r*2.36,r*.5),Color(palette[1+i]),3)
		Art.disc(c,Vector2(.49,-.59)*r,r*.25,Art.WHITE)
		Art.shape(c,z,r,[-.8,.18,.66,.18,.39,.49,-.54,.49],Art.INK)
		Art.shape(c,z,r,[-.1,-.77,-.1,.06,-.8,.06],Art.WHITE)
		Art.shape(c,z,r,[0,-.56,.57,.06,0,.06],Art.GOLD)
		Art.stroke(c,[Vector2(-.77,.72)*r,Vector2(.43,.72)*r],Art.WHITE,2)
		return
	if big and item in ["gems","gold","removeads"]:
		Art.box(c,Rect2(-r,-.85*r,r*2,1.79*r),Color("#c06d32"),r*.27,Art.INK,3)
		for i in [-1,1]:
			Art.box(c,Rect2(r*(i*.64-.12),-.75*r,r*.24,1.57*r),Art.GOLD,3)
		Art.stroke(c,[Vector2(-r,-.08*r),Vector2(r,-.08*r)],Art.INK,4)
		r *= .73
	if item=="gems":
		Art.shape(c,z,r*1.09,[-1,-.24,-.56,-.8,.56,-.8,1,-.24,0,.92],Art.INK)
		Art.shape(c,z,r,[-1,-.24,-.56,-.8,.56,-.8,1,-.24,0,.92],Color("#26bfff"))
		Art.shape(c,z,r,[0,.92,.39,-.24,1,-.24],Color("#3271e9"))
		Art.shape(c,z,r,[-.55,-.8,.55,-.8,.39,-.24,-1,-.24],Color("#b1ffff"))
		Art.shape(c,z,r,[-.55,-.8,.05,-.8,-.42,-.24,-1,-.24],Color.WHITE)
	else:
		Art.disc(c,z,r*1.06,Art.INK)
		Art.disc(c,z,r*.95,Art.GOLD if item=="gold" else Color("#117a99"))
		Art.ring(c,z,r*.75,Color("#e89318") if item=="gold" else Art.WHITE,r*.09)
		if item=="gold":
			Art.gleam(c,z,r*.58,Art.WHITE)
		elif item=="removeads":
			Art.icon(c,"check",z,.51*r,Art.WHITE)
		else:
			Art.icon(c,item,z,.54*r,Art.WHITE)


func open() -> void:
	origin = "menu"
	_select(0)


func boost(which: String) -> void:
	_notice = ""
	origin = g.screen
	kind = which
	shop.notice = ""
	_dialog()


func _select(index: int,page:=0) -> void:
	tab = index
	if tab==6:
		shop.sync_rewards()
	spread = page
	preview = ""
	shop.notice = ""
	_notice = ""
	_market()


func back() -> void:
	if g.screen=="confirm":
		_market()
	elif g.screen=="market" and origin!="menu":
		_dialog()
	elif origin=="result":
		g._result()
	elif origin=="game":
		g._game()
	else:
		g.show_menu()


func render() -> void:
	match g.screen:
		"market": _market()
		"boost": _dialog()
		"confirm": _confirm()


func sync() -> void:
	var delta := _counts()!=_last
	_last = _counts()
	if g.screen in ["market","boost","confirm"]:
		render()
	elif _reserved>0 and shop.banner_ratio==0:
		g._relayout()
	elif delta and g.screen in ["menu","port"]:
		g._relayout()
	if delta and shop.notice in ["EARNED","DELIVERED","RESTORED_ADS"]:
		_celebrate()


func _celebrate() -> void:
	g._sounds.play("repair")
	if p.reduced:
		return
	for key in ["Countgold","Countgems","Info","BoostTitle"]:
		var node: Control = g._page.get_node_or_null(key)
		if node:
			node.pivot_offset = node.size*.5
			node.scale = Vector2(.82,.82)
			node.create_tween().tween_property(node,"scale",Vector2.ONE,.38).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


func _market() -> void:
	g._new_page("market")
	var w: float = g._area.size.x
	var h: float = g._area.size.y
	g._button("Back",Rect2(13,11,55,55),"","back",back)
	balances(79,19,w-92)
	var scale := (w-30)/4
	for i in TABS.size():
		var wide := (w-30)/3 if i>=4 else scale
		var x := 15+(i%4)*wide
		g._button("Tab%d"%i,Rect2(x,76+56*int(i>=4),wide-4,49),t(TABS[i]),"",_select.bind(i),"gold" if i==tab else "sea",15)
	var entries: Array = E.SEAS.keys() if tab==4 else ITEMS[tab]
	var pages := ceili(entries.size()*.5)
	var y := 200.0
	var step := minf(195,(h-368)*.5)
	if preview!="":
		g._water.theme_id = preview
	var deck := step*2-7
	g._card(Rect2(11,y-7,w-22,deck+10),Color("#79492e"),20)
	for i in 2:
		var n := spread*2+i
		if n<entries.size():
			_card(entries[n],i,y+step*i,step-12,w)
		elif tab==5:
			g._card(Rect2(17,y+step,w-34,step-12),Color("#fff3cf"),16)
			g._label("Benefits",Rect2(26,y+step+3,w-52,step-19),t("NO_ADS_NOTE"),16,Art.INK,Art.BOLD,true)
		else:
			_sample(y+step,step-12,w)
	var by := y+deck+13
	if pages>1:
		for i in 2:
			var direction := -1 if i==0 else 1
			var b: Button = g._button("Page%d"%i,Rect2(15 if i==0 else w-81,by,66,48),"‹" if i==0 else "›","",_select.bind(tab,(spread+pages+direction)%pages),"light",28)
			b.accessibility_name = t("PREV_TAB" if i==0 else "NEXT_TAB")
		g._label("Page",Rect2(85,by,w-170,48),"%d  /  %d"%[spread+1,pages],17,Art.WHITE)
	else:
		g._label("Section",Rect2(12,by,w-24,48),t(TABS[tab]),18,Art.WHITE)
	var message := _message()
	g._label("Info",Rect2(14,by+52,w-28,h-by-128),message,14,Art.WHITE,Art.BOLD,true)
	g._button("Restore",Rect2(13,h-68,w-126,53),t("RESTORE"),"",shop.restore,"sea",16).disabled = not shop.online or shop.buying!=""
	g._button("Reload",Rect2(w-104,h-68,91,53),t("FETCH"),"",shop.retry,"light",15).disabled = not shop.native and shop._owed.is_empty()
	g.timing.mark("ui_end")
	_last = _counts()


func _sample(y: float,h: float,w: float) -> void:
	var rect := Rect2(17,y,w-34,h)
	g._card(rect,Color("#08405e"),16)
	if tab==4:
		var sea: String = preview if preview!="" else p.wallet.sea
		_emblem(sea,Vector2(w*.5,y+h*.39),minf(h*.24,39),true)
		g._label("Now",Rect2(24,y+h*.73,w-48,h*.24),t("SEA_"+sea.to_upper()),16,Art.WHITE)
	else:
		g._label("Tip",rect.grow(-14),t("SHOP_MESSAGE"),16,Art.WHITE,Art.BOLD,true)


func _message() -> String:
	if not shop._owed.is_empty() or _notice=="SAVE_FAILED":
		return g._save_message("SAVE_LATER")
	if _notice!="":
		return t(_notice)
	if shop.notice!="":
		return t(shop.notice)
	return t("SHOP_MESSAGE" if shop.online else "NO_NET")


func _card(id: String,i: int,y: float,h: float,w: float) -> void:
	var real := E.PACKS.has(id)
	var item: String = E.PACKS[id][0] if real else id
	var count: int = E.PACKS[id][1] if real else E.REWARDS.get(id,1)
	var sea := E.SEAS.has(id)
	var title := ""
	var sub := ""
	var act := ""
	var click: Callable
	var disable := false
	if sea:
		title = t("SEA_"+id.to_upper())
		sub = t("PERMANENT")
		act = t("APPLIED" if id==p.wallet.sea else "EQUIP")
		disable = id==p.wallet.sea
		if not p.wallet.owned.has(id):
			act = str(E.SEAS[id][0])+" "+t("UNIT_GOLD")
			disable = p.wallet.gold<E.SEAS[id][0]
			if disable:
				sub = t("NEED_GOLD",{"n":E.SEAS[id][0]-p.wallet.gold})
		click = _equip.bind(id)
	else:
		title = t("NO_ADS") if id=="removeads" else "+"+str(count)+" "+t("ONE_GEM" if item=="gems" and count==1 else "UNIT_"+item.to_upper())
		if real:
			sub = t("PAID_ONCE" if id=="removeads" else "FOR_USE")
			disable = not shop.purchasable(id)
			act = shop.prices.get(id,t("QUOTE_MISSING"))
			if shop.pending.has(id):
				act = t("ASK_PENDING")
			if id=="removeads" and p.wallet.no_ads:
				act = t("ACQUIRED")
			click = _quote.bind(id,act)
		elif tab==6:
			sub = t("FREE_TAB")
			disable = not shop.ready_for(id)
			act = ad_text(id)
			click = shop.show_ad.bind(id)
		else:
			sub = _owned(id)+" · "+t("COST_GEM",{"n":E.BOOST_COST})
			disable = p.wallet.gems<E.BOOST_COST
			act = _boost_text()
			click = _buy_boost.bind(id)
	var marked := preview==id
	g._card(Rect2(17,y,w-34,h),Color("#fff3cc") if marked else Art.WHITE,15)
	var left := 102.0
	var room := w-left-31
	_emblem("removeads" if id=="removeads" else item,Vector2(60,y+h*(.34 if sea else .5)),minf(26,h*.22),true)
	g._label("Offer%d"%i,Rect2(left,y+3,room,(h-56)*.54),title,20)
	g._label("Detail%d"%i,Rect2(left,y+(h-56)*.51,room,(h-56)*.43),sub,15,Color("#176170"),Art.BOLD)
	if sea:
		g._button("Preview%d"%i,Rect2(24,y+h-57,room*.5+31,48),t("SAMPLE"),"",_preview.bind(id),"sea",14)
		left = room*.5+60
		room = w-left-25
	var b: Button = g._button("OfferBuy%d"%i,Rect2(left,y+h-57,room,48),act,"",click,"done" if tab==6 else "gold",16)
	b.disabled = disable
	b.accessibility_name = title+" · "+act


func _preview(id: String) -> void:
	preview = "" if preview==id else id
	_market()


func _equip(id: String) -> void:
	var ok := p.sea(id)
	_notice = "" if ok else "SAVE_FAILED"
	preview = ""
	_market()
	if ok:
		_celebrate()


func ad_text(id: String) -> String:
	if not shop.online:
		return t("AD_OFFLINE")
	if shop.ready_for(id):
		return t("VIEW_AD")
	return t({"loading":"AD_BUSY","retrying":"AD_RETRY","showing":"AD_PLAY","ready":"AD_PAUSE"}.get(shop.states.get(id,""),"AD_UNREADY"))


func _owned(which: String) -> String:
	return t("OWNED_NUM",{"n":p.compasses() if which=="compass" else p.wallet.undo})


func _boost_text() -> String:
	if p.wallet.gems<E.BOOST_COST:
		return t("ONE_SHORT" if p.wallet.gems==E.BOOST_COST-1 else "NEED_GEMS",{"n":E.BOOST_COST-p.wallet.gems})
	return t("BOOST_PRICE",{"n":E.BOOST_COST})


func _buy_boost(which: String) -> void:
	if _unlock_at>Time.get_ticks_msec():
		return
	_unlock_at = Time.get_ticks_msec()+450
	var ok := p.boost(which)
	_notice = "" if ok else "SAVE_FAILED"
	shop.notice = "DELIVERED" if ok else ""
	render()
	if ok:
		_celebrate()


func _dialog() -> void:
	g._new_page("boost")
	var w: float = g._area.size.x
	var y: float = (g._area.size.y-470)*.5
	g._card(Rect2(20,y,w-40,470))
	balances(38,y+16,w-76)
	g._label("BoostTitle",Rect2(34,y+57,w-68,44),"+1 "+t("UNIT_"+kind.to_upper()),22)
	g._label("Left",Rect2(35,y+103,w-70,30),_owned(kind)+" · "+t("COST_GEM",{"n":E.BOOST_COST}),17)
	g._button("BuyBoost",Rect2(37,y+143,w-74,55),_boost_text(),"",_buy_boost.bind(kind),"gold",17).disabled = p.wallet.gems<E.BOOST_COST
	g._button("Reward",Rect2(37,y+209,w-74,55),ad_text(kind),"",shop.show_ad.bind(kind),"done",17).disabled = not shop.ready_for(kind)
	g._button("Diamonds",Rect2(37,y+275,w-74,55),t("GET_GEMS"),"",_select.bind(1),"sea",17)
	g._label("Info",Rect2(33,y+337,w-66,54),_message(),14,Art.INK,Art.BOLD,true)
	g._button("Close",Rect2(37,y+397,w-74,55),t("CLOSE_PANEL"),"",back)


func _quote(sku: String,price: String) -> void:
	if shop.purchasable(sku) and shop.prices[sku]==price:
		product = sku
		quoted = price
		_confirm()


func _confirm() -> void:
	g._new_page("confirm")
	var w: float = g._area.size.x
	var y: float = (g._area.size.y-394)*.5
	g._card(Rect2(20,y,w-40,394))
	g._label("ConfirmTitle",Rect2(29,y+12,w-58,49),t("CONFIRM_TITLE"),21)
	var pack: Array = E.PACKS[product]
	var name := t("NO_ADS") if product=="removeads" else str(pack[1])+" "+t("UNIT_"+pack[0].to_upper())
	g._label("Summary",Rect2(31,y+64,w-62,42),name+" · "+quoted,20)
	g._label("Detail",Rect2(33,y+106,w-66,125),t("NO_ADS_NOTE" if product=="removeads" else "FOR_USE"),16,Art.INK,Art.BOLD,true)
	g._button("Pay",Rect2(34,y+242,w-68,60),t("APP_PAY"),"",_pay,"gold",18).disabled = not shop.purchasable(product) or quoted!=shop.prices.get(product,"")
	g._button("Cancel",Rect2(34,y+315,w-68,57),t("CANCEL"),"",back)


func _pay() -> void:
	shop.purchase(product,quoted)
	_market()
