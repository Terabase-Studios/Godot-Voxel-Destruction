
# Courtesy of rbarongr at https://github.com/rbarongr/GodotFirstPersonController with adaptations
class_name Player extends CharacterBody3D

## Limit one input to one attack. If false, checks for attacks every physics frame.
@export var single_attack: bool = true

@export_category("Player")
@export_range(1, 35, 1) var speed: float = 10 # m/s
@export_range(10, 400, 1) var acceleration: float = 100 # m/s^2

@export_range(0.1, 3.0, 0.1) var jump_height: float = 1 # m
@export_range(0.1, 3.0, 0.1, "or_greater") var camera_sens: float = 1

@export var radius_step: float = 0.5
@export var min_radius: float = 0.1
@export var max_radius: float = 15.0

var jumping: bool = false
var mouse_captured: bool = false

var gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity")

var move_dir: Vector2
var look_dir: Vector2

var walk_vel: Vector3
var grav_vel: Vector3
var jump_vel: Vector3

var cooldown: float = 0

@onready var camera: Camera3D = $Camera
@onready var voxel_damager: VoxDamager = %VoxelDamager as VoxDamager
@onready var raycast: RayCast3D = %RayCast3D as RayCast3D


func _ready() -> void:
	capture_mouse()


func adjust_radius(amount: float) -> void:
	voxel_damager.weapon.radius_multiplier = clampf(
		voxel_damager.weapon.radius_multiplier + amount,
		min_radius,
		max_radius
	)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mouse_button: InputEventMouseButton = event

		if mouse_button.pressed:
			if mouse_button.button_index == MOUSE_BUTTON_WHEEL_UP:
				adjust_radius(radius_step)

			elif mouse_button.button_index == MOUSE_BUTTON_WHEEL_DOWN:
				adjust_radius(-radius_step)

			elif single_attack and mouse_button.button_index == MOUSE_BUTTON_LEFT:
				_fire()

	elif event is InputEventMouseMotion:
		var mouse_motion: InputEventMouseMotion = event as InputEventMouseMotion
		look_dir = mouse_motion.relative * 0.001

		if mouse_captured:
			_rotate_camera()

	if Input.is_action_just_pressed("ui_select"):
		jumping = true

	if Input.is_action_just_pressed("ui_cancel"):
		get_tree().quit()


func _physics_process(delta: float) -> void:
	if not single_attack:
		if Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
			_fire()

	cooldown = clamp(cooldown - delta, 0, 0.1)

	velocity = _walk(delta) + _gravity(delta) + _jump(delta)
	move_and_slide()


func capture_mouse() -> void:
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
	mouse_captured = true


func release_mouse() -> void:
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	mouse_captured = false


func _rotate_camera(sens_mod: float = 1.0) -> void:
	camera.rotation.y -= look_dir.x * camera_sens * sens_mod
	camera.rotation.x = clamp(camera.rotation.x - look_dir.y * camera_sens * sens_mod, -1.5, 1.5)


func _walk(delta: float) -> Vector3:
	var x: int = int(Input.is_key_pressed(KEY_D)) - int(Input.is_key_pressed(KEY_A))
	var y: int = int(Input.is_key_pressed(KEY_S)) - int(Input.is_key_pressed(KEY_W))

	move_dir = Vector2(x, y).normalized()

	var _forward: Vector3 = camera.global_transform.basis * Vector3(move_dir.x, 0, move_dir.y)
	var walk_dir: Vector3 = Vector3(_forward.x, 0, _forward.z).normalized()

	walk_vel = walk_vel.move_toward(walk_dir * speed * move_dir.length(), acceleration * delta)
	return walk_vel


func _gravity(delta: float) -> Vector3:
	grav_vel = Vector3.ZERO if is_on_floor() else grav_vel.move_toward(Vector3(0, velocity.y - gravity, 0), gravity * delta)
	return grav_vel


func _jump(delta: float) -> Vector3:
	if jumping:
		if is_on_floor():
			jump_vel = Vector3(0, sqrt(4 * jump_height * gravity), 0)

		jumping = false
		return jump_vel

	jump_vel = Vector3.ZERO if is_on_floor() else jump_vel.move_toward(Vector3.ZERO, gravity * delta)
	return jump_vel


func _fire() -> void:
	if cooldown == 0:
		if raycast.is_colliding():
			voxel_damager.global_position = raycast.get_collision_point()
			voxel_damager.hit()

		cooldown = 0.1
