@tool
extends RefCounted
## Dependency graph resolver supporting direct + transitive packages.json and local overrides.

const PmManifest = preload("pm_manifest.gd")
const PmGit = preload("pm_git.gd")


static func resolve_all(
	project_root: String,
	manifest: Dictionary,
	local_overrides: Dictionary,
	lockfile: Dictionary,
	options: Dictionary = {},
) -> Dictionary:
	var update_all := bool(options.get("update_all", false))
	var update_packages: Array = options.get("update_packages", [])
	var github_proxy := str(options.get("github_proxy", PmManifest.get_effective_github_proxy(project_root)))
	var log_lines: Array[String] = []

	var direct_deps: Dictionary = manifest.get("dependencies", {})
	var locked_pkgs: Dictionary = lockfile.get("packages", {})
	var cache_root := PmManifest.cache_dir(project_root)

	var resolved := {}
	var queue: Array[Dictionary] = []
	var direct_names := direct_deps.keys()
	direct_names.sort()
	for pkg_name in direct_names:
		queue.append({
			"name": str(pkg_name),
			"spec": direct_deps[pkg_name],
			"direct": true,
			"requested_by": "root",
		})

	var idx := 0
	while idx < queue.size():
		var item: Dictionary = queue[idx]
		idx += 1
		var pkg_name: String = item["name"]
		if resolved.has(pkg_name):
			# Root / earlier declaration wins; record parent relationship only.
			continue

		var base_spec: Dictionary = item["spec"]
		var is_local_override := local_overrides.has(pkg_name)
		var effective_spec: Dictionary = base_spec.duplicate(true)
		if is_local_override:
			var ov: Dictionary = local_overrides[pkg_name]
			effective_spec["local"] = ov.get("local", "")
			if ov.has("include"):
				effective_spec["include"] = ov["include"]

		var locked_entry: Dictionary = locked_pkgs.get(pkg_name, {}) if locked_pkgs.get(pkg_name) is Dictionary else {}
		var force_update := update_all or update_packages.has(pkg_name)

		var fetch_res := _fetch_package(
			project_root,
			cache_root,
			pkg_name,
			effective_spec,
			locked_entry,
			not force_update,
			github_proxy,
			log_lines,
		)
		if not fetch_res["ok"]:
			return {
				"ok": false,
				"error": fetch_res["error"],
				"packages": resolved,
				"logs": log_lines,
			}

		var src_dir: String = fetch_res["source_dir"]
		var inc_res := PmGit.resolve_include_paths(
			src_dir,
			effective_spec.get("include", []),
			pkg_name,
		)
		if not inc_res["ok"]:
			return {
				"ok": false,
				"error": inc_res["error"],
				"packages": resolved,
				"logs": log_lines,
			}

		# Discover transitive dependencies from package repo's packages.json (if present).
		var transitive_names: Array[String] = []
		var sub_manifest_path := PmManifest.manifest_path(src_dir)
		if FileAccess.file_exists(sub_manifest_path):
			var sub_manifest := PmManifest.load_manifest(src_dir)
			var sub_deps: Dictionary = sub_manifest.get("dependencies", {})
			var sub_keys := sub_deps.keys()
			sub_keys.sort()
			for sub_name in sub_keys:
				var sub_name_str := str(sub_name)
				if sub_name_str == pkg_name:
					continue
				transitive_names.append(sub_name_str)
				if not resolved.has(sub_name_str) and not direct_deps.has(sub_name_str):
					queue.append({
						"name": sub_name_str,
						"spec": sub_deps[sub_name],
						"direct": false,
						"requested_by": pkg_name,
					})

		resolved[pkg_name] = {
			"name": pkg_name,
			"direct": bool(item["direct"]),
			"requested_by": str(item["requested_by"]),
			"source": fetch_res["source"],
			"source_dir": src_dir,
			"is_local_override": is_local_override,
			"git": str(effective_spec.get("git", "")),
			"local": str(effective_spec.get("local", "")),
			"ref_type": str(fetch_res.get("ref_type", "")),
			"ref": str(fetch_res.get("ref", "")),
			"commit": str(fetch_res.get("commit", "")),
			"include": inc_res["paths"],
			"auto_enable": bool(effective_spec.get("auto_enable", true)),
			"dependencies": transitive_names,
		}

	return {
		"ok": true,
		"packages": resolved,
		"logs": log_lines,
	}


static func _fetch_package(
	project_root: String,
	cache_root: String,
	pkg_name: String,
	spec: Dictionary,
	locked_entry: Dictionary,
	prefer_locked: bool,
	github_proxy: String,
	log_lines: Array[String],
) -> Dictionary:
	if spec.has("local") and not str(spec["local"]).is_empty():
		var local_dir := PmGit.resolve_local_source_dir(project_root, str(spec["local"]))
		if not DirAccess.dir_exists_absolute(local_dir):
			return {"ok": false, "error": "Local package directory not found for '%s': %s" % [pkg_name, local_dir]}
		log_lines.append("[local] %s <- %s" % [pkg_name, local_dir])
		return {
			"ok": true,
			"source": "local",
			"source_dir": local_dir,
			"ref_type": "local",
			"ref": str(spec["local"]),
			"commit": "",
		}

	var git_url := str(spec.get("git", "")).strip_edges()
	if git_url.is_empty():
		return {"ok": false, "error": "Package '%s' has neither 'git' nor 'local' source" % pkg_name}

	var ref_info := PmManifest.get_ref_info(spec)
	var ref_type: String = ref_info["type"]
	var ref_val: String = ref_info["value"]

	# Only reuse locked commit if git URL and requested ref still match the lockfile.
	var locked_commit := ""
	if prefer_locked and not locked_entry.is_empty():
		if str(locked_entry.get("git", "")) == git_url \
			and str(locked_entry.get("ref_type", "")) == ref_type \
			and str(locked_entry.get("ref", "")) == ref_val:
			locked_commit = str(locked_entry.get("commit", ""))

	var label := locked_commit.substr(0, 8) if not locked_commit.is_empty() else (ref_val if not ref_val.is_empty() else "HEAD")
	var proxied := PmGit.apply_github_proxy(git_url, github_proxy)
	if proxied != git_url:
		log_lines.append("[git] %s (%s @ %s via %s)" % [pkg_name, git_url, label, github_proxy])
	else:
		log_lines.append("[git] %s (%s @ %s)" % [pkg_name, git_url, label])

	var co := PmGit.ensure_git_checkout(
		cache_root,
		git_url,
		ref_type,
		ref_val,
		locked_commit,
		prefer_locked and not locked_commit.is_empty(),
		github_proxy,
	)
	if not co["ok"]:
		return co
	if bool(co.get("proxy_fallback", false)):
		log_lines.append("[proxy] %s proxy failed, fell back to direct GitHub URL" % pkg_name)

	return {
		"ok": true,
		"source": "git",
		"source_dir": co["repo_dir"],
		"ref_type": ref_type,
		"ref": ref_val,
		"commit": co["commit"],
	}
