@tool
extends RefCounted
## Lightweight automatic English/Chinese localization based on Godot Editor language.

static var _locale_override: String = ""

const EN := {
	"menu_item": "Package Manager (godot-pm)",
	"dialog_title": "Godot Package Manager (godot-pm)",
	"btn_close": "Close",
	"btn_init": "Init Manifest",
	"btn_sync": "Sync",
	"btn_update_all": "Update All",
	"btn_add": "+ Add Package",
	"btn_refresh": "Refresh",
	"btn_restart": "Restart Editor",
	"btn_pkg_update": "Update Package",
	"btn_pkg_remove": "Remove",
	"btn_pkg_override": "Local Override...",
	"btn_pkg_clear_override": "Clear Override",
	"col_package": "Package",
	"col_ref": "Ref / Source",
	"col_status": "Status",
	"label_log": "Sync Log",
	"status_no_manifest": "No packages/packages.json found. Click 'Init Manifest' or '+ Add Package' to get started.",
	"status_sync_required": "Sync required (%d change(s))",
	"status_up_to_date": "All dependencies up to date (%d package(s))",
	"status_syncing": "Syncing dependencies, please wait...",
	"status_sync_failed": "Sync failed. See log below.",
	"detail_empty": "[color=gray]Select a package on the left to inspect its details.[/color]",
	"detail_type": "Type: %s",
	"detail_type_direct": "Direct",
	"detail_type_transitive": "Transitive (via %s)",
	"detail_status": "Status: %s",
	"detail_override": "Local Override: [color=#f0c674]%s[/color]",
	"detail_git": "Git: %s",
	"detail_ref": "Ref: %s (%s)",
	"detail_commit": "Locked Commit: %s",
	"detail_local": "Local Path: %s",
	"detail_include": "Include: %s",
	"detail_installed": "Installed Paths: %s",
	"detail_deps": "Dependencies: %s",
	"add_title": "Add Package Dependency",
	"add_ok": "Add & Sync",
	"add_name": "Package Name (kebab-case):",
	"add_source_type": "Source Type:",
	"add_source_git": "Git Repository",
	"add_source_local": "Local Path (local)",
	"add_source_url": "Git URL / Local Path:",
	"add_ref": "Git Ref:",
	"add_include": "Include Paths (comma-separated, optional):",
	"add_auto_enable": "Auto Enable:",
	"add_auto_enable_cb": "Enable installed plugins automatically in project.godot",
	"override_title": "Set Local Override (packages/packages.local.json)",
	"override_ok": "Save & Sync",
	"override_hint": "Enter a local repository path (relative to project root or absolute). Does not modify packages/packages-lock.json:",
	"pkg_status_installed": "Installed",
	"pkg_status_missing": "Missing",
	"pkg_status_outdated": "Needs Sync",
	"pkg_status_local_override": "Local Override",
	"pkg_status_local": "Local",
	"pkg_status_locked_only": "Locked Only",
	"log_startup_sync": "[godot-pm] Missing or updated dependencies detected. Starting automatic sync...",
	"log_created_manifest": "[godot-pm] Created res://packages/packages.json",
	"log_create_manifest_failed": "[error] Failed to create packages/packages.json (%d)",
	"log_empty_fields": "[warn] Package name and source URL/path cannot be empty.",
	"log_added_dep": "[godot-pm] Added dependency: %s",
	"log_removed_dep": "[godot-pm] Removed dependency from manifest: %s",
	"log_updated_override": "[godot-pm] Updated local override: %s",
	"log_cleared_override": "[godot-pm] Cleared local override: %s",
	"log_sync_failed": "[error] Sync failed: %s",
	"log_enabled_plugin": "[enable] Enabled plugin: %s",
	"log_sync_complete": "[godot-pm] Sync complete.",
	"log_already_up_to_date": "[godot-pm] All dependencies are up to date.",
	"log_restarting": "[godot-pm] Dependencies installed. Restarting editor to load scripts/Autoloads/GDExtensions...",
	"warn_skip_retry": "[godot-pm] Previous auto-sync failed; skipping automatic retry. Open 'Project -> Tools -> %s' to retry manually.",
	"proxy_checkbox": "GitHub Proxy:",
	"proxy_enabled": "[godot-pm] GitHub proxy enabled: %s",
	"proxy_disabled": "[godot-pm] GitHub proxy disabled.",
}

const ZH := {
	"menu_item": "包管理器 (godot-pm)",
	"dialog_title": "Godot 包管理器 (godot-pm)",
	"btn_close": "关闭",
	"btn_init": "初始化清单",
	"btn_sync": "同步 (Sync)",
	"btn_update_all": "全部更新",
	"btn_add": "+ 添加包",
	"btn_refresh": "刷新",
	"btn_restart": "重启编辑器",
	"btn_pkg_update": "更新此包",
	"btn_pkg_remove": "移除",
	"btn_pkg_override": "本地覆盖...",
	"btn_pkg_clear_override": "清除覆盖",
	"col_package": "包名",
	"col_ref": "版本 / 来源",
	"col_status": "状态",
	"label_log": "同步日志",
	"status_no_manifest": "当前工程尚未创建 packages/packages.json，点击“初始化清单”或“+ 添加包”开始。",
	"status_sync_required": "需要同步（%d 项变更）",
	"status_up_to_date": "所有依赖已是最新（共 %d 个包）",
	"status_syncing": "正在同步依赖，请稍候...",
	"status_sync_failed": "同步失败，请查看下方日志。",
	"detail_empty": "[color=gray]在左侧选择一个包查看详情。[/color]",
	"detail_type": "类型: %s",
	"detail_type_direct": "直接依赖",
	"detail_type_transitive": "传递依赖 (由 %s 引入)",
	"detail_status": "状态: %s",
	"detail_override": "本地覆盖: [color=#f0c674]%s[/color]",
	"detail_git": "Git: %s",
	"detail_ref": "引用: %s (%s)",
	"detail_commit": "锁定 Commit: %s",
	"detail_local": "本地路径: %s",
	"detail_include": "Include: %s",
	"detail_installed": "已安装路径: %s",
	"detail_deps": "子依赖: %s",
	"add_title": "添加依赖包",
	"add_ok": "添加并同步",
	"add_name": "包名 (kebab-case):",
	"add_source_type": "来源类型:",
	"add_source_git": "Git 仓库",
	"add_source_local": "本地路径 (local)",
	"add_source_url": "Git URL / 本地路径:",
	"add_ref": "版本引用 (Git):",
	"add_include": "Include 子目录 (逗号分隔，留空自动识别):",
	"add_auto_enable": "自动启用插件:",
	"add_auto_enable_cb": "安装后自动在 project.godot 中启用",
	"override_title": "设置本地联调覆盖 (packages/packages.local.json)",
	"override_ok": "保存并同步",
	"override_hint": "输入本机仓库路径（相对工程目录或绝对路径，不会修改 packages/packages-lock.json）：",
	"pkg_status_installed": "已安装",
	"pkg_status_missing": "未安装",
	"pkg_status_outdated": "待同步",
	"pkg_status_local_override": "本地覆盖",
	"pkg_status_local": "本地包",
	"pkg_status_locked_only": "仅在锁文件",
	"log_startup_sync": "[godot-pm] 检测到依赖缺失或变更，正在自动同步...",
	"log_created_manifest": "[godot-pm] 已创建 res://packages/packages.json",
	"log_create_manifest_failed": "[error] 创建 packages/packages.json 失败 (%d)",
	"log_empty_fields": "[warn] 包名和来源地址不能为空。",
	"log_added_dep": "[godot-pm] 已添加依赖: %s",
	"log_removed_dep": "[godot-pm] 已从清单移除: %s",
	"log_updated_override": "[godot-pm] 已更新本地覆盖: %s",
	"log_cleared_override": "[godot-pm] 已清除本地覆盖: %s",
	"log_sync_failed": "[error] 同步失败: %s",
	"log_enabled_plugin": "[enable] 已启用插件: %s",
	"log_sync_complete": "[godot-pm] 同步完成。",
	"log_already_up_to_date": "[godot-pm] 所有依赖已是最新。",
	"log_restarting": "[godot-pm] 依赖已安装，正在重启编辑器以加载脚本/Autoload/GDExtension...",
	"warn_skip_retry": "[godot-pm] 上次自动同步失败，已跳过自动重试；请通过“项目 -> 工具 -> %s”手动重试。",
	"proxy_checkbox": "GitHub 加速代理:",
	"proxy_enabled": "[godot-pm] 已启用 GitHub 加速代理: %s",
	"proxy_disabled": "[godot-pm] 已关闭 GitHub 加速代理。",
}


static func set_locale_override(locale: String) -> void:
	_locale_override = locale.strip_edges()


static func get_editor_locale() -> String:
	if not _locale_override.is_empty():
		return _locale_override
	var lang := ""
	if Engine.is_editor_hint():
		var settings := EditorInterface.get_editor_settings()
		if settings != null and settings.has_setting("interface/editor/editor_language"):
			lang = str(settings.get_setting("interface/editor/editor_language")).strip_edges()
	if lang.is_empty() or lang == "auto":
		if TranslationServer.has_method("get_tool_locale"):
			lang = str(TranslationServer.call("get_tool_locale")).strip_edges()
		if lang.is_empty():
			lang = OS.get_locale()
	return lang


static func is_chinese() -> bool:
	return get_editor_locale().to_lower().begins_with("zh")


static func t(key: String, args: Array = []) -> String:
	var table: Dictionary = ZH if is_chinese() else EN
	var text := str(table.get(key, EN.get(key, key)))
	if args.is_empty():
		return text
	return text % args
