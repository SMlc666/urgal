extends RefCounted
## A platform-only launcher entry. The stock Godot template already uses
## GodotActivity.onNewIntent to update Activity.getIntent on warm starts.

const ACTION := "org.yzk2godot.action.FONT_SETTINGS"
const SHORTCUT_ID := "entis_font_settings"
const FLAG_ACTIVITY_CLEAR_TOP := 0x04000000
const FLAG_ACTIVITY_SINGLE_TOP := 0x20000000


static func _runtime() -> Variant:
	if not OS.has_feature("android") or not Engine.has_singleton("AndroidRuntime"):
		return null
	return Engine.get_singleton("AndroidRuntime")


static func take_request() -> bool:
	var runtime: Variant = _runtime()
	var activity: Variant = runtime.getActivity() if runtime != null else null
	var intent: Variant = activity.getIntent() if activity != null else null
	if intent == null or str(intent.getAction()) != ACTION:
		return false
	# A return from the document picker/notification shade must not reopen
	# the panel merely because this is the same Activity instance.
	intent.setAction("android.intent.action.MAIN")
	return true


static func publish() -> void:
	var runtime: Variant = _runtime()
	var activity: Variant = runtime.getActivity() if runtime != null else null
	if activity == null or not Engine.has_singleton("JavaClassWrapper"):
		return
	var java: Variant = Engine.get_singleton("JavaClassWrapper")
	var context: Variant = activity.getApplicationContext()
	if context == null:
		return
	# "shortcut" is Context.SHORTCUT_SERVICE (Android API 25+). Older or
	# unsupported launchers still have the setup and title-gutter links.
	var shortcuts: Variant = context.getSystemService("shortcut")
	if shortcuts == null:
		return
	var install := func() -> void:
		var package_name := str(context.getPackageName())
		var intent_class: Variant = java.wrap("android.content.Intent")
		var builder_class: Variant = java.wrap("android.content.pm.ShortcutInfo$Builder")
		var list_class: Variant = java.wrap("java.util.ArrayList")
		if intent_class == null or builder_class == null or list_class == null:
			return
		var target: Variant = intent_class.new(ACTION)
		target.setClassName(package_name, str(activity.getClass().getName()))
		target.addFlags(FLAG_ACTIVITY_CLEAR_TOP | FLAG_ACTIVITY_SINGLE_TOP)
		var builder: Variant = builder_class.new(context, SHORTCUT_ID)
		builder.setShortLabel("字体设置")
		builder.setIntent(target)
		var entries: Variant = list_class.new()
		entries.add(builder.build())
		shortcuts.addDynamicShortcuts(entries)
	activity.runOnUiThread(runtime.createRunnableFromGodotCallable(install))
