# import_plugin.gd
@tool
extends EditorImportPlugin
class_name VoxImporter


# Chunk size limits. Must match VoxObject: each chunk is one texture array layer
# of size x (size * size) texels, and Godot caps layered textures at 2048 layers.
const MIN_CHUNK_SIZE := 4
const MAX_CHUNK_SIZE := 128
const DEFAULT_CHUNK_SIZE := 16
const MAX_CHUNK_LAYERS := 2048


enum Presets { 
	SCALE,
	CHUNK_SIZE,
	COLLISION_QUALITY,
}


func _get_preset_count():
	return Presets.size()


func _get_preset_name(preset_index):
	match preset_index:
		Presets.SCALE:
			return "Scale"
		Presets.CHUNK_SIZE:
			return "Chunk Size"
		Presets.COLLISION_QUALITY:
			return "Collision Quality"
		_:
			return "Unknown"


func _get_import_options(path, preset_index):
	return [{
			   "name": "Scale",
			   "default_value": .1,
			},
			{
			   "name": "Chunk_Size",
			   "default_value": DEFAULT_CHUNK_SIZE,
			   "property_hint": PROPERTY_HINT_RANGE,
			   "hint_string": "%d,%d,1" % [MIN_CHUNK_SIZE, MAX_CHUNK_SIZE],
			}
			#{
				#"name": "Collision_Quality",
				#"default_value": 1,
				#"property_hint": PROPERTY_HINT_ENUM,
				#"hint_string": "High,Medium,Low"
			#}
			]


func _get_option_visibility(path, option_name, options):
	return true


func _can_import_threaded() -> bool:
	return true


func _get_importer_name():
	return "vox_object.voxel_destruction"


func _get_visible_name():
	return "Voxel Object"


func _get_priority():
	return 1


func _get_import_order():
	return 0


func _get_recognized_extensions():
	return ["vox"]


func _get_save_extension():
	return "tres"


func _get_resource_type():
	return "VoxelResource"


func _import(source_file, save_path, options, r_platform_variants, r_gen_files) -> Error:
	# Create vars for resource
	var positions: PackedVector3Array
	var colors: PackedColorArray
	var materials: Dictionary
	var size: Vector3
	
	# Load settings
	var scale
	if options.Scale:
		if options.Scale is Vector3 or options.Scale == 0.0:
			options.Scale = .1
			push_warning("[VD ADDON][IMPORTER] Voxel Importer options.Scale is invalid. Defaulting to (.1)")
			
		scale = Vector3(options.Scale, options.Scale, options.Scale)
	else:
		scale = Vector3(.1, .1, .1)
	
	var file = FileAccess.open(source_file, FileAccess.READ)
	if file == null:
		return FileAccess.get_open_error()
	
	var voxels = []
	
	#region  --- READ FILE ---
	# Read the file header
	var magic = file.get_buffer(4).get_string_from_ascii()
	if magic != "VOX ":
		push_error("[VD ADDON][IMPORTER] Invalid .vox file format!: ", source_file)
		file.close()
		return Error.ERR_FILE_CORRUPT
	
	var version = file.get_32()
	
	var wait = 0
	# Read chunks
	while not file.eof_reached() and not wait == 20000:
		var chunk_id = file.get_buffer(4).get_string_from_ascii()
		var chunk_size = file.get_32()
		var child_chunk_size = file.get_32()
		
		if chunk_id == "SIZE":
			# SIZE chunk (contains model dimensions)
			var size_x = file.get_32()
			var size_y = file.get_32()
			var size_z = file.get_32()
			size = Vector3(size_x, size_z, size_y)
		
		elif chunk_id == "XYZI":
			# XYZI chunk (contains voxel data)
			var num_voxels = file.get_32()
			for i in range(num_voxels):
				var x = file.get_8()
				var y = file.get_8()
				var z = file.get_8()
				var color_index = file.get_8()
				# MagicaVoxel is Z-up, Godot is Y-up. Rotate -90 degrees about X:
				# (x, y, z) -> (x, z, size_y - 1 - y). A plain y/z swap would mirror the model.
				# size.z holds the original vox Y size (see SIZE chunk above).
				var godot_pos := Vector3(x, z, int(size.z) - 1 - y)
				voxels.append({"position": godot_pos, "color_index": color_index})
				positions.append(godot_pos)
		
		elif chunk_id == "RGBA":
			# RGBA chunk (contains palette data)
			var palette = []
			for i in range(256):
				var r = file.get_8()
				var g = file.get_8()
				var b = file.get_8()
				var a = file.get_8()
				palette.append(Color(r / 255.0, g / 255.0, b / 255.0, a / 255.0))
			for voxel in voxels:
				voxel["color"] = palette[voxel["color_index"] - 1]
				colors.append(palette[voxel["color_index"] - 1])
		
		elif chunk_id == "MATL":
			var material_id := file.get_32()
			var property_count := file.get_32()

			var mat := Color(0, 0, 0, 0)

			for i in range(property_count):
				var key_len := file.get_32()
				var key := file.get_buffer(key_len).get_string_from_ascii()

				var val_len := file.get_32()
				var val := file.get_buffer(val_len).get_string_from_ascii()

				match key:
					"_metal": mat.r = float(val)
					"_rough": mat.g = float(val)
					"_emit":  mat.b = float(val)
					"_trans": mat.a = float(val)
					"_ior": pass
					"_d": pass
					"_type": pass

			# Store by material_id (1-based, like palette)
			materials[material_id] = mat

		else:
			# Skip unknown or unused chunks
			file.seek(file.get_position() + chunk_size)
			wait += 1
	file.close()
	#endregion ----------
	
	# Validate Voxels
	if voxels.is_empty():
		push_error("[VD ADDON][IMPORTER] No voxel data found.")
		return ERR_FILE_CORRUPT

	var resource := VoxResource.new()
	var stats := resource.import_stats
	resource.global_size = size * scale
	resource.voxel_scale = scale.x
	
	#region --- COLOR ---
	var color_pallet: Array[Color] = []
	# Build the color pallet
	for vox_color in colors:
		if vox_color not in color_pallet:
			color_pallet.append(vox_color)
	# Sort by hue
	color_pallet.sort_custom(func(a: Color, b: Color) -> bool: 
		return a.h < b.h
	)
	for color in color_pallet:
		resource.color_mat[color] = null
	# We can't use sort_custom on packed arrays so we compact it here
	resource.color_pallet = PackedColorArray(color_pallet).duplicate()
	#endregion ----------

	#region --- Chunks ---
	var chunk_size: int = int(options.Chunk_Size) if options.Chunk_Size else DEFAULT_CHUNK_SIZE
	if chunk_size < MIN_CHUNK_SIZE or chunk_size > MAX_CHUNK_SIZE:
		var clamped := clampi(chunk_size, MIN_CHUNK_SIZE, MAX_CHUNK_SIZE)
		push_warning("[VD ADDON][IMPORTER] Chunk_Size %d is outside %d-%d. Using %d." % [chunk_size, MIN_CHUNK_SIZE, MAX_CHUNK_SIZE, clamped])
		chunk_size = clamped
	resource.chunk_density = chunk_size * chunk_size * chunk_size
	resource.chunk_size = chunk_size

	var i = -1
	for voxel: Vector3i in positions:
		i += 1
		# Find Chunk
		var chunk := Vector3i(int(voxel.x/chunk_size), int(voxel.y/chunk_size), int(voxel.z/chunk_size))
		# Init Chunk
		if not resource.chunks.has(chunk):
			resource.chunks[chunk] = PackedByteArray()
			resource.chunks[chunk].resize(resource.chunk_density)
		# Find Local Coords
		var local_x = posmod(voxel.x, chunk_size)
		var local_y = posmod(voxel.y, chunk_size)
		var local_z = posmod(voxel.z, chunk_size)
		# 3D -> 1D (X first, then Y, then Z)
		var index = local_x + local_y * chunk_size + local_z * chunk_size * chunk_size
		# Set Voxel ID - Could optimize by keeping a dictionary of color to pallet index
		resource.chunks[chunk][index] = color_pallet.find(colors[i]) + 1
	if resource.chunks.size() > MAX_CHUNK_LAYERS:
		push_error("[VD ADDON][IMPORTER] Chunk_Size %d produces %d chunks (max %d). Use a larger Chunk_Size for: %s" % [chunk_size, resource.chunks.size(), MAX_CHUNK_LAYERS, source_file])
		return ERR_PARAMETER_RANGE_ERROR
	# Do some stats stuff for debugging
	stats.vox_count = positions.size()
	stats.chunk_count = resource.chunks.size()
	stats.chunk_efficiency = float(stats.vox_count) / float(stats.chunk_count * resource.chunk_density)
	#endregion ---------

	var err = ResourceSaver.save(resource, "%s.%s" % [save_path, _get_save_extension()])
	if err != OK:
		print(ERROR_DESCRIPTIONS[err])
	return err


const ERROR_DESCRIPTIONS = {
	0: "OK: No error, operation was successful.",
	1: "FAILED: Generic error, the operation failed but no specific reason is given.",
	2: "ERR_UNAVAILABLE: The requested resource or operation is unavailable.",
	3: "ERR_UNCONFIGURED: The object is not properly configured for use.",
	4: "ERR_UNAUTHORIZED: Operation not allowed due to permission restrictions.",
	5: "ERR_PARAMETER_RANGE_ERROR: A given parameter is out of the expected range.",
	6: "ERR_OUT_OF_MEMORY: Memory allocation failed due to lack of memory.",
	7: "ERR_FILE_NOT_FOUND: The specified file does not exist.",
	8: "ERR_FILE_BAD_DRIVE: The specified drive is invalid or does not exist.",
	9: "ERR_FILE_BAD_PATH: The provided file path is malformed.",
	10: "ERR_FILE_NO_PERMISSION: No permission to read/write the file.",
	11: "ERR_FILE_ALREADY_IN_USE: The file is locked or being used by another process.",
	12: "ERR_FILE_CANT_OPEN: The file could not be opened (cause unknown).",
	13: "ERR_FILE_CANT_WRITE: The file cannot be written to.",
	14: "ERR_FILE_CANT_READ: The file cannot be read.",
	15: "ERR_FILE_UNRECOGNIZED: The file format is not recognized.",
	16: "ERR_FILE_CORRUPT: The file is corrupt or unreadable.",
	17: "ERR_FILE_MISSING_DEPENDENCIES: The file requires missing dependencies.",
	18: "ERR_FILE_EOF: End of file reached unexpectedly.",
	19: "ERR_CANT_OPEN: A resource or connection cannot be opened.",
	20: "ERR_CANT_CREATE: A resource or file cannot be created.",
	21: "ERR_QUERY_FAILED: A query operation failed.",
	22: "ERR_ALREADY_IN_USE: The resource or operation is already in use.",
	23: "ERR_LOCKED: The resource is locked and cannot be modified.",
	24: "ERR_TIMEOUT: The operation timed out.",
	25: "ERR_CANT_CONNECT: Failed to establish a connection.",
	26: "ERR_CANT_RESOLVE: Unable to resolve a network address.",
	27: "ERR_CONNECTION_ERROR: Generic connection failure.",
	28: "ERR_CANT_ACQUIRE_RESOURCE: Cannot acquire the required resource.",
	29: "ERR_CANT_FORK: Forking a process failed (not commonly used in Godot).",
	30: "ERR_INVALID_DATA: Invalid data format or structure.",
	31: "ERR_INVALID_PARAMETER: An invalid parameter was passed to a function.",
	32: "ERR_ALREADY_EXISTS: The resource already exists and cannot be duplicated.",
	33: "ERR_DOES_NOT_EXIST: The requested resource does not exist.",
	34: "ERR_DATABASE_CANT_READ: Unable to read from the database.",
	35: "ERR_DATABASE_CANT_WRITE: Unable to write to the database.",
	36: "ERR_COMPILATION_FAILED: Compilation error in script or shader.",
	37: "ERR_METHOD_NOT_FOUND: The requested method does not exist.",
	38: "ERR_LINK_FAILED: Linking process failed.",
	39: "ERR_SCRIPT_FAILED: The script execution encountered an error.",
	40: "ERR_CYCLIC_LINK: A cyclic link dependency was detected.",
	41: "ERR_INVALID_DECLARATION: Invalid declaration syntax in script.",
	42: "ERR_DUPLICATE_SYMBOL: A duplicate symbol was found in code.",
	43: "ERR_PARSE_ERROR: Parsing error in script or file.",
	44: "ERR_BUSY: The requested resource is busy.",
	45: "ERR_SKIP: The operation was intentionally skipped.",
	46: "ERR_HELP: Help command error (rarely used).",
	47: "ERR_BUG: Internal bug encountered.",
	48: "ERR_PRINTER_ON_FIRE: Printer is on fire! (joke error, rarely used)."
}
