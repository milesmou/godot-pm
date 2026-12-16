@tool
extends AcceptDialog
## UPM-style Package Manager UI dialog for godot-pm.

const PmI18n = preload("pm_i18n.gd")
const PmManifest = preload("pm_manifest.gd")
const PmSync = preload("pm_sync.gd")

var _tree: Tree
var _detail_label: RichTextLabel
var _log_title: Label
var _log_box: TextEdit
var _status_label: Label

var _btn_init: Button
var _btn_sync: Button
var _btn_update_all: Button
var _btn_add: Button
var _btn_refresh: Button
var _btn_restart: Button

var _cb_proxy: CheckBox
var _edit_proxy: LineEdit
var _updating_proxy_ui: bool = false

var _btn_pkg_update: Button
var _btn_pkg_remove: Button
var _btn_pkg_override: Button
var _btn_pkg_clear_override: Button

var _add_dialog: ConfirmationDialog
var _add_lbl_name: Label
var _add_name: LineEdit
var _add_lbl_source_type: Label
var _add_source_type: OptionButton
var _add_lbl_source_url: Label
var _add_source_url: LineEdit
var _add_lbl_ref: Label
var _add_ref_type: OptionButton
var _add_ref_value: LineEdit
var _add_lbl_include: Label
var _add_include: LineEdit
var _add_lbl_auto_enable: Label
var _add_auto_enable: CheckBox

var _override_dialog: ConfirmationDialog
var _override_hint: Label
var _override_path: LineEdit
var _override_target_pkg: String = ""

var _entries: Array[Dictionary] = []
var _selected_pkg: String = ""
var _busy: bool = false
var _pending_task_id: int = -1
var _restart_recommended: bool = false


func _init() -> void:
	min_size = Vector2i(880, 580)
	_build_ui()
	_build_add_dialog()
	_build_override_dialog()
	_apply_locale()


func open() -> void:
	_apply_locale()
	refresh_view()
	popup_centered(Vector2i(920, 620))


func start_startup_sync() -> void:
	_apply_locale()
	refresh_view()
	popup_centered(Vector2i(920, 620))
	_append_log(PmI18n.t("log_startup_sync"))
	_run_sync_async({}, true)


func _apply_locale() -> void:
	title = PmI18n.t("dialog_title")
	ok_button_text = PmI18n.t("btn_close")

	_btn_init.text = PmI18n.t("btn_init")
	_btn_sync.text = PmI18n.t("btn_sync")
	_btn_update_all.text = PmI18n.t("btn_update_all")
	_btn_add.text = PmI18n.t("btn_add")
	_btn_refresh.text = PmI18n.t("btn_refresh")
	_btn_restart.text = PmI18n.t("btn_restart")
	_cb_proxy.text = PmI18n.t("proxy_checkbox")

	_tree.set_column_title(0, PmI18n.t("col_package"))
	_tree.set_column_title(1, PmI18n.t("col_ref"))
	_tree.set_column_title(2, PmI18n.t("col_status"))

	_btn_pkg_update.text = PmI18n.t("btn_pkg_update")
	_btn_pkg_remove.text = PmI18n.t("btn_pkg_remove")
	_btn_pkg_override.text = PmI18n.t("btn_pkg_override")
	_btn_pkg_clear_override.text = PmI18n.t("btn_pkg_clear_override")
	_log_title.text = PmI18n.t("label_log")

	_add_dialog.title = PmI18n.t("add_title")
	_add_dialog.ok_button_text = PmI18n.t("add_ok")
	_add_lbl_name.text = PmI18n.t("add_name")
	_add_lbl_source_type.text = PmI18n.t("add_source_type")
	_add_source_type.set_item_text(0, PmI18n.t("add_source_git"))
	_add_source_type.set_item_text(1, PmI18n.t("add_source_local"))
	_add_lbl_source_url.text = PmI18n.t("add_source_url")
	_add_lbl_ref.text = PmI18n.t("add_ref")
	_add_lbl_include.text = PmI18n.t("add_include")
	_add_lbl_auto_enable.text = PmI18n.t("add_auto_enable")
	_add_auto_enable.text = PmI18n.t("add_auto_enable_cb")

	_override_dialog.title = PmI18n.t("override_title")
	_override_dialog.ok_button_text = PmI18n.t("override_ok")
	_override_hint.text = PmI18n.t("override_hint")


func refresh_view() -> void:
	var root := _project_root()
	var has_manifest := PmManifest.has_manifest(root)
	_btn_init.visible = not has_manifest
	_btn_sync.disabled = _busy or not has_manifest
	_btn_update_all.disabled = _busy or not has_manifest
	_btn_add.disabled = _busy
	_btn_refresh.disabled = _busy
	_btn_restart.visible = _restart_recommended

	_updating_proxy_ui = true
	var active_proxy := PmManifest.get_effective_github_proxy(root)
	_cb_proxy.button_pressed = not active_proxy.is_empty()
	_cb_proxy.disabled = _busy
	_edit_proxy.text = active_proxy if not active_proxy.is_empty() else PmManifest.DEFAULT_GITHUB_PROXY
	_edit_proxy.editable = not _busy and _cb_proxy.button_pressed
	_updating_proxy_ui = false

	_entries = PmSync.get_package_entries(root) if has_manifest else []
	_tree.clear()
	var tree_root := _tree.create_item()
	var found_selected := false
	for entry in _entries:
		var item := _tree.create_item(tree_root)
		var name_str: String = entry["name"]
		var prefix := "" if bool(entry["direct"]) else "↳ "
		item.set_text(0, prefix + name_str)
		item.set_metadata(0, name_str)
		item.set_text(1, str(entry["source_label"]))
		item.set_text(2, _status_text(str(entry["status"])))
		item.set_custom_color(2, _status_color(str(entry["status"])))
		if name_str == _selected_pkg:
			item.select(0)
			found_selected = true

	if not found_selected:
		_selected_pkg = ""
	_update_details()

	if not has_manifest:
		_status_label.text = PmI18n.t("status_no_manifest")
	else:
		var check := PmSync.needs_sync(root)
		if bool(check["needed"]):
			var reasons: Array = check["reasons"]
			_status_label.text = PmI18n.t("status_sync_required", [reasons.size()])
		else:
			_status_label.text = PmI18n.t("status_up_to_date", [_entries.size()])


func _build_ui() -> void:
	var root_vbox := VBoxContainer.new()
	root_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root_vbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root_vbox.add_theme_constant_override("separation", 8)
	add_child(root_vbox)

	# Toolbar
	var toolbar := HBoxContainer.new()
	toolbar.add_theme_constant_override("separation", 6)
	root_vbox.add_child(toolbar)

	_btn_init = Button.new()
	_btn_init.pressed.connect(_on_init_pressed)
	toolbar.add_child(_btn_init)

	_btn_sync = Button.new()
	_btn_sync.pressed.connect(_on_sync_pressed)
	toolbar.add_child(_btn_sync)

	_btn_update_all = Button.new()
	_btn_update_all.pressed.connect(_on_update_all_pressed)
	toolbar.add_child(_btn_update_all)

	_btn_add = Button.new()
	_btn_add.pressed.connect(_on_add_pressed)
	toolbar.add_child(_btn_add)

	_btn_refresh = Button.new()
	_btn_refresh.pressed.connect(refresh_view)
	toolbar.add_child(_btn_refresh)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	toolbar.add_child(spacer)

	_btn_restart = Button.new()
	_btn_restart.visible = false
	_btn_restart.pressed.connect(_on_restart_pressed)
	toolbar.add_child(_btn_restart)

	# GitHub proxy acceleration bar
	var proxy_bar := HBoxContainer.new()
	proxy_bar.add_theme_constant_override("separation", 6)
	root_vbox.add_child(proxy_bar)

	_cb_proxy = CheckBox.new()
	_cb_proxy.toggled.connect(_on_proxy_toggled)
	proxy_bar.add_child(_cb_proxy)

	_edit_proxy = LineEdit.new()
	_edit_proxy.placeholder_text = PmManifest.DEFAULT_GITHUB_PROXY
	_edit_proxy.text = PmManifest.DEFAULT_GITHUB_PROXY
	_edit_proxy.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_edit_proxy.text_submitted.connect(_on_proxy_text_submitted)
	_edit_proxy.focus_exited.connect(_on_proxy_focus_exited)
	proxy_bar.add_child(_edit_proxy)

	# Main split
	var split := HSplitContainer.new()
	split.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.split_offset = 460
	root_vbox.add_child(split)

	_tree = Tree.new()
	_tree.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_tree.columns = 3
	_tree.hide_root = true
	_tree.column_titles_visible = true
	_tree.set_column_expand_ratio(0, 3)
	_tree.set_column_expand_ratio(1, 3)
	_tree.set_column_expand_ratio(2, 2)
	_tree.item_selected.connect(_on_tree_item_selected)
	split.add_child(_tree)

	var right_vbox := VBoxContainer.new()
	right_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right_vbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right_vbox.add_theme_constant_override("separation", 6)
	split.add_child(right_vbox)

	_detail_label = RichTextLabel.new()
	_detail_label.bbcode_enabled = true
	_detail_label.scroll_active = true
	_detail_label.selection_enabled = true
	_detail_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_detail_label.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right_vbox.add_child(_detail_label)

	var pkg_actions := HFlowContainer.new()
	pkg_actions.add_theme_constant_override("h_separation", 6)
	pkg_actions.add_theme_constant_override("v_separation", 6)
	right_vbox.add_child(pkg_actions)

	_btn_pkg_update = Button.new()
	_btn_pkg_update.disabled = true
	_btn_pkg_update.pressed.connect(_on_pkg_update_pressed)
	pkg_actions.add_child(_btn_pkg_update)

	_btn_pkg_remove = Button.new()
	_btn_pkg_remove.disabled = true
	_btn_pkg_remove.pressed.connect(_on_pkg_remove_pressed)
	pkg_actions.add_child(_btn_pkg_remove)

	_btn_pkg_override = Button.new()
	_btn_pkg_override.disabled = true
	_btn_pkg_override.pressed.connect(_on_pkg_override_pressed)
	pkg_actions.add_child(_btn_pkg_override)

	_btn_pkg_clear_override = Button.new()
	_btn_pkg_clear_override.visible = false
	_btn_pkg_clear_override.pressed.connect(_on_pkg_clear_override_pressed)
	pkg_actions.add_child(_btn_pkg_clear_override)

	# Logs
	_log_title = Label.new()
	root_vbox.add_child(_log_title)

	_log_box = TextEdit.new()
	_log_box.editable = false
	_log_box.custom_minimum_size = Vector2(0, 130)
	_log_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root_vbox.add_child(_log_box)

	_status_label = Label.new()
	_status_label.text = ""
	root_vbox.add_child(_status_label)


func _build_add_dialog() -> void:
	_add_dialog = ConfirmationDialog.new()
	_add_dialog.min_size = Vector2i(540, 320)
	_add_dialog.confirmed.connect(_on_add_confirmed)
	add_child(_add_dialog)

	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 8)
	_add_dialog.add_child(grid)

	_add_lbl_name = Label.new()
	grid.add_child(_add_lbl_name)
	_add_name = _create_line_edit("godot-minigame")
	grid.add_child(_add_name)

	_add_lbl_source_type = Label.new()
	grid.add_child(_add_lbl_source_type)
	_add_source_type = OptionButton.new()
	_add_source_type.add_item("Git", 0)
	_add_source_type.add_item("Local", 1)
	_add_source_type.item_selected.connect(_on_add_source_type_changed)
	grid.add_child(_add_source_type)

	_add_lbl_source_url = Label.new()
	grid.add_child(_add_lbl_source_url)
	_add_source_url = _create_line_edit("https://github.com/owner/repo.git")
	grid.add_child(_add_source_url)

	_add_lbl_ref = Label.new()
	grid.add_child(_add_lbl_ref)
	var ref_row := HBoxContainer.new()
	ref_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_child(ref_row)
	_add_ref_type = OptionButton.new()
	_add_ref_type.add_item("branch", 0)
	_add_ref_type.add_item("tag", 1)
	_add_ref_type.add_item("commit", 2)
	ref_row.add_child(_add_ref_type)
	_add_ref_value = _create_line_edit("main / v1.0.0 / commit hash")
	_add_ref_value.text = "main"
	ref_row.add_child(_add_ref_value)

	_add_lbl_include = Label.new()
	grid.add_child(_add_lbl_include)
	_add_include = _create_line_edit("addons/godot-minigame")
	grid.add_child(_add_include)

	_add_lbl_auto_enable = Label.new()
	grid.add_child(_add_lbl_auto_enable)
	_add_auto_enable = CheckBox.new()
	_add_auto_enable.button_pressed = true
	grid.add_child(_add_auto_enable)


func _build_override_dialog() -> void:
	_override_dialog = ConfirmationDialog.new()
	_override_dialog.min_size = Vector2i(520, 140)
	_override_dialog.confirmed.connect(_on_override_confirmed)
	add_child(_override_dialog)

	var vbox := VBoxContainer.new()
	_override_dialog.add_child(vbox)
	_override_hint = Label.new()
	_override_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vbox.add_child(_override_hint)
	_override_path = _create_line_edit("../godot-minigame")
	vbox.add_child(_override_path)


func _create_line_edit(placeholder: String) -> LineEdit:
	var le := LineEdit.new()
	le.placeholder_text = placeholder
	le.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return le


func _on_add_source_type_changed(index: int) -> void:
	var is_git := index == 0
	_add_ref_type.disabled = not is_git
	_add_ref_value.editable = is_git
	_add_source_url.placeholder_text = "https://github.com/owner/repo.git" if is_git else "../my-plugin-repo"


func _on_tree_item_selected() -> void:
	var item := _tree.get_selected()
	if item == null:
		_selected_pkg = ""
	else:
		_selected_pkg = str(item.get_metadata(0))
	_update_details()


func _update_details() -> void:
	var entry := _find_entry(_selected_pkg)
	if entry.is_empty():
		_detail_label.text = PmI18n.t("detail_empty")
		_btn_pkg_update.disabled = true
		_btn_pkg_remove.disabled = true
		_btn_pkg_override.disabled = true
		_btn_pkg_clear_override.visible = false
		return

	var lines: Array[String] = []
	lines.append("[b]%s[/b]" % entry["name"])
	var type_val := PmI18n.t("detail_type_direct") if bool(entry["direct"]) else PmI18n.t("detail_type_transitive", [str(entry["requested_by"])])
	lines.append(PmI18n.t("detail_type", [type_val]))
	lines.append(PmI18n.t("detail_status", [_status_text(str(entry["status"]))]))
	if bool(entry["is_local_override"]):
		lines.append(PmI18n.t("detail_override", [str(entry["override_local"])]))
	if not str(entry["git"]).is_empty():
		lines.append(PmI18n.t("detail_git", [str(entry["git"])]))
		var ref_str := str(entry["ref"]) if not str(entry["ref"]).is_empty() else "HEAD"
		lines.append(PmI18n.t("detail_ref", [ref_str, str(entry["ref_type"])]))
		if not str(entry["commit"]).is_empty():
			lines.append(PmI18n.t("detail_commit", [str(entry["commit"])]))
	elif not str(entry["local"]).is_empty():
		lines.append(PmI18n.t("detail_local", [str(entry["local"])]))

	var inc: Array = entry["include"] if entry["include"] is Array else []
	if not inc.is_empty():
		lines.append(PmI18n.t("detail_include", [", ".join(inc)]))
	var installed: Array = entry["installed_paths"] if entry["installed_paths"] is Array else []
	if not installed.is_empty():
		lines.append(PmI18n.t("detail_installed", [", ".join(installed)]))
	var deps: Array = entry["dependencies"] if entry["dependencies"] is Array else []
	if not deps.is_empty():
		lines.append(PmI18n.t("detail_deps", [", ".join(deps)]))

	_detail_label.text = "\n".join(lines)

	var is_direct := bool(entry["direct"])
	_btn_pkg_update.disabled = _busy
	_btn_pkg_remove.disabled = _busy or not is_direct
	_btn_pkg_override.disabled = _busy
	_btn_pkg_clear_override.visible = bool(entry["is_local_override"])
	_btn_pkg_clear_override.disabled = _busy


func _on_init_pressed() -> void:
	var root := _project_root()
	if not PmManifest.has_manifest(root):
		var err := PmManifest.save_manifest(root, PmManifest.create_default_manifest())
		if err == OK:
			_append_log(PmI18n.t("log_created_manifest"))
		else:
			_append_log(PmI18n.t("log_create_manifest_failed", [err]))
	refresh_view()


func _on_sync_pressed() -> void:
	_run_sync_async({}, false)


func _on_update_all_pressed() -> void:
	_run_sync_async({"update_all": true}, false)


func _on_add_pressed() -> void:
	_add_name.text = ""
	_add_source_url.text = ""
	_add_include.text = ""
	_add_ref_type.select(0)
	_add_ref_value.text = "main"
	_add_source_type.select(0)
	_on_add_source_type_changed(0)
	_add_auto_enable.button_pressed = true
	_add_dialog.popup_centered()


func _on_add_confirmed() -> void:
	var pkg_name := _add_name.text.strip_edges()
	var src_val := _add_source_url.text.strip_edges()
	if pkg_name.is_empty() or src_val.is_empty():
		_append_log(PmI18n.t("log_empty_fields"))
		return
	var spec := {"auto_enable": _add_auto_enable.button_pressed}
	if _add_source_type.selected == 0:
		spec["git"] = src_val
		var ref_val := _add_ref_value.text.strip_edges()
		if not ref_val.is_empty():
			var ref_key := _add_ref_type.get_item_text(_add_ref_type.selected)
			spec[ref_key] = ref_val
	else:
		spec["local"] = src_val

	var inc_raw := _add_include.text.strip_edges()
	if not inc_raw.is_empty():
		var inc_list: Array[String] = []
		for part in inc_raw.split(",", false):
			var cleaned := part.strip_edges()
			if not cleaned.is_empty():
				inc_list.append(cleaned)
		if not inc_list.is_empty():
			spec["include"] = inc_list

	var root := _project_root()
	PmSync.add_or_update_dependency(root, pkg_name, spec)
	_selected_pkg = pkg_name
	_append_log(PmI18n.t("log_added_dep", [pkg_name]))
	_run_sync_async({}, false)


func _on_pkg_update_pressed() -> void:
	if _selected_pkg.is_empty():
		return
	_run_sync_async({"update_packages": [_selected_pkg]}, false)


func _on_pkg_remove_pressed() -> void:
	if _selected_pkg.is_empty():
		return
	var root := _project_root()
	PmSync.remove_dependency(root, _selected_pkg)
	_append_log(PmI18n.t("log_removed_dep", [_selected_pkg]))
	_selected_pkg = ""
	_run_sync_async({}, false)


func _on_pkg_override_pressed() -> void:
	if _selected_pkg.is_empty():
		return
	var entry := _find_entry(_selected_pkg)
	_override_target_pkg = _selected_pkg
	_override_path.text = str(entry.get("override_local", ""))
	_override_dialog.popup_centered()


func _on_override_confirmed() -> void:
	if _override_target_pkg.is_empty():
		return
	var root := _project_root()
	PmSync.set_local_override(root, _override_target_pkg, _override_path.text.strip_edges())
	_append_log(PmI18n.t("log_updated_override", [_override_target_pkg]))
	_run_sync_async({}, false)


func _on_pkg_clear_override_pressed() -> void:
	if _selected_pkg.is_empty():
		return
	var root := _project_root()
	PmSync.set_local_override(root, _selected_pkg, "")
	_append_log(PmI18n.t("log_cleared_override", [_selected_pkg]))
	_run_sync_async({}, false)


func _on_restart_pressed() -> void:
	EditorInterface.restart_editor(true)


func _on_proxy_toggled(enabled: bool) -> void:
	if _updating_proxy_ui:
		return
	_edit_proxy.editable = not _busy and enabled
	var root := _project_root()
	if enabled:
		var proxy_url := _edit_proxy.text.strip_edges()
		if proxy_url.is_empty():
			proxy_url = PmManifest.DEFAULT_GITHUB_PROXY
			_edit_proxy.text = proxy_url
		var normalized := PmManifest.normalize_proxy_url(proxy_url)
		_edit_proxy.text = normalized
		PmManifest.set_local_github_proxy(root, normalized)
		_append_log(PmI18n.t("proxy_enabled", [normalized]))
	else:
		PmManifest.set_local_github_proxy(root, "")
		_append_log(PmI18n.t("proxy_disabled"))


func _on_proxy_text_submitted(_new_text: String) -> void:
	_save_proxy_if_enabled()


func _on_proxy_focus_exited() -> void:
	_save_proxy_if_enabled()


func _save_proxy_if_enabled() -> void:
	if _updating_proxy_ui or not _cb_proxy.button_pressed:
		return
	var root := _project_root()
	var proxy_url := _edit_proxy.text.strip_edges()
	if proxy_url.is_empty():
		proxy_url = PmManifest.DEFAULT_GITHUB_PROXY
	var normalized := PmManifest.normalize_proxy_url(proxy_url)
	_edit_proxy.text = normalized
	if PmManifest.get_effective_github_proxy(root) != normalized:
		PmManifest.set_local_github_proxy(root, normalized)
		_append_log(PmI18n.t("proxy_enabled", [normalized]))


func _run_sync_async(options: Dictionary, is_startup: bool) -> void:
	if _busy:
		return
	_busy = true
	_status_label.text = PmI18n.t("status_syncing")
	refresh_view()

	var root := _project_root()
	var opts := options.duplicate(true)
	_pending_task_id = WorkerThreadPool.add_task(func() -> void:
		var res := PmSync.sync(root, opts)
		call_deferred("_on_sync_finished", res, is_startup)
	)


func _on_sync_finished(result: Dictionary, is_startup: bool) -> void:
	if _pending_task_id != -1:
		WorkerThreadPool.wait_for_task_completion(_pending_task_id)
		_pending_task_id = -1
	_busy = false

	for line in result.get("logs", []):
		_append_log(str(line))

	if not bool(result.get("ok", false)):
		var err_msg := str(result.get("error", "Unknown error"))
		var formatted := PmI18n.t("log_sync_failed", [err_msg])
		_append_log(formatted)
		push_error(formatted)
		refresh_view()
		_status_label.text = PmI18n.t("status_sync_failed")
		return

	# Refresh editor filesystem and auto-enable plugins.
	if Engine.is_editor_hint():
		EditorInterface.get_resource_filesystem().scan()
		var to_enable: PackedStringArray = result.get("plugins_to_enable", PackedStringArray())
		for addon_name in to_enable:
			if not EditorInterface.is_plugin_enabled(addon_name):
				EditorInterface.set_plugin_enabled(addon_name, true)
				_append_log(PmI18n.t("log_enabled_plugin", [addon_name]))

	var changed := bool(result.get("changed", false))
	var needs_restart := bool(result.get("needs_restart", false))
	if needs_restart:
		_restart_recommended = true

	refresh_view()
	if changed:
		_append_log(PmI18n.t("log_sync_complete"))
	else:
		_append_log(PmI18n.t("log_already_up_to_date"))

	if is_startup and needs_restart and Engine.is_editor_hint():
		var root := _project_root()
		var manifest := PmManifest.load_manifest(root)
		var state := PmManifest.load_state(root)
		var fp := PmManifest.compute_fingerprint(root)
		if bool(manifest.get("auto_restart_on_sync", true)) and str(state.get("last_restart_fingerprint", "")) != fp:
			state["last_restart_fingerprint"] = fp
			PmManifest.save_state(root, state)
			_append_log(PmI18n.t("log_restarting"))
			EditorInterface.restart_editor(true)


func _find_entry(pkg_name: String) -> Dictionary:
	for e in _entries:
		if str(e["name"]) == pkg_name:
			return e
	return {}


func _append_log(line: String) -> void:
	if _log_box.text.is_empty():
		_log_box.text = line
	else:
		_log_box.text += "\n" + line
	_log_box.scroll_vertical = _log_box.get_line_count()


static func _project_root() -> String:
	return ProjectSettings.globalize_path("res://").simplify_path()


static func _status_text(status: String) -> String:
	match status:
		"installed":
			return PmI18n.t("pkg_status_installed")
		"missing":
			return PmI18n.t("pkg_status_missing")
		"outdated":
			return PmI18n.t("pkg_status_outdated")
		"local_override":
			return PmI18n.t("pkg_status_local_override")
		"local":
			return PmI18n.t("pkg_status_local")
		"locked_only":
			return PmI18n.t("pkg_status_locked_only")
		_:
			return status


static func _status_color(status: String) -> Color:
	match status:
		"installed", "local":
			return Color(0.45, 0.85, 0.55)
		"local_override":
			return Color(0.95, 0.78, 0.45)
		"outdated":
			return Color(0.45, 0.75, 0.98)
		"missing", "locked_only":
			return Color(0.95, 0.48, 0.48)
		_:
			return Color(0.85, 0.85, 0.85)
