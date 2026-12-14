@tool
extends Resource
class_name VoxMaterial
@export var name: String ## Name of the material.
@export_enum("Extremely Soft", "Very Soft", "Soft", "Medium", "Hard", "Very Hard", "Extremely Hard") var tier = 3 ## Used in [member VoxDamager] to decide how each material is damaged.
@export var density := 1.0 ## Relative to water (1.0). Determines weight and buoyancy.
@export var physics_material: PhysicsMaterial ## [member PhysicsMaterial] used in physics.
@export var custom_properties: Dictionary[String, Variant] = {} ## Define your own properties!
@export_group("Visuals")
## Metallic value passed to the shader
@export var metallic: float = 0.0:
	set(value):
		metallic = value
		emit_changed()
## Roughness value passed to the shader
@export var roughness: float = 0.0:
	set(value):
		roughness = value
		emit_changed()
## Emission value passed to the shader
@export var emission: float = 0.0:
	set(value):
		emission = value
		emit_changed()
## Transparency value passed to the shader
@export var transparency: float = 0.0:
	set(value):
		transparency = value
		emit_changed()
