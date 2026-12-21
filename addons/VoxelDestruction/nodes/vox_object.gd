@tool
@icon("vox_object.svg")
extends MeshInstance3D
class_name VoxObject

@export var vox_resource: VoxResource:
	set(value):
		vox_resource = value
		if Engine.is_editor_hint():
			call_deferred("_setup", vox_resource)

## One material per palette color.
@export var materials: Dictionary[Color, VoxMaterial] = {}:
	set(value):
		materials = value
		# A saved scene assigns this after vox_resource, so refresh here.
		for mat: VoxMaterial in materials.values():
			if mat and not mat.changed.is_connected(_update_palette_textures):
				mat.changed.connect(_update_palette_textures)
		_update_palette_textures()

@export_storage var vox_cache: VoxCache


#region QUEUES
var damage_queue: Dictionary[Vector3i, Dictionary]
var collision_queue: Dictionary[Vector3i, bool]
var rendering_queue: Dictionary[Vector3i, bool]
#endregion


func _ready() -> void:
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_ensure_shadow_proxy()
	_apply_debug_visibility()
	if Engine.is_editor_hint() or vox_resource == null:
		return
	_setup(vox_resource)


func _setup(value: VoxResource):
	if _swapping_resource:
		return
	_owns_resource = false
	# This stuff ALWAYS happens
	if value:
		_sync_materials()
		_generate_gpu_data(true if Engine.is_editor_hint() else false)
	else:
		_clear_gpu_data()
	_invalidate_debug()
	# This stuff ONLY happens DURING RUNTIME
	if not Engine.is_editor_hint():
		if not is_instance_valid(vox_cache):
			push_warning("[VD ADDON][VoxelObject][%s]: No VoxCache found! Instantiation time greatly increased." % name)
		if value:
			_generate_collision()
		else:
			_clear_collision()
	# This stuff ONLY happens if IN the editor
	else:
		if value:
			vox_cache = VoxCache.new()
			vox_cache.voxel_texture = _voxel_texture
			vox_cache.chunk_index_texture = _chunk_index_texture
			_cache_collision()
		else:
			vox_cache = null

# Keeps existing materials, adds missing ones and drops unused colors.
func _sync_materials() -> void:
	var synced: Dictionary[Color, VoxMaterial] = {}
	for color in vox_resource.color_pallet:
		var mat: VoxMaterial = materials.get(color)
		synced[color] = mat if mat else VoxMaterial.new()
	materials = synced


#region DESTRUCTION
var _owns_resource := false
var _swapping_resource := false


func queue_damage_chunk(chunk_index: Vector3i, weapon: VoxWeapon, global_hit_position: Vector3) -> void:
	# Hit position in this chunk's voxel coordinates.
	var center := (to_local(global_hit_position) - _get_chunk_offset(chunk_index)) / vox_resource.voxel_scale
	damage_queue[chunk_index] = {
		"weapon": weapon,
		"center": center
	}


func _damage_chunk(chunk_index: Vector3i, weapon: VoxWeapon, center: Vector3) -> void:
	if vox_resource == null or not vox_resource.chunks.has(chunk_index):
		return

	var size: int = vox_resource.chunk_size

	# Voxel id -> squared damage radius. -1 means this id can't be damaged.
	var radius_sq := PackedFloat32Array()
	radius_sq.resize(256)
	radius_sq.fill(-1.0)
	var max_radius := 0.0
	var colors := vox_resource.color_pallet
	for i in mini(colors.size(), 255):
		var mat: VoxMaterial = materials.get(colors[i])
		var radius: float = weapon.get_radius(mat.tier if mat else 3)
		if radius > 0.0:
			radius_sq[i + 1] = radius * radius
			max_radius = maxf(max_radius, radius)
	if max_radius <= 0.0:
		return


	# World-space size of one voxel per axis, so node scale is respected.
	var step := global_basis.get_scale().abs() * vox_resource.voxel_scale
	var max_sq := max_radius * max_radius

	# Voxel x is inside the sphere if its CENTER (x + 0.5) is.
	var c := center - Vector3.ONE * 0.5
	var reach := Vector3.ONE * max_radius / step
	var lo := Vector3i((c - reach).ceil()).clampi(0, size)
	var hi := Vector3i((c + reach).floor()).clampi(-1, size - 1)

	var data: PackedByteArray = vox_resource.chunks[chunk_index]
	var removed := 0

	for z in range(lo.z, hi.z + 1):
		var dz := (z - c.z) * step.z
		for y in range(lo.y, hi.y + 1):
			var dy := (y - c.y) * step.y
			var yz_sq := dy * dy + dz * dz
			if yz_sq > max_sq:
				continue
			# Only walk the part of this row that is inside the sphere.
			var half := sqrt(max_sq - yz_sq) / step.x
			var row := y * size + z * size * size
			for x in range(maxi(lo.x, ceili(c.x - half)), mini(hi.x, floori(c.x + half)) + 1):
				var id := data[row + x]
				if id == 0:
					continue
				var dx := (x - c.x) * step.x
				if dx * dx + yz_sq <= radius_sq[id]:
					data[row + x] = 0
					removed += 1

	if removed == 0:
		return

	_make_resource_unique()
	if data.count(0) == data.size():
		vox_resource.chunks.erase(chunk_index)
	else:
		vox_resource.chunks[chunk_index] = data
	queue_chunk_regeneration(chunk_index)


# VoxResources are shared between instances, so copy before the first edit.
func _make_resource_unique() -> void:
	if _owns_resource:
		return
	var copy := vox_resource.duplicate() as VoxResource
	copy.chunks = vox_resource.chunks.duplicate()
	_swapping_resource = true # Skip the full rebuild in the setter.
	vox_resource = copy
	_swapping_resource = false
	_owns_resource = true
	_unshare_voxel_texture()


# The cached voxel texture is shared between instances, so give this one a private copy.
# Runs once, on the first edit. Nothing has been modified yet, so every chunk that has
# a layer still exists in vox_resource.chunks.
func _unshare_voxel_texture() -> void:
	if not _texture_shared:
		return
	var size := vox_resource.chunk_size
	var images: Array[Image] = []
	images.resize(_chunk_to_layer.size())
	for chunk_position: Vector3i in _chunk_to_layer:
		images[_chunk_to_layer[chunk_position]] = Image.create_from_data(size, size * size, false, Image.FORMAT_R8, vox_resource.chunks[chunk_position])
	var tex := Texture2DArray.new()
	if tex.create_from_images(images) != OK:
		return
	_voxel_texture = tex
	_texture_shared = false
	_set_shader_param("voxel_chunks", tex)

## Queue the regeneration of a chunk, run after updating vox_resource directly.
func queue_chunk_regeneration(chunk_index: Vector3i):
	collision_queue[chunk_index] = true
	rendering_queue[chunk_index] = true
#endregion


#region COLLISION HANDLING
@export_group("Collision")
## The factor by which the voxel chunk is simplified. [br]
## Higher values reduce detail and geometry for better performance. [br]
## Limited by [member VoxResource.chunk_size], the bigger the chunk size, [br]
## the more things may be simplified.
@export_range(1, 16, 1, "or_greater") var simplification_factor: int = 2:
	set(value):
		if vox_resource == null:
			simplification_factor = value
			return
		var size: int = vox_resource.chunk_size
		value = clampi(value, 1, maxi(size / 4, 1))
		while size % value != 0:
			value += 1 if value > simplification_factor else -1
		simplification_factor = value
		_invalidate_debug()
		if not Engine.is_editor_hint():
			_generate_collision()
		else:
			_cache_collision()

@export_flags_3d_physics var collision_layer: int = 1 ## See [member CollisionObject3D.collision_layer].
@export_flags_3d_physics var collision_mask: int = 1 ## See [member CollisionObject3D.collision_mask].

var _chunk_to_body: Dictionary[Vector3i, RID] = {}
var _body_to_chunk: Dictionary[RID, Vector3i] = {}
var _chunk_to_shapes: Dictionary[Vector3i, Array] = {} # Array of shape RIDs


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_ENTER_WORLD:
			set_notify_transform(true)
			var space := get_world_3d().space
			for body: RID in _chunk_to_body.values():
				PhysicsServer3D.body_set_state(body, PhysicsServer3D.BODY_STATE_TRANSFORM, global_transform)
				PhysicsServer3D.body_set_space(body, space)
		NOTIFICATION_EXIT_WORLD:
			for body: RID in _chunk_to_body.values():
				PhysicsServer3D.body_set_space(body, RID())
		NOTIFICATION_TRANSFORM_CHANGED:
			for body: RID in _chunk_to_body.values():
				PhysicsServer3D.body_set_state(body, PhysicsServer3D.BODY_STATE_TRANSFORM, global_transform)
		NOTIFICATION_PREDELETE:
			_clear_collision()
			if is_instance_valid(_shadow_proxy):
				_shadow_proxy.free()


func _cache_collision():
	if vox_resource == null:
		push_error("[VD ADDON][VoxelObject][%s]: No VoxResource provided." % name)
		return

	for chunk_pos: Vector3i in vox_resource.chunks.keys():
		var data := _compute_chunk_collision(chunk_pos)
		if data.is_empty():
			continue
		vox_cache.collision_data[chunk_pos] = data


func _generate_collision() -> void:
	if vox_resource == null:
		push_error("[VD ADDON][VoxelObject][%s]: No VoxResource provided." % name)
		return

	_clear_collision()
	for chunk_pos: Vector3i in vox_resource.chunks.keys():
		collision_queue[chunk_pos] = true


# Largest usable factor <= simplification_factor that divides the chunk evenly.
func _get_effective_factor() -> int:
	var size: int = vox_resource.chunk_size
	var factor := clampi(simplification_factor, 1, maxi(size / 4, 1))
	while size % factor != 0:
		factor -= 1
	return factor


func _get_chunk_offset(chunk_position: Vector3i) -> Vector3:
	return Vector3(chunk_position * vox_resource.chunk_size) * vox_resource.voxel_scale - (vox_resource.global_size / 2)


# Computes the simplified collision boxes for one chunk, in this node's local space.
# Shared by the physics bodies and the debug view so they can never disagree.
# Returns {} if the chunk has no solid voxels.
func _compute_chunk_collision(chunk_position: Vector3i) -> Dictionary:
	if not vox_resource.chunks.has(chunk_position):
		return {}

	var size: int = vox_resource.chunk_size
	var factor := _get_effective_factor()
	var cell_size: float = vox_resource.voxel_scale * factor
	var simplified := _simplify_chunk(vox_resource.chunks[chunk_position], factor)
	var boxes := _greedy_mesher(simplified, size / factor)
	if boxes.is_empty():
		return {}

	return {
		"boxes": boxes,
		"cell_size": cell_size,
		"offset": _get_chunk_offset(chunk_position),
	}


func _regenerate_chunk_collision(chunk_position: Vector3i) -> void:
	_free_chunk_collision(chunk_position)
	# A damaged instance (_owns_resource) has diverged from the baked data, so it never uses it.
	var use_cache := not Engine.is_editor_hint() and not disable_cache and not _owns_resource \
		and is_instance_valid(vox_cache) and vox_cache.collision_data.has(chunk_position)
	# Baked boxes are only valid for the simplification factor they were built with.
	if use_cache and not is_equal_approx(vox_cache.collision_data[chunk_position].cell_size, vox_resource.voxel_scale * _get_effective_factor()):
		use_cache = false
	var data := _compute_chunk_collision(chunk_position) if not use_cache else vox_cache.collision_data[chunk_position]

	if data.is_empty():
		return
	_generate_chunk_collisions(chunk_position, data.boxes, data.cell_size, data.offset)


func _generate_chunk_collisions(chunk_position: Vector3i, boxes: PackedVector3Array, cell_size: float, chunk_offset: Vector3) -> void:
	var body := PhysicsServer3D.body_create()
	PhysicsServer3D.body_set_mode(body, PhysicsServer3D.BODY_MODE_STATIC)
	PhysicsServer3D.body_set_collision_layer(body, collision_layer)
	PhysicsServer3D.body_set_collision_mask(body, collision_mask)
	# Makes raycasts and contacts report this node as the collider.
	PhysicsServer3D.body_attach_object_instance_id(body, get_instance_id())

	var shapes: Array[RID] = []
	for i in range(0, boxes.size(), 2):
		var shape := PhysicsServer3D.box_shape_create()
		# The server takes HALF extents, unlike BoxShape3D.size.
		PhysicsServer3D.shape_set_data(shape, boxes[i + 1] * cell_size * 0.5)
		var origin := chunk_offset + (boxes[i] + boxes[i + 1] * 0.5) * cell_size
		PhysicsServer3D.body_add_shape(body, shape, Transform3D(Basis.IDENTITY, origin))
		shapes.append(shape)

	_chunk_to_body[chunk_position] = body
	_body_to_chunk[body] = chunk_position
	_chunk_to_shapes[chunk_position] = shapes

	if is_inside_tree():
		PhysicsServer3D.body_set_state(body, PhysicsServer3D.BODY_STATE_TRANSFORM, global_transform)
		PhysicsServer3D.body_set_space(body, get_world_3d().space)


func _free_chunk_collision(chunk_position: Vector3i) -> void:
	if _chunk_to_body.has(chunk_position):
		var rid := _chunk_to_body[chunk_position]
		PhysicsServer3D.free_rid(rid)
		_body_to_chunk.erase(rid)
		_chunk_to_body.erase(chunk_position)
	if _chunk_to_shapes.has(chunk_position):
		for shape: RID in _chunk_to_shapes[chunk_position]:
			PhysicsServer3D.free_rid(shape)
		_chunk_to_shapes.erase(chunk_position)


func _clear_collision() -> void:
	for chunk_pos: Vector3i in _chunk_to_body.keys():
		_free_chunk_collision(chunk_pos)


func _simplify_chunk(chunk: PackedByteArray, factor: int) -> PackedByteArray:
	if factor < 2:
		return chunk
	var size: int = vox_resource.chunk_size
	var target := size / factor
	var counts := PackedInt32Array()
	counts.resize(target * target * target)

	# One pass over the source voxels, counting solids per cell.
	var i := 0
	for z in size:
		for y in size:
			var row := (y / factor) * target + (z / factor) * target * target
			for x in size:
				if chunk[i] != 0:
					counts[row + x / factor] += 1
				i += 1

	# A cell is solid if ANY of it is filled.
	var result := PackedByteArray()
	result.resize(counts.size())
	for j in counts.size():
		if counts[j] > 0:
			result[j] = 1
	return result


func _greedy_mesher(chunk: PackedByteArray, chunk_size: int) -> PackedVector3Array:
	if chunk.size() != chunk_size * chunk_size * chunk_size:
		push_error("Invalid chunk size.")
		return PackedVector3Array()

	var result := PackedVector3Array()

	# Tracks which voxels have already been merged into a box.
	var processed := PackedByteArray()
	processed.resize(chunk.size())

	# Iterate through every voxel.
	for z in range(chunk_size):
		for y in range(chunk_size):
			for x in range(chunk_size):

				var index := x + y * chunk_size + z * chunk_size * chunk_size

				# Skip empty or already processed voxels.
				if chunk[index] == 0 or processed[index]:
					continue

				# Initial box dimensions.
				var width := 1
				var height := 1
				var depth := 1

				# Expand along X.
				while x + width < chunk_size:
					var i := (x + width) + y * chunk_size + z * chunk_size * chunk_size

					if chunk[i] == 0 or processed[i]:
						break

					width += 1

				# Expand along Y.
				while y + height < chunk_size:
					var can_expand := true

					for dx in range(width):
						var i := (x + dx) + (y + height) * chunk_size + z * chunk_size * chunk_size

						if chunk[i] == 0 or processed[i]:
							can_expand = false
							break

					if not can_expand:
						break

					height += 1

				# Expand along Z.
				while z + depth < chunk_size:
					var can_expand := true

					for dy in range(height):
						for dx in range(width):
							var i := (x + dx) + (y + dy) * chunk_size + (z + depth) * chunk_size * chunk_size

							if chunk[i] == 0 or processed[i]:
								can_expand = false
								break

						if not can_expand:
							break

					if not can_expand:
						break

					depth += 1

				# Mark all voxels inside the box as processed.
				for dz in range(depth):
					for dy in range(height):
						for dx in range(width):
							var i := (x + dx) + (y + dy) * chunk_size + (z + dz) * chunk_size * chunk_size
							processed[i] = 1

				# Store box origin and dimensions.
				result.append(Vector3(x, y, z))
				result.append(Vector3(width, height, depth))

	return result
#endregion COLLISION HANDLING


#region VISUAL HANDLING
# Limits imposed by the Texture2DArray layout: one layer per chunk, size x size*size texels.
const _MAX_CHUNK_SIZE := 128
const _MAX_CHUNK_LAYERS := 2048
const _SHADOW_SHADER: Shader = preload("res://addons/VoxelDestruction/other/vox_shadow_shader.gdshader")

# --- GPU DATA ---
var _voxel_texture: Texture2DArray
# Maps chunk coordinates to texture array layers for CPU.
var _chunk_to_layer: Dictionary[Vector3i, int] = {}
# GPU-side lookup: each texel holds (layer + 1) for a chunk, 0 = no chunk.
var _chunk_index_texture: ImageTexture3D
# Minimum chunk coordinate covered by the index texture.
var _chunk_origin := Vector3i.ZERO
# 256x1 color palette: texel N is the color of voxel id N. Alpha = 1 - transparency.
var _palette_texture: ImageTexture
# 256x1 material palette: R = metallic, G = roughness, B = emission.
var _material_texture: ImageTexture
# ---------

# True while _voxel_texture is the cached one shared with other instances.
var _texture_shared := false

# Used to ensure that the mesh is unique
var _owned_material: ShaderMaterial
var _shadow_proxy: MeshInstance3D
var _owned_shadow_material: ShaderMaterial


func _clear_gpu_data() -> void:
	_voxel_texture = null
	_chunk_index_texture = null
	_palette_texture = null
	_material_texture = null
	_chunk_origin = Vector3i.ZERO
	_chunk_to_layer.clear()
	_texture_shared = false
	_remove_shader_params()


# Regenerates all GPU textures from the VoxResource (CPU -> GPU).
func _generate_gpu_data(clear_old := true) -> void:
	if clear_old:
		_clear_gpu_data()

	if vox_resource == null:
		push_error("[VD ADDON][VoxelObject][%s]: No VoxResource provided." % name)
		return

	var images: Array[Image] = []
	var size := vox_resource.chunk_size
	var expected_bytes := size * size * size

	if size < 1 or size > _MAX_CHUNK_SIZE:
		push_error("[VD ADDON][VoxelObject][%s]: chunk_size %d is outside the supported range 1-%d." % [name, size, _MAX_CHUNK_SIZE])
		return
	if vox_resource.chunks.size() > _MAX_CHUNK_LAYERS:
		push_error("[VD ADDON][VoxelObject][%s]: %d chunks exceeds the %d layer limit. Re-import with a larger chunk size." % [name, vox_resource.chunks.size(), _MAX_CHUNK_LAYERS])
		return

	# In game, reuse the texture baked in the editor.
	var use_cache := not Engine.is_editor_hint() and not disable_cache \
		and is_instance_valid(vox_cache) and vox_cache.voxel_texture != null

	for chunk_position: Vector3i in vox_resource.chunks.keys():
		var data: PackedByteArray = vox_resource.chunks[chunk_position]
		if data.size() != expected_bytes:
			push_error("[VD ADDON][VoxelObject][%s]: Chunk %s has %d bytes, expected %d." % [name, chunk_position, data.size(), expected_bytes])
			continue
		if not use_cache:
			images.append(Image.create_from_data(size, size * size, false, Image.FORMAT_R8, data))
		# Layer = position in the dictionary, so it is identical in the editor and in game.
		_chunk_to_layer[chunk_position] = _chunk_to_layer.size()

	if _chunk_to_layer.is_empty():
		return

	if use_cache:
		_voxel_texture = vox_cache.voxel_texture
		_texture_shared = true
	else:
		var tex := Texture2DArray.new()
		if tex.create_from_images(images) != OK:
			push_error("[VD ADDON][VoxelObject][%s]: Failed to create GPU texture array." % name)
			_chunk_to_layer.clear()
			return
		_voxel_texture = tex

	# Builds the index texture and binds every shader uniform.
	_build_chunk_index()


# Re-uploads a single chunk (CPU -> GPU). Use after editing voxels in an existing chunk.
func _update_gpu_chunk(chunk_position: Vector3i) -> void:
	if vox_resource == null or _voxel_texture == null:
		push_error("[VD ADDON][VoxelObject][%s]: GPU storage is not initialized." % name)
		return
	if not _chunk_to_layer.has(chunk_position):
		push_error("[VD ADDON][VoxelObject][%s]: Chunk has no allocated GPU layer." % name)
		return

	var size := vox_resource.chunk_size
	var expected_bytes := size * size * size
	var data: PackedByteArray

	if vox_resource.chunks.has(chunk_position):
		data = vox_resource.chunks[chunk_position]
		if data.size() != expected_bytes:
			push_error("[VD ADDON][VoxelObject][%s]: Chunk %s has wrong data size." % [name, chunk_position])
			return
	else:
		data = PackedByteArray()
		data.resize(expected_bytes)

	var image := Image.create_from_data(size, size * size, false, Image.FORMAT_R8, data)
	_voxel_texture.update_layer(image, _chunk_to_layer[chunk_position])

	_set_shader_param("voxel_chunks", _voxel_texture)


# Builds the small 3D lookup texture that lets shaders find a chunk's layer,
# then uploads it (and the rest of the voxel uniforms) to the material.
# Call again whenever chunks are added or removed.
func _build_chunk_index() -> void:
	if _chunk_to_layer.is_empty():
		_chunk_index_texture = null
		_remove_shader_params()
		return

	var min_c := Vector3i(2147483647, 2147483647, 2147483647)
	var max_c := Vector3i(-2147483648, -2147483648, -2147483648)
	for c: Vector3i in _chunk_to_layer:
		min_c = min_c.min(c)
		max_c = max_c.max(c)

	var dims := max_c - min_c + Vector3i.ONE
	_chunk_origin = min_c
	# Model size in voxels. Independent of chunk size, so changing the chunk size
	# never changes the proxy box, the bounds, or where the model sits.
	var volume_size := _get_volume_size(max_c)

	# Never mutated at runtime, so the baked texture can be shared as is.
	# Only trusted when the voxel texture came from the same bake.
	var cached: ImageTexture3D = vox_cache.chunk_index_texture if _texture_shared else null
	if cached != null and cached.get_width() == dims.x and cached.get_height() == dims.y and cached.get_depth() == dims.z:
		_chunk_index_texture = cached
	else:
		var slices: Array[Image] = []
		for z in dims.z:
			var img := Image.create(dims.x, dims.y, false, Image.FORMAT_RF)
			for y in dims.y:
				for x in dims.x:
					var layer: int = _chunk_to_layer.get(min_c + Vector3i(x, y, z), -1)
					img.set_pixel(x, y, Color(layer + 1, 0, 0))
			slices.append(img)

		var tex := ImageTexture3D.new()
		if tex.create(Image.FORMAT_RF, dims.x, dims.y, dims.z, false, slices) != OK:
			push_error("[VD ADDON][VoxelObject][%s]: Failed to create chunk index texture." % name)
			_chunk_index_texture = null
			_remove_shader_params()
			return
		_chunk_index_texture = tex

	_set_shader_param("voxel_chunks", _voxel_texture)
	_set_shader_param("chunk_index", _chunk_index_texture)
	_set_shader_param("chunk_origin", _chunk_origin)
	_set_shader_param("chunk_size", vox_resource.chunk_size)
	_update_palette_textures()

	_update_proxy_box(volume_size)


# Voxel ids are stored as palette index + 1, see the importer, so id N lives at texel N.
func _update_palette_textures() -> void:
	if vox_resource == null or _voxel_texture == null:
		return

	var colors := vox_resource.color_pallet
	if colors.size() > 255:
		push_warning("[VD ADDON][VoxelObject][%s]: Palette has %d colors, only 255 fit in a byte id." % [name, colors.size()])

	var color_img := Image.create(256, 1, false, Image.FORMAT_RGBA8)
	# Float format so emission can exceed 1.
	var mat_img := Image.create(256, 1, false, Image.FORMAT_RGBAF)
	for i in mini(colors.size(), 255):
		var color := colors[i]
		var mat: VoxMaterial = materials.get(color)
		if mat == null:
			mat = VoxMaterial.new()
		color.a = 1.0 - clampf(mat.transparency, 0.0, 1.0)
		color_img.set_pixel(i + 1, 0, color)
		mat_img.set_pixel(i + 1, 0, Color(mat.metallic, mat.roughness, mat.emission))

	_palette_texture = ImageTexture.create_from_image(color_img)
	_material_texture = ImageTexture.create_from_image(mat_img)
	_set_shader_param("palette", _palette_texture)
	_set_shader_param("material_palette", _material_texture)


# Exact model size in voxels, Avoid padding caused by chunking.
# Falls back to the occupied chunk grid for resources that have no valid global_size.
func _get_volume_size(max_chunk: Vector3i) -> Vector3i:
	var r := vox_resource
	if r.voxel_scale > 0.0 and r.global_size != Vector3.ZERO:
		var exact := Vector3i((r.global_size / r.voxel_scale).round())
		if exact.x > 0 and exact.y > 0 and exact.z > 0:
			return exact
	return (max_chunk + Vector3i.ONE) * r.chunk_size


# Sizes the proxy box to the exact model and tells the shader.
# The box must be proportional to the voxel volume or voxels get stretched into rectangles.
func _update_proxy_box(volume_size: Vector3i) -> void:
	var extent := Vector3(volume_size) * vox_resource.voxel_scale

	# New mesh each time so we never resize a BoxMesh shared with other nodes.
	var box := BoxMesh.new()
	box.size = extent
	mesh = box
	if is_instance_valid(_shadow_proxy):
		_shadow_proxy.mesh = box
	#extra_cull_margin = 16384.0

	_set_shader_param("volume_size", volume_size)
	_set_shader_param("volume_extent", extent)


# Clears every voxel uniform on the material.
# Expects material_override to be a ShaderMaterial with these uniforms:
#   sampler2DArray voxel_chunks, sampler3D chunk_index, ivec3 chunk_origin, int chunk_size,
#   sampler2D palette, sampler2D material_palette, ivec3 volume_size, vec3 volume_extent
func _remove_shader_params() -> void:
	_set_shader_param("voxel_chunks", null)
	_set_shader_param("chunk_index", null)
	_set_shader_param("chunk_origin", Vector3i.ZERO)
	_set_shader_param("chunk_size", 0)
	_set_shader_param("palette", null)
	_set_shader_param("material_palette", null)
	_set_shader_param("volume_size", Vector3i.ZERO)
	_set_shader_param("volume_extent", Vector3.ONE)


func _ensure_unique_material() -> ShaderMaterial:
	var mat := material_override as ShaderMaterial
	if mat == null:
		return null
	if mat != _owned_material:
		mat = mat.duplicate() as ShaderMaterial
		material_override = mat
		_owned_material = mat
	return mat


func _ensure_shadow_proxy() -> void:
	if is_instance_valid(_shadow_proxy):
		return

	_shadow_proxy = MeshInstance3D.new()
	_shadow_proxy.name = "VoxShadowCaster"
	_shadow_proxy.mesh = mesh
	_shadow_proxy.layers = layers
	_shadow_proxy.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY

	_owned_shadow_material = ShaderMaterial.new()
	_owned_shadow_material.shader = _SHADOW_SHADER
	_shadow_proxy.material_override = _owned_shadow_material
	add_child(_shadow_proxy, false, Node.INTERNAL_MODE_FRONT)


func _set_shader_param(param: StringName, value: Variant) -> void:
	var mat := _ensure_unique_material()
	if mat == null:
		push_error("[VD ADDON][VoxelObject][%s]: material_override is not a ShaderMaterial." % name)
		return
	mat.set_shader_parameter(param, value)
	if is_instance_valid(_owned_shadow_material) and param != &"palette" and param != &"material_palette":
		_owned_shadow_material.set_shader_parameter(param, value)
#endregion


#region DEBUG
@export_group("Debug")
@export var disable_cache := false ## Disable cache for debugging purposes
## Draws a colored wireframe around every chunk.
@export var debug_show_chunks := false:
	set(value):
		debug_show_chunks = value
		if is_node_ready():
			_apply_debug_visibility()
## Draws a colored wireframe around every collision box.
@export var debug_show_collision := false:
	set(value):
		debug_show_collision = value
		if is_node_ready():
			_apply_debug_visibility()
## See the wireframe over everything.
@export var debug_xray := false:
	set(value):
		debug_xray = value
		if _debug_material:
			_debug_material.no_depth_test = value

# One overlay node per chunk, so an edit only rebuilds what it touched.
var _debug_chunk_nodes: Dictionary[Vector3i, MeshInstance3D] = {}
var _debug_collision_nodes: Dictionary[Vector3i, MeshInstance3D] = {}
var _debug_material: StandardMaterial3D
var _debug_invalidate_queued := false
# Chunks waiting for a deferred rebuild. Used as a set.
var _debug_dirty_chunks: Dictionary[Vector3i, bool] = {}
var _debug_expansion := 0.005:
	set(value):
		_debug_expansion = maxf(value, 0.0)
		_invalidate_debug()


# Builds enabled overlays that don't exist yet and frees disabled ones.
func _apply_debug_visibility() -> void:
	if vox_resource == null:
		_free_debug_nodes()
		return

	if not debug_show_chunks:
		_free_debug_set(_debug_chunk_nodes)
	elif _debug_chunk_nodes.is_empty():
		for chunk_pos: Vector3i in vox_resource.chunks.keys():
			_add_debug_chunk_bounds(chunk_pos)

	if not debug_show_collision:
		_free_debug_set(_debug_collision_nodes)
	elif _debug_collision_nodes.is_empty():
		for chunk_pos: Vector3i in vox_resource.chunks.keys():
			_add_debug_collision(chunk_pos)


func _invalidate_debug() -> void:
	if _debug_invalidate_queued:
		return
	_debug_invalidate_queued = true
	_do_invalidate_debug.call_deferred()


func _do_invalidate_debug() -> void:
	_debug_invalidate_queued = false
	_debug_dirty_chunks.clear()
	_free_debug_nodes()
	if is_node_ready():
		_apply_debug_visibility()


func _invalidate_debug_chunk(chunk_position: Vector3i) -> void:
	if not (debug_show_chunks or debug_show_collision):
		return
	if _debug_dirty_chunks.is_empty():
		_flush_debug_chunks.call_deferred()
	_debug_dirty_chunks[chunk_position] = true


func _flush_debug_chunks() -> void:
	if vox_resource == null or not is_node_ready():
		_debug_dirty_chunks.clear()
		return

	for chunk_pos: Vector3i in _debug_dirty_chunks:
		var exists := vox_resource.chunks.has(chunk_pos)

		# Bounds never change shape, they only disappear with their chunk.
		if not exists:
			_free_debug_node(_debug_chunk_nodes, chunk_pos)
		elif debug_show_chunks and not _debug_chunk_nodes.has(chunk_pos):
			_add_debug_chunk_bounds(chunk_pos)

		_free_debug_node(_debug_collision_nodes, chunk_pos)
		if exists and debug_show_collision:
			_add_debug_collision(chunk_pos)

	_debug_dirty_chunks.clear()


func _free_debug_node(nodes: Dictionary[Vector3i, MeshInstance3D], chunk_position: Vector3i) -> void:
	var node: MeshInstance3D = nodes.get(chunk_position)
	if is_instance_valid(node):
		node.queue_free()
	nodes.erase(chunk_position)


func _free_debug_set(nodes: Dictionary[Vector3i, MeshInstance3D]) -> void:
	for chunk_pos: Vector3i in nodes.keys():
		_free_debug_node(nodes, chunk_pos)


func _free_debug_nodes() -> void:
	_free_debug_set(_debug_chunk_nodes)
	_free_debug_set(_debug_collision_nodes)


func _get_debug_material() -> StandardMaterial3D:
	if _debug_material == null:
		_debug_material = StandardMaterial3D.new()
		_debug_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_debug_material.vertex_color_use_as_albedo = true
		_debug_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_debug_material.render_priority = Material.RENDER_PRIORITY_MAX
		_debug_material.no_depth_test = debug_xray
	return _debug_material


func _make_debug_node(debug_mesh: ArrayMesh) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.mesh = debug_mesh
	node.material_override = _get_debug_material()
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node, false, Node.INTERNAL_MODE_FRONT)
	return node


func _add_debug_chunk_bounds(chunk_position: Vector3i) -> void:
	var verts := PackedVector3Array()
	var colors := PackedColorArray()
	# Pushed out twice as far as the collision boxes, see debug_expansion.
	var expand := Vector3.ONE * vox_resource.voxel_scale * _debug_expansion * 2.0
	var extent := Vector3.ONE * vox_resource.chunk_size * vox_resource.voxel_scale + expand * 2.0

	_append_box_lines(verts, colors, _get_chunk_offset(chunk_position) - expand, extent,
		Color.from_hsv(_chunk_hue(chunk_position), 0.9, 1.0))
	_debug_chunk_nodes[chunk_position] = _make_debug_node(_lines_to_mesh(verts, colors))


func _add_debug_collision(chunk_position: Vector3i) -> void:
	var data := _compute_chunk_collision(chunk_position)
	if data.is_empty():
		return

	var verts := PackedVector3Array()
	var colors := PackedColorArray()
	var expand := Vector3.ONE * vox_resource.voxel_scale * _debug_expansion
	var chunk_hue := _chunk_hue(chunk_position)
	var boxes: PackedVector3Array = data.boxes
	var cell_size: float = data.cell_size

	for i in range(0, boxes.size(), 2):
		var box_min: Vector3 = data.offset + boxes[i] * cell_size - expand
		var box_size: Vector3 = boxes[i + 1] * cell_size + expand * 2.0
		var hue := fposmod(chunk_hue + (i / 2) * 0.618034, 1.0)
		_append_box_lines(verts, colors, box_min, box_size, Color.from_hsv(hue, 0.6, 1.0))

	_debug_collision_nodes[chunk_position] = _make_debug_node(_lines_to_mesh(verts, colors))


func _chunk_hue(chunk_position: Vector3i) -> float:
	return float(hash(chunk_position) & 0xFFFF) / 65535.0


func _lines_to_mesh(verts: PackedVector3Array, colors: PackedColorArray) -> ArrayMesh:
	if verts.is_empty():
		return null
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_COLOR] = colors
	var debug_mesh := ArrayMesh.new()
	debug_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, arrays)
	return debug_mesh


# Appends the 12 edges of an axis-aligned box as line segments.
func _append_box_lines(verts: PackedVector3Array, colors: PackedColorArray, box_min: Vector3, box_size: Vector3, color: Color) -> void:
	for i in 8:
		for bit in [1, 2, 4]:
			if i & bit != 0:
				continue
			var a := Vector3(i & 1, (i >> 1) & 1, (i >> 2) & 1)
			var j: int = i | bit
			var b := Vector3(j & 1, (j >> 1) & 1, (j >> 2) & 1)
			verts.append(box_min + a * box_size)
			verts.append(box_min + b * box_size)
			colors.append(color)
			colors.append(color)
#endregion DEBUG


func _enter_tree() -> void:
	if Engine.is_editor_hint():
		return
	var vs := get_node_or_null("/root/VoxServer")
	if vs:
		vs.vox_objects[self] = true


func _exit_tree() -> void:
	if Engine.is_editor_hint():
		return
	var vs := get_node_or_null("/root/VoxServer")
	if vs:
		vs.vox_objects.erase(self)
