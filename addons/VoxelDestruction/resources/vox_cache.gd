extends Resource
class_name VoxCache

@export_storage var collision_data: Dictionary[Vector3i, Dictionary] = {}
@export_storage var voxel_texture: Texture2DArray
@export_storage var chunk_index_texture: ImageTexture3D
