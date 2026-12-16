@tool
extends RefCounted
## Git and filesystem operations for godot-pm.

const SELF_ADDON_PATH := "addons/godot-pm"
const GITHUB_PROXY := "https://gh-proxy.com/"


static func run_git(args: PackedStringArray, cwd: String = "") -> Dictionary:
	var full_args := PackedStringArray()
	if not cwd.is_empty():
		full_args.append("-C")
		full_args.append(cwd)
	for a in args:
		full_args.append(a)
	var output: Array = []
	var code := OS.execute("git", full_args, output, true)
	var text := ""
	for line in output:
		text += str(line)
	return {
		"ok": code == 0,
		"code": code,
		"output": text.strip_edges(),
	}


static func cache_repo_dir(cache_root: String, url: String) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(url.to_utf8_buffer())
	var digest := ctx.finish().hex_encode().substr(0, 12)
	var slug := url.get_file().trim_suffix(".git")
	var safe_slug := ""
	for i in slug.length():
		var ch := slug.unicode_at(i)
		if (ch >= 48 and ch <= 57) or (ch >= 65 and ch <= 90) or (ch >= 97 and ch <= 122) or ch == 45 or ch == 95:
			safe_slug += slug[i]
		else:
			safe_slug += "_"
	if safe_slug.is_empty():
		safe_slug = "repo"
	return cache_root.path_join("%s-%s" % [safe_slug, digest])


static func apply_github_proxy(url: String, proxy_prefix: String = GITHUB_PROXY) -> String:
	var cleaned_url := url.strip_edges()
	var proxy := proxy_prefix.strip_edges()
	if proxy.is_empty() or cleaned_url.is_empty():
		return cleaned_url
	if not proxy.ends_with("/"):
		proxy += "/"
	if cleaned_url.begins_with(proxy):
		return cleaned_url
	var lower := cleaned_url.to_lower()
	if lower.begins_with("https://github.com/") or lower.begins_with("http://github.com/"):
		return proxy + cleaned_url
	return cleaned_url


static func ensure_git_checkout(
	cache_root: String,
	url: String,
	ref_type: String,
	ref_value: String,
	locked_commit: String = "",
	prefer_locked: bool = true,
	github_proxy: String = GITHUB_PROXY,
) -> Dictionary:
	var proxied := apply_github_proxy(url, github_proxy)
	if proxied != url:
		var proxy_res := _ensure_git_checkout_url(
			cache_root,
			url,
			proxied,
			ref_type,
			ref_value,
			locked_commit,
			prefer_locked,
		)
		if bool(proxy_res.get("ok", false)):
			proxy_res["used_proxy"] = true
			return proxy_res
		var direct_res := _ensure_git_checkout_url(
			cache_root,
			url,
			url,
			ref_type,
			ref_value,
			locked_commit,
			prefer_locked,
		)
		if bool(direct_res.get("ok", false)):
			direct_res["used_proxy"] = false
			direct_res["proxy_fallback"] = true
			return direct_res
		return direct_res

	var res := _ensure_git_checkout_url(
		cache_root,
		url,
		url,
		ref_type,
		ref_value,
		locked_commit,
		prefer_locked,
	)
	res["used_proxy"] = false
	return res


static func _ensure_git_checkout_url(
	cache_root: String,
	canonical_url: String,
	fetch_url: String,
	ref_type: String,
	ref_value: String,
	locked_commit: String = "",
	prefer_locked: bool = true,
) -> Dictionary:
	var repo_dir := cache_repo_dir(cache_root, canonical_url)
	var mk_err := DirAccess.make_dir_recursive_absolute(cache_root)
	if mk_err != OK:
		return {"ok": false, "error": "Failed to create cache dir: %s (%d)" % [cache_root, mk_err]}

	var git_dir := repo_dir.path_join(".git")
	if not DirAccess.dir_exists_absolute(git_dir):
		if DirAccess.dir_exists_absolute(repo_dir):
			remove_dir_recursive(repo_dir)
		var clone_res := run_git(PackedStringArray(["clone", "--no-checkout", fetch_url, repo_dir]))
		if not clone_res["ok"]:
			return {"ok": false, "error": "git clone failed for %s: %s" % [fetch_url, clone_res["output"]]}
	else:
		# Ensure origin URL matches the active fetch URL (direct or proxied).
		run_git(PackedStringArray(["remote", "set-url", "origin", fetch_url]), repo_dir)

	var target_ref := ""
	if prefer_locked and not locked_commit.is_empty():
		var has_commit := run_git(PackedStringArray(["cat-file", "-e", locked_commit + "^{commit}"]), repo_dir)
		if not has_commit["ok"]:
			var fetch_locked := run_git(PackedStringArray(["fetch", "origin", locked_commit]), repo_dir)
			if not fetch_locked["ok"]:
				run_git(PackedStringArray(["fetch", "--all", "--tags", "--prune"]), repo_dir)
		target_ref = locked_commit
	else:
		match ref_type:
			"commit":
				var has_c := run_git(PackedStringArray(["cat-file", "-e", ref_value + "^{commit}"]), repo_dir)
				if not has_c["ok"]:
					var fc := run_git(PackedStringArray(["fetch", "origin", ref_value]), repo_dir)
					if not fc["ok"]:
						run_git(PackedStringArray(["fetch", "--all", "--tags"]), repo_dir)
				target_ref = ref_value
			"tag":
				var ft := run_git(PackedStringArray(["fetch", "--tags", "--force", "origin"]), repo_dir)
				if not ft["ok"]:
					return {"ok": false, "error": "git fetch tags failed for %s: %s" % [fetch_url, ft["output"]]}
				target_ref = "refs/tags/" + ref_value
			"branch":
				var fb := run_git(PackedStringArray(["fetch", "--force", "origin", ref_value]), repo_dir)
				if not fb["ok"]:
					return {"ok": false, "error": "git fetch branch '%s' failed for %s: %s" % [ref_value, fetch_url, fb["output"]]}
				target_ref = "FETCH_HEAD"
			_:
				var fd := run_git(PackedStringArray(["fetch", "--force", "origin"]), repo_dir)
				if not fd["ok"]:
					return {"ok": false, "error": "git fetch failed for %s: %s" % [fetch_url, fd["output"]]}
				target_ref = "FETCH_HEAD"

	var co := run_git(PackedStringArray(["checkout", "--force", target_ref]), repo_dir)
	if not co["ok"]:
		return {"ok": false, "error": "git checkout '%s' failed for %s: %s" % [target_ref, fetch_url, co["output"]]}

	run_git(PackedStringArray(["clean", "-fd"]), repo_dir)

	var rev := run_git(PackedStringArray(["rev-parse", "HEAD"]), repo_dir)
	if not rev["ok"]:
		return {"ok": false, "error": "git rev-parse HEAD failed for %s: %s" % [fetch_url, rev["output"]]}

	return {
		"ok": true,
		"repo_dir": repo_dir,
		"commit": str(rev["output"]).strip_edges(),
	}


static func resolve_local_source_dir(project_root: String, local_spec: String) -> String:
	var cleaned := local_spec.strip_edges().replace("\\", "/")
	if cleaned.is_absolute_path():
		return cleaned.simplify_path()
	return project_root.path_join(cleaned).simplify_path()


static func resolve_include_paths(src_root: String, requested_include: Array, pkg_name: String) -> Dictionary:
	var result: Array[String] = []
	if not requested_include.is_empty():
		for item in requested_include:
			var rel := _sanitize_rel_path(str(item))
			if rel.is_empty():
				return {"ok": false, "error": "Invalid include path '%s' in package '%s'" % [str(item), pkg_name]}
			if rel == SELF_ADDON_PATH or rel.begins_with(SELF_ADDON_PATH + "/"):
				return {"ok": false, "error": "Package '%s' cannot overwrite %s" % [pkg_name, SELF_ADDON_PATH]}
			var full := src_root.path_join(rel)
			if not DirAccess.dir_exists_absolute(full) and not FileAccess.file_exists(full):
				return {"ok": false, "error": "Include path '%s' not found in package '%s'" % [rel, pkg_name]}
			result.append(rel)
		return {"ok": true, "paths": result}

	# Default auto-detection: prefer addons/<pkg_name>, then all subdirectories under addons/.
	var exact := "addons/" + pkg_name
	if DirAccess.dir_exists_absolute(src_root.path_join(exact)):
		result.append(exact)
		return {"ok": true, "paths": result}

	var addons_dir := src_root.path_join("addons")
	if DirAccess.dir_exists_absolute(addons_dir):
		var dir := DirAccess.open(addons_dir)
		if dir != null:
			dir.list_dir_begin()
			while true:
				var entry := dir.get_next()
				if entry.is_empty():
					break
				if entry.begins_with(".") or not dir.current_is_dir():
					continue
				var rel := "addons/" + entry
				if rel != SELF_ADDON_PATH:
					result.append(rel)
			dir.list_dir_end()
		result.sort()
		if not result.is_empty():
			return {"ok": true, "paths": result}

	return {"ok": false, "error": "No 'include' specified and no addons/ directory found in package '%s'" % pkg_name}


static func install_include_paths(
	src_root: String,
	project_root: String,
	include_paths: Array,
	previous_paths: Array = [],
) -> Dictionary:
	# Remove paths that are no longer included.
	for old_rel in previous_paths:
		var old_str := _sanitize_rel_path(str(old_rel))
		if old_str.is_empty() or old_str == SELF_ADDON_PATH:
			continue
		if not include_paths.has(old_str):
			remove_installed_path(project_root, old_str)

	var installed: Array[String] = []
	for item in include_paths:
		var rel := _sanitize_rel_path(str(item))
		if rel.is_empty() or rel == SELF_ADDON_PATH:
			continue
		var src := src_root.path_join(rel)
		var dst := project_root.path_join(rel)
		# Guard against copying a directory onto itself.
		if src.simplify_path() == dst.simplify_path():
			installed.append(rel)
			continue
		if DirAccess.dir_exists_absolute(src):
			if DirAccess.dir_exists_absolute(dst):
				remove_dir_recursive(dst)
			var err := copy_dir_recursive(src, dst)
			if err != OK:
				return {"ok": false, "error": "Failed to copy directory '%s' -> '%s' (%d)" % [src, dst, err]}
			installed.append(rel)
		elif FileAccess.file_exists(src):
			var mk_err := DirAccess.make_dir_recursive_absolute(dst.get_base_dir())
			if mk_err != OK:
				return {"ok": false, "error": "Failed to create parent dir for '%s' (%d)" % [dst, mk_err]}
			var cp_err := DirAccess.copy_absolute(src, dst)
			if cp_err != OK:
				return {"ok": false, "error": "Failed to copy file '%s' -> '%s' (%d)" % [src, dst, cp_err]}
			installed.append(rel)
		else:
			return {"ok": false, "error": "Source path does not exist: %s" % src}

	return {"ok": true, "installed_paths": installed}


static func remove_installed_path(project_root: String, rel_path: String) -> void:
	var rel := _sanitize_rel_path(rel_path)
	if rel.is_empty() or rel == SELF_ADDON_PATH or rel.begins_with(SELF_ADDON_PATH + "/"):
		return
	var full := project_root.path_join(rel)
	if DirAccess.dir_exists_absolute(full):
		remove_dir_recursive(full)
	elif FileAccess.file_exists(full):
		DirAccess.remove_absolute(full)


static func all_paths_exist(project_root: String, rel_paths: Array) -> bool:
	if rel_paths.is_empty():
		return false
	for item in rel_paths:
		var rel := _sanitize_rel_path(str(item))
		if rel.is_empty():
			return false
		var full := project_root.path_join(rel)
		if not DirAccess.dir_exists_absolute(full) and not FileAccess.file_exists(full):
			return false
	return true


static func find_plugin_names_in_paths(project_root: String, rel_paths: Array) -> PackedStringArray:
	var plugins := PackedStringArray()
	for item in rel_paths:
		var rel := _sanitize_rel_path(str(item))
		if not rel.begins_with("addons/"):
			continue
		var parts := rel.split("/", false)
		if parts.size() < 2:
			continue
		var addon_name := parts[1]
		var cfg_path := project_root.path_join("addons").path_join(addon_name).path_join("plugin.cfg")
		if FileAccess.file_exists(cfg_path) and not plugins.has(addon_name):
			plugins.append(addon_name)
	return plugins


static func paths_contain_extension(project_root: String, rel_paths: Array, ext: String) -> bool:
	var target := ext.to_lower()
	for item in rel_paths:
		var full := project_root.path_join(_sanitize_rel_path(str(item)))
		if FileAccess.file_exists(full):
			if full.get_extension().to_lower() == target:
				return true
		elif DirAccess.dir_exists_absolute(full):
			if _dir_contains_extension(full, target):
				return true
	return false


static func _dir_contains_extension(dir_path: String, ext: String) -> bool:
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return false
	dir.list_dir_begin()
	while true:
		var entry := dir.get_next()
		if entry.is_empty():
			break
		if entry.begins_with("."):
			continue
		var full := dir_path.path_join(entry)
		if dir.current_is_dir():
			if _dir_contains_extension(full, ext):
				dir.list_dir_end()
				return true
		elif entry.get_extension().to_lower() == ext:
			dir.list_dir_end()
			return true
	dir.list_dir_end()
	return false


static func copy_dir_recursive(src_dir: String, dst_dir: String) -> Error:
	var mk_err := DirAccess.make_dir_recursive_absolute(dst_dir)
	if mk_err != OK:
		return mk_err
	var dir := DirAccess.open(src_dir)
	if dir == null:
		return ERR_CANT_OPEN
	dir.list_dir_begin()
	while true:
		var entry := dir.get_next()
		if entry.is_empty():
			break
		if entry == "." or entry == ".." or entry == ".git" or entry == ".godot":
			continue
		var src_path := src_dir.path_join(entry)
		var dst_path := dst_dir.path_join(entry)
		if dir.current_is_dir():
			var sub_err := copy_dir_recursive(src_path, dst_path)
			if sub_err != OK:
				dir.list_dir_end()
				return sub_err
		else:
			var cp_err := DirAccess.copy_absolute(src_path, dst_path)
			if cp_err != OK:
				dir.list_dir_end()
				return cp_err
	dir.list_dir_end()
	return OK


static func remove_dir_recursive(dir_path: String) -> void:
	if not DirAccess.dir_exists_absolute(dir_path):
		return
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return
	dir.list_dir_begin()
	while true:
		var entry := dir.get_next()
		if entry.is_empty():
			break
		if entry == "." or entry == "..":
			continue
		var full := dir_path.path_join(entry)
		if dir.current_is_dir():
			remove_dir_recursive(full)
		else:
			DirAccess.remove_absolute(full)
	dir.list_dir_end()
	DirAccess.remove_absolute(dir_path)


static func _sanitize_rel_path(raw: String) -> String:
	var p := raw.strip_edges().replace("\\", "/")
	while p.begins_with("./"):
		p = p.trim_prefix("./")
	p = p.trim_prefix("/")
	while p.ends_with("/"):
		p = p.trim_suffix("/")
	if p.is_empty() or p.is_absolute_path():
		return ""
	for seg in p.split("/"):
		if seg == ".." or seg == "." or seg.is_empty():
			return ""
	return p
