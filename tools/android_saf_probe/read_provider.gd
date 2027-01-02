extends UrgalDocumentReadProvider

## Keep bounded diagnostics only in the explicitly staged test APK.
func _init(tree: RefCounted) -> void:
	super(tree, true)
