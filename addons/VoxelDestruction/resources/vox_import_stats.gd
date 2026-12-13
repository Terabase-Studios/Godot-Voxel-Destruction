extends Resource
class_name VoxImportStats

@export_custom(PROPERTY_HINT_NONE, "", PROPERTY_USAGE_EDITOR | PROPERTY_USAGE_READ_ONLY)
var vox_count: int = 0 ## Total amount of filled voxels
@export_custom(PROPERTY_HINT_NONE, "", PROPERTY_USAGE_EDITOR | PROPERTY_USAGE_READ_ONLY)
var chunk_count: int = 0 ## Total amount of chunks
@export_custom(PROPERTY_HINT_NONE, "", PROPERTY_USAGE_EDITOR | PROPERTY_USAGE_READ_ONLY)
var chunk_efficiency: float = 0.0 ## How much of stored voxel data is not Air.
