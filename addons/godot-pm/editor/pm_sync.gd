@tool
extends RefCounted
## Sync orchestrator for godot-pm: status inspection, install/update/remove, lockfile & state management.

const PmManifest = preload("pm_manifest.gd")
const PmGit = preload("pm_git.gd")
const PmResolver = preload("pm_resolver.gd")


static func needs_sync(project_root: String) -> Dictionary:
	var reasons: Array[String] = []
	if not PmManifest.has_manifest(project_root):
		return {"needed": false, "reasons": reasons}

	var manifest := PmManifest.load_manifest(project_root)
	var overrides := PmManifest.load_local_overrides(project_root)
	var lockfile := PmManifest.load_lockfile(project_root)
	var state := PmManifest.load_state(project_root)

	var deps: Dictionary = manifest.get("dependencies", {})
	var locked_pkgs: Dictionary = lockfile.get("packages", {})
	var state_pkgs: Dictionary = state.get("packages", {})

	for pkg_name in deps.keys():
		var name_str := str(pkg_name)
		var spec: Dictionary = deps[pkg_name]
		var st: Dictionary = state_pkgs.get(name_str, {}) if state_pkgs.get(name_str) is Dictionary else {}
		if st.is_empty():
			reasons.append("missing:%s" % name_str)
			continue

		var installed_paths: Array = st.get("installed_paths", []) if st.get("installed_paths") is Array else []
		if not PmGit.all_paths_exist(project_root, installed_paths):
			reasons.append("files_missing:%s" % name_str)
			continue

		var is_override := overrides.has(name_str)
		if is_override:
			var ov: Dictionary = overrides[name_str]
			if str(st.get("source", "")) != "local" or str(st.get("local", "")) != str(ov.get("local", "")):
				reasons.append("override_changed:%s" % name_str)
				continue
		else:
			if spec.has("local") and not str(spec["local"]).is_empty():
				if str(st.get("source", "")) != "local" or str(st.get("local", "")) != str(spec["local"]):
					reasons.append("spec_changed:%s" % name_str)
					continue
			else:
				var ref_info := PmManifest.get_ref_info(spec)
				if str(st.get("source", "")) != "git" \
					or str(st.get("git", "")) != str(spec.get("git", "")) \
					or str(st.get("ref_type", "")) != str(ref_info["type"]) \
					or str(st.get("ref", "")) != str(ref_info["value"]):
					reasons.append("spec_changed:%s" % name_str)
					continue
				if locked_pkgs.has(name_str) and locked_pkgs[name_str] is Dictionary:
					var lk: Dictionary = locked_pkgs[name_str]
					var lk_commit := str(lk.get("commit", ""))
					if not lk_commit.is_empty() and str(st.get("commit", "")) != lk_commit:
						reasons.append("lock_changed:%s" % name_str)
						continue

	# Check transitive packages recorded in state or lockfile.
	for pkg_name in state_pkgs.keys():
		var name_str := str(pkg_name)
		var st: Dictionary = state_pkgs[pkg_name] if state_pkgs[pkg_name] is Dictionary else {}
		if deps.has(name_str):
			continue
		if bool(st.get("direct", true)):
			reasons.append("removed:%s" % name_str)
		else:
			var installed_paths: Array = st.get("installed_paths", []) if st.get("installed_paths") is Array else []
			if not PmGit.all_paths_exist(project_root, installed_paths):
				reasons.append("files_missing:%s" % name_str)

	return {"needed": not reasons.is_empty(), "reasons": reasons}


static func sync(project_root: String, options: Dictionary = {}) -> Dictionary:
	var logs: Array[String] = []
	if not PmManifest.has_manifest(project_root):
		return {
			"ok": false,
			"error": "Manifest not found: %s" % PmManifest.manifest_path(project_root),
			"changed": false,
			"changed_packages": [],
			"removed_packages": [],
			"plugins_to_enable": PackedStringArray(),
			"needs_restart": false,
			"logs": logs,
			"packages": {},
		}

	var manifest := PmManifest.load_manifest(project_root)
	var overrides := PmManifest.load_local_overrides(project_root)
	var lockfile := PmManifest.load_lockfile(project_root)
	var state := PmManifest.load_state(project_root)
	var force_reinstall := bool(options.get("force_reinstall", false))

	var resolved_res := PmResolver.resolve_all(project_root, manifest, overrides, lockfile, options)
	for line in resolved_res.get("logs", []):
		logs.append(str(line))

	if not resolved_res["ok"]:
		state["last_failed_fingerprint"] = PmManifest.compute_fingerprint(project_root)
		PmManifest.save_state(project_root, state)
		return {
			"ok": false,
			"error": str(resolved_res.get("error", "Unknown resolve error")),
			"changed": false,
			"changed_packages": [],
			"removed_packages": [],
			"plugins_to_enable": PackedStringArray(),
			"needs_restart": false,
			"logs": logs,
			"packages": {},
		}

	var resolved: Dictionary = resolved_res["packages"]
	var prev_state_pkgs: Dictionary = state.get("packages", {})
	var prev_lock_pkgs: Dictionary = lockfile.get("packages", {})

	var changed_packages: Array[String] = []
	var removed_packages: Array[String] = []
	var plugins_to_enable := PackedStringArray()
	var has_gdextension := false

	# 1. Remove packages no longer in the resolved graph.
	for old_name in prev_state_pkgs.keys():
		var old_str := str(old_name)
		if resolved.has(old_str):
			continue
		var old_st: Dictionary = prev_state_pkgs[old_name] if prev_state_pkgs[old_name] is Dictionary else {}
		for rel in old_st.get("installed_paths", []):
			PmGit.remove_installed_path(project_root, str(rel))
		removed_packages.append(old_str)
		logs.append("[remove] %s" % old_str)

	# 2. Install or update resolved packages.
	var new_state_pkgs := {}
	var new_lock_pkgs := {}
	var resolved_names := resolved.keys()
	resolved_names.sort()

	for pkg_name in resolved_names:
		var pkg: Dictionary = resolved[pkg_name]
		var prev_st: Dictionary = prev_state_pkgs.get(pkg_name, {}) if prev_state_pkgs.get(pkg_name) is Dictionary else {}
		var prev_paths: Array = prev_st.get("installed_paths", []) if prev_st.get("installed_paths") is Array else []
		var inc_paths: Array = pkg.get("include", [])

		var should_copy: bool = force_reinstall \
			or str(pkg["source"]) == "local" \
			or prev_st.is_empty() \
			or str(prev_st.get("source", "")) != str(pkg["source"]) \
			or str(prev_st.get("commit", "")) != str(pkg["commit"]) \
			or prev_paths != inc_paths \
			or not PmGit.all_paths_exist(project_root, inc_paths)

		var installed_paths: Array = inc_paths
		if should_copy:
			var install_res := PmGit.install_include_paths(
				str(pkg["source_dir"]),
				project_root,
				inc_paths,
				prev_paths,
			)
			if not install_res["ok"]:
				state["last_failed_fingerprint"] = PmManifest.compute_fingerprint(project_root)
				PmManifest.save_state(project_root, state)
				return {
					"ok": false,
					"error": str(install_res.get("error", "Install failed")),
					"changed": not changed_packages.is_empty() or not removed_packages.is_empty(),
					"changed_packages": changed_packages,
					"removed_packages": removed_packages,
					"plugins_to_enable": plugins_to_enable,
					"needs_restart": false,
					"logs": logs,
					"packages": new_state_pkgs,
				}
			installed_paths = install_res["installed_paths"]
			changed_packages.append(pkg_name)
			logs.append("[install] %s -> %s" % [pkg_name, ", ".join(installed_paths)])
		else:
			logs.append("[ok] %s (up to date)" % pkg_name)

		if bool(pkg.get("auto_enable", true)):
			for addon_name in PmGit.find_plugin_names_in_paths(project_root, installed_paths):
				if not plugins_to_enable.has(addon_name):
					plugins_to_enable.append(addon_name)

		if PmGit.paths_contain_extension(project_root, installed_paths, "gdextension"):
			has_gdextension = true

		new_state_pkgs[pkg_name] = {
			"direct": bool(pkg["direct"]),
			"requested_by": str(pkg["requested_by"]),
			"source": str(pkg["source"]),
			"is_local_override": bool(pkg["is_local_override"]),
			"git": str(pkg["git"]),
			"local": str(pkg["local"]),
			"ref_type": str(pkg["ref_type"]),
			"ref": str(pkg["ref"]),
			"commit": str(pkg["commit"]),
			"include": inc_paths,
			"installed_paths": installed_paths,
			"auto_enable": bool(pkg["auto_enable"]),
			"dependencies": pkg.get("dependencies", []),
		}

		# Keep packages-lock.json clean when a package is locally overridden.
		if bool(pkg["is_local_override"]):
			if prev_lock_pkgs.has(pkg_name):
				new_lock_pkgs[pkg_name] = prev_lock_pkgs[pkg_name]
		elif str(pkg["source"]) == "git":
			new_lock_pkgs[pkg_name] = {
				"source": "git",
				"git": str(pkg["git"]),
				"ref_type": str(pkg["ref_type"]),
				"ref": str(pkg["ref"]),
				"commit": str(pkg["commit"]),
				"include": inc_paths,
				"installed_paths": installed_paths,
				"auto_enable": bool(pkg["auto_enable"]),
				"dependencies": pkg.get("dependencies", []),
			}
		else:
			new_lock_pkgs[pkg_name] = {
				"source": "local",
				"local": str(pkg["local"]),
				"include": inc_paths,
				"installed_paths": installed_paths,
				"auto_enable": bool(pkg["auto_enable"]),
				"dependencies": pkg.get("dependencies", []),
			}

	# 3. Save lockfile if changed.
	var new_lock := {
		"schema_version": PmManifest.SCHEMA_VERSION,
		"packages": new_lock_pkgs,
	}
	if JSON.stringify(new_lock) != JSON.stringify(lockfile) or (not new_lock_pkgs.is_empty() and not FileAccess.file_exists(PmManifest.lock_path(project_root))):
		var lock_err := PmManifest.save_lockfile(project_root, new_lock)
		if lock_err != OK:
			logs.append("[warn] Failed to save %s (%d)" % [PmManifest.LOCK_FILE, lock_err])

	# 4. Save local state.
	state["packages"] = new_state_pkgs
	state["last_failed_fingerprint"] = ""
	PmManifest.save_state(project_root, state)

	var changed := not changed_packages.is_empty() or not removed_packages.is_empty()
	var needs_restart := changed or has_gdextension and changed
	return {
		"ok": true,
		"error": "",
		"changed": changed,
		"changed_packages": changed_packages,
		"removed_packages": removed_packages,
		"plugins_to_enable": plugins_to_enable,
		"needs_restart": needs_restart,
		"logs": logs,
		"packages": new_state_pkgs,
	}


static func get_package_entries(project_root: String) -> Array[Dictionary]:
	var manifest := PmManifest.load_manifest(project_root)
	var overrides := PmManifest.load_local_overrides(project_root)
	var lockfile := PmManifest.load_lockfile(project_root)
	var state := PmManifest.load_state(project_root)

	var deps: Dictionary = manifest.get("dependencies", {})
	var locked_pkgs: Dictionary = lockfile.get("packages", {})
	var state_pkgs: Dictionary = state.get("packages", {})

	var all_names: Array[String] = []
	for d in [deps, state_pkgs, locked_pkgs]:
		for k in (d as Dictionary).keys():
			var s := str(k)
			if not all_names.has(s):
				all_names.append(s)
	all_names.sort()

	var entries: Array[Dictionary] = []
	for pkg_name in all_names:
		var is_direct := deps.has(pkg_name)
		var spec: Dictionary = deps.get(pkg_name, {}) if is_direct else {}
		var st: Dictionary = state_pkgs.get(pkg_name, {}) if state_pkgs.get(pkg_name) is Dictionary else {}
		var lk: Dictionary = locked_pkgs.get(pkg_name, {}) if locked_pkgs.get(pkg_name) is Dictionary else {}
		var is_override := overrides.has(pkg_name)

		var installed_paths: Array = st.get("installed_paths", []) if st.get("installed_paths") is Array else []
		var files_ok := not installed_paths.is_empty() and PmGit.all_paths_exist(project_root, installed_paths)

		var status := "installed"
		if not is_direct and st.is_empty():
			status = "locked_only"
		elif st.is_empty() or not files_ok:
			status = "missing"
		elif is_override:
			var ov: Dictionary = overrides[pkg_name]
			if str(st.get("source", "")) != "local" or str(st.get("local", "")) != str(ov.get("local", "")):
				status = "outdated"
			else:
				status = "local_override"
		elif is_direct:
			if spec.has("local") and not str(spec["local"]).is_empty():
				status = "local" if str(st.get("local", "")) == str(spec["local"]) else "outdated"
			else:
				var ref_info := PmManifest.get_ref_info(spec)
				if str(st.get("git", "")) != str(spec.get("git", "")) \
					or str(st.get("ref_type", "")) != str(ref_info["type"]) \
					or str(st.get("ref", "")) != str(ref_info["value"]):
					status = "outdated"
				elif not lk.is_empty() and not str(lk.get("commit", "")).is_empty() and str(st.get("commit", "")) != str(lk.get("commit", "")):
					status = "outdated"

		var ref_info := PmManifest.get_ref_info(spec) if is_direct else {"type": str(st.get("ref_type", lk.get("ref_type", ""))), "value": str(st.get("ref", lk.get("ref", "")))}
		var commit := str(st.get("commit", lk.get("commit", "")))
		var source_label := ""
		if is_override:
			source_label = "LOCAL OVERRIDE"
		elif spec.has("local") or str(st.get("source", "")) == "local":
			source_label = "local"
		else:
			var r_val := str(ref_info["value"])
			source_label = r_val if not r_val.is_empty() else "HEAD"
			if not commit.is_empty():
				source_label += " @ " + commit.substr(0, 7)

		entries.append({
			"name": pkg_name,
			"direct": is_direct,
			"requested_by": str(st.get("requested_by", "root" if is_direct else "")),
			"status": status,
			"is_local_override": is_override,
			"override_local": str(overrides.get(pkg_name, {}).get("local", "")) if is_override else "",
			"git": str(spec.get("git", st.get("git", lk.get("git", "")))),
			"local": str(spec.get("local", st.get("local", lk.get("local", "")))),
			"ref_type": str(ref_info["type"]),
			"ref": str(ref_info["value"]),
			"commit": commit,
			"source_label": source_label,
			"include": spec.get("include", st.get("include", lk.get("include", []))),
			"installed_paths": installed_paths,
			"auto_enable": bool(spec.get("auto_enable", st.get("auto_enable", true))),
			"dependencies": st.get("dependencies", lk.get("dependencies", [])),
		})

	return entries


static func add_or_update_dependency(project_root: String, pkg_name: String, spec: Dictionary) -> Error:
	var manifest := PmManifest.load_manifest(project_root)
	var deps: Dictionary = manifest.get("dependencies", {})
	deps[pkg_name.strip_edges()] = PmManifest.normalize_dependency(spec)
	manifest["dependencies"] = deps
	return PmManifest.save_manifest(project_root, manifest)


static func remove_dependency(project_root: String, pkg_name: String) -> Error:
	var manifest := PmManifest.load_manifest(project_root)
	var deps: Dictionary = manifest.get("dependencies", {})
	deps.erase(pkg_name)
	manifest["dependencies"] = deps
	return PmManifest.save_manifest(project_root, manifest)


static func set_local_override(project_root: String, pkg_name: String, local_path: String) -> Error:
	var overrides := PmManifest.load_local_overrides(project_root)
	if local_path.strip_edges().is_empty():
		overrides.erase(pkg_name)
	else:
		overrides[pkg_name] = {"local": local_path.strip_edges()}
	return PmManifest.save_local_overrides(project_root, overrides)
