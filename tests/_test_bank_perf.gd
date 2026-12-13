extends SceneTree
## 统计银行相对整城 / 军火超市的渲染开销量级

func stat(n: Node) -> String:
	var meshes := 0
	var lights := 0
	var labels := 0
	var total := 0
	var stack: Array = [n]
	while not stack.is_empty():
		var c = stack.pop_back()
		total += 1
		if c is MeshInstance3D:
			meshes += 1
		elif c is OmniLight3D:
			lights += 1
		elif c is Label3D:
			labels += 1
		for ch in c.get_children():
			stack.append(ch)
	return "nodes=%d mesh=%d omni=%d label3d=%d" % [total, meshes, lights, labels]

func _initialize() -> void:
	var city: Node = load("res://main.tscn").instantiate()
	root.add_child(city)
	for i in 8:
		await process_frame
	print("CITY ", stat(city))
	var bank: Node = city.get("bank")
	var shop: Node = city.get("shop")
	if bank != null:
		print("BANK ", stat(bank))
	if shop != null:
		print("SHOP ", stat(shop))
	print("PERF_END")
	quit()
