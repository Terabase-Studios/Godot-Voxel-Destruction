@tool
extends EditorPlugin
class_name VoxelDestructionGodot

var vox_importer


func _enter_tree() -> void:
	vox_importer = preload("other/vox_importer.gd").new()
	add_import_plugin(vox_importer, true)


func _exit_tree() -> void:
	remove_import_plugin(vox_importer)
