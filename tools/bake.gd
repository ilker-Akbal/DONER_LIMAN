extends SceneTree
## Run with the Godot CLI (GPU enabled) when the vector art changes.
## The transparent sheet keeps expensive geometry out of per-frame board draws.
const Art = preload("res://ui/art.gd")
var canvas: Node2D

func _initialize() -> void:
	_bake.call_deferred()


func _bake() -> void:
	var viewport := SubViewport.new()
	viewport.size = Vector2i(1856,1024)
	viewport.transparent_bg = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	root.add_child(viewport)
	canvas = Node2D.new()
	viewport.add_child(canvas)
	canvas.draw.connect(_paint)
	await RenderingServer.frame_post_draw
	var img := viewport.get_texture().get_image()
	img.fix_alpha_edges()
	var result := img.save_png("res://assets/board.png")
	print("Board sheet ",img.get_size()," ",error_string(result))
	quit(result)


func _paint() -> void:
	Art.platform(canvas,Vector2(448,448),1000)
	Art.hub(canvas,Vector2(448,448),1000)
	for n in 2:
		Art.socket(canvas,Vector2(1024+256*n,896),930,Color.TRANSPARENT,n==1)
	for i in 4:
		var code := "ABCD"[i]
		for j in 4:
			Art.vessel(canvas,Vector2(992+192*j,96+192*i),400,code,Vector2.RIGHT if j%2==0 else Vector2.UP,j>=2)
		Art.crate(canvas,Vector2(1760,96+192*i),152,code)
