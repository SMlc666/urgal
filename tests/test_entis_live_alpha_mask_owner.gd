extends SceneTree
## Actual mutable Resource mask: subtree CPU composition and normal leaf/group
## shader bindings must share the same explicitly attached source ownership.
const D := preload("res://apps/entis/godot_port/tests/urgal_dialogue_fixture.gd")
const F := preload("res://tests/entis_bitmap_fixture.gd")
const PROGRAM := preload("res://tests/test_entis_hosted_player.gd")
const LAUNCHER := preload("res://scenes/urgal_main.tscn")
const VM := preload("res://engines/entis_gls/generated/scripts/csx_vm.gd")
const HOST := preload("res://engines/entis_gls/generated/scripts/csx_host.gd")
const FIRST := [0xffff00ff, 0xff0000ff, 0xff80ff00, 0x00ff00ff]
const FIRST_ALPHA := [255, 0, 128, 255]
var failures := 0

func _initialize() -> void:
	_run.call_deferred()

func _check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		push_error(label)

static func _create(name: String, color: int = -1) -> PackedByteArray:
	var code := D._exec(name, "CreateSprite", D._int(0x04000001) + D._int(2) + D._int(2), 3)
	if color >= 0:
		code += D._exec(name, "FillRect", D._data("rect") + D._int(color) + D._int(0) + D._int(0), 4)
	return code

static func _capture() -> PackedByteArray:
	# Real script subtree readback via the existing DrawImage SpriteParam flag,
	# preserving independent destination and actual composited group alpha.
	var code := _create("copy_leaf") + _create("copy_group")
	code += F.receipt("copy_leaf", "DrawImage", D._data("leaf") + D._data("param"), 2, "leaf")
	code += F.receipt("copy_group", "DrawImage", D._data("group") + D._data("param"), 2, "group")
	return code + F.authored_wait()

static func _fixture(game: String) -> bool:
	var members := {"system.inf": '<forms><page id="fixture" width="16" height="16"/></forms>'.to_utf8_buffer(),
		"mask.eri": F.gray8_eri([0]), "next-mask.eri": F.gray8_eri([64])}
	if not D.write(game) or not PROGRAM._write_fixture_bytes(game.path_join("system/live-alpha.noa"), F.pack_noa(members)):
		return false
	var objects := {"mask": "Resource", "other": "Resource", "leaf": "Sprite", "group": "Sprite",
		"window": "Window", "child": "Sprite", "writer": "Sprite", "copy_leaf": "Sprite", "copy_group": "Sprite",
		"skin": "ResourceManager", "receipt": "Point", "param": "SpriteParam", "rect": "Rect"}
	var code := D._enter("main") + D._call("Title", 0) + PackedByteArray([9, 1])
	var entries := {"main": 0, "Title": code.size()}
	code += D._enter("Title") + D._exec("skin", "LoadResource", F.string_bytes("live-alpha.noa"), 1)
	for field in ["leaf", "group", "write", "reload"]:
		code += PROGRAM._story_field("receipt", field, D._int(-99))
	for resource in ["mask", "other"]:
		code += D._exec(resource, "LoadImage", F.string_bytes("mask.eri"), 1)
	code += _create("leaf", 0xff0000) + _create("group") + _create("child", 0x00ff00)
	code += D._exec("child", "SetVisible", D._int(1), 1)
	code += D._exec("group", "AddSprite", D._int(1) + D._data("child"), 2)
	code += D._exec("writer", "AttachImage", D._data("mask"), 1)
	for name in ["leaf", "group"]:
		code += D._exec(name, "SetAlphaImage", D._data("mask") + D._int(1), 2)
		code += D._exec(name, "SetBlendDegree", D._int(128), 1)
		code += D._exec(name, "SetVisible", D._int(1), 1)
		code += D._exec(name, "MovePosition", D._int(16 if name == "leaf" else 32) + D._int(16), 2)
		code += D._exec("window", "AddSprite", D._int(1) + D._data(name), 2)
	code += PROGRAM._story_field("param", "nFlags", D._int(0x10))
	code += _capture()
	# Resource pixel write includes unrelated RGB and transparent alpha. The
	# mask's red channel alone determines the CPU and shader factors.
	code += F.receipt("mask", "SetPixelRect", D._data("pixels") + D._int(0) + D._int(0) + D._int(2) + D._int(2), 5, "write")
	code += _capture()
	# The second ordinary writer shares the exact loaded Resource base.
	code += D._exec("writer", "FillRect", D._data("rect") + D._int(0x400000) + D._int(0) + D._int(0), 4)
	code += _capture()
	# Resource reload does not reattach already-live mask identities.
	code += F.receipt("mask", "LoadImage", F.string_bytes("next-mask.eri"), 1, "reload")
	code += _capture()
	code += D._exec("leaf", "SetAlphaImage", D._data("mask") + D._int(1), 2)
	code += D._exec("group", "SetAlphaImage", D._int(0) + D._int(256), 2)
	code += _capture() + PackedByteArray([9, 1])
	return F.write_program(game, code, entries, objects, {"pixels": FIRST})

func _advance(player: Variant, vm: VM) -> bool:
	var now := maxi(Time.get_ticks_usec(), vm.cooperative_sleep_deadline_usec) + 1
	var deadline := Time.get_ticks_msec() + 3000
	while Time.get_ticks_msec() < deadline:
		player.run_runtime_frame(0.0, now)
		await process_frame
		if vm.cooperative_sleep_deadline_usec > now:
			return true
	return false

static func _channels(image: Image, channel: int) -> Array[int]:
	var result: Array[int] = []
	if image == null or image.get_size() != Vector2i(2, 2):
		return result
	for y in 2:
		for x in 2:
			var color := image.get_pixel(x, y)
			result.append(roundi((color.r if channel == 0 else color.a) * 255.0))
	return result

static func _projected_mask(player: Variant, sprite: HOST.HostSprite, group: bool) -> Texture2D:
	var wrapper: Control = player.host_sprite_controls.get(sprite.get_instance_id())
	if wrapper == null:
		return null
	if group:
		var material := wrapper.material as ShaderMaterial
		return material.get_shader_parameter("alpha_image") as Texture2D if material != null else null
	var surface := wrapper.get_node_or_null("NativeTexture") as TextureRect
	var material := surface.material as ShaderMaterial if surface != null else null
	if material == null or not bool(material.get_shader_parameter("alpha_mask_ready")):
		return null
	return material.get_shader_parameter("alpha_mask_texture") as Texture2D

func _check_capture(leaf_copy: HOST.HostSprite, group_copy: HOST.HostSprite, receipt: VM.CsxInstance,
		leaf_expected: Array, group_expected: Array, label: String) -> void:
	_check(int(receipt.get_field("leaf")) == 0 and int(receipt.get_field("group")) == 0,
		"Actual authored subtree DrawImage returns success: " + label)
	_check(_channels(leaf_copy.image, 1) == leaf_expected and _channels(group_copy.image, 1) == group_expected,
		"Actual independent CPU leaf/group alpha field: " + label + " leaf=" + str(_channels(leaf_copy.image, 1)) + " group=" + str(_channels(group_copy.image, 1)))

func _run() -> void:
	if not ClassDB.class_exists("YzkCodec"):
		push_error("Actual generated mask fixture needs native codec")
		quit(2)
		return
	var temp := DirAccess.create_temp("urgal-entis-live-alpha")
	if temp == null or not _fixture(temp.get_current_dir().path_join("game")):
		_check(false, "Generate actual live mask fixture")
		quit(1)
		return
	var view := SubViewport.new()
	view.size = Vector2i(800, 600)
	root.add_child(view)
	var launcher := LAUNCHER.instantiate() as UrgalLauncher
	launcher.save_root = temp.get_current_dir().path_join("saves")
	view.add_child(launcher)
	if not launcher.boot_game_dir(temp.get_current_dir().path_join("game")).ok:
		_check(false, "Ordinary generated mask-owner boot")
		view.free()
		quit(1)
		return
	var player: Variant = launcher.active_player
	var vm := player.vm as VM
	var deadline := Time.get_ticks_msec() + 1500
	while Time.get_ticks_msec() < deadline:
		await process_frame
		if vm == null:
			vm = player.vm as VM
		if vm != null and vm.cooperative_sleep_deadline_usec > 0:
			break
	player.set_process(false)
	if vm == null or vm.cooperative_sleep_deadline_usec <= 0:
		_check(false, "Actual authored mask fixture reaches first wait")
		launcher.stop_game()
		view.free()
		quit(1)
		return
	var leaf := vm.data_by_name.get("leaf") as HOST.HostSprite
	var group := vm.data_by_name.get("group") as HOST.HostSprite
	var writer := vm.data_by_name.get("writer") as HOST.HostSprite
	var leaf_copy := vm.data_by_name.get("copy_leaf") as HOST.HostSprite
	var group_copy := vm.data_by_name.get("copy_group") as HOST.HostSprite
	var mask := vm.data_by_name.get("mask") as HOST.HostResource
	var other := vm.data_by_name.get("other") as HOST.HostResource
	var receipt := vm.data_by_name.get("receipt") as VM.CsxInstance
	if leaf == null or group == null or writer == null or leaf_copy == null or group_copy == null or mask == null or other == null or receipt == null or mask.texture == null:
		_check(false, "Real ordinary mask fixture resources present")
		launcher.stop_game()
		view.free()
		quit(1)
		return
	var old_image := mask.image
	var old_texture := mask.texture
	var initial_leaf := _projected_mask(player, leaf, false)
	var initial_group := _projected_mask(player, group, true)
	_check_capture(leaf_copy, group_copy, receipt, [0,0,0,0], [0,0,0,0], "initial mask")
	_check(_channels(old_image,0) == [0,0,0,0] and leaf.alpha_image == old_image and group.alpha_image == old_image
		and initial_leaf != null and initial_group != null and _channels(initial_leaf.get_image(),0) == [0,0,0,0]
		and _channels(initial_group.get_image(),0) == [0,0,0,0], "Initial actual leaf/group mask values are both zero")
	_check(await _advance(player, vm), "Actual authored Resource.SetPixelRect completes")
	_check(int(receipt.get_field("write")) == 0 and _channels(mask.image,0) == FIRST_ALPHA
		and mask.image == old_image and mask.texture == old_texture and other.image != old_image
		and _channels(other.image,0) == [0,0,0,0], "Resource mask write is owner-local with independent reader")
	_check_capture(leaf_copy, group_copy, receipt, FIRST_ALPHA, FIRST_ALPHA, "mutated Resource mask")
	var live_leaf := _projected_mask(player, leaf, false)
	var live_group := _projected_mask(player, group, true)
	print("Generated live mask mutation CPU=%s leaf_binding=%s group_binding=%s" % [
		_channels(mask.image,0), _channels(live_leaf.get_image(),0) if live_leaf != null and live_leaf != old_texture else "live-owner",
		_channels(live_group.get_image(),0) if live_group != null and live_group != old_texture else "live-owner"])
	# Godot Dummy texture readback after update isn't a display oracle.
	# Owner identity is exact: actual projected shader uniforms must refer
	# to the exact mutable Resource texture updated by SetPixelRect.
	_check(live_leaf == old_texture and live_group == old_texture and leaf.alpha_texture == old_texture
		and group.alpha_texture == old_texture, "Projected leaf/group mask use the exact updated Resource texture owner")
	_check(await _advance(player, vm), "Actual attached Sprite.FillRect to mask Resource completes")
	_check(writer.image == old_image and writer.texture == old_texture and mask.texture == old_texture
		and _channels(mask.image,0) == [64,64,64,64] and _channels(other.image,0) == [0,0,0,0],
		"Actual attached writer mutates existing mask owner and independent cached reader remains pristine")
	_check_capture(leaf_copy, group_copy, receipt, [64,64,64,64], [64,64,64,64], "attached writer mask")
	_check(_projected_mask(player, leaf, false) == old_texture and _projected_mask(player, group, true) == old_texture,
		"Both actual renderer mask bindings remain owned by current attached image")
	_check(await _advance(player, vm), "Actual Resource reload succeeds")
	_check(int(receipt.get_field("reload")) == 0 and mask.image != old_image and mask.texture != old_texture
		and leaf.alpha_image == old_image and group.alpha_image == old_image
		and _projected_mask(player, leaf, false) == old_texture and _projected_mask(player, group, true) == old_texture,
		"Resource reload does not silently change already attached mask owner")
	_check_capture(leaf_copy, group_copy, receipt, [64,64,64,64], [64,64,64,64], "old retained mask")
	_check(await _advance(player, vm), "Actual new mask attachment and clear")
	_check(leaf.alpha_image == mask.image and _projected_mask(player, leaf, false) == mask.texture
		and group.alpha_image == null and group.alpha_texture == null and _projected_mask(player, group, true) == null,
		"Explicit reattachment uses new owner; clear retires only group mask")
	_check_capture(leaf_copy, group_copy, receipt, [64,64,64,64], [255,255,255,255], "reattached/cleared")
	_check(vm.last_error.is_empty(), "No generated live mask VM error")
	launcher.stop_game()
	view.free()
	if failures == 0:
		print("PASS entis_live_alpha_mask_owner: authored Resource pixel mutations, CPU leaf/group alpha and projected owner identity")
	quit(1 if failures else 0)
