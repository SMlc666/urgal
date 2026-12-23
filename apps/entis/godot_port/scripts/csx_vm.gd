extends RefCounted
class_name CsxVM

const NativeUiModal = preload("res://scripts/native_ui_modal.gd")
const CsxIndexReader = preload("res://scripts/csx_index.gd")
const CsxHostClass = preload("res://scripts/csx_host.gd")
const CsxBytecodeReader = preload("res://scripts/csx_bytecode.gd")

# Typed input observations reflect authored poll results, not queue insertion.
signal scoped_filter_press_returned(window: CsxHostClass.HostWindow, scope: int, frame: StackFrame,
	filter: CsxHostClass.HostInputFilter, index: int, serial: int, value: int)
signal owned_story_input_sample(phase: StringName, receiver: RefCounted, key: int, dev: int, value: int)
signal owned_story_idle_committed(frame: StackFrame)
signal owned_story_message_output(sprite: CsxHostClass.HostSprite, revision: int)
signal owned_story_command_polled(window: CsxHostClass.HostWindow, output: Variant, consume: int, result: int)
signal owned_select_row_attached(setup: StackFrame, window: CsxHostClass.HostWindow, row: CsxHostClass.HostSprite)
signal owned_select_result_written(frame: StackFrame, receiver: CsxInstance, value: Variant)

const MAX_CONSTSTR_ENTRIES := 1000000
const MAX_CONSTSTR_SECTION_BYTES := 67108864
const MAX_VM_EVAL_STACK := 65536
const MAX_VM_CALL_ARGUMENTS := 4096
const MAX_VM_CALL_DEPTH := 1000
const MAX_VM_LOCALS := 65536
const MAX_VM_BLOCK_DEPTH := 4096
const MAX_VM_OBJECT_FIELDS := 65536
const MAX_VM_ARRAY_ENTRIES := 65536
const MAX_SYNC_STEPS := 10000000
const MAX_SYNC_NESTED_DEPTH := 32
const MAX_DETACH_ACTIVATION_MS := 1000.0
const DETACH_WATCHDOG_USEC := 1500000

const OPCODES := ["new", "free", "load", "store", "enter", "leave", "jump", "cjump", "call", "return", "element", "element_indirect", "operate", "unary", "compare"]
const TYPES := ["object", "reference", "array", "hash", "integer", "real", "string"]


class CsxRef extends RefCounted:
	const MAX_ARRAY_INDEX := 65535
	const MAX_FIELD_INDEX := 65535
	const MAX_DICTIONARY_ENTRIES := 65536
	var container: Variant
	var key: Variant
	var is_declaration: bool = false

	func _init(p_container: Variant = null, p_key: Variant = null, p_is_decl: bool = false) -> void:
		container = p_container
		key = p_key
		is_declaration = p_is_decl

	func get_value() -> Variant:
		if container == null:
			return null
		if container is Dictionary:
			return container.get(key, null)
		elif container is Array:
			var idx := int(key)
			if idx >= 0 and idx < container.size():
				return container[idx]
			return null
		elif container is CsxInstance:
			var inst := container as CsxInstance
			if key is int:
				return inst.get_field_by_index(int(key))
			return inst.get_field(str(key))
		elif container is CsxHostClass.HostResourceManager:
			var r: Variant = (container as CsxHostClass.HostResourceManager).get_resource(str(key))
			if r != null:
				return r
			return (container as CsxHostClass.HostResourceManager).fields.get(key, null)
		elif container is CsxHostClass.HostSprite:
			return (container as CsxHostClass.HostSprite).fields.get(key, null)
		elif container is CsxHostClass.HostWindow:
			return (container as CsxHostClass.HostWindow).fields.get(key, null)
		return null

	func set_value(val: Variant) -> bool:
		if container == null:
			return false
		if container is Dictionary:
			if not container.has(key) and container.size() >= MAX_DICTIONARY_ENTRIES:
				return false
			container[key] = val
		elif container is Array:
			var idx := int(key)
			if idx < 0 or (idx >= container.size() and idx > MAX_ARRAY_INDEX):
				return false
			if idx >= 0:
				while container.size() <= idx:
					container.append(null)
				container[idx] = val
		elif container is CsxInstance:
			var inst := container as CsxInstance
			if key is int:
				return inst.set_field_by_index(int(key), val)
			else:
				inst.set_field(str(key), val)
		elif container is CsxHostClass.HostResourceManager:
			var manager_fields := (container as CsxHostClass.HostResourceManager).fields
			if not _set_dictionary_value(manager_fields, key, val): return false
		elif container is CsxHostClass.HostSprite:
			var sprite_fields := (container as CsxHostClass.HostSprite).fields
			if not _set_dictionary_value(sprite_fields, key, val): return false
		elif container is CsxHostClass.HostWindow:
			var window_fields := (container as CsxHostClass.HostWindow).fields
			if not _set_dictionary_value(window_fields, key, val): return false
		return true

	func _set_dictionary_value(target: Dictionary, field_key: Variant, value: Variant) -> bool:
		if not target.has(field_key) and target.size() >= MAX_DICTIONARY_ENTRIES:
			return false
		target[field_key] = value
		return true


class CsxInstance extends RefCounted:
	var authored_form_refs: Array[WeakRef] = []
	const MAX_FIELD_INDEX := 65535
	const MAX_FIELDS := 65536
	var type_name: String
	var fields: Dictionary = {}
	var field_names: Array[String] = []
	var native_tone_filter: Variant = null

	func _init(p_type_name: String) -> void:
		type_name = p_type_name

	func get_field(name: String) -> Variant:
		return fields.get(name, null)

	func get_field_by_index(idx: int) -> Variant:
		if idx >= 0 and idx < field_names.size():
			return fields.get(field_names[idx], null)
		return null

	func set_field(name: String, val: Variant) -> bool:
		if not fields.has(name):
			if fields.size() >= MAX_FIELDS:
				return false
			field_names.append(name)
		fields[name] = val
		return true

	func set_field_by_index(idx: int, val: Variant) -> bool:
		if idx < 0 or idx > MAX_FIELD_INDEX:
			return false
		if idx >= 0 and idx < field_names.size():
			fields[field_names[idx]] = val
		else:
			while field_names.size() <= idx:
				field_names.append("__f_%d" % field_names.size())
			fields[field_names[idx]] = val
		return true

	func has_field(name: String) -> bool:
		return fields.has(name)


class CsxObjectCreationError extends RefCounted:
	## Returned by create_object when a declared constructor fails. Any work the
	## constructor completed before failure remains applied to VM/game state.
	var target_class: String
	var error: String
	var side_effects_may_have_occurred: bool

	func _init(p_target_class: String, p_error: String, p_side_effects: bool) -> void:
		target_class = p_target_class
		error = p_error
		side_effects_may_have_occurred = p_side_effects


class StackFrame extends RefCounted:
	const MAX_LOCALS := 65536
	var name: String
	var return_ip: int = -1
	var locals: Dictionary = {}
	var local_order: Array[String] = []
	var this_obj: Variant = null
	var exception_handlers: Array[Dictionary] = []
	var pending_catch: Dictionary = {}
	var block_depth: int = 0
	var block_locals: Array[int] = []
	var last_new_var_name: String = ""
	var last_new_stack_size: int = -1
	var has_native_command_poll := false
	var selection_input_roots: Array[WeakRef] = []
	var authored_form_ref: WeakRef
	var has_owned_modal_surface := false
	var authored_input_filter_ref: WeakRef
	var authored_input_filter_query := -1
	var authored_input_filter_scope := -1
	var authored_input_filter_window := 0
	var authored_input_filter_revision := 0

	func note_authored_input_query(filter: CsxHostClass.HostInputFilter, window_id: int, scope: int, index: int) -> void:
		if authored_input_filter_ref == null or authored_input_filter_ref.get_ref() != filter:
			authored_input_filter_ref = weakref(filter)
			authored_input_filter_revision += 1
		if authored_input_filter_query != index or authored_input_filter_scope != scope or authored_input_filter_window != window_id:
			authored_input_filter_query = index
			authored_input_filter_scope = scope
			authored_input_filter_window = window_id
			authored_input_filter_revision += 1

	func _init(p_name: String, p_return_ip: int = -1, p_this: Variant = null) -> void:
		name = p_name
		return_ip = p_return_ip
		this_obj = p_this

	func add_local(var_name: String, val: Variant) -> bool:
		if local_order.size() >= MAX_LOCALS:
			return false
		locals[var_name] = val
		local_order.append(var_name)
		return true

	func set_local(var_name: String, val: Variant) -> void:
		locals[var_name] = val

	func get_local(var_name: String) -> Variant:
		return locals.get(var_name, null)

	func get_local_by_index(idx: int) -> Variant:
		if idx >= 0 and idx < local_order.size():
			return locals.get(local_order[idx], null)
		return null


class DeferredWindowDetach extends RefCounted:
	var frame_ref: WeakRef
	var window_ref: WeakRef
	var sprite_ref: WeakRef
	var attachment_generation: int
	var activation_generation: int
	var deadline_usec: int

	func _init(frame: StackFrame, window: CsxHostClass.HostWindow, sprite: CsxHostClass.HostSprite, deadline: int) -> void:
		frame_ref = weakref(frame)
		window_ref = weakref(window)
		sprite_ref = weakref(sprite)
		attachment_generation = sprite.window_attachment_generation
		activation_generation = sprite.activation_generation
		deadline_usec = deadline

	func still_owns(window: CsxHostClass.HostWindow, sprite: CsxHostClass.HostSprite) -> bool:
		return (window != null and sprite != null and sprite.root_window == window
			and sprite.window_attachment_generation == attachment_generation
			and sprite.activation_generation == activation_generation
			and window.root_sprites.has(sprite))


static func is_truthy(val: Variant) -> bool:
	if val == null:
		return false
	if val is bool:
		return val
	if val is int or val is float:
		return val != 0
	if val is String:
		return not val.is_empty()
	if val is Array or val is Dictionary:
		return not val.is_empty()
	return true


const INLINE_STRING_CACHE_ENTRIES := 4096
const INLINE_STRING_CACHE_MAX_UNITS := 128
var _inline_strings: Dictionary[int, String] = {}
var _image := PackedByteArray()
var image: PackedByteArray:
	get:
		return _image
	set(value):
		_image = value
		_inline_strings.clear()
		instruction_starts = PackedInt32Array()
		_image_validation_attempted = false
		_image_validation_error = ""
var const_strings: Array[String] = []
var instruction_starts := PackedInt32Array()
var bytecode_decoder := CsxBytecodeReader.new()
var _image_validation_attempted: bool = false
var _image_validation_error: String = ""
var functions: Dictionary = {} # name -> int (address)
var functions_lower: Dictionary = {} # lowercase name -> int (address)
var prologues: Array[int] = []
var global_vars: Array[Dictionary] = [] # index -> { "name": ..., "value": ... }
var globals_by_name: Dictionary = {} # name -> value
var data_vars: Array[Dictionary] = [] # index -> { "name": ..., "value": ... }
var data_by_name: Dictionary = {} # name -> value

var ip: int = 0
var eval_stack: Array = []
var call_stack: Array[StackFrame] = []
var pending_call_args: Array = []
var pending_return_ip: int = -1
var is_halted: bool = true
var is_synchronous_call: bool = false
var _sync_work_ticks := 0
var _sync_call_scopes: Array[Dictionary] = []
var last_return_value: Variant = null
var completed_entry_name := ""
var last_error := ""
var executed_instructions: int = 0
var completed_skipped_story_page := false
var max_call_depth: int = 1000
var cooperative_sleep_deadline_usec: int = 0
var cooperative_yield_requested: bool = false
# An authored modal GetCommand(timeout > 0) owns a suspended call result,
# not a sleeping VM that has already received an empty command.
class PendingModalCommand extends RefCounted:
	var window_ref: WeakRef
	var modal_ref: WeakRef
	var scope: int
	var call_resume_ip: int
	var deadline_usec: int
	var output: Variant
	var consume: int

var _pending_modal_command: PendingModalCommand
var _pending_movie_open: CsxHostClass.MovieOpenTicket
var _pending_movie_owner: CsxHostClass.HostSprite
var allow_background_sprite_loads := false
var _sprite_image_decode: CsxHostClass.FormImageDecodeBatch.Candidate
var _sprite_image_task := -1
var _sprite_image_owner: CsxHostClass.HostSprite
var _sprite_image_filename := ""
var _sprite_image_resume_ip := -1
var _pending_movie_seek: CsxHostClass.MovieSeekTicket
var _pending_seek_owner: CsxHostClass.HostSprite
var _pending_movie_transport: CsxHostClass.MovieTransportTicket
var _pending_transport_owner: CsxHostClass.HostSprite
var _pending_window_detach: DeferredWindowDetach
var awaiting_host_confirmation: bool = false
var host_confirmation_resolved: bool = false
var host_confirmation_result: Variant = 0

var host: CsxHostClass


func _init(p_host: CsxHostClass = null) -> void:
	if p_host != null:
		host = p_host
	else:
		host = CsxHostClass.new()
	host.tone_source_vm = weakref(self)


## Final lifecycle hook. Call only after this VM has stopped executing and will
## not be resumed. It severs reachable CSX container/object references before
## dropping VM roots so RefCounted cycles among those values can be released.
func shutdown_runtime() -> void:
	_clear_sprite_image_request()
	_cancel_pending_movie_open()
	_cancel_pending_movie_seek()
	_cancel_pending_movie_transport()
	_finish_deferred_window_detach()
	if host != null and host.has_method("resolve_confirmation"):
		host.call("resolve_confirmation", 0)
	var visited: Array[Variant] = []
	for entry in global_vars:
		_detach_runtime_value(entry.get("value"), visited)
	for value in data_by_name.values():
		_detach_runtime_value(value, visited)
	for value in eval_stack:
		_detach_runtime_value(value, visited)
	for value in pending_call_args:
		_detach_runtime_value(value, visited)
	for frame in call_stack:
		_detach_runtime_value(frame.this_obj, visited)
		for value in frame.locals.values():
			_detach_runtime_value(value, visited)
		frame.locals.clear()
		frame.local_order.clear()
		frame.block_locals.clear()
	global_vars.clear()
	globals_by_name.clear()
	data_vars.clear()
	data_by_name.clear()
	eval_stack.clear()
	pending_call_args.clear()
	call_stack.clear()
	pending_return_ip = -1
	last_return_value = null
	completed_entry_name = ""
	ip = 0
	is_halted = true
	is_synchronous_call = false
	_sync_call_scopes.clear()
	_sync_work_ticks = 0
	last_error = ""
	executed_instructions = 0
	cooperative_sleep_deadline_usec = 0
	cooperative_yield_requested = false
	_pending_modal_command = null
	awaiting_host_confirmation = false
	host_confirmation_resolved = false
	host_confirmation_result = 0
	_image = PackedByteArray()
	_inline_strings.clear()
	const_strings.clear()
	instruction_starts = PackedInt32Array()
	_image_validation_attempted = false
	_image_validation_error = ""
	functions.clear()
	functions_lower.clear()
	prologues.clear()
	host = null


## Compatibility alias for existing callers; new lifecycle code should use
## shutdown_runtime().
func clear_runtime_state() -> void:
	shutdown_runtime()


func _detach_runtime_value(value: Variant, visited: Array[Variant]) -> void:
	if value == null or (not value is Object and not value is Array and not value is Dictionary):
		return
	for previous in visited:
		if is_same(previous, value):
			return
	visited.append(value)
	if value is CsxRef:
		var ref_value := value as CsxRef
		_detach_runtime_value(ref_value.container, visited)
		ref_value.container = null
		ref_value.key = null
	elif value is CsxInstance:
		var instance := value as CsxInstance
		_detach_runtime_value(instance.fields, visited)
		instance.fields.clear()
		instance.field_names.clear()
		instance.native_tone_filter = null
	elif value is Array:
		for item in value:
			_detach_runtime_value(item, visited)
		value.clear()
	elif value is Dictionary:
		for item in value.values():
			_detach_runtime_value(item, visited)
		value.clear()
	elif value is CsxHostClass.HostFile:
		(value as CsxHostClass.HostFile).vm = null
		(value as CsxHostClass.HostFile).host = null
	elif value is CsxHostClass.HostSprite:
		var sprite := value as CsxHostClass.HostSprite
		_detach_runtime_value(sprite.fields, visited)
		_detach_runtime_value(sprite.children, visited)
		_detach_runtime_value(sprite.sprite_parameters, visited)
		_detach_runtime_value(sprite.activation_curves, visited)
		_detach_runtime_value(sprite.message_style, visited)
		sprite.fields.clear()
		sprite.children.clear()
		sprite.sprite_parameters.clear()
		sprite.activation_curves.clear()
		sprite.message_style.clear()
		sprite.parent_sprite = null
		sprite.host = null
		sprite.attached_resource = null
		sprite.alpha_resource = null
		sprite.tone_filter = null
		sprite.form_resources = null
	elif value is CsxHostClass.HostWindow:
		var window := value as CsxHostClass.HostWindow
		_detach_runtime_value(window.fields, visited)
		_detach_runtime_value(window.root_sprites, visited)
		window.fields.clear()
		window.detach_all_sprites()
		window.focused_sprite = null
		window.host = null
	elif value is CsxHostClass.HostResourceManager:
		var manager := value as CsxHostClass.HostResourceManager
		_detach_runtime_value(manager.fields, visited)
		_detach_runtime_value(manager.resource_cache, visited)
		_detach_runtime_value(manager.skin_resources, visited)
		_detach_runtime_value(manager.skin_styles, visited)
		_detach_runtime_value(manager.skin_pages, visited)
		manager.fields.clear()
		manager.resource_cache.clear()
		manager.skin_resources.clear()
		manager.skin_styles.clear()
		manager.skin_pages.clear()
		manager.host = null
	elif value is CsxHostClass.HostResource:
		var resource := value as CsxHostClass.HostResource
		_detach_runtime_value(resource.fields, visited)
		_detach_runtime_value(resource.volume_envelope, visited)
		_detach_runtime_value(resource.image_frames, visited)
		_detach_runtime_value(resource.image_frame_sequence, visited)
		resource.fields.clear()
		resource.host = null
	elif value is CsxHostClass.HostInputFilter:
		var input_filter := value as CsxHostClass.HostInputFilter
		_detach_runtime_value(input_filter.fields, visited)
		_detach_runtime_value(input_filter.window_ref, visited)
		_detach_runtime_value(input_filter.input_queue, visited)
		_detach_runtime_value(input_filter.joy_buttons, visited)
		_detach_runtime_value(input_filter.input_assignments, visited)
		input_filter.fields.clear()
		input_filter.window_ref = null
		input_filter.input_queue.clear()
		input_filter.joy_buttons.clear()
		input_filter.input_assignments.clear()
		input_filter.host = null
	elif value is CsxHostClass.HostToneFilter:
		var tone_filter := value as CsxHostClass.HostToneFilter
		_detach_runtime_value(tone_filter.fields, visited)
		tone_filter.fields.clear()
		tone_filter.host = null


func load_csx(path: String) -> Dictionary:
	_pending_modal_command = null
	last_error = ""
	image = PackedByteArray()
	const_strings.clear()
	instruction_starts = PackedInt32Array()
	functions.clear()
	functions_lower.clear()
	prologues.clear()
	global_vars.clear()
	globals_by_name.clear()
	data_vars.clear()
	data_by_name.clear()
	var idx := CsxIndexReader.new()
	var inspected: Dictionary = idx.inspect(path)
	if not inspected.get("ok", false):
		last_error = inspected.get("error", "无法读取 CSX 索引。")
		return {"ok": false, "error": last_error}

	var image_section: Dictionary = {}
	for sec in idx.sections:
		if sec["name"] == "image":
			image_section = sec
			break
	if image_section.is_empty():
		last_error = "CSX 缺少 image 区段。"
		return {"ok": false, "error": last_error}
	var image_size := int(image_section.get("size", -1))
	if image_size <= 0 or image_size > CsxBytecodeReader.MAX_IMAGE_SIZE:
		last_error = "CSX image 区段为空或超过 %d bytes。" % CsxBytecodeReader.MAX_IMAGE_SIZE
		return {"ok": false, "error": last_error}

	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		last_error = "无法读取 CSX 内容: %s" % error_string(FileAccess.get_open_error())
		return {"ok": false, "error": last_error}
	file.seek(image_section["offset"])
	image = file.get_buffer(image_size)
	if image.size() != image_size:
		last_error = "CSX image 区段读取不完整。"
		return {"ok": false, "error": last_error}
	var conststr_section: Dictionary = {}
	for sec in idx.sections:
		if sec["name"] == "conststr":
			conststr_section = sec
			break
	if not conststr_section.is_empty():
		var conststr_size := int(conststr_section["size"])
		if conststr_size < 4 or conststr_size > MAX_CONSTSTR_SECTION_BYTES:
			last_error = "CSX conststr 区段为空、不完整或超过大小上限。"
			return {"ok": false, "error": last_error}
		file.seek(int(conststr_section["offset"]))
		var conststr_bytes := file.get_buffer(conststr_size)
		var conststr_result := _decode_conststr_section(conststr_bytes)
		if not conststr_result.get("ok", false):
			last_error = str(conststr_result.get("error", "CSX conststr 区段无效。"))
			return {"ok": false, "error": last_error}
		const_strings = conststr_result["strings"]

	var validation: Dictionary = bytecode_decoder.validate_image(image, const_strings.size())
	if not validation.get("ok", false):
		last_error = "CSX image 验证失败：%s" % validation.get("error", "未知错误")
		_image_validation_attempted = true
		_image_validation_error = last_error
		return {"ok": false, "error": last_error}
	instruction_starts = validation["instruction_starts"]
	_image_validation_attempted = true
	_image_validation_error = ""

	functions.clear()
	functions_lower.clear()
	for fn in idx.functions:
		var fname: String = fn["name"]
		var faddr: int = fn["address"]
		if not _is_instruction_boundary(faddr):
			last_error = "函数入口不是有效指令边界：%s @ 0x%X" % [fname, faddr]
			return {"ok": false, "error": last_error}
		functions[fname] = faddr
		functions_lower[fname.to_lower()] = faddr

	prologues = idx.prologue_addresses.duplicate()
	for address in prologues:
		if not _is_instruction_boundary(address):
			last_error = "初始化入口不是有效指令边界：0x%X" % address
			return {"ok": false, "error": last_error}

	if not _init_storage(idx.global_variables, idx.data_variables):
		return {"ok": false, "error": last_error}
	return {"ok": true, "functions": functions.size(), "prologues": prologues.size(), "globals": global_vars.size(), "data": data_vars.size()}


func _decode_conststr_section(bytes: PackedByteArray) -> Dictionary:
	if bytes.size() < 4:
		return {"ok": false, "error": "conststr 区段缺少字符串数量。"}
	var count := int(bytes.decode_u32(0))
	if count > MAX_CONSTSTR_ENTRIES or count > (bytes.size() - 4) / 8:
		return {"ok": false, "error": "conststr 字符串数量无效。"}
	var strings: Array[String] = []
	strings.resize(count)
	var offset := 4
	for index in range(count):
		if bytes.size() - offset < 4:
			return {"ok": false, "error": "conststr[%d] 长度不完整。" % index}
		var char_count := int(bytes.decode_u32(offset))
		offset += 4
		if char_count > CsxBytecodeReader.MAX_STRING_UNITS:
			return {"ok": false, "error": "conststr[%d] 字符串过长。" % index}
		var string_bytes := char_count * 2
		if string_bytes > bytes.size() - offset - 4:
			return {"ok": false, "error": "conststr[%d] 字符串数据不完整。" % index}
		strings[index] = bytes.slice(offset, offset + string_bytes).get_string_from_utf16()
		offset += string_bytes
		var dword_count := int(bytes.decode_u32(offset))
		offset += 4
		if dword_count > (bytes.size() - offset) / 4:
			return {"ok": false, "error": "conststr[%d] DWORD 数组不完整。" % index}
		offset += dword_count * 4
	if offset != bytes.size():
		return {"ok": false, "error": "conststr 区段包含无法识别的尾随数据。"}
	return {"ok": true, "strings": strings}


func _is_instruction_boundary(address: int) -> bool:
	# Validation produces a sorted PackedInt32Array. Reject out-of-range
	# addresses before bsearch narrows the query to a signed 32-bit integer.
	if address < -0x8000_0000 or address > 0x7fff_ffff:
		return false
	var index := instruction_starts.bsearch(address)
	return index < instruction_starts.size() and instruction_starts[index] == address


func _set_member_field(target: Variant, field_name: String, value: Variant) -> bool:
	if target is CsxInstance:
		return (target as CsxInstance).set_field(field_name, value)
	if target is CsxHostClass.HostSprite:
		return _set_dictionary_entry((target as CsxHostClass.HostSprite).fields, field_name, value)
	if target is CsxHostClass.HostResourceManager:
		return _set_dictionary_entry((target as CsxHostClass.HostResourceManager).fields, field_name, value)
	if target is CsxHostClass.HostWindow:
		return _set_dictionary_entry((target as CsxHostClass.HostWindow).fields, field_name, value)
	return true


func _set_dictionary_entry(target: Dictionary, key: Variant, value: Variant) -> bool:
	if not target.has(key) and target.size() >= MAX_VM_OBJECT_FIELDS:
		return false
	target[key] = value
	return true


func has_function(p_name: String) -> bool:
	return functions.has(p_name) or functions_lower.has(p_name.to_lower())


func get_function_address(p_name: String) -> int:
	if functions.has(p_name):
		return functions[p_name]
	var lk := p_name.to_lower()
	if functions_lower.has(lk):
		return functions_lower[lk]
	return -1



func _init_storage(raw_globals: Array[Dictionary], raw_data: Array[Dictionary]) -> bool:
	global_vars.clear()
	globals_by_name.clear()
	data_vars.clear()
	data_by_name.clear()

	for g in raw_globals:
		var name: String = g["name"]
		var desc: Dictionary = g["value"]
		var val = _instantiate_storage_object(desc)
		if val is CsxObjectCreationError:
			last_error = "全局变量 %s 对象创建失败：%s%s" % [name, val.error,
				"（构造函数可能已产生副作用）" if val.side_effects_may_have_occurred else ""]
			return false
		var entry := {"name": name, "value": val}
		global_vars.append(entry)
		globals_by_name[name] = val

	for d in raw_data:
		var name: String = d["name"]
		var val: Variant = null
		if d.get("type", "") == "group":
			var group_dict := {}
			for field in d.get("fields", []):
				var tag: String = field.get("tag", "")
				var fdesc: Dictionary = field.get("value", {})
				var field_value: Variant = _instantiate_storage_object(fdesc)
				if field_value is CsxObjectCreationError:
					last_error = "数据组 %s.%s 对象创建失败：%s%s" % [name, tag, field_value.error,
						"（构造函数可能已产生副作用）" if field_value.side_effects_may_have_occurred else ""]
					return false
				group_dict[tag] = field_value
			val = group_dict
		else:
			val = _instantiate_storage_object(d.get("value", {}))
		if val is CsxObjectCreationError:
			last_error = "数据变量 %s 对象创建失败：%s%s" % [name, val.error,
				"（构造函数可能已产生副作用）" if val.side_effects_may_have_occurred else ""]
			return false
		var entry := {"name": name, "value": val}
		data_vars.append(entry)
		data_by_name[name] = val
	return true


func _instantiate_storage_object(desc: Dictionary) -> Variant:
	var type_str: String = desc.get("type", "")
	match type_str:
		"integer":
			return int(desc.get("value", 0))
		"real":
			return float(desc.get("value", 0.0))
		"string":
			return str(desc.get("value", ""))
		"array":
			var arr: Array = []
			for item in desc.get("items", []):
				var value: Variant = _instantiate_storage_object(item)
				if value is CsxObjectCreationError:
					return value
				arr.append(value)
			return arr
		"hash":
			return {}
		"reference":
			return null
		"object":
			var cname: String = desc.get("class", "")
			return create_object(cname)
		_:
			return null


func create_object(target_class: String, constructor_max_steps: int = 1_000_000) -> Variant:
	match target_class:
		"ResourceManager":
			return CsxHostClass.HostResourceManager.new(host)
		"Sprite", "SuperSprite", "MessageSprite", "MovieSprite":
			return CsxHostClass.HostSprite.new(0, host)
		"Window", "WndSpriteCmd":
			return CsxHostClass.HostWndSpriteCmd.new(host) if target_class == "WndSpriteCmd" else CsxHostClass.HostWindow.new(host)
		"InputFilter":
			return CsxHostClass.HostInputFilter.new(host)
		"ToneFilter":
			return CsxHostClass.HostToneFilter.new(host)
		"Resource":
			return CsxHostClass.HostResource.new("", "", -1, 0, 0, host)
		"File":
			return CsxHostClass.HostFile.new(host, self)
		"SpriteParam":
			var param := CsxInstance.new("SpriteParam")
			param.set_field("nFlags", 0)
			param.set_field("ptDstPos", create_object("Point"))
			param.set_field("ptRevCenter", create_object("Point"))
			param.set_field("rHorzUnit", 1.0)
			param.set_field("rVertUnit", 1.0)
			param.set_field("rRevAngle", 0.0)
			param.set_field("rCrossingAngle", 90.0)
			param.set_field("rgbDimColor", 0)
			param.set_field("rgbLightColor", 0xffffff)
			param.set_field("nTransparency", 0)
			param.set_field("rZOrder", 0.0)
			param.set_field("rgbColorParam1", 0)
			param.set_field("rZScale", 0.0)
			return param
		"Time":
			var t := CsxInstance.new("Time")
			t.set_field("nYear", 0)
			t.set_field("nMonth", 0)
			t.set_field("nDay", 0)
			t.set_field("nWeek", 0)
			t.set_field("nHour", 0)
			t.set_field("nMinute", 0)
			t.set_field("nSecond", 0)
			t.set_field("nMilliSecond", 0)
			t.set_field("nDayOfWeek", 0)
			return t
		"Size":
			var s := CsxInstance.new("Size")
			s.set_field("w", 0)
			s.set_field("h", 0)
			return s
		"Point":
			var p := CsxInstance.new("Point")
			p.set_field("x", 0)
			p.set_field("y", 0)
			return p
		"Rect":
			var r := CsxInstance.new("Rect")
			r.set_field("left", 0)
			r.set_field("top", 0)
			r.set_field("right", 0)
			r.set_field("bottom", 0)
			return r
		_:
			var inst := CsxInstance.new(target_class)
			var ctor_name := "%s::%s" % [target_class, target_class]
			if functions.has(ctor_name):
				var result: Dictionary = call_function_sync(ctor_name, [inst], constructor_max_steps)
				if not result.get("ok", false):
					return CsxObjectCreationError.new(target_class,
						str(result.get("error", "同步构造函数调用失败。")),
						bool(result.get("side_effects_may_have_occurred", false)))
			return inst


func execute_prologues() -> Dictionary:
	var count := 0
	for addr in prologues:
		var res := call_address_sync(addr, [])
		if not res.get("ok", false):
			last_error = "初始化 prologue 失败 @ 0x%X: %s" % [addr, res.get("error", "未知错误")]
			return {"ok": false, "error": last_error, "executed": count}
		count += 1
	return {"ok": true, "executed": count}


## Replace the top-level entry, not the VM's initialized globals/data.
## Suspended replies and frame locals belong to the retired continuation.
func start_entry(func_name: String, args: Array = []) -> bool:
	last_error = ""
	if host == null or is_synchronous_call:
		last_error = "运行时已关闭或正执行同步调用，无法替换脚本入口。"
		return false
	if args.size() > MAX_VM_CALL_ARGUMENTS:
		last_error = "脚本入口实参数超过上限 (%d)。" % MAX_VM_CALL_ARGUMENTS
		return false
	var address := get_function_address(func_name)
	if address < 0:
		last_error = "函数不存在: %s" % func_name
		return false
	if not _ensure_image_validated():
		return false
	if not _is_instruction_boundary(address):
		last_error = "脚本入口不是有效指令边界：0x%X" % address
		return false
	_finish_deferred_window_detach()
	_pending_modal_command = null
	_clear_sprite_image_request()
	_cancel_pending_movie_open()
	_cancel_pending_movie_seek()
	_cancel_pending_movie_transport()
	if awaiting_host_confirmation and not host_confirmation_resolved:
		host.resolve_confirmation(0)
	awaiting_host_confirmation = false
	host_confirmation_resolved = false
	host_confirmation_result = 0
	cooperative_sleep_deadline_usec = 0
	cooperative_yield_requested = false
	last_return_value = null
	completed_entry_name = ""
	call_stack.clear()
	eval_stack.clear()
	pending_call_args = args.duplicate()
	pending_return_ip = -1
	ip = address
	is_halted = false
	return true


func call_function_sync(func_name: String, args: Array, max_steps: int = 1_000_000) -> Dictionary:
	var addr := get_function_address(func_name)
	if addr < 0:
		last_error = "函数不存在: %s" % func_name
		return {"ok": false, "error": last_error, "steps": 0, "side_effects_may_have_occurred": false}
	return call_address_sync(addr, args, max_steps)


func call_address_sync(address: int, args: Array, max_steps: int = 1_000_000) -> Dictionary:
	last_error = ""
	if _pending_movie_open != null or _pending_movie_seek != null or _pending_movie_transport != null:
		last_error = "等待影片操作期间不能执行同步 CSX 调用。"
		return {"ok": false, "error": last_error, "steps": 0, "side_effects_may_have_occurred": false}
	if awaiting_host_confirmation:
		last_error = "等待宿主确认期间不能执行同步 CSX 调用。"
		return {"ok": false, "error": last_error, "steps": 0, "side_effects_may_have_occurred": false}
	if args.size() > MAX_VM_CALL_ARGUMENTS:
		last_error = "同步调用参数超过上限 (%d)。" % MAX_VM_CALL_ARGUMENTS
		return {"ok": false, "error": last_error, "steps": 0, "side_effects_may_have_occurred": false}
	if max_steps < 1 or max_steps > MAX_SYNC_STEPS:
		last_error = "同步调用预算无效（允许 1..%d 步）。" % MAX_SYNC_STEPS
		return {"ok": false, "error": last_error, "steps": 0, "side_effects_may_have_occurred": false}
	if not _ensure_image_validated():
		return {"ok": false, "error": last_error, "steps": 0, "side_effects_may_have_occurred": false}
	if not _is_instruction_boundary(address):
		last_error = "同步调用入口不是有效指令边界：0x%X" % address
		return {"ok": false, "error": last_error, "steps": 0, "side_effects_may_have_occurred": false}
	if _sync_call_scopes.size() >= MAX_SYNC_NESTED_DEPTH:
		last_error = "同步调用嵌套深度超过上限 (%d)。" % MAX_SYNC_NESTED_DEPTH
		return {"ok": false, "error": last_error, "steps": 0, "side_effects_may_have_occurred": false}
	# Constructor entry creates its own continuation, not a fresh root work budget.
	if _sync_call_scopes.is_empty():
		_sync_work_ticks = 0
	var deadline := _sync_work_ticks + max_steps
	if not _sync_call_scopes.is_empty():
		deadline = mini(deadline, int(_sync_call_scopes.back()["deadline"]))
	var scope := {"deadline": deadline, "nested_effects": false}
	_sync_call_scopes.append(scope)
	var saved_ip := ip
	var saved_halted := is_halted
	var saved_pending_args := pending_call_args
	var saved_pending_ret := pending_return_ip
	var saved_call_stack := call_stack
	var saved_eval_stack := eval_stack
	var saved_last_return_value: Variant = last_return_value
	var saved_sleep_deadline_usec := cooperative_sleep_deadline_usec
	var saved_cooperative_yield_requested := cooperative_yield_requested
	var was_synchronous := is_synchronous_call

	ip = address
	is_halted = false
	is_synchronous_call = true
	pending_call_args = args.duplicate()
	pending_return_ip = -1
	call_stack = []
	eval_stack = []
	last_return_value = null
	cooperative_sleep_deadline_usec = 0
	cooperative_yield_requested = false

	var steps := 0
	var step_failed := false
	while not is_halted and _sync_work_ticks < deadline:
		_sync_work_ticks += 1
		if not step():
			step_failed = true
			break
		steps += 1
	var timed_out := not step_failed and not is_halted
	var error_ip := ip
	var error_stack: Array = call_stack if step_failed or timed_out else []
	var result: Variant = last_return_value
	var possible_effects := steps > 0 or bool(scope["nested_effects"])

	# The continuation is restored; caller-visible object, global, data and
	# Host effects are deliberately not transactional.
	ip = saved_ip
	is_halted = saved_halted
	pending_call_args = saved_pending_args
	pending_return_ip = saved_pending_ret
	call_stack = saved_call_stack
	eval_stack = saved_eval_stack
	is_synchronous_call = was_synchronous
	last_return_value = saved_last_return_value
	cooperative_sleep_deadline_usec = saved_sleep_deadline_usec
	cooperative_yield_requested = saved_cooperative_yield_requested
	_sync_call_scopes.pop_back()
	if _sync_call_scopes.is_empty():
		_sync_work_ticks = 0
	elif possible_effects:
		_sync_call_scopes.back()["nested_effects"] = true

	if timed_out:
		last_error = "同步调用超过步数上限 (%d，含嵌套调用) @ 0x%X" % [max_steps, error_ip]
	if step_failed or timed_out:
		return {"ok": false, "timeout": timed_out, "error": last_error, "ip": error_ip, "steps": steps, "stack": error_stack, "side_effects_may_have_occurred": possible_effects}
	return {"ok": true, "result": result, "steps": steps, "side_effects_may_have_occurred": possible_effects}

func can_defer_host_call() -> bool:
	return not is_synchronous_call


func resolve_host_confirmation(result: int) -> bool:
	if not awaiting_host_confirmation or host_confirmation_resolved:
		return false
	host_confirmation_result = result
	host_confirmation_resolved = true
	return true


func _runtime_monotonic_usec() -> int:
	return host.runtime_monotonic_usec() if host != null else Time.get_ticks_usec()


func _cancel_pending_movie_open() -> void:
	if _pending_movie_owner != null:
		_pending_movie_owner.cancel_background_movie_open(_pending_movie_open)
	_pending_movie_open = null
	_pending_movie_owner = null


func _defer_authored_movie_open(spr: CsxHostClass.HostSprite, args: Array) -> bool:
	if is_synchronous_call or args.is_empty() or _pending_movie_open != null:
		return false
	var ticket := spr.begin_background_movie_open(str(args[0]), ip)
	if ticket == null:
		return false
	_pending_movie_owner = spr
	_pending_movie_open = ticket
	cooperative_yield_requested = true
	return true


func _cancel_pending_movie_seek() -> void:
	if _pending_movie_seek != null and not _pending_movie_seek.consumed:
		_pending_movie_seek.cancelled = true
	_pending_movie_seek = null
	_pending_seek_owner = null


func _defer_authored_movie_seek(spr: CsxHostClass.HostSprite, args: Array) -> bool:
	if is_synchronous_call or args.size() != 1 or _pending_movie_seek != null:
		return false
	var target := _to_int(args[0])
	var ticket := spr.begin_background_movie_seek(target, ip)
	if ticket == null:
		return false
	_pending_seek_owner = spr # Preserve the original receiver until result delivery.
	_pending_movie_seek = ticket
	cooperative_yield_requested = true
	return true


func resume_completed_movie_seek() -> bool:
	if _pending_movie_seek == null or not _pending_movie_seek.resolved:
		return true
	if _pending_movie_seek.resume_ip != ip:
		_cancel_pending_movie_seek()
		last_error = "影片定位完成时脚本续点已经变化。"
		return false
	if _pending_movie_seek.consumed:
		_cancel_pending_movie_seek()
		last_error = "影片定位结果已被脚本消费。"
		return false
	_pending_movie_seek.consumed = true
	eval_stack.append(_pending_movie_seek.status)
	_pending_movie_seek = null
	_pending_seek_owner = null
	return true


func _cancel_pending_movie_transport() -> void:
	if _pending_movie_transport != null and not _pending_movie_transport.consumed:
		_pending_movie_transport.cancelled = true
	_pending_movie_transport = null
	_pending_transport_owner = null


func _defer_movie_transport(sprite: CsxHostClass.HostSprite, name: String, args: Array) -> bool:
	if is_synchronous_call or _pending_movie_transport != null:
		return false
	var commands := CsxHostClass.MovieTransportTicket.Kind
	var ticket: CsxHostClass.MovieTransportTicket
	if name == "PlayMovie":
		ticket = sprite.begin_background_movie_transport(commands.PLAY, _to_int(args[0]) if not args.is_empty() else 0, -1, -1, false, ip)
	else:
		var first := _to_int(args[0]) if not args.is_empty() else -1
		var last := _to_int(args[1]) if args.size() > 1 else -1
		var repeat := _to_int(args[2]) != 0 if args.size() > 2 else false
		ticket = sprite.begin_background_movie_transport(commands.RANGE, 0, first, last, repeat, ip)
	if ticket == null:
		return false
	_pending_movie_transport = ticket
	_pending_transport_owner = sprite
	cooperative_yield_requested = true
	return true


func resume_completed_movie_transport() -> bool:
	var ticket := _pending_movie_transport
	if ticket == null or not ticket.resolved:
		return true
	if ticket.resume_ip != ip or ticket.consumed:
		_cancel_pending_movie_transport()
		last_error = "影片播放操作完成时脚本续点或结果已变化。"
		return false
	var owner_matches := host != null and _pending_transport_owner != null and ticket.owner_id == host.movie_owner_instance_id and ticket.scope == host.current_command_scope()
	ticket.consumed = true
	eval_stack.append(ticket.status if owner_matches and not ticket.cancelled else 1)
	_pending_movie_transport = null
	_pending_transport_owner = null
	return true


func has_pending_sprite_image() -> bool:
	return _sprite_image_task >= 0


func _defer_sprite_image(spr: CsxHostClass.HostSprite, args: Array) -> bool:
	if not allow_background_sprite_loads or is_synchronous_call or has_pending_sprite_image() or args.is_empty() or spr.host != host:
		return false
	var filename := str(args[0])
	var candidate := host.prepare_cold_sprite_image(filename, spr.archive_hint)
	if candidate == null:
		return false
	var task := WorkerThreadPool.add_task(candidate.decode, true, "Entis sprite image decode")
	if task < 0:
		return false
	_sprite_image_task = task
	_sprite_image_decode = candidate
	_sprite_image_owner = spr
	_sprite_image_filename = filename
	_sprite_image_resume_ip = ip
	cooperative_yield_requested = true
	return true


func _clear_sprite_image_request() -> void:
	if has_pending_sprite_image():
		WorkerThreadPool.wait_for_task_completion(_sprite_image_task)
	_sprite_image_task = -1
	_sprite_image_decode = null
	_sprite_image_owner = null
	_sprite_image_filename = ""
	_sprite_image_resume_ip = -1


func refresh_cooperative_sleep() -> bool:
	if not is_synchronous_call and has_pending_sprite_image() and not WorkerThreadPool.is_task_completed(_sprite_image_task):
		cooperative_yield_requested = true
		return true
	if (_pending_movie_open != null and not _pending_movie_open.resolved) or (_pending_movie_seek != null and not _pending_movie_seek.resolved) or (_pending_movie_transport != null and not _pending_movie_transport.resolved):
		cooperative_yield_requested = true
		return true
	if _pending_modal_command != null and not is_synchronous_call and _resume_timed_modal_command():
		cooperative_yield_requested = true
		return true
	if not is_synchronous_call and _refresh_deferred_window_detach():
		cooperative_yield_requested = true
		return true
	if cooperative_sleep_deadline_usec <= 0:
		cooperative_yield_requested = false
		return false
	if _runtime_monotonic_usec() >= cooperative_sleep_deadline_usec:
		cooperative_sleep_deadline_usec = 0
		cooperative_yield_requested = false
		return false
	cooperative_yield_requested = true
	return true


func _request_cooperative_sleep(arguments: Array) -> void:
	if is_synchronous_call or arguments.is_empty():
		return
	var requested: Variant = arguments[0]
	if not (requested is int or requested is float) or not is_finite(float(requested)):
		return
	var duration_ms := floori(clampf(float(requested), 0.0, 2147483647.0))
	if duration_ms <= 0:
		return
	cooperative_sleep_deadline_usec = _runtime_monotonic_usec() + duration_ms * 1000
	cooperative_yield_requested = true


func step() -> bool:
	completed_skipped_story_page = false
	if refresh_cooperative_sleep():
		return true
	# An error belongs to the previous step only; a failed synchronous call
	# returns its own error and must not poison the next resumed VM instruction.
	last_error = ""
	if not is_synchronous_call and has_pending_sprite_image():
		var owner := _sprite_image_owner
		var filename := _sprite_image_filename
		var candidate := _sprite_image_decode
		var expected_ip := _sprite_image_resume_ip
		_clear_sprite_image_request()
		if expected_ip != ip:
			last_error = "精灵图片解码完成时脚本续点已经变化。"
			return false
		var prepared := {}
		if candidate.result.get("ok", false):
			prepared[candidate.key] = candidate.result
		eval_stack.append(_sprite_error_code(owner.load_image(filename, prepared), 1))
	if _pending_movie_open != null:
		if _pending_movie_open.resume_ip != ip:
			_cancel_pending_movie_open()
			last_error = "影片打开完成时脚本续点已经变化。"
			return false
		var open_result := _pending_movie_owner.finish_background_movie_open(_pending_movie_open)
		_pending_movie_open = null
		_pending_movie_owner = null
		eval_stack.append(_sprite_error_code(open_result, 1))
	if not resume_completed_movie_seek() or not resume_completed_movie_transport():
		return false
	if awaiting_host_confirmation:
		if not host_confirmation_resolved:
			cooperative_yield_requested = true
			return true
		eval_stack.append(host_confirmation_result)
		awaiting_host_confirmation = false
		host_confirmation_resolved = false
		host_confirmation_result = 0
	if not _ensure_image_validated():
		return false
	if ip < 0 or ip >= image.size():
		last_error = "指令指针超出范围: 0x%X" % ip
		return false
	if eval_stack.size() > MAX_VM_EVAL_STACK:
		last_error = "求值栈超过上限 (%d)。" % MAX_VM_EVAL_STACK
		return false
	if not instruction_starts.is_empty():
		if not _is_instruction_boundary(ip):
			last_error = "指令指针不在已验证的指令边界：0x%X" % ip
			return false
	else:
		var decoded := bytecode_decoder.decode(image, ip, 1)
		if not decoded.get("ok", false):
			last_error = "指令解码失败 @ 0x%X：%s" % [ip, decoded.get("error", "未知错误")]
			return false

	var start_ip := ip
	var code := image[ip]
	ip += 1
	executed_instructions += 1

	match code:
		0: # new
			var mode := _read_u8()
			var type_code := _read_u8()
			var target_class := ""
			if type_code == 0:
				target_class = _read_string()
			var var_name := _read_string()
			if not last_error.is_empty():
				return false
			var new_val: Variant = null
			if type_code == 0:
				new_val = create_object(target_class)
				if new_val is CsxObjectCreationError:
					last_error = "创建 %s 失败：%s%s" % [target_class, new_val.error,
						"（构造函数可能已产生副作用）" if new_val.side_effects_may_have_occurred else ""]
					return false
			elif type_code == 1:
				new_val = null
			elif type_code == 2:
				new_val = []
			elif type_code == 3:
				new_val = {}
			elif type_code == 4:
				new_val = 0
			elif type_code == 5:
				new_val = 0.0
			elif type_code == 6:
				new_val = ""

			if mode == 1: # stack local
				if call_stack.is_empty():
					last_error = "在全局作用域尝试创建本地变量 %s" % var_name
					return false
				var cur_frame: StackFrame = call_stack.back()
				if not cur_frame.add_local(var_name, new_val):
					last_error = "函数局部变量数量超过上限 (%d)。" % MAX_VM_LOCALS
					return false
				cur_frame.last_new_var_name = var_name
				cur_frame.last_new_stack_size = eval_stack.size()
			elif mode == 2: # this member
				var cur_this = _get_current_this()
				if not _set_member_field(cur_this, var_name, new_val):
					last_error = "对象成员数量超过上限 (%d)。" % MAX_VM_OBJECT_FIELDS
					return false

		1: # free
			if not eval_stack.is_empty():
				eval_stack.pop_back()

		2: # load
			var mode := _read_u8()
			var type_code := _read_u8()
			if mode == 0: # immediate
				match type_code:
					0:
						var cname := _read_string()
						if not last_error.is_empty(): return false
						var created: Variant = create_object(cname)
						if created is CsxObjectCreationError:
							last_error = "创建 %s 失败：%s%s" % [cname, created.error,
								"（构造函数可能已产生副作用）" if created.side_effects_may_have_occurred else ""]
							return false
						eval_stack.append(created)
					1:
						eval_stack.append(null)
					2:
						eval_stack.append([])
					3:
						eval_stack.append({})
					4:
						var ival := _read_s32()
						eval_stack.append(ival)
					5:
						var rval := _read_double()
						eval_stack.append(rval)
					6:
						var sval := _read_string()
						if not last_error.is_empty(): return false
						eval_stack.append(sval)
					_:
						last_error = "未知的即值类型: %d" % type_code
						return false
			elif mode == 1: # stack local
				var key: Variant = null
				if type_code == 4:
					key = _read_s32()
				elif type_code == 6:
					key = _read_string()
				if not last_error.is_empty(): return false
				var frame: StackFrame = call_stack.back() if not call_stack.is_empty() else null
				if frame == null:
					last_error = "无法读取栈变量，栈帧为空。"
					return false
				if key is int:
					if key < 0 or key >= frame.local_order.size():
						last_error = "局部变量索引超出范围：%d" % key
						return false
					var var_name: String = frame.local_order[key]
					var local_value: Variant = frame.locals.get(var_name)
					eval_stack.append(local_value if local_value is CsxRef else CsxRef.new(frame.locals, var_name))
				else:
					var local_value: Variant = frame.locals.get(str(key))
					eval_stack.append(local_value if local_value is CsxRef else CsxRef.new(frame.locals, str(key)))
			elif mode == 2: # this member
				var cur_this = _get_current_this()
				if type_code == 1:
					eval_stack.append(cur_this)
				else:
					var key: Variant = null
					if type_code == 4:
						key = _read_s32()
					elif type_code == 6:
						key = _read_string()
					if not last_error.is_empty(): return false
					eval_stack.append(CsxRef.new(cur_this, key))
			elif mode == 3: # global
				var key: Variant = null
				if type_code == 4:
					key = _read_s32()
				elif type_code == 6:
					key = _read_string()
				if not last_error.is_empty(): return false
				if key is int:
					if key < 0 or key >= global_vars.size():
						last_error = "全局变量索引超出范围：%d" % key
						return false
					var g_name: String = global_vars[key]["name"]
					eval_stack.append(CsxRef.new(globals_by_name, g_name))
				else:
					eval_stack.append(CsxRef.new(globals_by_name, str(key)))
			elif mode == 4: # data
				var key: Variant = null
				if type_code == 4:
					key = _read_s32()
				elif type_code == 6:
					key = _read_string()
				if not last_error.is_empty(): return false
				if key is int:
					if key < 0 or key >= data_vars.size():
						last_error = "数据变量索引超出范围：%d" % key
						return false
					var d_name: String = data_vars[key]["name"]
					eval_stack.append(CsxRef.new(data_by_name, d_name))
				else:
					eval_stack.append(CsxRef.new(data_by_name, str(key)))

		3: # store
			var kind := _read_u8()
			var cur_frame: StackFrame = call_stack.back() if not call_stack.is_empty() else null
			var is_decl_init: bool = false
			if cur_frame != null and not cur_frame.last_new_var_name.is_empty() and eval_stack.size() == cur_frame.last_new_stack_size + 1:
				is_decl_init = true

			if is_decl_init:
				if not _require_eval_stack(1, "store"):
					return false
				var rhs: Variant = resolve_value(eval_stack.pop_back())
				var var_name: String = cur_frame.last_new_var_name
				cur_frame.last_new_var_name = ""
				cur_frame.last_new_stack_size = -1
				if kind == 255:
					cur_frame.set_local(var_name, rhs)
				else:
					var current_val = cur_frame.get_local(var_name)
					var res_val = _apply_operate(kind, current_val, rhs)
					cur_frame.set_local(var_name, res_val)
			else:
				if eval_stack.size() < 2:
					last_error = "store 指令栈元素不足（需要至少2个，实际 %d）" % eval_stack.size()
					return false
				var rhs: Variant = resolve_value(eval_stack.pop_back())
				var lhs: Variant = eval_stack.back()
				# A scalar store can coerce an intermediate initializer result.
				# Keep the pending declaration until its final store consumes it.
				if cur_frame != null and (lhs is CsxRef or eval_stack.size() != cur_frame.last_new_stack_size + 1):
					cur_frame.last_new_var_name = ""
					cur_frame.last_new_stack_size = -1
				var res_val: Variant = rhs
				if lhs is CsxRef:
					var ref := lhs as CsxRef
					if kind == 255:
						if not ref.set_value(rhs):
							last_error = "store 数组/字段索引超过上限。"
							return false
						res_val = rhs
					else:
						var current_val = ref.get_value()
						res_val = _apply_operate(kind, current_val, rhs)
						if not ref.set_value(res_val):
							last_error = "store 数组/字段索引超过上限。"
							return false
					if owned_select_result_written.has_connections() and not is_synchronous_call and cur_frame != null \
							and cur_frame.name == "AdvScreen::startSelect" and ref.container is CsxInstance \
							and (ref.key == "selectResult" or (ref.key is int and ref.key >= 0 \
								and ref.key < ref.container.field_names.size() and ref.container.field_names[ref.key] == "selectResult")):
						owned_select_result_written.emit(cur_frame, ref.container, res_val)
				elif lhs is String:
					res_val = "" if rhs == null else str(rhs)
				elif lhs is int:
					res_val = _to_int(rhs)
				elif lhs is float:
					res_val = _to_float(rhs)
				else:
					res_val = rhs

				eval_stack[eval_stack.size() - 1] = res_val

		4: # enter
			var func_name := _read_string()
			var count := _read_s32()
			if not last_error.is_empty():
				return false
			if count == -1: # @TRY block
				var _marker := _read_u8()
				var rel := _read_s32()
				var catch_addr := ip + rel
				if not _is_valid_instruction_target(catch_addr):
					last_error = "异常处理目标不是有效指令边界：0x%X" % catch_addr
					return false
				if call_stack.is_empty() or call_stack.back().block_depth >= MAX_VM_BLOCK_DEPTH:
					last_error = "CSX 异常作用域无效或超过上限。"
					return false
				var frame := call_stack.back() as StackFrame
				frame.block_locals.append(frame.local_order.size())
				frame.block_depth += 1
				frame.exception_handlers.append({"target": catch_addr, "depth": frame.block_depth,
					"locals": frame.local_order.size(), "stack": eval_stack.size()})
			else:
				var formal_args: Array[Dictionary] = []
				for _a in range(count):
					var ty := _read_u8()
					var cls := ""
					if ty == 0:
						cls = _read_string()
					var aname := _read_string()
					formal_args.append({"type": ty, "class": cls, "name": aname})
					if not last_error.is_empty():
						return false
				var owner := call_stack.back() as StackFrame if not call_stack.is_empty() else null
				if func_name == "@CATCH" and owner != null and not owner.pending_catch.is_empty():
					if owner.block_depth >= MAX_VM_BLOCK_DEPTH or owner.local_order.size() + count > MAX_VM_LOCALS or count != 2:
						last_error = "CSX catch 参数或作用域无效。"
						return false
					owner.block_locals.append(owner.local_order.size())
					owner.block_depth += 1
					owner.add_local(formal_args[0]["name"], owner.pending_catch["code"])
					owner.add_local(formal_args[1]["name"], owner.pending_catch["message"])
					owner.pending_catch.clear()
					return true
				var is_inner_block: bool = (pending_return_ip < 0 and not call_stack.is_empty() and func_name.is_empty())
				if is_inner_block:
					var cur_frame: StackFrame = call_stack.back()
					if cur_frame.block_depth >= MAX_VM_BLOCK_DEPTH or cur_frame.local_order.size() + count > MAX_VM_LOCALS:
						last_error = "函数作用域或局部变量数量超过上限。"
						return false
					cur_frame.block_locals.append(cur_frame.local_order.size())
					cur_frame.block_depth += 1
					for i in range(count):
						var p_info: Dictionary = formal_args[i]
						var p_val: Variant = _default_for_type(p_info["type"])
						cur_frame.add_local(p_info["name"], p_val)
				else:
					var call_depth_limit := mini(max_call_depth, MAX_VM_CALL_DEPTH)
					if call_depth_limit < 1 or call_stack.size() >= call_depth_limit:
						last_error = "调用深度超过上限 (%d)。" % call_depth_limit
						return false
					var this_for_frame: Variant = null
					if pending_call_args.size() > 0 and formal_args.size() > 0 and formal_args[0]["name"] == "this":
						this_for_frame = pending_call_args[0]
					var frame := StackFrame.new(func_name, pending_return_ip, this_for_frame)
					pending_return_ip = -1
					for i in range(count):
						var p_info: Dictionary = formal_args[i]
						var p_val: Variant = null
						if i < pending_call_args.size():
							p_val = pending_call_args[i]
							var resolved: Variant = resolve_value(p_val)
							if int(p_info["type"]) != 1 or p_info["name"] == "this" or resolved is RefCounted:
								p_val = resolved
						else:
							p_val = _default_for_type(p_info["type"])
						frame.add_local(p_info["name"], p_val)
					pending_call_args.clear()
					call_stack.append(frame)

		5: # leave
			if not call_stack.is_empty():
				var cur_frame: StackFrame = call_stack.back()
				if cur_frame.block_depth > 0:
					if not cur_frame.exception_handlers.is_empty() and cur_frame.exception_handlers.back()["depth"] == cur_frame.block_depth:
						cur_frame.exception_handlers.pop_back()
					cur_frame.block_depth -= 1
					var prev_count: int = cur_frame.block_locals.pop_back() if not cur_frame.block_locals.is_empty() else 0
					while cur_frame.local_order.size() > prev_count:
						var rname: String = cur_frame.local_order.pop_back()
						cur_frame.locals.erase(rname)
				else:
					call_stack.pop_back()

		6: # jump
			var rel := _read_s32()
			var target := ip + rel
			if not _is_valid_instruction_target(target):
				last_error = "jump 目标不是有效指令边界：0x%X" % target
				return false
			ip = target
			if rel < 0:
				_commit_idle_input_boundary()

		7: # cjump
			var cond := _read_u8()
			var rel := _read_s32()
			var target := ip + rel
			if not _is_valid_instruction_target(target):
				last_error = "cjump 目标不是有效指令边界：0x%X" % target
				return false
			if not _require_eval_stack(1, "cjump"):
				return false
			var val = resolve_value(eval_stack.pop_back())
			var is_true: bool = is_truthy(val)
			var jump_if_true := (cond & 1) != 0
			var push_cond := (cond & 2) != 0
			if is_true == jump_if_true:
				ip = target
				if push_cond:
					eval_stack.append(-1 if is_true else 0)

		8: # call
			var mode := _read_u8()
			var argc := _read_s32()
			var func_name := _read_string()
			var exception_code := _read_u16() if mode == 0 else 0
			if not last_error.is_empty():
				return false
			if argc < 0 or argc > MAX_VM_CALL_ARGUMENTS:
				last_error = "call 参数数量无效：%d" % argc
				return false
			if not _require_eval_stack(argc, "call %s" % func_name):
				return false

			var args: Array = []
			for _i in range(argc):
				args.push_front(eval_stack.pop_back())

			if mode == 0:
				if func_name != "@CATCH" or argc > 1:
					last_error = "不支持的 CSX throw 形式: %s (%d)" % [func_name, argc]
					return false
				return _throw_script_exception(exception_code, str(resolve_value(args[0])) if argc == 1 else "")

			if mode == 2: # member call: receiver is args[0]
				if args.is_empty():
					last_error = "Member call 缺少 receiver 参数: %s" % func_name
					return false
				var receiver = resolve_value(args[0])
				var method_args: Array = []
				for k in range(1, args.size()):
					method_args.append(resolve_value(args[k]))
				# Cotopha keeps reference output parameters on the eval stack while
				# argc counts only the receiver for these host calls.
				if func_name in ["GetCursorPos", "GetRectangle"] and not eval_stack.is_empty():
					var output_value: Variant = resolve_value(eval_stack.back())
					if output_value is CsxInstance:
						method_args.append(output_value)

				if func_name == "GetType":
					if receiver == null:
						eval_stack.append("")
					elif receiver is CsxInstance:
						eval_stack.append((receiver as CsxInstance).type_name)
					elif receiver is CsxHostClass.HostResource:
						eval_stack.append("Resource")
					elif receiver is CsxHostClass.HostFile:
						eval_stack.append("File")
					elif receiver is CsxHostClass.HostSprite:
						eval_stack.append("Sprite")
					elif receiver is CsxHostClass.HostWindow:
						eval_stack.append("Window")
					elif receiver is CsxHostClass.HostInputFilter:
						eval_stack.append("InputFilter")
					elif receiver is CsxHostClass.HostToneFilter:
						eval_stack.append("ToneFilter")
					elif receiver is String:
						eval_stack.append("String")
					elif receiver is int:
						eval_stack.append("Integer")
					elif receiver is float:
						eval_stack.append("Real")
					elif receiver is Array:
						eval_stack.append("Array")
					elif receiver is Dictionary:
						eval_stack.append("Hash")
					else:
						eval_stack.append("")
					return true

				if receiver is CsxInstance:
					var inst := receiver as CsxInstance
					var full_name := "%s::%s" % [inst.type_name, func_name]
					if func_name == "hitret" or full_name == "AdvScreen::hitret":
						var msg_info = inst.get_field("msgInfo")
						if msg_info is CsxInstance:
							var spk: String = str(msg_info.get_field("name"))
							var txt: String = str(msg_info.get_field("message"))
							var voc: String = str(msg_info.get_field("voice"))
							if not txt.is_empty():
								host.record_dialogue(spk, txt, voc)
					if has_function(full_name):
						pending_return_ip = ip
						ip = get_function_address(full_name)
						pending_call_args = [inst] + args.slice(1)
						return true
					elif inst.type_name == "InputFilter":
						var f_dummy := CsxHostClass.HostInputFilter.new(host)
						var fres = _dispatch_input_filter_method(f_dummy, func_name, method_args)
						if not last_error.is_empty(): return false
						eval_stack.append(fres)
						return true
					elif inst.type_name == "Resource":
						var r_dummy := CsxHostClass.HostResource.new("", "", -1, 0, 0, host)
						var rres = _dispatch_resource_method(r_dummy, func_name, method_args)
						if not last_error.is_empty(): return false
						eval_stack.append(rres)
						return true
					elif inst.type_name == "ToneFilter":
						var tone_filter := _tone_filter_for_value(inst)
						var tone_result = _dispatch_tone_filter_method(tone_filter, func_name, method_args)
						if not last_error.is_empty(): return false
						eval_stack.append(tone_result)
						return true
					elif inst.type_name == "File":
						var f_dummy := CsxHostClass.HostFile.new(host, self)
						var fres = _dispatch_file_method(f_dummy, func_name, method_args)
						if not last_error.is_empty(): return false
						eval_stack.append(fres)
						return true

					else:
						last_error = "脚本类 %s 缺少方法 %s" % [inst.type_name, func_name]
						return false
				elif receiver is String:
					if func_name == "MakeUpper":
						var upp: String = (receiver as String).to_upper()
						if args[0] is CsxRef:
							if not (args[0] as CsxRef).set_value(upp):
								last_error = "MakeUpper 数组/字段索引超过上限。"
								return false
						eval_stack.append(upp)
						return true
					elif func_name == "MakeLower":
						var low: String = (receiver as String).to_lower()
						if args[0] is CsxRef:
							if not (args[0] as CsxRef).set_value(low):
								last_error = "MakeLower 数组/字段索引超过上限。"
								return false
						eval_stack.append(low)
						return true
					elif func_name == "Call":
						var str_fn: String = receiver as String
						var target_addr := get_function_address(str_fn)
						if target_addr >= 0:
							pending_return_ip = ip
							ip = target_addr
							pending_call_args = method_args
							return true
						else:
							last_error = "未找到函数: %s" % str_fn
							return false
					var res = _dispatch_string_method(receiver as String, func_name, method_args)
					if not last_error.is_empty(): return false
					eval_stack.append(res)
					return true
				elif receiver is int or receiver is bool:
					var int_val: int = -1 if (receiver is bool and receiver) else (0 if receiver is bool else receiver as int)
					var res = _dispatch_int_method(args[0], int_val, func_name, method_args)
					if not last_error.is_empty(): return false
					eval_stack.append(res)
					return true
				elif receiver is float:
					var res = _dispatch_real_method(args[0], receiver as float, func_name, method_args)
					eval_stack.append(res)
					return true
				elif receiver is CsxHostClass.HostInputFilter:
					var res = _dispatch_input_filter_method(receiver as CsxHostClass.HostInputFilter, func_name, method_args)
					if not last_error.is_empty(): return false
					eval_stack.append(res)
					return true
				elif receiver is CsxHostClass.HostResource:
					var resource_args := args.slice(1) if func_name == "GetVolume" else method_args
					var res = _dispatch_resource_method(receiver as CsxHostClass.HostResource, func_name, resource_args)
					if not last_error.is_empty(): return false
					eval_stack.append(res)
					return true
				elif receiver is CsxHostClass.HostToneFilter:
					var tf := receiver as CsxHostClass.HostToneFilter
					var tres = _dispatch_tone_filter_method(tf, func_name, method_args)
					if not last_error.is_empty(): return false
					eval_stack.append(tres)
					return true
				elif receiver is CsxHostClass.HostResourceManager:
					var hrm := receiver as CsxHostClass.HostResourceManager
					var hrm_result = _dispatch_resource_manager_method(hrm, func_name, method_args)
					if not last_error.is_empty(): return false
					eval_stack.append(hrm_result)
					return true
				elif receiver is CsxHostClass.HostFile:
					var file := receiver as CsxHostClass.HostFile
					var fres = _dispatch_file_method(file, func_name, method_args)
					if not last_error.is_empty(): return false
					eval_stack.append(fres)
					return true
				elif receiver is CsxHostClass.HostSprite:
					var spr := receiver as CsxHostClass.HostSprite
					if func_name == "LoadImage" and _defer_sprite_image(spr, method_args):
						return true
					if func_name == "OpenMovie" and _defer_authored_movie_open(spr, method_args):
						return true
					if func_name == "SeekFrame" and _defer_authored_movie_seek(spr, method_args):
						return true
					if func_name in ["PlayMovie", "SetRewindingPortion"] and _defer_movie_transport(spr, func_name, method_args):
						return true
					var sres = _dispatch_sprite_method(spr, func_name, method_args)
					if not last_error.is_empty(): return false
					eval_stack.append(sres)
					return true
				elif receiver is CsxHostClass.HostWindow:
					var win := receiver as CsxHostClass.HostWindow
					var wres = _dispatch_window_method(win, func_name, method_args)
					if not last_error.is_empty(): return false
					if not (func_name == "GetCommand" and _pending_modal_command != null and not is_synchronous_call):
						eval_stack.append(wres)
					return true
				elif receiver is Array:
					var res = _dispatch_array_method(receiver as Array, func_name, method_args)
					if not last_error.is_empty(): return false
					eval_stack.append(res)
					return true
				elif receiver is Dictionary:
					var res = _dispatch_hash_method(receiver as Dictionary, func_name, method_args)
					eval_stack.append(res)
					return true
				elif receiver == null:
					match func_name:
						"IsExisting":
							var h_res := host.call_host_function("IsExisting", method_args, self)
							eval_stack.append(h_res.get("result", 0))
							return true
						"IsEmpty":
							eval_stack.append(-1)
							return true
						"GetInfo", "GetImageInfo":
							var info := CsxInstance.new("ImageInfo")
							var bpos := CsxInstance.new("Point")
							bpos.set_field("x", 0)
							bpos.set_field("y", 0)
							var lpos := CsxInstance.new("Point")
							lpos.set_field("x", 0)
							lpos.set_field("y", 0)
							info.set_field("basePosition", bpos)
							info.set_field("localPosition", lpos)
							info.set_field("width", 800)
							info.set_field("height", 600)
							eval_stack.append(info)
							return true
						"Release", "Stop", "Clear", "IsActivation", "IsVisible", "IsPlaying", "GetLength":
							eval_stack.append(0)
							return true
						"Middle", "Left", "Right", "Replace", "MakeUpper", "MakeLower", "Trim":
							var res = _dispatch_string_method("", func_name, method_args)
							eval_stack.append(res)
							return true
						"Find":
							eval_stack.append(-1)
							return true
						"Char":
							eval_stack.append(0)
							return true
						_:
							last_error = "未知 receiver 类型 (<null>) 调用方法 %s" % func_name
							return false
				else:
					last_error = "未知 receiver 类型 (%s) 调用方法 %s" % [str(receiver), func_name]
					return false

			elif mode == 3 or mode == 5:
				var resolved_args: Array = []
				for a in args:
					resolved_args.append(resolve_value(a))

				if mode == 5:
					var cur_this = _get_current_this()
					if cur_this is CsxInstance:
						var inst := cur_this as CsxInstance
						var full_name := "%s::%s" % [inst.type_name, func_name]
						if func_name == "hitret" or full_name == "AdvScreen::hitret":
							var msg_info = inst.get_field("msgInfo")
							if msg_info is CsxInstance:
								var spk: String = str(msg_info.get_field("name"))
								var txt: String = str(msg_info.get_field("message"))
								var voc: String = str(msg_info.get_field("voice"))
								if not txt.is_empty():
									host.record_dialogue(spk, txt, voc)
						if functions.has(full_name):
							pending_return_ip = ip
							ip = functions[full_name]
							pending_call_args = [inst] + args
							return true

				if has_function(func_name):
					pending_return_ip = ip
					ip = get_function_address(func_name)
					pending_call_args = args
					return true

				if func_name == "Sleep":
					_request_cooperative_sleep(resolved_args)
					eval_stack.append(0)
					return true

				var host_res := host.call_host_function(func_name, resolved_args, self)
				if host_res.get("handled", false):
					if host_res.get("deferred", false):
						awaiting_host_confirmation = true
						host_confirmation_resolved = false
						host_confirmation_result = 0
						cooperative_yield_requested = true
						if host.has_method("present_pending_confirmation"):
							host.call("present_pending_confirmation")
						return true
					var res_val = host_res.get("result", null)
					if res_val != null:
						eval_stack.append(res_val)
					return true

				last_error = "未实现的全局函数: %s (mode=%d, argc=%d)" % [func_name, mode, argc]
				return false

		9: # return
			var kind := _read_u8()
			var ret_val: Variant = 0
			if kind != 1 and not eval_stack.is_empty():
				ret_val = resolve_value(eval_stack.pop_back())

			if call_stack.is_empty():
				is_halted = true
				last_return_value = ret_val
				return true

			var frame: StackFrame = call_stack.pop_back()
			if not is_synchronous_call and frame.name == "AdvScreen::hitret" and frame.this_obj is CsxInstance:
				completed_skipped_story_page = is_truthy(frame.this_obj.get_field("fSkip"))
			# The visible parent can return before its original script has
			# resumed its input poll (and may still flush the window queue).
			if not is_synchronous_call and frame.has_owned_modal_surface:
				var window := native_ui_host_window()
				if window != null:
					window.suspend_command_ingress_until_poll()
			if frame.return_ip <= 0:
				is_halted = true
				last_return_value = ret_val
				if not is_synchronous_call:
					completed_entry_name = frame.name
				return true

			ip = frame.return_ip
			if kind != 1:
				eval_stack.append(ret_val)

		10: # element
			var type_code := _read_u8()
			var key: Variant = null
			if type_code == 4:
				key = _read_s32()
			elif type_code == 6:
				key = _read_string()
			if not last_error.is_empty() or not _require_eval_stack(1, "element"):
				return false
			var obj = resolve_value(eval_stack.pop_back())
			eval_stack.append(CsxRef.new(obj, key))

		11: # element_indirect
			if not _require_eval_stack(2, "element_indirect"):
				return false
			var idx = resolve_value(eval_stack.pop_back())
			var obj = resolve_value(eval_stack.pop_back())
			eval_stack.append(CsxRef.new(obj, idx))

		12: # operate
			var op := _read_u8()
			if not _require_eval_stack(2, "operate"):
				return false
			var rhs = resolve_value(eval_stack.pop_back())
			var lhs = resolve_value(eval_stack.pop_back())
			eval_stack.append(_apply_operate(op, lhs, rhs))

		13: # unary
			var uop := _read_u8()
			if not _require_eval_stack(1, "unary"):
				return false
			var val = resolve_value(eval_stack.pop_back())
			eval_stack.append(_apply_unary(uop, val))

		14: # compare
			var cmp := _read_u8()
			if not _require_eval_stack(2, "compare"):
				return false
			var rhs = resolve_value(eval_stack.pop_back())
			var lhs = resolve_value(eval_stack.pop_back())
			eval_stack.append(_apply_compare(cmp, lhs, rhs))

		_:
			last_error = "未实现的指令: 0x%02X @ 0x%X" % [code, start_ip]
			return false

	if not last_error.is_empty():
		return false
	if eval_stack.size() > MAX_VM_EVAL_STACK:
		last_error = "求值栈超过上限 (%d)。" % MAX_VM_EVAL_STACK
		return false
	return true


func _get_current_this() -> Variant:
	for i in range(call_stack.size() - 1, -1, -1):
		if call_stack[i].this_obj != null:
			return call_stack[i].this_obj
	return null


func _dispatch_string_method(s: String, method: String, args: Array) -> Variant:
	match method:
		"IsMatchUsage":
			var usage: String = str(args[0]) if args.size() > 0 else ""
			var captures: Variant = args[1] if args.size() > 1 else null
			return _is_match_usage(s, usage, captures)
		"MakeUpper":
			return s.to_upper()
		"MakeLower":
			return s.to_lower()
		"GetLength":
			return s.length()
		"Find":
			var sub: String = str(args[0]) if args.size() > 0 else ""
			return s.find(sub)
		"Replace":
			var target_str: String = str(args[0]) if args.size() > 0 else ""
			var replacement: String = str(args[1]) if args.size() > 1 else ""
			return s.replace(target_str, replacement)
		"Middle":
			var start_idx: int = int(args[0]) if args.size() > 0 else 0
			var count: int = int(args[1]) if args.size() > 1 else -1
			return s.substr(start_idx, count)
		"Left":
			var count: int = int(args[0]) if args.size() > 0 else 0
			return s.left(count)
		"Right":
			var count: int = int(args[0]) if args.size() > 0 else 0
			return s.right(count)
		"Char":
			var idx: int = int(args[0]) if args.size() > 0 else 0
			return s.unicode_at(idx)
		"Call":
			if functions.has(s):
				pending_return_ip = ip
				ip = functions[s]
				pending_call_args = args.duplicate()
			return 0
		_:
			return 0


func _is_match_usage(value: String, usage: String, captures: Variant) -> String:
	var regex_source := "^"
	var cursor := 0
	var capture_count := 0
	var digit_capture := "(<0-9>*)"
	while cursor < usage.length():
		if usage.substr(cursor, digit_capture.length()) == digit_capture:
			regex_source += "([0-9]*)"
			capture_count += 1
			cursor += digit_capture.length()
		elif usage.substr(cursor, 2) == "%s":
			regex_source += ".*?"
			cursor += 2
		elif usage.substr(cursor, 1) == "&":
			var close_at := usage.find("&", cursor + 1)
			if close_at < 0:
				regex_source += _escape_regex_literal("&")
				cursor += 1
			else:
				var literal := usage.substr(cursor + 1, close_at - cursor - 1)
				regex_source += _escape_regex_literal(literal)
				cursor = close_at + 1
		else:
			regex_source += _escape_regex_literal(usage.substr(cursor, 1))
			cursor += 1
	regex_source += "$"

	var regex := RegEx.new()
	if regex.compile(regex_source) != OK:
		return "!"
	var result := regex.search(value)
	if result == null:
		return "!"
	if captures is Array:
		captures.clear()
		for index in range(capture_count):
			# The original CSX callers compare captures against string constants;
			# keep the matched text verbatim, including zero padding and empties.
			captures.append(result.get_string(index + 1))
	# CSX callers use `IsMatchUsage(...) == ""` as their match test.
	return ""


func _escape_regex_literal(value: String) -> String:
	var escaped := ""
	for index in range(value.length()):
		var character := value.substr(index, 1)
		if "\\.^$|?*+()[]{}".contains(character):
			escaped += "\\"
		escaped += character
	return escaped


func _dispatch_array_method(arr: Array, method: String, args: Array) -> Variant:
	match method:
		"IsButtonChecked":
			var button_id := str(args[0]) if args.size() > 0 else ""
			for item in arr:
				if item is CsxHostClass.HostSprite and _sprite_has_checked_button(item, button_id):
					return -1
			return 0
		"GetLength":
			return arr.size()
		"IsEmpty":
			if args.size() > 0:
				var idx: int = int(args[0])
				return -1 if (idx < 0 or idx >= arr.size() or arr[idx] == null) else 0
			return -1 if arr.is_empty() else 0
		"Find":
			var target = args[0] if args.size() > 0 else null
			var start_idx: int = clampi(int(args[1]) if args.size() > 1 else 0, 0, arr.size())
			for i in range(start_idx, arr.size()):
				if arr[i] == target:
					return i
			return -1
		"Push":
			if args.size() > 0:
				if arr.size() >= MAX_VM_ARRAY_ENTRIES:
					last_error = "数组长度超过上限 (%d)。" % MAX_VM_ARRAY_ENTRIES
					return 0
				arr.append(args[0])
			return 0
		"Pop":
			if not arr.is_empty():
				return arr.pop_back()
			return null
		"Insert":
			if args.size() >= 2:
				if arr.size() >= MAX_VM_ARRAY_ENTRIES:
					last_error = "数组长度超过上限 (%d)。" % MAX_VM_ARRAY_ENTRIES
					return 0
				var idx: int = clampi(int(args[0]), 0, arr.size())
				arr.insert(idx, args[1])
			return 0
		"Remove", "RemoveAll":
			if args.is_empty():
				arr.clear()
			elif args.size() == 1:
				var idx: int = int(args[0])
				if idx >= 0 and idx < arr.size():
					arr.remove_at(idx)
			elif args.size() >= 2:
				var idx: int = int(args[0])
				if idx < 0 or idx >= arr.size():
					return 0
				var count: int = int(args[1])
				if count < 0:
					count = arr.size() - idx
				else:
					count = mini(count, arr.size() - idx)
				for _k in range(count):
					arr.remove_at(idx)
			return 0
		"Swap":
			if args.size() >= 2:
				var i: int = int(args[0])
				var j: int = int(args[1])
				if i >= 0 and i < arr.size() and j >= 0 and j < arr.size():
					var tmp = arr[i]
					arr[i] = arr[j]
					arr[j] = tmp
			return 0
		"Clear":
			arr.clear()
			return 0
		_:
			return 0


func _dispatch_hash_method(h: Dictionary, method: String, args: Array) -> Variant:
	match method:
		"GetLength":
			return h.size()
		"GetTagName":
			var index := int(args[0]) if not args.is_empty() else -1
			var keys: Array = h.keys()
			if index < 0 or index >= keys.size():
				return ""
			return str(keys[index])
		"IsEmpty":
			return -1 if h.is_empty() else 0
		"Remove":
			if args.size() > 0:
				h.erase(args[0])
			return 0
		"RemoveAll", "Clear":
			h.clear()
			return 0
		_:
			return 0


func _dispatch_sprite_method(spr: CsxHostClass.HostSprite, method: String, args: Array) -> Variant:
	match method:
		"AttachImage":
			if args.size() > 0:
				spr.attach_image(args[0])
			return 0
		"AttachToneFilter":
			var filter: Variant = args[0] if not args.is_empty() else null
			return spr.attach_tone_filter(filter as CsxHostClass.HostToneFilter) if filter is CsxHostClass.HostToneFilter else 1
		"BeginAnimation":
			var animation_result := spr.begin_animation(
				_to_int(args[0]) if args.size() > 0 else 1,
				_to_int(args[1]) if args.size() > 1 else 0,
				_to_int(args[2]) if args.size() > 2 else -1,
				_to_int(args[3]) if args.size() > 3 else 0,
				_to_int(args[4]) if args.size() > 4 else -1
			)
			return 0 if animation_result == 0 else 1
		"EndAnimation":
			return spr.end_animation()
		"IsDuringAnimation":
			return -1 if spr.is_during_animation() else 0
		"SetVisible":
			if args.size() > 0:
				spr.set_visible(_to_int(args[0]))
			return 0
		"Enable":
			var enabled := is_truthy(args[0]) if args.size() > 0 else true
			var item_id := str(args[1]) if args.size() > 1 else ""
			return spr.enable(enabled, item_id)
		"IsEnabled":
			var enabled_item := str(args[0]) if not args.is_empty() else ""
			return -1 if spr.is_enabled_native(enabled_item) else 0
		"SetTransparency":
			if not args.is_empty():
				var item := spr.find_sprite_item(str(args[1])) if args.size() > 1 else spr
				if item != null:
					item.set_transparency(_to_int(args[0]))
			return 0
		"CheckButton":
			if args.size() >= 2:
				var button := spr.find_sprite_item(str(args[0]))
				if button != null and button.is_button:
					button.set_button_checked(is_truthy(args[1]))
			return 0
		"SendCommand":
			var item_path := str(args[0]) if args.size() > 0 else ""
			var command_xml := str(args[1]) if args.size() > 1 else ""
			return spr.send_command(item_path, command_xml)
		"SetSpriteImage":
			if args.size() >= 2:
				return 0 if spr.set_form_image(str(args[0]), str(args[1])) else 1
			return 1
		"SetBezierCurve":
			spr._divide_activation()
			for index in mini(args.size(), 3):
				var curve = args[index]
				var source: Variant = curve.get_field("parent") if curve is CsxInstance else curve
				if not source is Array:
					continue
				var points: Array = []
				for point in source:
					if index == 1 and (point is int or point is float):
						points.append(float(point))
					elif point is CsxInstance:
						points.append(Vector2(_to_float(point.get_field("x")), _to_float(point.get_field("y"))))
				spr.activation_curves[index] = points
			return 0
		"SetBlendingEnvelope":
			if args.size() > 0:
				spr.set_blending_envelope(_to_int(args[0]))
			return 0
		"SetBlendDegree":
			spr.set_blend_degree(_to_int(args[0]) if not args.is_empty() else 0)
			return 0
		"GetBlendDegree":
			return spr.get_blend_degree()
		"SetEffectParameter":
			return spr.set_effect_parameter(args[0] if not args.is_empty() else null, args[1] if args.size() > 1 else null)
		"SetMeshWarpEffect":
			var mesh_result := spr.set_mesh_warp_effect(
				args[0] if args.size() > 0 else null,
			_to_int(args[1]) if args.size() > 1 else 0,
			_to_int(args[2]) if args.size() > 2 else 0,
			_to_int(args[3]) if args.size() > 3 else 0,
			args[4] if args.size() > 4 else null
		)
			return 0 if mesh_result == 0 else 1
		"ModifyAnimationFlags":
			var add_flags := _to_int(args[0]) if not args.is_empty() else 0
			var remove_flags := _to_int(args[1]) if args.size() > 1 else 0
			return spr.modify_animation_flags(add_flags, remove_flags)
		"GetAnimationFlags":
			return host.sprite_animation_flags if host != null else 0
		"BeginActivation":
			if args.size() > 0:
				# Blocking entry points cannot present intermediate frames.
				var duration: Variant = args[0] if args[0] is Array else _to_int(args[0])
				spr.begin_activation(0 if is_synchronous_call else duration, _to_int(args[1]) if args.size() > 1 else 0)
			return 0
		"FlushActivation":
			spr.flush_activation()
			return 0
		"CancelActivation":
			spr.cancel_activation()
			return 0
		"IsActivation":
			if is_synchronous_call and spr.is_activating:
				spr.flush_activation()
			return spr.is_activation()
		"IsVisible":
			return -1 if spr.is_visible else 0
		"IsButtonChecked":
			var button_id := str(args[0]) if args.size() > 0 else ""
			return -1 if _sprite_has_checked_button(spr, button_id) else 0
		"GetTransparency":
			return spr.transparency
		"MovePosition", "SetPos", "SetPosition":
			if args.size() >= 2:
				spr.move_position(_to_int(args[0]), _to_int(args[1]))
			return 0
		"AddSprite":
			if args.size() >= 2:
				spr.add_sprite(_to_int(args[0]), args[1])
			return 0
		"DetachSprite":
			if args.size() > 0:
				spr.detach_sprite(args[0])
			return 0
		"DetachAllSprite":
			spr.detach_all_sprites()
			return 0
		"Release":
			return spr.release()
		"CreateSprite":
			var fmt := _to_int(args[0]) if args.size() > 0 else 0
			var w := _to_int(args[1]) if args.size() > 1 else 0
			var h := _to_int(args[2]) if args.size() > 2 else 0
			return spr.create_sprite(fmt, w, h)
		"CreateMessage":
			var message_width := _to_int(args[0]) if args.size() > 0 else 0
			var message_height := _to_int(args[1]) if args.size() > 1 else 0
			return _sprite_error_code(spr.create_message(message_width, message_height), 1)
		"SetBackColor":
			var rgb := _to_int(args[0]) if args.size() > 0 else 0
			var en := is_truthy(args[1]) if args.size() > 1 else false
			return spr.set_back_color(rgb, en)
		"SetAlphaImage":
			var a_res = args[0] if args.size() > 0 else null
			var rng := _to_int(args[1]) if args.size() > 1 else 256
			return spr.set_alpha_image(a_res, rng)
		"FillRect":
			var rect = args[0] if args.size() > 0 else null
			var col: int = _to_int(args[1]) if args.size() > 1 else 0
			var trans: int = _to_int(args[2]) if args.size() > 2 else 0
			var flags: int = _to_int(args[3]) if args.size() > 3 else 0
			return spr.fill_rect(rect, col, trans, flags)
		"LoadImage":
			var fname := str(args[0]) if args.size() > 0 else ""
			return _sprite_error_code(spr.load_image(fname), 1)
		"SetRewindingPortion":
			var rewind_pos := _to_int(args[0]) if args.size() > 0 else -1
			var end_pos := _to_int(args[1]) if args.size() > 1 else -1
			var repeat := _to_int(args[2]) != 0 if args.size() > 2 else false
			return _sprite_error_code(spr.set_rewinding_portion(rewind_pos, end_pos, repeat), 1)
		"OpenMovie":
			var mov_path := str(args[0]) if args.size() > 0 else ""
			return _sprite_error_code(spr.open_movie(mov_path), 1)
		"PlayMovie":
			var mode := _to_int(args[0]) if args.size() > 0 else 0
			return _sprite_error_code(spr.play_movie(mode), 1)
		"SeekFrame":
			if args.size() != 1:
				last_error = "SeekFrame 需要一个帧序号。"
				return 1
			return spr.seek_authored_frame(_to_int(args[0]))
		"GetTotalFrame":
			return spr.get_total_frame()
		"GetTotalTime":
			return spr.get_total_time()
		"IsMoviePlaying":
			return -1 if spr.is_movie_playing() != 0 else 0
		"StopMovie":
			return spr.stop_movie()
		"CloseMovie":
			return spr.close_movie()
		"SetParameter":
			var param = args[0] if args.size() > 0 else null
			return spr.set_parameter(param)
		"Lock", "Unlock":
			return 0
		"GetParameter":
			var param = args[0] if args.size() > 0 else null
			spr.get_parameter(param)
			return param if param is CsxInstance else 0
		"DrawImage":
			var src = args[0] if args.size() > 0 else null
			var param = args[1] if args.size() > 1 else null
			var frame := _to_int(args[2]) if args.size() > 2 else 0
			var clip = args[3] if args.size() > 3 else null
			return _sprite_error_code(spr.draw_image(src, param, frame, clip), 1)
		"GetInfo", "GetImageInfo":
			var info: CsxInstance = args[0] if (args.size() > 0 and args[0] is CsxInstance) else CsxInstance.new("ImageInfo")
			var bpos := CsxInstance.new("Point")
			bpos.set_field("x", spr.position.x)
			bpos.set_field("y", spr.position.y)
			var lpos := CsxInstance.new("Point")
			lpos.set_field("x", 0)
			lpos.set_field("y", 0)
			info.set_field("basePosition", bpos)
			info.set_field("localPosition", lpos)
			var w := spr.size.x if spr.size.x > 0 else 800
			var h := spr.size.y if spr.size.y > 0 else 600
			info.set_field("width", w)
			info.set_field("height", h)
			info.set_field("nImageWidth", w)
			info.set_field("nImageHeight", h)
			info.set_field("nFormatType", 0x04000001) # formatImageARGB from the host RGBA image surface.
			info.set_field("nBitsPerPixel", 32)
			info.set_field("nFrameCount", maxi(1, spr.animation_frames.size()))
			info.set_field("nResourceBytes", spr.image.get_data().size() * maxi(1, spr.animation_frames.size()) if spr.image != null else w * h * 4)
			info.set_field("xHotSpot", 0)
			info.set_field("yHotSpot", 0)
			return info
		"SetSpriteText":
			var item_id := str(args[0]) if args.size() > 0 else ""
			var text_value := str(args[1]) if args.size() > 1 else ""
			return _sprite_error_code(spr.set_sprite_text(item_id, text_value), 1)
		"GetSpriteText":
			return spr.get_sprite_text(str(args[0]) if not args.is_empty() else "")
		"GetHorzScrollPos":
			return spr.get_scroll_position(str(args[0]) if not args.is_empty() else "", "horz")
		"SetHorzScrollPos":
			var position := _to_int(args[0]) if args.size() > 0 else 0
			var item_id := str(args[1]) if args.size() > 1 else ""
			return _sprite_error_code(spr.set_scroll_position(position, item_id, "horz"), 1)
		"SetHorzScrollRange":
			var range_value := _to_int(args[0]) if args.size() > 0 else 0
			var item_id := str(args[1]) if args.size() > 1 else ""
			return _sprite_error_code(spr.set_scroll_range(range_value, item_id, "horz"), 1)
		"GetVertScrollPos":
			return spr.get_scroll_position(str(args[0]) if not args.is_empty() else "", "vert")
		"SetVertScrollPos":
			var position := _to_int(args[0]) if args.size() > 0 else 0
			var item_id := str(args[1]) if args.size() > 1 else ""
			return _sprite_error_code(spr.set_scroll_position(position, item_id, "vert"), 1)
		"SetVertScrollRange":
			var range_value := _to_int(args[0]) if args.size() > 0 else 0
			var item_id := str(args[1]) if args.size() > 1 else ""
			return _sprite_error_code(spr.set_scroll_range(range_value, item_id, "vert"), 1)
		"GetRectangle":
			var rect: Variant = args[0] if not args.is_empty() else null
			if rect is CsxInstance and rect.type_name == "Rect":
				var bounds := spr.get_sprite_rect()
				(rect as CsxInstance).set_field("left", floori(bounds.position.x))
				(rect as CsxInstance).set_field("top", floori(bounds.position.y))
				(rect as CsxInstance).set_field("right", ceili(bounds.end.x))
				(rect as CsxInstance).set_field("bottom", ceili(bounds.end.y))
			return rect
		"GetCursorPos":
			var point: Variant = args[0] if not args.is_empty() else null
			var cursor := spr.get_message_cursor_pos() if spr.is_message_sprite or not spr.message_style.is_empty() else (host.get_cursor_position() if host != null else Vector2i.ZERO)
			_write_cursor_point(point, cursor)
			return point if point is CsxInstance else 0
		"MoveCursorPos":
			var cursor_x := _to_int(args[0]) if args.size() > 0 else 0
			var cursor_y := _to_int(args[1]) if args.size() > 1 else 0
			return spr.move_message_cursor_pos(cursor_x, cursor_y)
		"SetFontBordering":
			return spr.set_font_bordering(is_truthy(args[0]) if not args.is_empty() else false)
		"AttachMessageStyle":
			var res_mgr = args[0] if args.size() > 0 else null
			var style_id: String = str(args[1]) if args.size() > 1 else ""
			return spr.attach_message_style(res_mgr, style_id)
		"SetDefaultMsgSpeed":
			return spr.set_default_message_speed(_to_int(args[0]) if args.size() > 0 else 0, _to_int(args[1]) if args.size() > 1 else 0, _to_int(args[2], 256) if args.size() > 2 else 256)
		"IsMessagePending":
			return -1 if spr.message_pending else 0
		"FlushMessage":
			return spr.flush_message()
		"ClearMessage":
			return spr.clear_message()
		"OutputMessage":
			var msg: String = str(args[0]) if args.size() > 0 else ""
			var result := spr.output_message(msg)
			if owned_story_message_output.has_connections() and result == 0 and not msg.is_empty(): owned_story_message_output.emit(spr, spr.message_paint_revision)
			return result
		_:
			_report_unsupported_host_method(spr.host, "HostSprite.%s" % method)
			return null


func _sprite_error_code(host_status: int, success_status: int = 0) -> int:
	return 0 if host_status == success_status else 1


func _sprite_has_checked_button(sprite: CsxHostClass.HostSprite, button_id: String) -> bool:
	if sprite.btn_id == button_id and sprite.is_button_checked():
		return true
	for child in sprite.children:
		if _sprite_has_checked_button(child, button_id):
			return true
	return false


# An empty original Hitret input poll does not end that iteration. Its
# post-poll work updates the return marker and checks the text reveal.
var _story_idle_poll_frame: WeakRef
var _story_idle_reveal_revision := -1
var _story_pending_idle_boundary: WeakRef


func story_input_poll_needs_settle() -> bool:
	if host == null or call_stack.is_empty():
		return false
	var frame: StackFrame = call_stack.back()
	if frame.name != "AdvScreen::hitret":
		return false
	if _story_idle_poll_frame == null or _story_idle_poll_frame.get_ref() != frame:
		return true
	return _story_idle_reveal_revision != host.message_reveal_revision


func _is_story_input_poll() -> bool:
	return not is_synchronous_call and not call_stack.is_empty() and call_stack.back().name == "AdvScreen::hitret"


func _settle_story_input_poll(key: int, result: int) -> int:
	if host == null or not _is_story_input_poll():
		return result
	if result > 0:
		_story_pending_idle_boundary = null
		host.is_waiting_input = false
	elif key == 1 and host.is_waiting_input:
		# This is an empty advance poll, not yet the end of the input
		# cycle. The rest of this iteration still checks other buttons and
		# may flush them. Park only on the same frame's loop back-edge.
		_story_pending_idle_boundary = weakref(call_stack.back())
		host.is_waiting_input = false
	return result


func _commit_idle_input_boundary() -> void:
	if _story_pending_idle_boundary == null or host == null or is_synchronous_call or call_stack.is_empty():
		return
	var frame := _story_pending_idle_boundary.get_ref() as StackFrame
	if frame == null:
		_story_pending_idle_boundary = null
		return
	if call_stack.back() == frame:
		_story_pending_idle_boundary = null
		_story_idle_poll_frame = weakref(frame)
		_story_idle_reveal_revision = host.message_reveal_revision
		host.is_waiting_input = true
		if owned_story_idle_committed.has_connections(): owned_story_idle_committed.emit(frame)


func _is_polling_sprite_activation() -> bool:
	return not call_stack.is_empty() and call_stack.back().name == "WaitUntilSpriteActive"


func _report_unsupported_host_method(owner_host: Variant, capability: String) -> void:
	if owner_host != null:
		owner_host.report_unsupported(capability)
		last_error = str(owner_host.last_error)
	else:
		last_error = "当前未实现宿主能力: %s" % capability


func native_modal_surfaces(frame: StackFrame, remember := true) -> Array[CsxHostClass.HostSprite]:
	var window := native_ui_host_window()
	if frame == null or window == null:
		var empty: Array[CsxHostClass.HostSprite] = []
		return empty
	var receiver_forms: Array[WeakRef] = []
	if frame.this_obj is CsxInstance:
		receiver_forms = (frame.this_obj as CsxInstance).authored_form_refs
	if frame.name == "AdvScreen::startSelect":
		return NativeUiModal.selection_surfaces(window, frame.selection_input_roots, receiver_forms,
			remember, frame.has_native_command_poll)
	return NativeUiModal.continuation_surfaces(window, frame.authored_form_ref, receiver_forms)


func native_modal_surface(frame: StackFrame) -> CsxHostClass.HostSprite:
	var surfaces := native_modal_surfaces(frame)
	return surfaces.front() if not surfaces.is_empty() else null


func front_native_modal_frame(remember := true) -> StackFrame:
	var frames := native_modal_frames(remember)
	return frames.back() if not frames.is_empty() else null


func native_modal_frames(remember := true) -> Array[StackFrame]:
	var frames: Array[StackFrame] = []
	if is_synchronous_call or call_stack.is_empty():
		return frames
	var seen := {}
	for form in native_modal_surfaces(call_stack.front(), remember):
		seen[form.get_instance_id()] = true
	for index in range(1, call_stack.size()):
		var frame := call_stack[index]
		var surfaces := native_modal_surfaces(frame, remember)
		var new_scope := false
		for form in surfaces:
			var id := form.get_instance_id()
			new_scope = new_scope or not seen.has(id)
			seen[id] = true
		if new_scope:
			if remember:
				frame.has_owned_modal_surface = true
			frames.append(frame)
	return frames


func _record_authored_frame_form(sprite: CsxHostClass.HostSprite) -> void:
	if is_synchronous_call or call_stack.is_empty():
		return
	var frame := call_stack.back() as StackFrame
	if frame.authored_form_ref == null:
		frame.authored_form_ref = weakref(sprite)
	if not frame.this_obj is CsxInstance:
		return
	var receiver := frame.this_obj as CsxInstance
	NativeUiModal.remember_receiver_form(receiver.authored_form_refs, receiver.fields, sprite)


func native_ui_host_window() -> CsxHostClass.HostWindow:
	return data_vars[4].get("value", null) as CsxHostClass.HostWindow if data_vars.size() > 4 else null


## The message hide command waits for ordinary authored input in a nested
## TestHitret. That same routine is also used for unrelated scene waits.
func native_dialogue_restore_wait() -> StackFrame:
	if is_synchronous_call or front_native_modal_frame() != null:
		return null
	for index in range(call_stack.size() - 1, 0, -1):
		var wait := call_stack[index]
		if wait.name != "TestHitret":
			continue
		var owner := call_stack[index - 1]
		var receiver := owner.this_obj as CsxInstance
		if owner.name != "AdvScreen::hitret" or receiver == null or owner.get_local("isShow") != -1:
			return null
		var message := receiver.get_field("msgFrame") as CsxInstance
		if message != null and message.type_name == "MessageFrame" and message.get_field("isShow") == 0:
			return wait
		return null
	return null


func _consume_scoped_ui_filter_press(window: CsxHostClass.HostWindow, index: int, filter: CsxHostClass.HostInputFilter) -> int:
	if host == null or not host.has_pending_scoped_input_press() or call_stack.is_empty() or is_synchronous_call:
		return 0
	var frame := call_stack.back() as StackFrame
	var modal := front_native_modal_frame()
	if modal == null or frame != modal:
		return 0
	return host.take_scoped_input_press(window.get_instance_id(), frame, index, filter)


func _modal_allows_queued_source(source_id: int, window: CsxHostClass.HostWindow, modal: StackFrame) -> bool:
	var source := instance_from_id(source_id) as CsxHostClass.HostSprite if is_instance_id_valid(source_id) else null
	return source != null and source.get_root_window() == window and NativeUiModal.group_accepts_input(native_modal_surfaces(modal), source)


func _dispatch_input_filter_method(flt: CsxHostClass.HostInputFilter, method: String, args: Array) -> Variant:
	match method:
		"LoadInputFilter":
			var fname := str(args[0]) if args.size() > 0 else ""
			return flt.load_input_filter(fname)
		"DeleteInputFilter":
			return flt.delete_input_filter()
		"OpenFilter":
			var mode := int(args[0]) if args.size() > 0 else 0
			var win = args[1] if args.size() > 1 else null
			return flt.open_filter(mode, win)
		"CloseFilter":
			return flt.close_filter()
		"FlushInputQueue":
			var limit := int(args[0]) if args.size() > 0 else 0
			return flt.flush_input_queue(limit)
		"GetCapturedJoyStick":
			return flt.get_captured_joy_stick()
		"IsJoyButtonPushing":
			var key := int(args[0]) if args.size() > 0 else 0
			var dev := int(args[1]) if args.size() > 1 else 0
			return flt.is_joy_button_pushing(key, dev)
		"GetJoyButtonPushed":
			var key := int(args[0]) if args.size() > 0 else 0
			var dev := int(args[1]) if args.size() > 1 else 0
			if flt.host != null and not is_synchronous_call:
				flt.host.observe_platform_input_filter(flt)
			var window := native_ui_host_window()
			if not call_stack.is_empty() and not is_synchronous_call and flt.host == host:
				var current := call_stack.back() as StackFrame
				if current.has_owned_modal_surface:
					current.note_authored_input_query(flt, window.get_instance_id() if window != null else 0,
						host.current_command_scope() if host != null else -1, key)
			if flt.host != null and window != null:
				var serial := _consume_scoped_ui_filter_press(window, key, flt)
				if serial > 0:
					if scoped_filter_press_returned.has_connections():
						scoped_filter_press_returned.emit(window, host.current_command_scope(), call_stack.back(), flt, key, serial, 1)
					return 1
			if owned_story_input_sample.has_connections() and _is_story_input_poll(): owned_story_input_sample.emit(&"before", flt, key, dev, 0)
			var result := _settle_story_input_poll(key, flt.get_joy_button_pushed(key, dev, _is_polling_sprite_activation(), -1, _is_story_input_poll()))
			if owned_story_input_sample.has_connections() and _is_story_input_poll(): owned_story_input_sample.emit(&"returned", flt, key, dev, result)
			return result
		"FlushJoyButtonPushed":
			var dev := int(args[0]) if args.size() > 0 else 0
			var key := int(args[1]) if args.size() > 1 else -1
			return flt.flush_joy_button_pushed(dev, key)
		"ResetJoyButtonPushing":
			var dev := int(args[0]) if args.size() > 0 else 0
			var key := int(args[1]) if args.size() > 1 else -1
			return flt.reset_joy_button_pushing(dev, key)
		"GetCursorPos":
			var point: Variant = args[0] if not args.is_empty() else null
			_write_cursor_point(point, flt.get_cursor_pos())
			return point if point is CsxInstance else 0
		"MoveCursorPos":
			var x := int(args[0]) if args.size() > 0 else 0
			var y := int(args[1]) if args.size() > 1 else 0
			return flt.move_cursor_pos(x, y)
		"GetInputEvent":
			var ev_ref = args[0] if args.size() > 0 else null
			var timeout := int(args[1]) if args.size() > 1 else 0
			return flt.get_input_event(ev_ref, timeout)
		_:
			_report_unsupported_host_method(flt.host, "HostInputFilter.%s" % method)
			return null


func _dispatch_tone_filter_method(tf: CsxHostClass.HostToneFilter, method: String, args: Array) -> Variant:
	match method:
		"GetType":
			return tf.get_type()
		"SetType":
			if args.size() > 0:
				tf.set_type(str(args[0]))
			return 0
		"SetTone":
			if args.size() >= 3:
				tf.set_tone(float(args[0]), float(args[1]), float(args[2]))
			return 0
		"SetGeneralTone":
			if args.size() >= 8:
				return tf.set_general_tone(
					_to_int(args[0]), _to_int(args[1]), _to_int(args[2]), _to_int(args[3]),
					_to_int(args[4]), _to_int(args[5]), _to_int(args[6]), _to_int(args[7]),
					_to_int(args[8]) if args.size() > 8 else 0
				)
			return -1
		"MorphingFilter":
			if args.size() >= 3:
				var filter1 := _tone_filter_for_value(args[0])
				var filter2 := _tone_filter_for_value(args[1])
				if filter1 != null and filter2 != null:
					return tf.morphing_filter(filter1, filter2, _to_int(args[2]))
			return -1
		"LoadFilterFile":
			return tf.load_filter_file(str(args[0])) if args.size() > 0 else -1
		"GetTone":
			return tf.get_tone()
		"CreateToneFilter":
			return 0
		"DeleteToneFilter":
			return tf.delete_tone_filter()
		_:
			_report_unsupported_host_method(tf.host, "HostToneFilter.%s" % method)
			return null


func _tone_filter_for_value(value: Variant) -> CsxHostClass.HostToneFilter:
	if value is CsxHostClass.HostToneFilter:
		return value as CsxHostClass.HostToneFilter
	if value is CsxInstance and (value as CsxInstance).type_name == "ToneFilter":
		var instance := value as CsxInstance
		if instance.native_tone_filter == null:
			instance.native_tone_filter = CsxHostClass.HostToneFilter.new(host)
		return instance.native_tone_filter as CsxHostClass.HostToneFilter
	return null


func _dispatch_resource_method(res: CsxHostClass.HostResource, method: String, args: Array) -> Variant:
	match method:
		"LoadSound":
			if args.size() > 0:
				return _resource_error_code(res.load_sound(str(args[0]), int(args[1]) if args.size() > 1 else -1))
			return 1
		"AttachSound":
			return _resource_error_code(res.attach_sound(args[0] if args.size() > 0 else null))
		"LoadImage":
			if args.size() > 0:
				return _resource_error_code(res.load_image(str(args[0])))
			return 1
		"Play":
			var intro := int(args[0]) if args.size() > 0 else -1
			var flag := int(args[1]) if args.size() > 1 else 0
			return _resource_error_code(res.play(intro, flag))
		"PlayFrom":
			var s_pos := int(args[0]) if args.size() > 0 else 0
			var e_pos := int(args[1]) if args.size() > 1 else -1
			var rep := bool(args[2]) if args.size() > 2 else false
			var r_pos := int(args[3]) if args.size() > 3 else -1
			var flag := int(args[4]) if args.size() > 4 else 0
			return _resource_error_code(res.play_from(s_pos, e_pos, rep, r_pos, flag))
		"SetRewindingPortion":
			var rewind := _to_int(args[0]) if args.size() > 0 else -1
			var end := _to_int(args[1]) if args.size() > 1 else -1
			var repeat := _to_int(args[2]) != 0 if args.size() > 2 else false
			return _resource_error_code(res.set_rewinding_portion(rewind, end, repeat))
		"Stop":
			return _resource_error_code(res.stop())
		"Pause":
			return _resource_error_code(res.pause())
		"Restart":
			return _resource_error_code(res.restart())
		"Release":
			return res.release()
		"SetVolume":
			var vl := float(args[0]) if args.size() > 0 else 1.0
			var vr := float(args[1]) if args.size() > 1 else 1.0
			return _resource_error_code(res.set_volume(vl, vr))
		"SetTotalVolume":
			var flag := int(args[0]) if args.size() > 0 else 0
			var vol := float(args[1]) if args.size() > 1 else 1.0
			return _resource_error_code(res.set_total_volume(flag, vol))
		"GetTotalVolume":
			var flag := int(args[0]) if args.size() > 0 else 0
			return res.get_total_volume(flag)
		"GetVolume":
			res.get_volume(args[0] if args.size() > 0 else null, args[1] if args.size() > 1 else null)
			return 0
		"SetVolumeEnvelope":
			return _resource_error_code(res.set_volume_envelope(args[0] if args.size() > 0 else null, int(args[1]) if args.size() > 1 else 0))
		"CancelVolumeEnvelope":
			return res.cancel_volume_envelope()
		"IsPendingEnvelope":
			return res.is_volume_envelope_pending()
		"IsPlaying":
			return -1 if res.is_playback_active() else 0
		"GetPlayingPosition":
			return res.get_playing_position()
		"GetPixel":
			return res.get_pixel(_to_int(args[0]) if args.size() > 0 else 0, _to_int(args[1]) if args.size() > 1 else 0)
		"GetPixelRect":
			var get_pixels: Variant = args[0] if args.size() > 0 else null
			if not get_pixels is Array:
				if res.host != null:
					res.host.report_unsupported("HostResource.GetPixelRect Pointer buffer")
				return -1
			return _resource_error_code(res.get_pixel_rect(get_pixels, _to_int(args[1]) if args.size() > 1 else 0, _to_int(args[2]) if args.size() > 2 else 0, _to_int(args[3]) if args.size() > 3 else 0, _to_int(args[4]) if args.size() > 4 else 0))
		"SetPixelRect":
			var set_pixels: Variant = args[0] if args.size() > 0 else null
			if not set_pixels is Array:
				if res.host != null:
					res.host.report_unsupported("HostResource.SetPixelRect Pointer buffer")
				return -1
			return _resource_error_code(res.set_pixel_rect(set_pixels, _to_int(args[1]) if args.size() > 1 else 0, _to_int(args[2]) if args.size() > 2 else 0, _to_int(args[3]) if args.size() > 3 else 0, _to_int(args[4]) if args.size() > 4 else 0))
		"GetSoundInfo":
			if res.audio_stream == null:
				return null
			return _make_sound_info(res)
		"GetInfo", "GetImageInfo":
			# Entis Resource.GetInfo reports SoundInfo when the resource owns a
			# sound player; GetImageInfo always requests image metadata.
			if method == "GetInfo" and res.audio_stream != null:
				return _make_sound_info(res)
			if res.image == null:
				return null
			var image_info := CsxInstance.new("ImageInfo")
			var base_position := CsxInstance.new("Point")
			base_position.set_field("x", 0)
			base_position.set_field("y", 0)
			var local_position := CsxInstance.new("Point")
			local_position.set_field("x", 0)
			local_position.set_field("y", 0)
			image_info.set_field("basePosition", base_position)
			image_info.set_field("localPosition", local_position)
			image_info.set_field("width", res.image.get_width())
			image_info.set_field("height", res.image.get_height())
			image_info.set_field("nImageWidth", res.image.get_width())
			image_info.set_field("nImageHeight", res.image.get_height())
			image_info.set_field("nFormatType", 0x04000001) # formatImageARGB from the host RGBA image surface.
			image_info.set_field("nBitsPerPixel", 32)
			image_info.set_field("nFrameCount", maxi(1, res.image_frames.size()))
			image_info.set_field("nResourceBytes", res.image.get_data().size() * maxi(1, res.image_frames.size()))
			image_info.set_field("xHotSpot", 0)
			image_info.set_field("yHotSpot", 0)
			return image_info
		_:
			_report_unsupported_host_method(res.host, "HostResource.%s" % method)
			return null


func _resource_error_code(host_status: int) -> int:
	# HostResource methods use 1/0 as success/failure internally. Entis SDK
	# Error values use 0 for success and 1 for a general failure.
	if host_status < 0:
		return host_status
	return 0 if host_status > 0 else 1


func _make_sound_info(res: CsxHostClass.HostResource) -> CsxInstance:
	var sound_info := CsxInstance.new("SoundInfo")
	var stream := res.audio_stream
	var channels := 2 if stream.stereo else 1
	var bits_per_sample := 8 if stream.format == AudioStreamWAV.FORMAT_8_BITS else 16
	var bytes_per_frame := channels * bits_per_sample / 8
	@warning_ignore("integer_division")
	var samples := int(stream.data.size() / bytes_per_frame) if bytes_per_frame > 0 else 0
	sound_info.set_field("nSamplesPerSec", stream.mix_rate)
	sound_info.set_field("nChannelCount", channels)
	sound_info.set_field("nBitsPerSample", bits_per_sample)
	sound_info.set_field("nResourceBytes", stream.data.size())
	sound_info.set_field("nSampleCount", samples)
	sound_info.set_field("nRewoundPosition", res.playback_rewind_frame if res.playback_rewind_frame >= 0 else 0)
	return sound_info


func _to_int(v: Variant, default_val: int = 0) -> int:
	if v is int:
		return v
	if v is float or v is bool:
		return int(v)
	if v is String:
		return (v as String).to_int()
	return default_val


func _to_float(v: Variant, default_val: float = 0.0) -> float:
	if v is float:
		return v
	if v is int or v is bool:
		return float(v)
	if v is String:
		return (v as String).to_float()
	if v is CsxInstance:
		var inst := v as CsxInstance
		if inst.fields.has("x"):
			return _to_float(inst.fields["x"])
		if inst.fields.has("value"):
			return _to_float(inst.fields["value"])
	return default_val


func _dispatch_int_method(target_ref: Variant, val: int, method: String, args: Array) -> Variant:
	match method:
		"ShiftLeft", "ShiftRight":
			if args.size() != 1:
				last_error = "%s 需要一个移位实参。" % method
				return 0
			# The original Integer methods mutate a signed dword and return its
			# new value. The x86 shift instruction masks the count to five bits.
			var bit := _to_int(args[0]) & 31
			var signed_value := ((val & 0xffffffff) ^ 0x80000000) - 0x80000000
			var shifted := signed_value << bit if method == "ShiftLeft" else signed_value >> bit
			var new_val := ((shifted & 0xffffffff) ^ 0x80000000) - 0x80000000
			if target_ref is CsxRef and not (target_ref as CsxRef).set_value(new_val):
				last_error = "%s 数组/字段索引超过上限。" % method
			return new_val
		"TestBit":
			var bit: int = _to_int(args[0]) if args.size() > 0 else 0
			if bit < 0 or bit >= 64:
				return 0
			return -1 if ((val >> bit) & 1) != 0 else 0
		"SetBit":
			var bit: int = _to_int(args[0]) if args.size() > 0 else 0
			if bit < 0 or bit >= 64:
				last_error = "SetBit 位索引超出范围：%d" % bit
				return 0
			var new_val: int = val | (1 << bit)
			if target_ref is CsxRef:
				if not (target_ref as CsxRef).set_value(new_val):
					last_error = "SetBit 数组/字段索引超过上限。"
			return new_val
		"ResetBit":
			var bit: int = _to_int(args[0]) if args.size() > 0 else 0
			if bit < 0 or bit >= 64:
				last_error = "ResetBit 位索引超出范围：%d" % bit
				return 0
			var new_val: int = val & ~(1 << bit)
			if target_ref is CsxRef:
				if not (target_ref as CsxRef).set_value(new_val):
					last_error = "ResetBit 数组/字段索引超过上限。"
			return new_val
		"Abs":
			return absi(val)
		"Char":
			return String.chr(val)
		"Format":
			return str(val)
		"RotateLeft":
			var bit: int = _to_int(args[0]) if args.size() > 0 else 0
			var new_val: int = (val << (bit & 31)) | (val >> (32 - (bit & 31)))
			if target_ref is CsxRef:
				if not (target_ref as CsxRef).set_value(new_val):
					last_error = "RotateLeft 数组/字段索引超过上限。"
			return new_val
		"RotateRight":
			var bit: int = _to_int(args[0]) if args.size() > 0 else 0
			var new_val: int = (val >> (bit & 31)) | (val << (32 - (bit & 31)))
			if target_ref is CsxRef:
				if not (target_ref as CsxRef).set_value(new_val):
					last_error = "RotateRight 数组/字段索引超过上限。"
			return new_val
		_:
			return 0


func _dispatch_real_method(_target_ref: Variant, val: float, method: String, args: Array) -> Variant:
	match method:
		"Abs":
			return absf(val)
		"Sqrt":
			return sqrt(val) if val >= 0 else 0.0
		"Sin":
			return sin(val)
		"Cos":
			return cos(val)
		"Tan":
			return tan(val)
		"ASin":
			return asin(val)
		"ACos":
			return acos(val)
		"ATan":
			return atan(val)
		"Round":
			return roundi(val)
		"Floor":
			return floori(val)
		"Log":
			return log(val) if val > 0 else 0.0
		"Power":
			var p: float = _to_float(args[0]) if args.size() > 0 else 1.0
			return pow(val, p)
		"Pi":
			return PI
		_:
			return 0.0


func _dispatch_resource_manager_method(manager: CsxHostClass.HostResourceManager, method: String, args: Array) -> Variant:
	match method:
		"DeleteContents":
			return manager.delete_contents()
		"LoadResource":
			var archive_name: String = str(args[0]) if not args.is_empty() else ""
			return _resource_error_code(manager.load_resource(archive_name))
		"CreateFormPage":
			var parent_spr = args[0] if not args.is_empty() else null
			var page_id: String = str(args[1]) if args.size() > 1 else ""
			if parent_spr is CsxHostClass.HostSprite:
				var result := manager.create_form_page(parent_spr, page_id)
				if result == 1:
					_record_authored_frame_form(parent_spr)
				return _resource_error_code(result)
			return 1
		_:
			_report_unsupported_host_method(manager.host, "HostResourceManager.%s" % method)
			return null


func _dispatch_file_method(file: CsxHostClass.HostFile, method: String, args: Array) -> Variant:
	if not call_stack.is_empty() and call_stack.back().name == "OutputLogText":
		match method:
			"Open":
				return file.open_story_log(str(args[0]), _to_int(args[1])) if args.size() == 2 else 1
			"Seek":
				return file.seek_story_log(_to_int(args[0]), _to_int(args[1])) if args.size() == 2 else 1
			"WriteText":
				return file.write_story_log(str(args[0])) if args.size() == 1 else 1
	match method:
		"Open":
			var path := str(args[0]) if args.size() > 0 else ""
			var mode := _to_int(args[1]) if args.size() > 1 else 2
			return file.open(path, mode)
		"Close":
			return file.close()
		"SaveObject":
			var obj = args[0] if args.size() > 0 else null
			return file.save_object(obj)
		"LoadObject":
			var obj = args[0] if args.size() > 0 else null
			return file.load_object(obj)
		"SaveThumbnailImage":
			var spr = args[0] if args.size() > 0 else null
			var w := _to_int(args[1]) if args.size() > 1 else 120
			var h := _to_int(args[2]) if args.size() > 2 else 90
			return file.save_thumbnail_image(spr, w, h)
		"IsExisting":
			var path := str(args[0]) if args.size() > 0 else ""
			return file.is_existing(path)
		"DumpContext":
			var path := str(args[0]) if args.size() > 0 else ""
			return file.dump_context(path)
		"OutputLogText":
			var path := str(args[0]) if args.size() > 0 else ""
			var text := str(args[1]) if args.size() > 1 else ""
			return file.output_log_text(path, text)
		_:
			_report_unsupported_host_method(file.host, "HostFile.%s" % method)
			return null


func _allows_deferred_window_detach(frame: StackFrame, sprite: CsxHostClass.HostSprite) -> bool:
	return native_modal_surfaces(frame).has(sprite) and front_native_modal_frame() == frame


func _has_live_activation(sprite: CsxHostClass.HostSprite) -> bool:
	if host == null or sprite.host != host or not sprite.is_activating:
		return false
	var active_ref: WeakRef = host.active_sprites.get(sprite.get_instance_id())
	return active_ref != null and active_ref.get_ref() == sprite


func _defer_window_detach(window: CsxHostClass.HostWindow, value: Variant) -> bool:
	if is_synchronous_call or _pending_window_detach != null or call_stack.is_empty() or window.host != host:
		return false
	var sprite := value as CsxHostClass.HostSprite if value is CsxHostClass.HostSprite else null
	var frame := call_stack.back() as StackFrame
	if (
		sprite == null or sprite.root_window != window or not window.has_sprite_attachment(sprite)
		or not _allows_deferred_window_detach(frame, sprite)
		or not _has_live_activation(sprite) or sprite.activation_action_type != 0
		or not sprite.activation_fade_enabled or sprite.activation_end_alpha != 256
		or not is_finite(sprite.activation_duration_ms)
		or sprite.activation_duration_ms <= 0.0 or sprite.activation_duration_ms > MAX_DETACH_ACTIVATION_MS
	):
		return false
	_pending_window_detach = DeferredWindowDetach.new(frame, window, sprite, _runtime_monotonic_usec() + DETACH_WATCHDOG_USEC)
	sprite.set_window_exit_input_guard(_pending_window_detach)
	host.flush_sprite_subtree_commands(sprite)
	cooperative_yield_requested = true
	return true


func _refresh_deferred_window_detach() -> bool:
	var pending := _pending_window_detach
	if pending == null:
		return false
	var window := pending.window_ref.get_ref() as CsxHostClass.HostWindow
	var sprite := pending.sprite_ref.get_ref() as CsxHostClass.HostSprite
	if (pending.still_owns(window, sprite) and not call_stack.is_empty()
		and pending.frame_ref.get_ref() == call_stack.back() and _has_live_activation(sprite)
		and _runtime_monotonic_usec() < pending.deadline_usec):
		return true
	_finish_deferred_window_detach()
	return false


func _finish_deferred_window_detach() -> void:
	var pending := _pending_window_detach
	if pending == null:
		return
	_pending_window_detach = null
	var window := pending.window_ref.get_ref() as CsxHostClass.HostWindow
	var sprite := pending.sprite_ref.get_ref() as CsxHostClass.HostSprite
	# Finishing is an exact lease: a moved, re-attached, or reanimated sprite
	# belongs to its new continuation even if it is the same object.
	if pending.still_owns(window, sprite):
		if sprite.is_activating:
			sprite.flush_activation()
		window.detach_sprite(sprite)
	if sprite != null:
		sprite.clear_window_exit_input_guard(pending)


# Called before the next opcode. A stale generation finishes with an
# empty result without consuming input reserved for the new generation.
func _resume_timed_modal_command() -> bool:
	var pending := _pending_modal_command
	if pending == null:
		return false
	var win := pending.window_ref.get_ref() as CsxHostClass.HostWindow
	var modal := pending.modal_ref.get_ref() as StackFrame
	if ip != pending.call_resume_ip:
		_pending_modal_command = null
		return false
	if (modal == null or modal != front_native_modal_frame() or host == null or host.runtime_shutdown
		or win == null or win.host != host or win != native_ui_host_window() or pending.scope != host.current_command_scope()):
		_pending_modal_command = null
		eval_stack.append(0)
		return false
	var result := 0
	if host.has_pending_commands_for_window(win.get_instance_id()):
		result = win.get_command(pending.output, 0, pending.consume, _modal_allows_queued_source.bind(win, modal))
	if result == 0 and _runtime_monotonic_usec() < pending.deadline_usec:
		return true
	_pending_modal_command = null
	eval_stack.append(result)
	return false


func _dispatch_window_method(win: CsxHostClass.HostWindow, method: String, args: Array) -> Variant:
	match method:
		"SetFocus":
			return win.set_focus(str(args[0]) if not args.is_empty() and args[0] != null else "")
		"GetFocus":
			return win.get_focus()
		"KillFocus":
			return win.set_focus("")
		"AddSprite":
			if args.size() >= 2:
				var witness := owned_select_row_attached.has_connections() and args[1] is CsxHostClass.HostSprite and not win.has_sprite_attachment(args[1])
				win.add_sprite(_to_int(args[0]), args[1], false)
				if witness and not is_synchronous_call and win == native_ui_host_window() and not call_stack.is_empty() \
						and call_stack.back().name == "AdvScreen::setupSelectItem" and win.has_sprite_attachment(args[1]):
					owned_select_row_attached.emit(call_stack.back(), win, args[1])
			return 0
		"DetachSprite":
			if args.size() > 0 and not _defer_window_detach(win, args[0]):
				win.detach_sprite(args[0])
			return 0
		"DetachAllSprite":
			win.detach_all_sprites()
			return 0
		"GetDisplaySize":
			return win.get_display_size()
		"GetParameter":
			var param = args[0] if args.size() > 0 else null
			win.get_parameter(param)
			return param if param is CsxInstance else 0
		"ShowCursor":
			return win.show_cursor(_to_int(args[0]) if args.size() > 0 else -1)
		"IsShowCursor":
			return win.is_show_cursor()
		"SetOptionalFuncFlag":
			return win.set_optional_func_flag(_to_int(args[0]) if args.size() > 0 else 0)
		"Lock":
			return win.lock()
		"Unlock":
			return win.unlock()
		"UpdateWindow", "Refresh":
			return win.request_redraw()
		"CreateDisplay":
			var m = _to_int(args[0]) if args.size() > 0 else 0
			var d = _to_int(args[1]) if args.size() > 1 else 0
			var w = _to_int(args[2]) if args.size() > 2 else 800
			var h = _to_int(args[3]) if args.size() > 3 else 600
			return win.create_display(m, d, w, h)
		"ChangeDisplaySize":
			return win.change_display_size(_to_int(args[0]) if args.size() > 0 else 800, _to_int(args[1]) if args.size() > 1 else 600)
		"ChangeCooperationLevel":
			return win.change_cooperation_level(_to_int(args[0]) if args.size() > 0 else 0)
		"ChangeDisplay":
			return win.change_display(_to_int(args[0]) if args.size() > 0 else 0)
		"GetJoyButtonPushed":
			var key := _to_int(args[0]) if args.size() > 0 else 0
			var dev := _to_int(args[1]) if args.size() > 1 else 0
			if owned_story_input_sample.has_connections() and _is_story_input_poll(): owned_story_input_sample.emit(&"before", win, key, dev, 0)
			var result := _settle_story_input_poll(key, win.get_joy_button_pushed(key, dev, _is_polling_sprite_activation(), _is_story_input_poll()))
			if owned_story_input_sample.has_connections() and _is_story_input_poll(): owned_story_input_sample.emit(&"returned", win, key, dev, result)
			return result
		"IsJoyButtonPushing":
			var key := _to_int(args[0]) if args.size() > 0 else 0
			var dev := _to_int(args[1]) if args.size() > 1 else 0
			return win.is_joy_button_pushing(key, dev)
		"FlushJoyButtonPushed":
			return win.flush_joy_button_pushed()
		"UpdateRect":
			return win.update_rect()
		"GetCommand":
			var modal := front_native_modal_frame()
			var guard := Callable()
			if modal != null and win == native_ui_host_window():
				modal.has_native_command_poll = true
				guard = _modal_allows_queued_source.bind(win, modal)
			var wait_ms := _to_int(args[1]) if args.size() > 1 else -1
			var consume := _to_int(args[2]) if args.size() > 2 else 1
			var output: Variant = args[0] if args.size() > 0 else null
			var result := win.get_command(output, wait_ms, consume, guard)
			if owned_story_command_polled.has_connections() and _is_story_input_poll(): owned_story_command_polled.emit(win, output, consume, result)
			if result == 0 and wait_ms > 0 and guard.is_valid() and not is_synchronous_call and win.host == host:
				var pending := PendingModalCommand.new()
				pending.window_ref = weakref(win)
				pending.modal_ref = weakref(modal)
				pending.scope = host.current_command_scope()
				pending.call_resume_ip = ip
				pending.deadline_usec = _runtime_monotonic_usec() + mini(wait_ms, 2147483647) * 1000
				pending.output = output
				pending.consume = consume
				_pending_modal_command = pending
				cooperative_yield_requested = true
			return result
		"FlushCommandQueue":
			var flg: int = _to_int(args[0]) if args.size() > 0 else -1
			return win.flush_command_queue(flg)
		"GetCursorPos":
			var point: Variant = args[0] if not args.is_empty() else null
			_write_cursor_point(point, win.host.get_cursor_position() if win.host != null else Vector2i.ZERO)
			return point if point is CsxInstance else 0
		_:
			_report_unsupported_host_method(win.host, "HostWindow.%s" % method)
			return null


func _apply_operate(op: int, a: Variant, b: Variant) -> Variant:
	if a is CsxInstance and a.type_name == "Vector2D" and op in [0, 1, 2, 3]:
		var result := CsxInstance.new("Vector2D")
		for field in ["x", "y"]:
			var right: Variant = b.get_field(field) if b is CsxInstance and b.type_name == "Vector2D" else b
			result.set_field(field, _apply_operate(op, a.get_field(field), right))
		return result
	match op:
		0: # Add
			if a is Array:
				var appended_count := (b as Array).size() if b is Array else 1
				if (a as Array).size() + appended_count > MAX_VM_ARRAY_ENTRIES:
					last_error = "数组拼接结果超过上限 (%d)。" % MAX_VM_ARRAY_ENTRIES
					return []
				var res := (a as Array).duplicate()
				if b is Array:
					res.append_array(b as Array)
				else:
					res.append(b)
				return res
			if a is String or b is String:
				return ("" if a == null else str(a)) + ("" if b == null else str(b))
			if a is int and b is int:
				return int(a) + int(b)
			return _to_float(a) + _to_float(b)
		1: # Sub
			if a is int and b is int:
				return int(a) - int(b)
			return _to_float(a) - _to_float(b)
		2: # Mul
			if a is int and b is int:
				return int(a) * int(b)
			return _to_float(a) * _to_float(b)
		3: # Div
			if a is int and b is int:
				var ib := int(b)
				return (int(a) / ib) if ib != 0 else 0
			var fb := _to_float(b)
			return (_to_float(a) / fb) if fb != 0.0 else 0.0
		4: # Mod
			var ia := _to_int(a)
			var ib := _to_int(b)
			return (ia % ib) if ib != 0 else 0
		5: # And
			return _to_int(a) & _to_int(b)
		6: # Or
			return _to_int(a) | _to_int(b)
		7: # Xor
			return _to_int(a) ^ _to_int(b)
		8: # LogicalAnd
			return -1 if (is_truthy(a) and is_truthy(b)) else 0
		9: # LogicalOr
			return -1 if (is_truthy(a) or is_truthy(b)) else 0
		10: # ShiftRight
			return _to_int(a) >> _to_int(b)
		11: # ShiftLeft
			return _to_int(a) << _to_int(b)
		_:
			return 0


func _apply_unary(uop: int, a: Variant) -> Variant:
	match uop:
		0: # Plus
			return a if a != null else 0
		1: # Negate
			if a == null: return 0
			return -int(a) if a is int else -_to_float(a)
		2: # BitNot
			return ~_to_int(a)
		3: # LogicalNot
			return 0 if is_truthy(a) else -1
		_:
			return a


func _apply_compare(cmp: int, a: Variant, b: Variant) -> int:
	if a == null and b == null:
		match cmp:
			1, 3, 5: return -1
			_: return 0
	if a == null:
		a = 0 if (b is int or b is float) else ""
	if b == null:
		b = 0 if (a is int or a is float) else ""

	match cmp:
		0: # NotEqual
			if typeof(a) != typeof(b):
				if (a is int or a is float) and (b is int or b is float):
					return -1 if _to_float(a) != _to_float(b) else 0
				return -1
			return -1 if a != b else 0
		1: # Equal
			if typeof(a) != typeof(b):
				if (a is int or a is float) and (b is int or b is float):
					return -1 if _to_float(a) == _to_float(b) else 0
				return 0
			return -1 if a == b else 0
		2: # LessThan
			if (a is int or a is float) and (b is int or b is float):
				return -1 if _to_float(a) < _to_float(b) else 0
			return -1 if str(a) < str(b) else 0
		3: # LessEqual
			if (a is int or a is float) and (b is int or b is float):
				return -1 if _to_float(a) <= _to_float(b) else 0
			return -1 if str(a) <= str(b) else 0
		4: # GreaterThan
			if (a is int or a is float) and (b is int or b is float):
				return -1 if _to_float(a) > _to_float(b) else 0
			return -1 if str(a) > str(b) else 0
		5: # GreaterEqual
			if (a is int or a is float) and (b is int or b is float):
				return -1 if _to_float(a) >= _to_float(b) else 0
			return -1 if str(a) >= str(b) else 0
		_:
			return 0


func _default_for_type(type_code: int) -> Variant:
	match type_code:
		0: return null
		1: return null
		2: return []
		3: return {}
		4: return 0
		5: return 0.0
		6: return ""
		_: return null


func _read_string() -> String:
	var length := _read_s32()
	if not last_error.is_empty():
		return ""
	if length == -2147483648:
		var index := _read_s32()
		if not last_error.is_empty():
			return ""
		if index < 0 or index >= const_strings.size():
			last_error = "conststr 索引超出范围：%d" % index
			return ""
		return const_strings[index]
	if length < 0:
		last_error = "字符串长度标记无效：%d" % length
		return ""
	if length > CsxBytecodeReader.MAX_STRING_UNITS or length * 2 > _image.size() - ip:
		last_error = "字符串长度超出 image 区段范围：%d" % length
		return ""
	var start := ip
	ip += length * 2
	if _inline_strings.has(start):
		return _inline_strings[start]
	var decoded := _image.slice(start, ip).get_string_from_utf16()
	if length <= INLINE_STRING_CACHE_MAX_UNITS and _inline_strings.size() < INLINE_STRING_CACHE_ENTRIES:
		_inline_strings[start] = decoded
	return decoded


func _read_u8() -> int:
	if ip < 0 or ip >= _image.size():
		last_error = "指令缺少 1 字节操作数 @ 0x%X" % ip
		return 0
	var value := _image[ip]
	ip += 1
	return value


func _read_u16() -> int:
	if ip < 0 or _image.size() - ip < 2:
		last_error = "指令缺少 2 字节操作数 @ 0x%X" % ip
		return 0
	var value := _image.decode_u16(ip)
	ip += 2
	return value


func _read_s32() -> int:
	if ip < 0 or _image.size() - ip < 4:
		last_error = "指令缺少 4 字节操作数 @ 0x%X" % ip
		return 0
	var value := _image.decode_s32(ip)
	ip += 4
	return value


func _read_double() -> float:
	if ip < 0 or _image.size() - ip < 8:
		last_error = "指令缺少 8 字节实数操作数 @ 0x%X" % ip
		return 0.0
	var value := _image.decode_double(ip)
	ip += 8
	return value


func _require_eval_stack(count: int, operation: String) -> bool:
	if count < 0 or eval_stack.size() < count:
		last_error = "%s 指令求值栈不足（需要 %d，实际 %d）。" % [operation, count, eval_stack.size()]
		return false
	return true


## Throw unwinds the VM's own continuations, not the Godot scene. The try
## record owns its stack and lexical boundaries (including nested tries).
func _throw_script_exception(code: int, message: String) -> bool:
	for index in range(call_stack.size() - 1, -1, -1):
		var owner := call_stack[index] as StackFrame
		if owner.exception_handlers.is_empty():
			continue
		var handler: Dictionary = owner.exception_handlers.back()
		if eval_stack.size() < int(handler["stack"]):
			last_error = "CSX throw 损坏了调用方求值栈。"
			return false
		owner.exception_handlers.pop_back()
		call_stack.resize(index + 1)
		eval_stack.resize(handler["stack"])
		owner.block_depth = handler["depth"]
		owner.block_locals.resize(owner.block_depth)
		while owner.local_order.size() > int(handler["locals"]):
			owner.locals.erase(owner.local_order.pop_back())
		owner.pending_catch = {"code": code, "message": message}
		pending_return_ip = -1
		pending_call_args.clear()
		ip = handler["target"]
		return true
	last_error = "未捕获的 CSX 异常 %d: %s" % [code, message]
	return false


func _is_valid_instruction_target(target: int) -> bool:
	if not _ensure_image_validated():
		return false
	if target < 0 or target >= _image.size():
		return false
	return _is_instruction_boundary(target)


func _ensure_image_validated() -> bool:
	if _image_validation_attempted:
		if not _image_validation_error.is_empty():
			last_error = _image_validation_error
			return false
		return true
	_image_validation_attempted = true
	var validation: Dictionary = bytecode_decoder.validate_image(image, const_strings.size())
	if not validation.get("ok", false):
		_image_validation_error = str(validation.get("error", "image 指令无效。"))
		last_error = "CSX image 验证失败：%s" % _image_validation_error
		return false
	instruction_starts = validation["instruction_starts"]
	_image_validation_error = ""
	return true


func resolve_value(v: Variant) -> Variant:
	if v is CsxRef:
		return (v as CsxRef).get_value()
	return v


func _write_cursor_point(point: Variant, position: Vector2i) -> void:
	if point is CsxInstance:
		(point as CsxInstance).set_field("x", position.x)
		(point as CsxInstance).set_field("y", position.y)
