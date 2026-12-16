@tool
extends RefCounted
## Manifest, local override, lockfile, and local sync state I/O for godot-pm.

const PACKAGES_DIR := "packages"
const MANIFEST_FILE := "packages/packages.json"
const LOCK_FILE := "packages/packages-lock.json"
const LOCAL_FILE := "packages/packages.local.json"
const GDIGNORE_FILE := "packages/.gdignore"
const DEFAULT_GITHUB_PROXY := "https://gh-proxy.com/"
const STATE_REL_PATH := ".godot/godot-pm/state.json"
const CACHE_REL_PATH := ".godot/godot-pm/cache"
const SCHEMA_VERSION := 1


static func manifest_path(project_root: String) -> String:
	return project_root.path_join(MANIFEST_FILE)


static func lock_path(project_root: String) -> String:
	return project_root.path_join(LOCK_FILE)


static func local_path(project_root: String) -> String:
	return project_root.path_join(LOCAL_FILE)


static func state_path(project_root: String) -> String:
	return project_root.path_join(STATE_REL_PATH)


static func cache_dir(project_root: String) -> String:
	return project_root.path_join(CACHE_REL_PATH)


static func has_manifest(project_root: String) -> bool:
	return FileAccess.file_exists(manifest_path(project_root))


static func create_default_manifest() -> Dictionary:
	return {
		"schema_version": SCHEMA_VERSION,
		"auto_sync_on_open": true,
		"auto_restart_on_sync": true,
		"dependencies": {},
	}


static func load_manifest(project_root: String) -> Dictionary:
	var path := manifest_path(project_root)
	if not FileAccess.file_exists(path):
		return create_default_manifest()
	var parsed := _read_json_dict(path)
	var data := create_default_manifest()
	if parsed.has("schema_version"):
		data["schema_version"] = int(parsed["schema_version"])
	if parsed.has("auto_sync_on_open"):
		data["auto_sync_on_open"] = bool(parsed["auto_sync_on_open"])
	if parsed.has("auto_restart_on_sync"):
		data["auto_restart_on_sync"] = bool(parsed["auto_restart_on_sync"])
	if parsed.has("github_proxy"):
		data["github_proxy"] = normalize_proxy_url(str(parsed["github_proxy"]))
	var deps := {}
	if parsed.get("dependencies") is Dictionary:
		var raw_deps: Dictionary = parsed["dependencies"]
		for pkg_name in raw_deps.keys():
			var name_str := str(pkg_name).strip_edges()
			if name_str.is_empty():
				continue
			var spec := normalize_dependency(raw_deps[pkg_name])
			if not spec.is_empty():
				deps[name_str] = spec
	data["dependencies"] = deps
	return data


static func save_manifest(project_root: String, manifest: Dictionary) -> Error:
	_ensure_packages_gdignore(project_root)
	return _write_json_dict(manifest_path(project_root), manifest)


static func load_local_overrides(project_root: String) -> Dictionary:
	var path := local_path(project_root)
	if not FileAccess.file_exists(path):
		return {}
	var parsed := _read_json_dict(path)
	var raw: Variant = parsed.get("overrides", parsed)
	if not (raw is Dictionary):
		return {}
	var result := {}
	for pkg_name in (raw as Dictionary).keys():
		var name_str := str(pkg_name).strip_edges()
		if name_str.is_empty() or name_str == "schema_version":
			continue
		var entry: Variant = (raw as Dictionary)[pkg_name]
		if entry is String:
			var local_str := (entry as String).strip_edges()
			if not local_str.is_empty():
				result[name_str] = {"local": local_str}
		elif entry is Dictionary:
			var spec := normalize_dependency(entry)
			if spec.has("local"):
				result[name_str] = spec
	return result


static func save_local_overrides(project_root: String, overrides: Dictionary) -> Error:
	var path := local_path(project_root)
	var existing := _read_json_dict(path) if FileAccess.file_exists(path) else {}
	var has_proxy := existing.has("github_proxy")
	if overrides.is_empty() and not has_proxy:
		if FileAccess.file_exists(path):
			return DirAccess.remove_absolute(path)
		return OK
	_ensure_packages_gdignore(project_root)
	var payload := {
		"schema_version": SCHEMA_VERSION,
		"overrides": overrides,
	}
	if has_proxy:
		payload["github_proxy"] = str(existing["github_proxy"])
	return _write_json_dict(path, payload)


static func get_effective_github_proxy(project_root: String) -> String:
	var lpath := local_path(project_root)
	if FileAccess.file_exists(lpath):
		var local_data := _read_json_dict(lpath)
		if local_data.has("github_proxy"):
			return normalize_proxy_url(str(local_data["github_proxy"]))
	var manifest := load_manifest(project_root)
	return normalize_proxy_url(str(manifest.get("github_proxy", "")))


static func set_local_github_proxy(project_root: String, proxy_url: String) -> Error:
	var path := local_path(project_root)
	var overrides := load_local_overrides(project_root)
	var normalized := normalize_proxy_url(proxy_url)
	var manifest := load_manifest(project_root)
	var manifest_proxy := normalize_proxy_url(str(manifest.get("github_proxy", "")))

	# If clearing local proxy and manifest has no proxy and no overrides, remove local file cleanly.
	if normalized.is_empty() and manifest_proxy.is_empty() and overrides.is_empty():
		if FileAccess.file_exists(path):
			return DirAccess.remove_absolute(path)
		return OK

	_ensure_packages_gdignore(project_root)
	var payload := {
		"schema_version": SCHEMA_VERSION,
		"github_proxy": normalized,
		"overrides": overrides,
	}
	return _write_json_dict(path, payload)


static func normalize_proxy_url(raw: String) -> String:
	var p := raw.strip_edges()
	if p.is_empty():
		return ""
	if not p.ends_with("/"):
		p += "/"
	return p


static func load_lockfile(project_root: String) -> Dictionary:
	var path := lock_path(project_root)
	if not FileAccess.file_exists(path):
		return {"schema_version": SCHEMA_VERSION, "packages": {}}
	var parsed := _read_json_dict(path)
	var pkgs := {}
	if parsed.get("packages") is Dictionary:
		pkgs = parsed["packages"]
	return {
		"schema_version": int(parsed.get("schema_version", SCHEMA_VERSION)),
		"packages": pkgs,
	}


static func save_lockfile(project_root: String, lockfile: Dictionary) -> Error:
	_ensure_packages_gdignore(project_root)
	return _write_json_dict(lock_path(project_root), lockfile)


static func _ensure_packages_gdignore(project_root: String) -> void:
	var gdignore_path := project_root.path_join(GDIGNORE_FILE)
	if FileAccess.file_exists(gdignore_path):
		return
	var dir_err := DirAccess.make_dir_recursive_absolute(gdignore_path.get_base_dir())
	if dir_err != OK:
		return
	var f := FileAccess.open(gdignore_path, FileAccess.WRITE)
	if f != null:
		f.close()


static func load_state(project_root: String) -> Dictionary:
	var path := state_path(project_root)
	if not FileAccess.file_exists(path):
		return {
			"schema_version": SCHEMA_VERSION,
			"packages": {},
			"last_failed_fingerprint": "",
			"last_restart_fingerprint": "",
		}
	var parsed := _read_json_dict(path)
	return {
		"schema_version": int(parsed.get("schema_version", SCHEMA_VERSION)),
		"packages": parsed.get("packages", {}) if parsed.get("packages") is Dictionary else {},
		"last_failed_fingerprint": str(parsed.get("last_failed_fingerprint", "")),
		"last_restart_fingerprint": str(parsed.get("last_restart_fingerprint", "")),
	}


static func save_state(project_root: String, state: Dictionary) -> Error:
	var path := state_path(project_root)
	var dir_err := DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	if dir_err != OK:
		return dir_err
	return _write_json_dict(path, state)


static func normalize_dependency(raw: Variant) -> Dictionary:
	if raw is String:
		var text := (raw as String).strip_edges()
		if text.is_empty():
			return {}
		if text.begins_with("file:"):
			return {"local": text.trim_prefix("file:").strip_edges(), "auto_enable": true}
		return {"git": text, "auto_enable": true}
	if not (raw is Dictionary):
		return {}
	var d: Dictionary = raw
	var out := {}
	var git_url := str(d.get("git", "")).strip_edges()
	var local_dir := str(d.get("local", "")).strip_edges()
	if not local_dir.is_empty():
		out["local"] = local_dir
	if not git_url.is_empty():
		out["git"] = git_url
	if out.is_empty():
		return {}
	for ref_key in ["commit", "tag", "branch"]:
		var val := str(d.get(ref_key, "")).strip_edges()
		if not val.is_empty():
			out[ref_key] = val
	if d.has("include") and d["include"] is Array:
		var inc: Array[String] = []
		for item in d["include"]:
			var cleaned := _normalize_rel_path(str(item))
			if not cleaned.is_empty():
				inc.append(cleaned)
		if not inc.is_empty():
			out["include"] = inc
	out["auto_enable"] = bool(d.get("auto_enable", true))
	return out


static func get_ref_info(spec: Dictionary) -> Dictionary:
	if spec.has("commit") and not str(spec["commit"]).is_empty():
		return {"type": "commit", "value": str(spec["commit"])}
	if spec.has("tag") and not str(spec["tag"]).is_empty():
		return {"type": "tag", "value": str(spec["tag"])}
	if spec.has("branch") and not str(spec["branch"]).is_empty():
		return {"type": "branch", "value": str(spec["branch"])}
	return {"type": "default", "value": ""}


static func compute_fingerprint(project_root: String) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	for path in [manifest_path(project_root), lock_path(project_root), local_path(project_root)]:
		ctx.update(path.get_file().to_utf8_buffer())
		if FileAccess.file_exists(path):
			ctx.update(FileAccess.get_file_as_bytes(path))
		else:
			ctx.update(PackedByteArray([0]))
	return ctx.finish().hex_encode()


static func _normalize_rel_path(raw: String) -> String:
	var p := raw.strip_edges().replace("\\", "/")
	while p.begins_with("./"):
		p = p.trim_prefix("./")
	p = p.trim_prefix("/")
	while p.ends_with("/"):
		p = p.trim_suffix("/")
	return p


static func _read_json_dict(path: String) -> Dictionary:
	var text := FileAccess.get_file_as_string(path)
	if text.strip_edges().is_empty():
		return {}
	var json := JSON.new()
	if json.parse(text) != OK:
		return {}
	if json.data is Dictionary:
		return json.data
	return {}


static func _write_json_dict(path: String, data: Dictionary) -> Error:
	var dir_err := DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	if dir_err != OK:
		return dir_err
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(JSON.stringify(data, "\t", true) + "\n")
	file.close()
	return OK
