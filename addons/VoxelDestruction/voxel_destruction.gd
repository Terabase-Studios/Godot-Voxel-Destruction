@tool
extends EditorPlugin
class_name VoxelDestructionGodot

var vox_importer


func _enter_tree() -> void:
	vox_importer = preload("other/vox_importer.gd").new()
	add_import_plugin(vox_importer, true)
	add_autoload_singleton("VoxServer", "other/vox_server.gd")
	add_custom_type("VoxelObject", "Node3D", preload("nodes/vox_object.gd"), preload("nodes/vox_object.svg"))
	add_custom_type("VoxelDamager", "Node3D", preload("nodes/vox_damager.gd"), preload("nodes/vox_damager.svg"))



func _exit_tree() -> void:
	remove_import_plugin(vox_importer)
	remove_autoload_singleton("VoxelServer")
	remove_custom_type("VoxelObject")
	remove_custom_type("VoxelDamager")
