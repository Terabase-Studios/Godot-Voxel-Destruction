@tool
extends MeshInstance3D
class_name VoxObject

@export var vox_resource: VoxResource:
	set(value):
		vox_resource = value
		if value:
			_generate_gpu_data()
		else:
			_clear_gpu_data()


#region GPU DATA
# Limits imposed by the Texture2DArray layout: one layer per chunk, size x size*size texels.
const MAX_CHUNK_SIZE := 128
const MAX_CHUNK_LAYERS := 2048

# --- GPU DATA ---
var _voxel_texture: Texture2DArray
# Maps chunk coordinates to texture array layers for CPU.
var _chunk_to_layer: Dictionary[Vector3i, int] = {}
# GPU-side lookup: each texel holds (layer + 1) for a chunk, 0 = no chunk.
var _chunk_index_texture: ImageTexture3D
# Minimum chunk coordinate covered by the index texture.
var _chunk_origin := Vector3i.ZERO
# 256x1 color palette: texel N is the color of voxel id N.
var _palette_texture: ImageTexture
# ---------


func _clear_gpu_data() -> void:
	_voxel_texture = null
	_chunk_index_texture = null
	_palette_texture = null
	_chunk_origin = Vector3i.ZERO
	_chunk_to_layer.clear()
	_remove_shader_params()


# Regenerates all GPU textures from the VoxResource (CPU -> GPU).
func _generate_gpu_data() -> void:
	_clear_gpu_data()

	if vox_resource == null:
		push_error("[VD ADDON][VoxelObject][%s]: No VoxResource provided." % name)
		return

	var images: Array[Image] = []
	var size := vox_resource.chunk_size
	var expected_bytes := size * size * size

	if size < 1 or size > MAX_CHUNK_SIZE:
		push_error("[VD ADDON][VoxelObject][%s]: chunk_size %d is outside the supported range 1-%d." % [name, size, MAX_CHUNK_SIZE])
		return
	if vox_resource.chunks.size() > MAX_CHUNK_LAYERS:
		push_error("[VD ADDON][VoxelObject][%s]: %d chunks exceeds the %d layer limit. Re-import with a larger chunk size." % [name, vox_resource.chunks.size(), MAX_CHUNK_LAYERS])
		return

	for chunk_position: Vector3i in vox_resource.chunks.keys():
		var data: PackedByteArray = vox_resource.chunks[chunk_position]
		if data.size() != expected_bytes:
			push_error("[VD ADDON][VoxelObject][%s]: Chunk %s has %d bytes, expected %d." % [name, chunk_position, data.size(), expected_bytes])
			continue
		images.append(Image.create_from_data(size, size * size, false, Image.FORMAT_R8, data))
		_chunk_to_layer[chunk_position] = images.size() - 1

	if images.is_empty():
		return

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
	if not vox_resource.chunks.has(chunk_position):
		push_warning("[VD ADDON][VoxelObject][%s]: Chunk does not exist: %s" % [name, chunk_position])
		return

	var size := vox_resource.chunk_size
	var data: PackedByteArray = vox_resource.chunks[chunk_position]
	if data.size() != size * size * size:
		push_error("[VD ADDON][VoxelObject][%s]: Chunk %s has wrong data size." % [name, chunk_position])
		return

	var image := Image.create_from_data(size, size * size, false, Image.FORMAT_R8, data)
	_voxel_texture.update_layer(image, _chunk_to_layer[chunk_position])

	# Re-bind so the material is guaranteed to hold the updated texture.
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
	_palette_texture = _build_palette_texture()
	_set_shader_param("palette", _palette_texture)

	_update_proxy_box(volume_size)


# Voxel ids are stored as palette index + 1, see the importer, so id N lives at texel N.
func _build_palette_texture() -> ImageTexture:
	var colors := vox_resource.color_pallet
	if colors.size() > 255:
		push_warning("[VD ADDON][VoxelObject][%s]: Palette has %d colors, only 255 fit in a byte id." % [name, colors.size()])
	var img := Image.create(256, 1, false, Image.FORMAT_RGBA8)
	for i in mini(colors.size(), 255):
		var c := colors[i]
		c.a = 1.0
		img.set_pixel(i + 1, 0, c)
	return ImageTexture.create_from_image(img)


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

	_set_shader_param("volume_size", volume_size)
	_set_shader_param("volume_extent", extent)


# Clears every voxel uniform on the material.
# Expects material_override to be a ShaderMaterial with these uniforms:
#   sampler2DArray voxel_chunks, sampler3D chunk_index, ivec3 chunk_origin, int chunk_size,
#   ivec3 volume_size, vec3 volume_extent
func _remove_shader_params() -> void:
	_set_shader_param("voxel_chunks", null)
	_set_shader_param("chunk_index", null)
	_set_shader_param("chunk_origin", Vector3i.ZERO)
	_set_shader_param("chunk_size", 0)
	_set_shader_param("palette", null)
	_set_shader_param("volume_size", Vector3i.ZERO)
	_set_shader_param("volume_extent", Vector3.ONE)


func _set_shader_param(param: StringName, value: Variant) -> void:
	var mat := material_override as ShaderMaterial
	if mat == null:
		push_error("[VD ADDON][VoxelObject][%s]: Failed to update non-existant texture." % name)
		return
	mat.set_shader_parameter(param, value)
#endregion
