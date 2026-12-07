extends RefCounted
## 网格寻路：场景由代码生成，障碍物已知，直接用 AStarGrid2D

var astar := AStarGrid2D.new()
var cell: float = 0.5
var origin_x: float = 0.0
var origin_z: float = 0.0
var cols: int = 0
var rows: int = 0

func setup(size_x: float, size_z: float, cell_size: float) -> void:
	cell = cell_size
	origin_x = -size_x * 0.5
	origin_z = -size_z * 0.5
	cols = int(ceil(size_x / cell))
	rows = int(ceil(size_z / cell))
	astar.region = Rect2i(0, 0, cols, rows)
	astar.cell_size = Vector2(cell, cell)
	astar.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	astar.default_compute_heuristic = AStarGrid2D.HEURISTIC_OCTILE
	astar.default_estimate_heuristic = AStarGrid2D.HEURISTIC_OCTILE
	astar.update()

func to_cell(pos: Vector3) -> Vector2i:
	return Vector2i(
		clampi(int(floor((pos.x - origin_x) / cell)), 0, cols - 1),
		clampi(int(floor((pos.z - origin_z) / cell)), 0, rows - 1))

func to_world(c: Vector2i, y: float = 0.0) -> Vector3:
	return Vector3(origin_x + (c.x + 0.5) * cell, y, origin_z + (c.y + 0.5) * cell)

func is_free_world(pos: Vector3) -> bool:
	var c := to_cell(pos)
	return not astar.is_point_solid(c)

func block_rect(cx: float, cz: float, sx: float, sz: float, margin: float = 0.3) -> void:
	var x0 := int(floor((cx - sx * 0.5 - margin - origin_x) / cell))
	var x1 := int(floor((cx + sx * 0.5 + margin - origin_x) / cell))
	var z0 := int(floor((cz - sz * 0.5 - margin - origin_z) / cell))
	var z1 := int(floor((cz + sz * 0.5 + margin - origin_z) / cell))
	for ix in range(maxi(x0, 0), mini(x1 + 1, cols)):
		for iz in range(maxi(z0, 0), mini(z1 + 1, rows)):
			astar.set_point_solid(Vector2i(ix, iz), true)

func block_circle(cx: float, cz: float, radius: float) -> void:
	block_rect(cx, cz, radius * 2.0, radius * 2.0, 0.1)

func nearest_free(c: Vector2i) -> Vector2i:
	if not astar.is_point_solid(c):
		return c
	for r in range(1, 24):
		for dx in range(-r, r + 1):
			for dz in range(-r, r + 1):
				if absi(dx) != r and absi(dz) != r:
					continue
				var p := Vector2i(c.x + dx, c.y + dz)
				if p.x < 0 or p.y < 0 or p.x >= cols or p.y >= rows:
					continue
				if not astar.is_point_solid(p):
					return p
	return c

## 返回世界坐标路径点（不含起点）
func find_path(from: Vector3, to: Vector3) -> PackedVector3Array:
	var a := nearest_free(to_cell(from))
	var b := nearest_free(to_cell(to))
	var pts := astar.get_point_path(a, b)
	var out := PackedVector3Array()
	for p in pts:
		out.append(Vector3(origin_x + p.x + cell * 0.5, 0.0, origin_z + p.y + cell * 0.5))
	return out

## 在 from 周围 radius 内找一个对 target 没有视线（胸高）的可站立点
func find_hidden_point(from: Vector3, target: Vector3, radius: float, space: PhysicsDirectSpaceState3D, rng: RandomNumberGenerator) -> Vector3:
	var best := Vector3.ZERO
	var best_score := -INF
	for i in range(28):
		var ang := rng.randf() * TAU
		var dist := rng.randf_range(1.5, radius)
		var p := from + Vector3(cos(ang) * dist, 0.0, sin(ang) * dist)
		if not is_free_world(p):
			continue
		var q := PhysicsRayQueryParameters3D.create(p + Vector3(0, 1.0, 0), target)
		var hit := space.intersect_ray(q)
		var hidden := not hit.is_empty()
		var score := 0.0
		if hidden:
			score += 10.0
		score -= dist * 0.25
		score -= p.distance_to(target) * 0.08
		# 离目标太近的不要
		if p.distance_to(target) < 5.0:
			score -= 20.0
		if score > best_score:
			best_score = score
			best = p
	return best
