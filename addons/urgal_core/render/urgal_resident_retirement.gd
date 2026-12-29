class_name UrgalResidentRetirement
extends Node

const _Session := preload("res://addons/urgal_core/render/urgal_resident_presentation_session.gd")

## Scene-owned asynchronous retirement for ordinary synchronous engine
## shutdown. Retain the exact session until its queued wrapper setter(s)
## and render owner disposal are acknowledged. Never block an ordinary
## frame or free a target on an unverified close.
var _session: _Session
var _failed := false


static func retire(session: _Session, tree: SceneTree = null) -> bool:
	if session == null: return false
	var scene := session.retirement_tree()
	if scene == null or (tree != null and tree != scene) or not is_instance_valid(scene.root) \
			or not scene.root.is_inside_tree() or scene.root.is_queued_for_deletion():
		return false
	if not session.begin_close(): return false
	var owner := new()
	owner.name = "UrgalResidentRetirement"
	owner._session = session
	# Root can be busy when the old player is removed inside a notification.
	# call_deferred retains the Node argument until it becomes scene-owned.
	scene.root.add_child.call_deferred(owner)
	return true


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS


func _process(_delta: float) -> void:
	if _session == null or _failed: return
	var receipt := _session.poll_close()
	if receipt.is_empty(): return
	if not receipt.ok:
		_failed = true
		set_process(false)
		# An unverified wrapper barrier cannot be released as though closed.
		# Keep the scene-owned reference until render-server teardown.
		push_error("Resident shutdown not verified: "+str(receipt.get("error","unknown")))
		return
	_session = null
	queue_free()
