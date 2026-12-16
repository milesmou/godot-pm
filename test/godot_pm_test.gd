extends SceneTree

const PmI18n = preload("res://addons/godot-pm/editor/pm_i18n.gd")
const PmManifest = preload("res://addons/godot-pm/editor/pm_manifest.gd")
const PmGit = preload("res://addons/godot-pm/editor/pm_git.gd")
const PmSync = preload("res://addons/godot-pm/editor/pm_sync.gd")

var _tmp_root := ""


func _init() -> void:
	_tmp_root = OS.get_temp_dir().path_join("godot_pm_test_%d" % OS.get_process_id()).simplify_path()
	PmGit.remove_dir_recursive(_tmp_root)
	DirAccess.make_dir_recursive_absolute(_tmp_root)

	var failed := false
	failed = not _test_manifest_and_overrides() or failed
	failed = not _test_git_install_lock_and_update() or failed
	failed = not _test_transitive_and_cycle() or failed
	failed = not _test_local_override_preserves_lockfile() or failed
	failed = not _test_remove_and_safety() or failed
	failed = not _test_plugin_cfg_metadata() or failed
	failed = not _test_i18n_auto_locale() or failed
	failed = not _test_github_proxy() or failed

	PmGit.remove_dir_recursive(_tmp_root)
	if failed:
		quit(1)
		return
	print("godot_pm_test.gd: ok")
	quit(0)


func _assert(cond: bool, msg: String) -> bool:
	if not cond:
		push_error("ASSERT FAILED: " + msg)
		return false
	return true


func _write_text(path: String, content: String) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	assert(f != null, "Failed to write " + path)
	f.store_string(content)
	f.close()


func _init_git_repo(repo_dir: String, files: Dictionary, msg: String = "init") -> String:
	DirAccess.make_dir_recursive_absolute(repo_dir)
	var init_res := PmGit.run_git(PackedStringArray(["init", "-b", "main"]), repo_dir)
	assert(init_res["ok"], "git init failed: " + str(init_res["output"]))
	PmGit.run_git(PackedStringArray(["config", "user.email", "test@example.com"]), repo_dir)
	PmGit.run_git(PackedStringArray(["config", "user.name", "Test User"]), repo_dir)
	return _commit_files(repo_dir, files, msg)


func _commit_files(repo_dir: String, files: Dictionary, msg: String) -> String:
	for rel in files.keys():
		_write_text(repo_dir.path_join(str(rel)), str(files[rel]))
	var add_res := PmGit.run_git(PackedStringArray(["add", "-A"]), repo_dir)
	assert(add_res["ok"], "git add failed: " + str(add_res["output"]))
	var commit_res := PmGit.run_git(PackedStringArray(["commit", "-m", msg]), repo_dir)
	assert(commit_res["ok"], "git commit failed: " + str(commit_res["output"]))
	var rev_res := PmGit.run_git(PackedStringArray(["rev-parse", "HEAD"]), repo_dir)
	assert(rev_res["ok"], "git rev-parse failed")
	return str(rev_res["output"]).strip_edges()


func _test_manifest_and_overrides() -> bool:
	var proj := _tmp_root.path_join("proj_manifest")
	DirAccess.make_dir_recursive_absolute(proj)

	var ok := true
	ok = _assert(not PmManifest.has_manifest(proj), "manifest should not exist initially") and ok

	var m := PmManifest.create_default_manifest()
	m["dependencies"] = {
		"pkg-a": {"git": "https://example.com/a.git", "branch": "main", "tag": "v1.0.0"},
		"pkg-b": "file:../local-b",
	}
	ok = _assert(PmManifest.save_manifest(proj, m) == OK, "save_manifest should succeed") and ok
	ok = _assert(FileAccess.file_exists(proj.path_join("packages/.gdignore")), "packages/.gdignore should be created automatically") and ok
	var loaded := PmManifest.load_manifest(proj)
	var deps: Dictionary = loaded["dependencies"]
	ok = _assert(deps.has("pkg-a") and deps.has("pkg-b"), "loaded deps should contain pkg-a and pkg-b") and ok

	var ref_a := PmManifest.get_ref_info(deps["pkg-a"])
	ok = _assert(ref_a["type"] == "tag" and ref_a["value"] == "v1.0.0", "tag should take priority over branch") and ok
	ok = _assert(str(deps["pkg-b"].get("local", "")) == "../local-b", "file: shorthand should normalize to local") and ok

	ok = _assert(PmSync.set_local_override(proj, "pkg-a", "../dev-a") == OK, "set_local_override should succeed") and ok
	var ovs := PmManifest.load_local_overrides(proj)
	ok = _assert(str(ovs.get("pkg-a", {}).get("local", "")) == "../dev-a", "override should persist") and ok
	ok = _assert(PmSync.set_local_override(proj, "pkg-a", "") == OK, "clear local override should succeed") and ok
	ok = _assert(not FileAccess.file_exists(PmManifest.local_path(proj)), "empty overrides should remove packages.local.json") and ok
	return ok


func _test_git_install_lock_and_update() -> bool:
	var upstream := _tmp_root.path_join("upstream_demo")
	var v1_commit := _init_git_repo(upstream, {
		"addons/demo-pkg/plugin.cfg": "[plugin]\nname=\"demo-pkg\"\nscript=\"plugin.gd\"\n",
		"addons/demo-pkg/plugin.gd": "@tool\nextends EditorPlugin\n",
		"addons/demo-pkg/runtime/ver.txt": "v1",
		"demo/ignore_me.txt": "should not be copied",
	}, "v1")

	var proj := _tmp_root.path_join("proj_git")
	DirAccess.make_dir_recursive_absolute(proj)
	PmSync.add_or_update_dependency(proj, "demo-pkg", {
		"git": upstream,
		"branch": "main",
		"include": ["addons/demo-pkg"],
		"auto_enable": true,
	})

	var ok := true
	var before := PmSync.needs_sync(proj)
	ok = _assert(bool(before["needed"]), "needs_sync should be true before first install") and ok

	var res1 := PmSync.sync(proj)
	ok = _assert(bool(res1["ok"]), "initial sync should succeed: " + str(res1.get("error", ""))) and ok
	ok = _assert(bool(res1["changed"]), "initial sync should report changed") and ok
	ok = _assert(FileAccess.get_file_as_string(proj.path_join("addons/demo-pkg/runtime/ver.txt")) == "v1", "v1 file should be installed") and ok
	ok = _assert(not FileAccess.file_exists(proj.path_join("demo/ignore_me.txt")), "non-included demo/ must not be copied") and ok
	var to_enable: PackedStringArray = res1["plugins_to_enable"]
	ok = _assert(to_enable.has("demo-pkg"), "demo-pkg should be in plugins_to_enable") and ok

	var lock1 := PmManifest.load_lockfile(proj)
	ok = _assert(str(lock1["packages"]["demo-pkg"]["commit"]) == v1_commit, "lockfile should record v1 commit") and ok
	ok = _assert(not bool(PmSync.needs_sync(proj)["needed"]), "needs_sync should be false after sync") and ok

	var v2_commit := _commit_files(upstream, {
		"addons/demo-pkg/runtime/ver.txt": "v2",
	}, "v2")

	var res2 := PmSync.sync(proj)
	ok = _assert(bool(res2["ok"]) and not bool(res2["changed"]), "normal sync should respect lockfile and stay on v1") and ok
	ok = _assert(FileAccess.get_file_as_string(proj.path_join("addons/demo-pkg/runtime/ver.txt")) == "v1", "still v1 before update") and ok

	var res3 := PmSync.sync(proj, {"update_all": true})
	ok = _assert(bool(res3["ok"]) and bool(res3["changed"]), "update_all should pull v2") and ok
	ok = _assert(FileAccess.get_file_as_string(proj.path_join("addons/demo-pkg/runtime/ver.txt")) == "v2", "v2 file should be installed after update") and ok
	var lock2 := PmManifest.load_lockfile(proj)
	ok = _assert(str(lock2["packages"]["demo-pkg"]["commit"]) == v2_commit, "lockfile should update to v2 commit") and ok
	return ok


func _test_transitive_and_cycle() -> bool:
	var repo_a := _tmp_root.path_join("repo_a")
	var repo_b := _tmp_root.path_join("repo_b")

	_init_git_repo(repo_b, {
		"addons/pkg-b/plugin.cfg": "[plugin]\nname=\"pkg-b\"\nscript=\"plugin.gd\"\n",
		"addons/pkg-b/plugin.gd": "@tool\nextends EditorPlugin\n",
		"packages/packages.json": JSON.stringify({
			"schema_version": 1,
			"dependencies": {
				"pkg-a": {"git": repo_a, "branch": "main", "include": ["addons/pkg-a"]},
			},
		}),
	}, "init b")

	_init_git_repo(repo_a, {
		"addons/pkg-a/plugin.cfg": "[plugin]\nname=\"pkg-a\"\nscript=\"plugin.gd\"\n",
		"addons/pkg-a/plugin.gd": "@tool\nextends EditorPlugin\n",
		"packages/packages.json": JSON.stringify({
			"schema_version": 1,
			"dependencies": {
				"pkg-b": {"git": repo_b, "branch": "main", "include": ["addons/pkg-b"]},
			},
		}),
	}, "init a")

	var proj := _tmp_root.path_join("proj_transitive")
	DirAccess.make_dir_recursive_absolute(proj)
	PmSync.add_or_update_dependency(proj, "pkg-a", {
		"git": repo_a,
		"branch": "main",
	})

	var res := PmSync.sync(proj)
	var ok := true
	ok = _assert(bool(res["ok"]), "transitive + cycle sync should succeed: " + str(res.get("error", ""))) and ok
	ok = _assert(FileAccess.file_exists(proj.path_join("addons/pkg-a/plugin.cfg")), "pkg-a should be installed via default include") and ok
	ok = _assert(FileAccess.file_exists(proj.path_join("addons/pkg-b/plugin.cfg")), "transitive pkg-b should be installed") and ok
	return ok


func _test_local_override_preserves_lockfile() -> bool:
	var upstream := _tmp_root.path_join("upstream_ov")
	var git_commit := _init_git_repo(upstream, {
		"addons/ov-pkg/data.txt": "from-git",
	}, "init ov")

	var local_dev := _tmp_root.path_join("local_dev_ov")
	_write_text(local_dev.path_join("addons/ov-pkg/data.txt"), "from-local-dev")

	var proj := _tmp_root.path_join("proj_ov")
	DirAccess.make_dir_recursive_absolute(proj)
	PmSync.add_or_update_dependency(proj, "ov-pkg", {
		"git": upstream,
		"branch": "main",
		"include": ["addons/ov-pkg"],
	})

	var ok := true
	var r1 := PmSync.sync(proj)
	ok = _assert(bool(r1["ok"]), "initial git sync should succeed") and ok
	var lock_before := JSON.stringify(PmManifest.load_lockfile(proj))

	PmSync.set_local_override(proj, "ov-pkg", local_dev)
	ok = _assert(bool(PmSync.needs_sync(proj)["needed"]), "needs_sync should detect local override") and ok
	var r2 := PmSync.sync(proj)
	ok = _assert(bool(r2["ok"]), "local override sync should succeed") and ok
	ok = _assert(FileAccess.get_file_as_string(proj.path_join("addons/ov-pkg/data.txt")) == "from-local-dev", "local dev content should be installed") and ok

	var lock_after := JSON.stringify(PmManifest.load_lockfile(proj))
	ok = _assert(lock_before == lock_after, "packages-lock.json must stay unchanged during local override") and ok
	ok = _assert(str(PmManifest.load_lockfile(proj)["packages"]["ov-pkg"]["commit"]) == git_commit, "locked git commit preserved") and ok

	PmSync.set_local_override(proj, "ov-pkg", "")
	ok = _assert(bool(PmSync.needs_sync(proj)["needed"]), "needs_sync should detect cleared override") and ok
	var r3 := PmSync.sync(proj)
	ok = _assert(bool(r3["ok"]), "restore git sync should succeed") and ok
	ok = _assert(FileAccess.get_file_as_string(proj.path_join("addons/ov-pkg/data.txt")) == "from-git", "git version should be restored") and ok
	return ok


func _test_remove_and_safety() -> bool:
	var local_pkg := _tmp_root.path_join("local_rm_pkg")
	_write_text(local_pkg.path_join("addons/rm-pkg/file.txt"), "hello")

	var proj := _tmp_root.path_join("proj_rm")
	DirAccess.make_dir_recursive_absolute(proj)
	PmSync.add_or_update_dependency(proj, "rm-pkg", {"local": local_pkg, "include": ["addons/rm-pkg"]})

	var ok := true
	ok = _assert(bool(PmSync.sync(proj)["ok"]), "install local pkg should succeed") and ok
	ok = _assert(FileAccess.file_exists(proj.path_join("addons/rm-pkg/file.txt")), "rm-pkg installed") and ok

	PmSync.remove_dependency(proj, "rm-pkg")
	var r_del := PmSync.sync(proj)
	ok = _assert(bool(r_del["ok"]), "sync after remove should succeed") and ok
	ok = _assert(not DirAccess.dir_exists_absolute(proj.path_join("addons/rm-pkg")), "removed pkg dir should be deleted") and ok

	var bad_self := PmGit.resolve_include_paths(local_pkg, ["addons/godot-pm"], "evil")
	ok = _assert(not bool(bad_self["ok"]), "must reject overwriting addons/godot-pm") and ok
	var bad_trav := PmGit.resolve_include_paths(local_pkg, ["../outside"], "evil")
	ok = _assert(not bool(bad_trav["ok"]), "must reject path traversal") and ok
	return ok


func _test_plugin_cfg_metadata() -> bool:
	var cfg := ConfigFile.new()
	var err := cfg.load("res://addons/godot-pm/plugin.cfg")
	var ok := true
	ok = _assert(err == OK, "plugin.cfg must load cleanly") and ok
	ok = _assert(str(cfg.get_value("plugin", "name", "")) == "godot-pm", "plugin name must be godot-pm") and ok
	ok = _assert(str(cfg.get_value("plugin", "export_layout", "")) == "standard", "export_layout must be standard") and ok
	var excl := str(cfg.get_value("plugin", "editor_exclude", ""))
	ok = _assert(excl.contains("res://packages/packages.json") and excl.contains("res://packages/packages-lock.json") and excl.contains("res://packages/packages.local.json"), "editor_exclude must list packages/packages*.json") and ok
	return ok


func _test_i18n_auto_locale() -> bool:
	var ok := true
	# Ensure EN and ZH tables have identical keys.
	for key in PmI18n.EN.keys():
		ok = _assert(PmI18n.ZH.has(key), "ZH table missing key: " + str(key)) and ok
	for key in PmI18n.ZH.keys():
		ok = _assert(PmI18n.EN.has(key), "EN table missing key: " + str(key)) and ok

	PmI18n.set_locale_override("en_US")
	ok = _assert(not PmI18n.is_chinese(), "en_US should not be Chinese") and ok
	ok = _assert(PmI18n.t("menu_item") == "Package Manager (godot-pm)", "EN menu_item") and ok
	ok = _assert(PmI18n.t("status_sync_required", [2]) == "Sync required (2 change(s))", "EN formatted string") and ok

	PmI18n.set_locale_override("zh_CN")
	ok = _assert(PmI18n.is_chinese(), "zh_CN should be Chinese") and ok
	ok = _assert(PmI18n.t("menu_item") == "包管理器 (godot-pm)", "ZH menu_item") and ok
	ok = _assert(PmI18n.t("status_sync_required", [2]) == "需要同步（2 项变更）", "ZH formatted string") and ok

	PmI18n.set_locale_override("zh_TW")
	ok = _assert(PmI18n.is_chinese(), "zh_TW should be Chinese") and ok

	PmI18n.set_locale_override("")
	return ok


func _test_github_proxy() -> bool:
	var ok := true
	# URL rewriting rules
	ok = _assert(
		PmGit.apply_github_proxy("https://github.com/milesmou/godot-pm.git", "https://gh-proxy.com")
			== "https://gh-proxy.com/https://github.com/milesmou/godot-pm.git",
		"proxy should normalize trailing slash and rewrite https://github.com URL"
	) and ok
	ok = _assert(
		PmGit.apply_github_proxy("https://gh-proxy.com/https://github.com/milesmou/godot-pm.git", "https://gh-proxy.com/")
			== "https://gh-proxy.com/https://github.com/milesmou/godot-pm.git",
		"proxy should not double-prefix an already proxied URL"
	) and ok
	ok = _assert(
		PmGit.apply_github_proxy("git@github.com:milesmou/godot-pm.git", "https://gh-proxy.com/")
			== "git@github.com:milesmou/godot-pm.git",
		"proxy must not rewrite SSH URLs"
	) and ok
	ok = _assert(
		PmGit.apply_github_proxy("https://gitlab.com/owner/repo.git", "https://gh-proxy.com/")
			== "https://gitlab.com/owner/repo.git",
		"proxy must not rewrite non-GitHub URLs"
	) and ok

	# Config precedence: local overrides manifest, empty local disables manifest proxy, preserves overrides.
	var proj := _tmp_root.path_join("proj_proxy")
	DirAccess.make_dir_recursive_absolute(proj)
	var m := PmManifest.create_default_manifest()
	m["github_proxy"] = "https://gh-proxy.com"
	PmManifest.save_manifest(proj, m)
	ok = _assert(PmManifest.get_effective_github_proxy(proj) == "https://gh-proxy.com/", "manifest proxy normalized") and ok

	PmSync.set_local_override(proj, "pkg-a", "../dev-a")
	PmManifest.set_local_github_proxy(proj, "https://mirror.example.com")
	ok = _assert(PmManifest.get_effective_github_proxy(proj) == "https://mirror.example.com/", "local proxy overrides manifest") and ok
	ok = _assert(PmManifest.load_local_overrides(proj).has("pkg-a"), "setting local proxy preserves overrides") and ok

	PmManifest.set_local_github_proxy(proj, "")
	ok = _assert(PmManifest.get_effective_github_proxy(proj) == "", "empty local proxy explicitly disables manifest proxy") and ok
	ok = _assert(PmManifest.load_local_overrides(proj).has("pkg-a"), "disabling local proxy still preserves overrides") and ok
	return ok
