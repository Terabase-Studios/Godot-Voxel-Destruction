extends Camera3D
## Debug Camera

@export var move_speed: float = 5.0
@export var fast_multiplier: float = 3.0
@export var slow_multiplier: float = 0.25
@export var mouse_sensitivity: float = 0.003
@export var scroll_step: float = 1.15
@export var min_speed: float = 0.1
@export var max_speed: float = 200.0

var _looking: bool = false
var _yaw: float = 0.0
var _pitch: float = 0.0


func _ready() -> void:
	_yaw = rotation.y
	_pitch = rotation.x


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_RIGHT:
			_set_looking(mb.pressed)
		elif _looking and mb.pressed:
			if mb.button_index == MOUSE_BUTTON_WHEEL_UP:
				move_speed = clampf(move_speed * scroll_step, min_speed, max_speed)
			elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
				move_speed = clampf(move_speed / scroll_step, min_speed, max_speed)

	elif event is InputEventMouseMotion and _looking:
		var mm: InputEventMouseMotion= event as InputEventMouseMotion
		_yaw -= mm.relative.x * mouse_sensitivity
		_pitch = clampf(_pitch - mm.relative.y * mouse_sensitivity, -PI / 2.0 + 0.01, PI / 2.0 - 0.01)
		rotation = Vector3(_pitch, _yaw, 0.0)


func _process(delta: float) -> void:
	if not _looking:
		return

	var input_dir: Vector3 = Vector3.ZERO
	if Input.is_physical_key_pressed(KEY_W): input_dir.z -= 1.0
	if Input.is_physical_key_pressed(KEY_S): input_dir.z += 1.0
	if Input.is_physical_key_pressed(KEY_A): input_dir.x -= 1.0
	if Input.is_physical_key_pressed(KEY_D): input_dir.x += 1.0
	if Input.is_physical_key_pressed(KEY_E): input_dir.y += 1.0
	if Input.is_physical_key_pressed(KEY_Q): input_dir.y -= 1.0

	if input_dir == Vector3.ZERO:
		return

	var speed: float = move_speed
	if Input.is_physical_key_pressed(KEY_SHIFT):
		speed *= fast_multiplier
	if Input.is_physical_key_pressed(KEY_CTRL):
		speed *= slow_multiplier

	var move: Vector3 = global_transform.basis * Vector3(input_dir.x, 0.0, input_dir.z)
	move += Vector3.UP * input_dir.y
	global_position += move.normalized() * speed * delta


func _set_looking(value: bool) -> void:
	_looking = value
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if value else Input.MOUSE_MODE_VISIBLE


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT and _looking:
		_set_looking(false)
