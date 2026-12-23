extends RefCounted
## Process-local labels for actual Hy choice sites. Never cross-side IDs.
const MAX_SITES := 16
var _namespace := Crypto.new().generate_random_bytes(12).hex_encode()
var _keys: Array[Array] = []


static func valid_site(site: String) -> bool:
	if site.length() != 30 or not site.begins_with("hc_") or site[27] != "_":
		return false
	for byte in site.substr(3, 24).to_ascii_buffer():
		if not (byte >= 48 and byte <= 57 or byte >= 97 and byte <= 102):
			return false
	var index := site.substr(28, 2).to_int()
	return index >= 1 and index <= MAX_SITES and site.right(2) == "%02d" % index


func project(vm: SR01ScriptVM, wait: Dictionary) -> Dictionary:
	if wait.is_empty():
		return {"site": "none", "advance": true} # Dialogue stays structural only.
	if vm.authored_image_sha.size() != 32 or _namespace.length() != 24:
		return {}
	# Scope to the executing image, authored point and actual operand layout.
	# Keep the receiving alias and return stack, not a global-state identity.
	# Epoch is deliberately *not* part of this identity: the session
	# holds it separately and can never spend a prior occurrence's ticket.
	var key := [vm.authored_image_sha, vm.current_scene_alias, vm.call_stack.duplicate(),
		wait.script_id, wait.site, wait.operands, wait.enabled_mask]
	var index := _keys.find(key)
	if index < 0:
		if _keys.size() >= MAX_SITES:
			return {} # Unobserved frontier, not an absent branch.
		index = _keys.size()
		_keys.append(key)
	return {"site": "hc_%s_%02d" % [_namespace, index + 1]}
