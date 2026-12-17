@tool
extends Node

## Array of [VoxObject]s
var vox_objects: Dictionary[VoxObject, bool]


func _ready():
	if not Engine.is_editor_hint():
		_setup_budget()


func _process(_delta: float) -> void:
	_process_queues()


# |--------------------------------------------------|
# |     This is the section for queue budgeting.     |
# | For organizational purposes, all class variables |
# |   and functions related to budgeting live here.  |
# |       Thank you for your understanding. =)       |
# |--------------------------------------------------|

var _target_hz: float = Engine.max_fps
var _frame_budget_pct: float = 0.4 # Use up to 40% of the frame
var _safety_margin_usec: int = 300 # Some extra room
var _frame_clock: FrameClock # Used to figure out how much time non-VD stuff took
var _budget_ready := false # Wait to process_queues until everything is set
var _target_usec := int((1.0 / _target_hz) * 1_000_000) # Target usec for budgeting
var _render_estimate_usec: float = 0.0 # How much we think rendering would take
var _viewport_rid: RID # Get rendering costs

func _setup_budget():
	if Engine.is_editor_hint():
		return
	if _target_hz == 0:
		push_warning("[VD ADDON] No max_fps is set! It is highly suggested to set max_fps for the frame budgeter to work correctly. 60 fps is recommended.")
	_viewport_rid = get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(_viewport_rid, true) # Track rendering time
	process_priority = 9999 # Run last to use remaining budget
	_frame_clock = FrameClock.new()
	_frame_clock.name = "FrameClock"
	add_child(_frame_clock)
	_budget_ready = true


func _time_elapsed() -> int:
	# Get time elapsed in _process so far
	var elapsed: int = Time.get_ticks_usec() - _frame_clock.process_frame_start_usec
	# Get CPU time for rendering last frame. Both calls return MILLISECONDS.
	var viewport_cpu_time: float = RenderingServer.viewport_get_measured_render_time_cpu(_viewport_rid)
	var frame_setup_time: float = RenderingServer.get_frame_setup_time_cpu()
	# Convert to microseconds before adding, everything else here is in usec.
	elapsed += int((viewport_cpu_time + frame_setup_time) * 1000.0)
	return elapsed


func _process_queues():
	if not _budget_ready:
		return

	# Fallback if no max_fps is set
	if _target_hz == 0:
		_target_usec = int(get_process_delta_time() * 1_000_000.0)

	var budget: int = int(_target_usec * _frame_budget_pct) - _time_elapsed() - _safety_margin_usec
	if budget <= 0:
		return

	var deadline := Time.get_ticks_usec() + budget

	# Phases run across ALL objects, in dependency order:
	# damage edits voxel data and fills the collision + rendering queues,
	# so those two get to run later in the same frame if budget remains.
	for phase in PHASE_ORDER:
		if not _drain_phase(phase, deadline):
			return # Out of time, the rest waits for next frame.


# |--------------------------------------------------|
# |   Draining the VoxObject queues                  |
# |--------------------------------------------------|

enum Phase { DAMAGE, COLLISION, RENDERING }
const PHASE_ORDER: Array[Phase] = [Phase.DAMAGE, Phase.COLLISION, Phase.RENDERING]


# Processes queued chunks of one phase for every object until the queues are
# empty or the budget runs out. Returns false if it ran out of time.
func _drain_phase(phase: Phase, deadline_usec: int) -> bool:
	for vox_object in vox_objects:
		if not is_instance_valid(vox_object):
			continue
		var queue := _get_queue(vox_object, phase)
		if queue.is_empty():
			continue
		# Snapshot the keys, the queue is modified while we work through it.
		for chunk_index: Vector3i in queue.keys():
			if Time.get_ticks_usec() >= deadline_usec:
				return false
			_process_chunk(vox_object, phase, chunk_index)
	return true


func _get_queue(vox_object: VoxObject, phase: Phase) -> Dictionary:
	match phase:
		Phase.DAMAGE: return vox_object.damage_queue
		Phase.COLLISION: return vox_object.collision_queue
		Phase.RENDERING: return vox_object.rendering_queue
	return {}


func _process_chunk(vox_object: VoxObject, phase: Phase, chunk_index: Vector3i) -> void:
	match phase:
		Phase.DAMAGE:
			var job: Dictionary = vox_object.damage_queue[chunk_index]
			vox_object.damage_queue.erase(chunk_index)
			vox_object._damage_chunk(chunk_index, job["weapon"], job["center"])

		Phase.COLLISION:
			vox_object.collision_queue.erase(chunk_index)
			if vox_object.vox_resource == null:
				return
			vox_object._regenerate_chunk_collision(chunk_index)
			if vox_object.debug_show_chunks or vox_object.debug_show_collision:
				vox_object._invalidate_debug_chunk(chunk_index)

		Phase.RENDERING:
			vox_object.rendering_queue.erase(chunk_index)
			if vox_object.vox_resource == null or vox_object._voxel_texture == null:
				return
			if not vox_object._chunk_to_layer.has(chunk_index):
				return
			vox_object._update_gpu_chunk(chunk_index)
