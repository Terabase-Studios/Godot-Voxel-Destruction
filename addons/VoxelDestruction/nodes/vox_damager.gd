@tool
@icon("vox_damager.svg")
extends Node3D
class_name VoxDamager
## Damages any [VoxObject] within range of its [VoxWeapon]

@export var weapon: VoxWeapon: ## Dictates how each material tier is damaged
	set(value):
		if weapon and weapon.changed.is_connected(_update_debug_visibility):
			weapon.changed.disconnect(_update_debug_visibility)
		value.changed.connect(_update_debug_visibility)
		weapon = value
@export_flags_3d_physics var collision_mask := 1 ## Physics layers that can be damaged

var _hit_pending := false


func hit() -> void:
	_hit_pending = true


func _physics_process(_delta: float) -> void:
	if not _hit_pending:
		return

	_hit_pending = false
	_hit_physics()


func _hit_physics() -> void:
	if not weapon:
		push_warning("VoxDamager needs a VoxWeapon resource")
		return

	var sphere := SphereShape3D.new()
	sphere.radius = weapon.get_max_radius()
	if sphere.radius <= 0.0:
		return

	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = sphere
	query.transform = Transform3D(Basis.IDENTITY, global_position)
	query.collision_mask = collision_mask

	var hit_chunks: Dictionary[VoxObject, Dictionary] = {}

	for result: Dictionary in get_world_3d().direct_space_state.intersect_shape(query, 4096):
		var vox := instance_from_id(result["collider_id"]) as VoxObject
		var body: RID = result["rid"]
		if not vox or not vox._body_to_chunk.has(body):
			continue

		if not hit_chunks.has(vox):
			hit_chunks[vox] = {}

		hit_chunks[vox][vox._body_to_chunk[body]] = true

	for vox: VoxObject in hit_chunks:
		for chunk: Vector3i in hit_chunks[vox]:
			vox.queue_damage_chunk(chunk, weapon, global_position)


#region Debug
# Index 0 is tier 1 (purple), index 6 is tier 7 (red)
const DEBUG_COLORS: Array[Color] = [
	Color.PURPLE, Color.INDIGO, Color.BLUE, Color.GREEN,
	Color.YELLOW, Color.ORANGE, Color.RED,
]

## Shows the damage radius of each tier
@export var debug_show_radiuses := false:
	set(value):
		debug_show_radiuses = value
		_update_debug_visibility()

## See the wireframe over everything.
@export var debug_xray := false:
	set(value):
		debug_xray = value
		_update_debug_material()

var _debug_mesh: MeshInstance3D


func _ready() -> void:
	call_deferred("_update_debug_visibility")
	if weapon and not weapon.changed.is_connected(_update_debug_visibility):
		weapon.changed.connect(_update_debug_visibility)



func _process(_delta: float) -> void:
	# Only update position, never rebuild geometry.
	if _debug_mesh and debug_show_radiuses:
		_debug_mesh.global_position = global_position


func _update_debug_visibility() -> void:
	if not is_inside_tree():
		return

	if debug_show_radiuses:
		_draw_debug()

	if _debug_mesh:
		_debug_mesh.visible = debug_show_radiuses


func _update_debug_material() -> void:
	if not _debug_mesh:
		return

	var material := _debug_mesh.material_override as StandardMaterial3D
	material.no_depth_test = debug_xray


func _draw_debug() -> void:
	if not _debug_mesh:
		var material := StandardMaterial3D.new()
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.vertex_color_use_as_albedo = true
		material.no_depth_test = debug_xray

		_debug_mesh = MeshInstance3D.new()
		_debug_mesh.mesh = ImmediateMesh.new()
		_debug_mesh.material_override = material
		_debug_mesh.top_level = true
		add_child(_debug_mesh, false, Node.INTERNAL_MODE_BACK)

	_debug_mesh.visible = debug_show_radiuses
	_debug_mesh.global_position = global_position

	var mesh := _debug_mesh.mesh as ImmediateMesh
	mesh.clear_surfaces()

	if not weapon or weapon.get_max_radius() <= 0.0:
		return

	mesh.surface_begin(Mesh.PRIMITIVE_LINES)

	for tier in DEBUG_COLORS.size():
		var radius := weapon.get_radius(tier)
		if radius <= 0.0:
			continue

		mesh.surface_set_color(DEBUG_COLORS[tier])

		for i in 48:
			var a := TAU * i / 48.0
			var b := TAU * (i + 1) / 48.0

			for point in [
				Vector3(cos(a), sin(a), 0), Vector3(cos(b), sin(b), 0),
				Vector3(cos(a), 0, sin(a)), Vector3(cos(b), 0, sin(b)),
				Vector3(0, cos(a), sin(a)), Vector3(0, cos(b), sin(b)),
			]:
				mesh.surface_add_vertex(point * radius)

	mesh.surface_end()
#endregion
