@tool
extends Area3D
class_name VoxDamager

var _hit_pending := false


func hit() -> void:
	_hit_pending = true


func _physics_process(_delta: float) -> void:
	if not _hit_pending:
		return

	_hit_pending = false
	_hit_physics()


func _hit_physics() -> void:
	var space := get_world_3d().direct_space_state

	var hit_chunks: Dictionary[VoxObject, Dictionary] = {}

	for child in get_children():
		var collision_shape := child as CollisionShape3D
		if not collision_shape or not collision_shape.shape:
			continue

		var query := PhysicsShapeQueryParameters3D.new()
		query.shape = collision_shape.shape
		query.transform = collision_shape.global_transform
		query.collision_mask = collision_mask
		query.collide_with_bodies = true
		query.collide_with_areas = false

		var results := space.intersect_shape(query, 4096)

		for result: Dictionary in results:
			var body: RID = result["rid"]
			var instance_id := PhysicsServer3D.body_get_object_instance_id(body)

			if instance_id == 0:
				continue

			var vox := instance_from_id(instance_id) as VoxObject
			if not vox or not vox._body_to_chunk.has(body):
				continue

			var chunk: Vector3i = vox._body_to_chunk[body]

			if not hit_chunks.has(vox):
				hit_chunks[vox] = {}

			hit_chunks[vox][chunk] = true

	for vox: VoxObject in hit_chunks:
		for chunk: Vector3i in hit_chunks[vox]:
			vox.damage_chunk(chunk)
