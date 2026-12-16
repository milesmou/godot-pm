# godot-pm

UPM 风格的纯编辑器内 Godot 4 包管理器。业务工程只需内置 `addons/godot-pm/` 并在 `packages/` 目录放一份 `packages.json`，团队成员克隆工程后直接用 Godot 打开即可自动拉取依赖插件、启用插件并完成重载。

## 特性

- **打开工程自动同步**：编辑器启动时检测 `packages/packages.json` / `packages/packages-lock.json` 与本机状态，缺失或变更时自动在后台拉取到 `res://addons/`，刷新文件系统、自动启用插件，并按配置自动重启编辑器以加载新增脚本、Autoload 与 GDExtension（带失败指纹保护，避免断网时死循环）。
- **声明式清单 + 锁文件**：
  - `res://packages/packages.json`：声明依赖（支持 `git` + `branch`/`tag`/`commit`、`local` 本地路径、`include` 子目录裁剪、`auto_enable`）与启动同步选项，提交至 Git。
  - `res://packages/packages-lock.json`：锁定精确 commit 与传递依赖，保证构建可复现，提交至 Git。
  - `res://packages/packages.local.json`：本机联调覆盖（类似 UPM `file:`），将任意依赖临时指向本机路径而不污染 `packages-lock.json`，加入 `.gitignore`。
- **传递依赖**：自动递归解析被拉取仓库中的 `packages/packages.json`（带循环依赖防护）。
- **编辑器内管理面板**：通过「Project → Tools → Package Manager (godot-pm)」打开，支持查看状态、同步、更新、添加/移除包及设置本地覆盖（界面随 Godot 编辑器语言自动切换中英文）。
- **GitHub 加速代理（可选）**：支持在面板勾选 **GitHub Proxy**（默认 `https://gh-proxy.com/`，保存在本机 `packages/packages.local.json`）或在 `packages/packages.json` 中配置 `"github_proxy": "https://gh-proxy.com/"`；仅对 `https://github.com/...` 生效，不污染锁文件，若私有仓库经代理拉取失败会自动回退直连 GitHub。
- **零污染与导出隔离**：Git 缓存与同步状态统一存放在 `.godot/godot-pm/`；声明 `export_layout="standard"` 与 `editor_exclude`，并自带 `EditorExportPlugin` 兜底，导出游戏时自动排除 `addons/godot-pm/` 及 `packages/packages*.json`。

## 快速开始

1. 在 Godot 编辑器「素材库（AssetLib）」搜索并安装 **`godot-pm`**（或下载本仓库 `v1.0.0` Release 归档解压，仅包含 `addons/godot-pm/` 与 `LICENSE`），然后在「项目 → 项目设置 → 插件」中启用 `godot-pm`。
2. 在工程 `packages/` 目录创建 `packages.json`（或通过「Project → Tools → Package Manager (godot-pm)」点击「Init Manifest」）：

```json
{
	"schema_version": 1,
	"auto_sync_on_open": true,
	"auto_restart_on_sync": true,
	"dependencies": {
		"godot-minigame": {
			"git": "https://github.com/milesmou/godot-minigame.git",
			"branch": "main",
			"include": ["addons/godot-minigame"],
			"auto_enable": true
		},
		"build-tools": {
			"git": "https://github.com/milesmou/godot-toolkit.git",
			"tag": "v1.0.0",
			"include": ["addons/build-tools"],
			"auto_enable": true
		}
	}
}
```

3. 在业务工程 `.gitignore` 中忽略由 `godot-pm` 安装的外部插件目录及 `packages/packages.local.json`（保留 `addons/godot-pm/`、`packages/packages.json` 和 `packages/packages-lock.json`）。

## 运行测试

```powershell
godot --headless --path . -s res://test/godot_pm_test.gd
```
