@tool
extends EditorPlugin

const PmDialog = preload("editor/pm_dialog.gd")
const PmI18n = preload("editor/pm_i18n.gd")
const PmManifest = preload("editor/pm_manifest.gd")
const PmSync = preload("editor/pm_sync.gd")

var _menu_item: String = ""
var _dialog: PmDialog
var _export_filter: EditorExportPlugin


class EditorOnlyExport extends EditorExportPlugin:
	const ADDON_PATH := "res://addons/godot-pm/"

	func _get_name() -> String:
		# Run before Godot's GDScript exporter writes compiled scripts.
		return "0 Godot PM Editor Filter"

	func _export_file(path: String, _type: String, _features: PackedStringArray) -> void:
		if path.begins_with(ADDON_PATH + "editor/") or path in [
			ADDON_PATH + "plugin.gd",
			ADDON_PATH + "plugin.cfg",
			"res://packages/packages.json",
			"res://packages/packages-lock.json",
			"res://packages/packages.local.json",
		]:
			skip()


func _enter_tree() -> void:
	_export_filter = EditorOnlyExport.new()
	add_export_plugin(_export_filter)
	_menu_item = PmI18n.t("menu_item")
	add_tool_menu_item(_menu_item, _open_manager)
	call_deferred("_check_startup_sync")


func _exit_tree() -> void:
	if not _menu_item.is_empty():
		remove_tool_menu_item(_menu_item)
		_menu_item = ""
	remove_export_plugin(_export_filter)
	if is_instance_valid(_dialog):
		_dialog.queue_free()


func _open_manager() -> void:
	_ensure_dialog()
	_dialog.open()


func _ensure_dialog() -> void:
	if not is_instance_valid(_dialog):
		_dialog = PmDialog.new()
		EditorInterface.get_base_control().add_child(_dialog)


func _check_startup_sync() -> void:
	if not is_inside_tree():
		return
	var root := ProjectSettings.globalize_path("res://").simplify_path()
	if not PmManifest.has_manifest(root):
		return
	var manifest := PmManifest.load_manifest(root)
	if not bool(manifest.get("auto_sync_on_open", true)):
		return
	var check := PmSync.needs_sync(root)
	if not bool(check.get("needed", false)):
		return

	# Prevent infinite retry/restart loops when the exact same manifest failed before.
	var state := PmManifest.load_state(root)
	var fp := PmManifest.compute_fingerprint(root)
	if not fp.is_empty() and str(state.get("last_failed_fingerprint", "")) == fp:
		push_warning(PmI18n.t("warn_skip_retry", [_menu_item]))
		return

	_ensure_dialog()
	_dialog.start_startup_sync()
