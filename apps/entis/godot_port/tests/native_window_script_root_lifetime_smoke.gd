extends SceneTree
const Host = preload("res://scripts/csx_host.gd")
const VM = preload("res://scripts/csx_vm.gd")

var failures := 0


func _initialize() -> void:
	var host := Host.new()
	var vm := VM.new(host)
	var first := Host.HostWindow.new(host)
	var second := Host.HostWindow.new(host)
	var root_sprite := Host.HostSprite.new(80, host)
	root_sprite.btn_id = "SOURCE"
	var alias := root_sprite
	var watch: WeakRef = weakref(root_sprite)
	vm._dispatch_window_method(first, "AddSprite", [10, root_sprite])
	first.focus_sprite(root_sprite)
	_expect(first.has_sprite_attachment(root_sprite) and first.get_focus() == "SOURCE",
		"CSX-owned root appears and can have focus while owner exists")
	root_sprite = null
	_expect(first.root_sprites.size() == 1 and watch.get_ref() == alias,
		"dropping a single script alias must not retire a live sprite")
	vm._dispatch_window_method(second, "AddSprite", [-25, alias])
	_expect(first.root_sprites.is_empty() and first.get_focus().is_empty() and second.has_sprite_attachment(alias),
		"moving to another Window transfers the one attachment and clears old focus")
	var parent := Host.HostSprite.new(0, host)
	parent.add_sprite(7, alias)
	_expect(second.root_sprites.is_empty() and alias.root_window == null and alias.parent_sprite == parent,
		"reparenting makes a sprite a child of just one owner")
	vm._dispatch_window_method(first, "AddSprite", [10, alias])
	_expect(parent.children.is_empty() and alias.parent_sprite == null and first.has_sprite_attachment(alias),
		"promoting a child into a root leaves no old parent link")
	first.focus_sprite(alias)
	alias = null
	_expect(watch.get_ref() == null and first.root_sprites.is_empty() and first.get_focus().is_empty(),
		"neither attached Window nor focus hold a retired CSX sprite")
	var owned := Host.HostSprite.new(0, host)
	var owned_ref: WeakRef = weakref(owned)
	first.add_sprite(1, owned)
	owned = null
	_expect(owned_ref.get_ref() != null and first.root_sprites.size() == 1,
		"explicit Host-owned attachments have an independent lifetime")
	first.detach_all_sprites()
	_expect(owned_ref.get_ref() == null and first.root_sprites.is_empty(),
		"Host-owned attachment retires after explicit detach")
	host.shutdown_runtime()
	if failures == 0:
		print("PASS CSX root ownership, aliases, focus, and reparenting")
	quit(1 if failures else 0)


func _expect(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL ", message)
