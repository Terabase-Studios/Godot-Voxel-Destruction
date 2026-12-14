@tool
extends Resource
class_name VoxWeapon
## Defines how far damage reaches into each [member VoxMaterial] [member VoxMaterial.tier] [br]
## The idea is to have tool that can destroy a chunk of wood and only dent concrete

@export var name: String ## Name of the damager
@export var radius_multiplier := 1.0
@export_group("Radius per tier (meters)")
@export var extremely_soft := 1.0
@export var very_soft := 0.8
@export var soft := 0.6
@export var medium := 0.4
@export var hard := 0.2
@export var very_hard := 0.0
@export var extremely_hard := 0.0

## Returns the damage radius for a [member VoxMaterial.tier]
func get_radius(tier: int) -> float:
	match tier:
		0: return extremely_soft * radius_multiplier
		1: return very_soft * radius_multiplier
		2: return soft * radius_multiplier
		3: return medium * radius_multiplier
		4: return hard * radius_multiplier
		5: return very_hard * radius_multiplier
		6: return extremely_hard * radius_multiplier
	return 0.0

## Largest radius, for deciding which voxels to check
func get_max_radius() -> float:
	return [extremely_soft, very_soft, soft, medium, hard, very_hard, extremely_hard].max() * radius_multiplier
