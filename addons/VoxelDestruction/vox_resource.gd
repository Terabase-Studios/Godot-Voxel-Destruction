extends Resource
class_name VoxResource

@export var voxel_scale: float = .1
@export var global_size: Vector3 = Vector3.ZERO ## Global size of the Voxel Data
@export var chunk_size: int = 16 ## Size of each chunk
@export var chunk_density: int = 4096 ## How many voxels are in each chunk
@export var chunks: Dictionary[Vector3i, PackedByteArray] = {} ## Stores voxel IDs within chunks.
@export var color_pallet: PackedColorArray ## Stores each unique color used.
@export var color_mat: Dictionary[Color, VoxMaterial] = {} ## Maps a material to each color in the color pallet
@export var import_stats: VoxImportStats = VoxImportStats.new() ## Stores debugging information generated while importing.
