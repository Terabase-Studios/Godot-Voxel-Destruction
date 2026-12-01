extends Resource
class_name VoxImportStats

@export var vox_count: int = 0 ## Total amount of filled voxels
@export var chunk_count: int = 0 ## Total amount of chunks
@export var chunk_efficiency: float = 0.0 ## How much of stored voxel data is not Air.
