class_name HyEndingTimeline
extends RefCounted

## Data-driven ending timeline and particle renderer.
## Based on Ghidra decompilation (menus_ending.c FUN_004455e4, FUN_004456e4,
## FUN_00445b38, FUN_00445e4c) and PE .data table VA 0x0058b0ac:
##   - Step 0: Variant-dependent prelude; animate fairy trajectory, 256 star specks (#5FAEF7), 480 sparkle trail (#7D6E37)
##   - Step 1 (0x00445E48): 6060-tick vertical credits roll (scroll_y = tick * 0x23A0 / 6000)
##       - Background fade: alpha=128 for scroll_y < 0x2140 (8512), linear 0x21C0 - scroll_y to 8640, 0 after
##       - 19 continuous 480px strips: ED_Credit01..18 (indices 0..17) + ED_Logo (index 18)
##   - Step 2 (0x00445FD4): 32-tick closing hold/fade, then finished

const STEP_INIT := 0
const STEP_CREDITS_ROLL := 1
const STEP_CLOSING_HOLD := 2
const STEP_DONE := 3

const SCROLL_TICKS_MAX := 6000
const STEP1_END_TICK := 6060 # 0x17AC
const STEP2_END_TICK := 32
const TOTAL_SCROLL_PX := 0x23A0 # 9120 = 19 * 480
const BG_FADE_START_Y := 0x2140 # 8512
const BG_FADE_END_Y := 0x21C0   # 8640

# Exact SR.exe .data constants (VA 0x0058b09c..0x0058b0a4)
const CONST_58B09C := 98
const CONST_58B0A0 := 181
const CONST_58B0A4 := 236

const STAR_COUNT := 256    # 0x100
const TRAIL_COUNT := 480   # 0x1E0
# Use the fixed timeline clock instead of advancing once per frame.
# three times per 100 ms (3/6/10 at 10 ms or 6/13/20 at 5 ms).
const TICK_SEC := 1.0 / 30.0
# The four variants have distinct prelude lengths.
const VARIANT_TICKS := [0x2058, 0x1A9A, 0x1FA4, 0x20D0]
var intro_ticks := 0

var step_index: int = STEP_INIT
var step_tick: int = 0
var _time_accum: float = 0.0
var is_finished: bool = false

# Fairy / camera trajectory state (8.8 fixed point, exact FUN_004455e4)
var cam_vx: int = 0xF5
var cam_vy: int = -327 # 0xFFFFFEB9
var cam_timer: int = 50 # 0x32
var fairy_x: int = 0x3000
var fairy_y: int = -0x4000
var dir_state: int = 0
var dir_timer: int = 90
var anim_frame: int = 0

# 480 sparkle trail particles (ring buffer)
var trail_cursor: int = 0
var trail_x: PackedInt32Array = PackedInt32Array()
var trail_y: PackedInt32Array = PackedInt32Array()
var trail_vx: PackedInt32Array = PackedInt32Array()
var trail_vy: PackedInt32Array = PackedInt32Array()
var trail_life: PackedInt32Array = PackedInt32Array()

# 256 background star specks (8.8 fixed point, mod 0x28000 x 0x1E000)
var star_x: PackedInt32Array = PackedInt32Array()
var star_y: PackedInt32Array = PackedInt32Array()

var _rng: RandomNumberGenerator = RandomNumberGenerator.new()


func _init(seed_val: int = 0x454E4431) -> void:
	trail_x.resize(TRAIL_COUNT)
	trail_y.resize(TRAIL_COUNT)
	trail_vx.resize(TRAIL_COUNT)
	trail_vy.resize(TRAIL_COUNT)
	trail_life.resize(TRAIL_COUNT)
	star_x.resize(STAR_COUNT)
	star_y.resize(STAR_COUNT)
	_rng.seed = seed_val
	reset()


func reset(variant_id: int = 0) -> void:
	## Exact FUN_004455e4 (Step 0 initializer)
	intro_ticks = VARIANT_TICKS[variant_id] - SCROLL_TICKS_MAX
	step_index = STEP_INIT
	step_tick = 0
	_time_accum = 0.0
	is_finished = false

	cam_vx = 0xF5
	cam_vy = -327
	cam_timer = 50
	fairy_x = 0x3000
	fairy_y = -0x4000
	dir_state = 0
	dir_timer = (_rng.randi() % 30) + 90
	anim_frame = 0
	trail_cursor = 0

	for i in range(TRAIL_COUNT):
		trail_life[i] = -1
		trail_x[i] = 0
		trail_y[i] = 0
		trail_vx[i] = 0
		trail_vy[i] = 0

	for i in range(STAR_COUNT):
		star_x[i] = (_rng.randi() % 640) << 8
		star_y[i] = (_rng.randi() % 480) << 8


# Render state is touched only by the fixed ticks, not by their fractional debt.
func step_seconds(delta_sec: float) -> bool:
	if is_finished:
		return false
	_time_accum += maxf(0.0, delta_sec)
	var ticks := floori(_time_accum / TICK_SEC + 0.000001)
	if ticks <= 0:
		return false
	_time_accum -= float(ticks) * TICK_SEC
	advance_ticks(ticks)
	return true


func advance_ticks(delta_ticks: int) -> void:
	if is_finished or delta_ticks <= 0:
		return
	for _t in range(delta_ticks):
		if step_index == STEP_INIT:
			_update_particles(1, true)
			step_tick += 1
			if step_tick >= intro_ticks:
				step_index = STEP_CREDITS_ROLL
				step_tick = 0
		elif step_index == STEP_CREDITS_ROLL:
			_update_particles(1, true)
			step_tick += 1
			if step_tick > STEP1_END_TICK:
				step_index = STEP_CLOSING_HOLD
				step_tick = 0
		elif step_index == STEP_CLOSING_HOLD:
			step_tick += 1
			if step_tick >= STEP2_END_TICK:
				step_index = STEP_DONE
				is_finished = true
				break


func get_scroll_y() -> int:
	if step_index == STEP_INIT:
		return 0
	if step_index != STEP_CREDITS_ROLL:
		return TOTAL_SCROLL_PX
	var t := clampi(step_tick, 0, SCROLL_TICKS_MAX)
	return int((t * TOTAL_SCROLL_PX) / SCROLL_TICKS_MAX)


func get_bg_alpha() -> int:
	var sy := get_scroll_y()
	if sy < BG_FADE_START_Y:
		return 128
	elif sy < BG_FADE_END_Y:
		return BG_FADE_END_Y - sy
	return 0


func get_active_credit_pages() -> Dictionary:
	## Exact FUN_00445e4c vertical split between page0 (top strip) and page1 (bottom strip).
	var sy := get_scroll_y()
	var rel := sy - 480
	if rel < 0:
		return {"page0": -1, "page1": 0, "split_y": 480 - sy, "sub_y": 0}
	var p0 := int(rel / 480)
	var sub_y := rel % 480
	return {"page0": p0, "page1": p0 + 1, "split_y": 480 - sub_y, "sub_y": sub_y}


func _update_particles(dt: int, move_camera: bool) -> void:
	## Exact FUN_004456e4 particle & trajectory update
	var cvx := 0
	var cvy := 0
	if move_camera:
		cam_timer -= dt
		if cam_timer < 0:
			cam_timer = 50
			cam_vx = int(fairy_x / 50)
			cam_vy = int(fairy_y / 50)
		cvx = cam_vx
		cvy = cam_vy

	dir_timer -= dt
	if dir_timer < 0:
		dir_state = (dir_state + 1) % 4
		if dir_state == 1 or dir_state == 3:
			dir_timer = 30
		else:
			dir_timer = (_rng.randi() % 30) + 90

	anim_frame = (anim_frame + 1) % 6

	var wind_x := 0
	var wind_y := 0
	if dir_state == 0:
		wind_x = int((CONST_58B0A0 * -0x640) / 256)
		wind_y = int((CONST_58B0A0 * 0x640) / 256)
	elif dir_state == 2:
		wind_x = -0x640
		wind_y = 0
	else:
		wind_x = int((CONST_58B0A4 * -0x640) / 256)
		wind_y = int((CONST_58B09C * 0x640) / 256)

	for _spawn in range(8):
		var jx := (_rng.randi() % 3) - 3
		var jy := (_rng.randi() % 3) - 3
		trail_x[trail_cursor] = jx * 256 + fairy_x
		trail_y[trail_cursor] = jy * 256 + fairy_y
		var rx := 0
		var ry := 0
		for _try in range(10):
			rx = (_rng.randi() % 60) - 30
			ry = (_rng.randi() % 60) - 30
			if rx * rx + ry * ry < 900:
				break
		trail_vx[trail_cursor] = int((rx * 256 + wind_x) / 60)
		trail_vy[trail_cursor] = int((ry * 256 + wind_y) / 60)
		trail_life[trail_cursor] = 60
		trail_cursor = (trail_cursor + 1) % TRAIL_COUNT

	for i in range(TRAIL_COUNT):
		if trail_life[i] >= 0:
			trail_life[i] -= dt
			trail_x[i] += (trail_vx[i] - cvx) * dt
			trail_y[i] += (trail_vy[i] - cvy) * dt

	var fx_v := 0
	var fy_v := 0
	if dir_state == 0:
		fx_v = int((CONST_58B0A0 * 400) / 256)
		fy_v = int((CONST_58B0A0 * -400) / 256)
	elif dir_state == 2:
		fx_v = 400
		fy_v = 0
	else:
		fx_v = int((CONST_58B0A4 * 400) / 256)
		fy_v = int((CONST_58B09C * -400) / 256)

	fairy_x += (fx_v - cvx) * dt
	fairy_y += ((fy_v - cvy) + 100) * dt

	for i in range(STAR_COUNT):
		if (_rng.randi() % 16) == 0:
			star_x[i] = (_rng.randi() % 640) << 8
			star_y[i] = (_rng.randi() % 480) << 8
		else:
			var sx := star_x[i] - cvx * dt
			var sy := star_y[i] - cvy * dt
			while sx < 0: sx += 0x28000
			while sx >= 0x28000: sx -= 0x28000
			while sy < 0: sy += 0x1E000
			while sy >= 0x1E000: sy -= 0x1E000
			star_x[i] = sx
			star_y[i] = sy


func render_background_particles(dst: UrgalSurface) -> void:
	## Exact FUN_00445b38 star specks (#5FAEF7) + golden trail (#7D6E37) scaled by bg_alpha / 128.
	if dst == null or not dst.is_valid():
		return
	var alpha := get_bg_alpha()
	if alpha <= 0:
		return
	var img := dst.image
	var scale := float(alpha) / 128.0
	var star_col := Color((0x5F * scale) / 255.0, (0xAE * scale) / 255.0, (0xF7 * scale) / 255.0, 1.0)
	for i in range(STAR_COUNT):
		var px := star_x[i] >> 8
		var py := star_y[i] >> 8
		if px >= 0 and px < 640 and py >= 0 and py < 480:
			img.set_pixel(px, py, star_col)

	var trail_col := Color((0x7D * scale) / 255.0, (0x6E * scale) / 255.0, (0x37 * scale) / 255.0, 1.0)
	for i in range(TRAIL_COUNT):
		if trail_life[i] >= 0:
			var px := (trail_x[i] >> 8) + 400
			var py := (trail_y[i] >> 8) + 160
			if px >= 0 and px < 640 and py >= 0 and py < 480:
				img.set_pixel(px, py, trail_col)
