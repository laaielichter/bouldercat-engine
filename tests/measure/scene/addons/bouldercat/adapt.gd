class_name BcAdapt
extends Node
## Fits a 3D game to the computer it runs on, by measuring instead of by a list of graphics cards.
##
## Make it an autoload. Twice per second it compares how long the graphics card and the processor work on a frame with the
## time there is. Too slow: less resolution, then smaller shadows. Time left: back up, to what the game itself asks for or
## to best_scale. What fits is remembered for the next start. See docs/every-computer.md.

## The graphics card got another level. 0 is the best.
signal level_changed(level: int)
## The processor needs less work, or can have more again: 1.0, 0.75, 0.5 or 0.25. What that means is up to the game.
signal detail_changed(detail: float)

const FILE := "user://bouldercat_adapt.cfg"
const DETAILS: Array[float] = [1.0, 0.75, 0.5, 0.25]


## One half of the computer. Knows how heavy each level is compared to the others, and which level fits the time.
class Half:
	extends RefCounted
	var costs: Array[float] = []
	var level := 0
	var _slow := 0
	var _calm := 0
	var _raised_at := -INF
	var _wait := 30.0 # How long a level that turned out too heavy isn't tried again.
	var _not_before := -INF

	func _init(level_costs: Array[float]) -> void:
		costs = level_costs

	## ms: what a frame takes now. available: what it may take. Returns whether the level changed.
	func judge(ms: float, available: float, now: float) -> bool:
		if ms > available * 0.95:
			_calm = 0
			_slow += 1
			if _slow < 2 or level == costs.size() - 1:
				return false
			_slow = 0
			var goal := costs[level] * available * 0.85 / ms
			level += 1
			if now - _raised_at < 10.0: # Going up was a mistake, and the level before it was fine.
				_not_before = now + _wait
				_wait = minf(_wait * 2.0, 600.0)
				return true
			while level < costs.size() - 1 and costs[level] > goal:
				level += 1
			return true
		_slow = 0
		if level > 0 and ms * costs[level - 1] / costs[level] < available * 0.8 and now >= _not_before:
			_calm += 1
			if _calm >= 6:
				_calm = 0
				_raised_at = now
				level -= 1
				return true
		else:
			_calm = 0
		return false


## Frames per second to aim for. 0: the refresh rate of the screen, but at most highest_fps.
@export var target_fps := 0.0
@export var highest_fps := 120.0
## Never less resolution than this part of the window.
@export_range(0.25, 1.0) var lowest_scale := 0.5
## Above 1.0 a strong graphics card draws more pixels than the screen has, for a calmer image.
@export_range(1.0, 2.0) var best_scale := 1.0

## The last measurement in milliseconds. gpu_ms is -1 when this computer can't measure it.
var gpu_ms := 0.0
var cpu_ms := 0.0
## What holds the frame rate back: "gpu", "cpu" or "nothing".
var limited_by := "nothing"
## How much work the processor can have, see detail_changed.
var detail := 1.0
var active := false

var _gpu: Half
var _cpu: Half
var _scales: Array[float] = []
var _own := {} # The settings of the game itself.
var _key := ""
var _frame_began := 0
var _frame_last := 0
var _samples_gpu := PackedFloat32Array()
var _samples_cpu := PackedFloat32Array()
var _samples_all := PackedFloat32Array()
var _skip := 0
var _window_began := 0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	# Tests, pictures and measurements have to be the same each time, so there it only works when asked: bench --adapt.
	var wish := OS.get_environment("BOULDERCAT_ADAPT")
	if DisplayServer.get_name() == "headless" or wish == "0" or OS.has_feature("movie") or (OS.has_environment("BOULDERCAT_JOB") and wish != "1"):
		return
	_start.call_deferred() # So that _ready() of the main scene can still set best_scale and lowest_scale.


func _start() -> void:
	active = true
	var root := get_tree().root
	_own = {
		"scale": root.scaling_3d_scale,
		"mode": root.scaling_3d_mode,
		"lod": root.mesh_lod_threshold,
		"sun": int(ProjectSettings.get_setting_with_override("rendering/lights_and_shadows/directional_shadow/size")),
		"sun_16": bool(ProjectSettings.get_setting_with_override("rendering/lights_and_shadows/directional_shadow/16_bits")),
		"lamps": root.positional_shadow_atlas_size,
	}
	for factor: float in [2.0, 1.7, 1.4, 1.2]:
		if factor <= best_scale:
			_scales.append(factor)
	var first := _scales.size()
	for factor: float in [1.0, 0.87, 0.77, 0.67, 0.58, 0.5, 0.4, 0.32, 0.25]:
		if factor >= lowest_scale:
			_scales.append(factor)
	var costs: Array[float] = []
	for factor in _scales:
		costs.append(factor * factor)
	costs.append(costs.back() * 0.8) # Smallest shadows; the resolution stays.
	_scales.append(_scales.back())
	_gpu = Half.new(costs)
	_cpu = Half.new(DETAILS.duplicate())
	_key = "%s, %s, %dx%d" % [RenderingServer.get_video_adapter_name(), RenderingServer.get_current_rendering_method(), root.size.x, root.size.y]
	var file := ConfigFile.new()
	file.load(FILE) # An error only means that there is nothing yet.
	_gpu.level = clampi(int(file.get_value("level", _key.md5_text(), first)), 0, costs.size() - 1)
	RenderingServer.viewport_set_measure_render_time(root.get_viewport_rid(), true)
	get_tree().physics_frame.connect(_begin)
	get_tree().process_frame.connect(_begin)
	RenderingServer.frame_pre_draw.connect(_end)
	_apply()


func _exit_tree() -> void:
	if active:
		var file := ConfigFile.new()
		file.load(FILE)
		file.set_value("level", _key.md5_text(), _gpu.level)
		file.save(FILE)


## For a line on screen or a log.
func describe() -> Dictionary:
	if not active:
		return {"active": false}
	return {"active": true, "level": _gpu.level, "scale": get_tree().root.scaling_3d_scale, "detail": detail, "gpu_ms": gpu_ms, "cpu_ms": cpu_ms, "limited_by": limited_by, "target_ms": _target_ms()}


func _target_ms() -> float:
	var fps := target_fps
	if fps <= 0.0:
		fps = DisplayServer.screen_get_refresh_rate(get_window().current_screen)
		fps = minf(fps if fps > 0.0 else 60.0, highest_fps)
	if Engine.max_fps > 0:
		fps = minf(fps, Engine.max_fps)
	return 1000.0 / fps


func _begin() -> void:
	if _frame_began == 0:
		_frame_began = Time.get_ticks_usec()


func _end() -> void:
	var now := Time.get_ticks_usec()
	var root := get_tree().root.get_viewport_rid()
	var scripts := (now - _frame_began) / 1000.0 if _frame_began else 0.0
	var whole := (now - _frame_last) / 1000.0
	_frame_began = 0
	_frame_last = now
	if _skip > 0: # The measurement of the graphics card is a few frames old, and a change costs time itself.
		_skip -= 1
		_window_began = now
		return
	_samples_cpu.append(scripts + RenderingServer.viewport_get_measured_render_time_cpu(root) + RenderingServer.get_frame_setup_time_cpu())
	_samples_gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(root))
	_samples_all.append(whole)
	if now - _window_began >= 500000 and _samples_all.size() >= 5:
		_window_began = now
		_judge(_middle(_samples_gpu), _middle(_samples_cpu), _middle(_samples_all), now / 1000000.0)
		_samples_gpu.clear()
		_samples_cpu.clear()
		_samples_all.clear()


# The middle one, so that a single slow frame while loading changes nothing.
static func _middle(values: PackedFloat32Array) -> float:
	values.sort()
	return values[values.size() / 2]


func _judge(gpu: float, cpu: float, whole: float, now: float) -> void:
	var target := _target_ms()
	cpu_ms = cpu
	gpu_ms = gpu if gpu > 0.0 else -1.0
	if gpu <= 0.0:
		# No clock on the graphics card. A frame that is late while the processor had time left is late because of it.
		gpu = whole if whole > target * 1.1 and cpu < whole * 0.8 else target * 0.5
	limited_by = "nothing"
	if maxf(gpu, cpu) > target * 0.95:
		limited_by = "gpu" if gpu >= cpu else "cpu"
	if _cpu.judge(cpu, target, now):
		detail = DETAILS[_cpu.level]
		detail_changed.emit(detail)
	# When the processor is the slow one, a worse image doesn't make the game faster. So the graphics card gets that time.
	if _gpu.judge(gpu, maxf(target, cpu), now):
		_apply()
		level_changed.emit(_gpu.level)


func _apply() -> void:
	# Only what changes without building shaders again. Antialiasing and soft shadows would make the game stutter here.
	var root := get_tree().root
	var level := _gpu.level
	var factor := _scales[level]
	var last := level == _scales.size() - 1
	root.scaling_3d_scale = float(_own.scale) * factor
	if _own.mode == Viewport.SCALING_3D_MODE_BILINEAR and RenderingServer.get_current_rendering_method() == "forward_plus":
		root.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR if root.scaling_3d_scale < 1.0 else Viewport.SCALING_3D_MODE_BILINEAR
	root.mesh_lod_threshold = float(_own.lod) * (1.0 if factor >= 1.0 else 2.0 if factor > 0.6 else 4.0)
	var smaller := 1 if factor > 0.7 else 2
	if last:
		smaller = 4
	RenderingServer.directional_shadow_atlas_set_size(maxi(int(_own.sun) / smaller, 256), _own.sun_16)
	root.positional_shadow_atlas_size = int(_own.lamps) / smaller
	_skip = 10
	_samples_gpu.clear()
	_samples_cpu.clear()
	_samples_all.clear()
