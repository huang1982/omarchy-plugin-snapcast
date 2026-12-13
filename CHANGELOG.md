## 1.0.3 — 2026-12-12

配置门禁抽成一个可测的纯函数，行为不变。

### 变更

- 新增 `Gate.js`：`startGate(state)` 返回 `wait` / `reapply` / `start`，
  `Panel.qml` 的 `toggle()` 按它决定是挂起、先重写配置，还是直接启动。
  决策不再埋在 QML 的嵌套 `if` 里，可以脱离正在运行的 shell 断言。
- `tests/run-tests.sh` 新增门禁用例：写飞行中不许启动、上次写失败必须先重写、
  干净状态直接启动、空状态直接启动（共 23 项）。

## 1.0.2 — 2026-12-12

市场 review 第二轮（issue #18059）的最后一条 Medium：Start 也要过配置门禁。

### 修复

- `toggle()` 启动前先看配置状态：写操作还在飞（`configureProc.running` /
  `configurePending` / 两次 `omarchy-bar set`）就先挂起，写成功后在
  `configureProc.onExited` 里接着启动；上一次写失败（`configDirty`）则先重写配置，
  成功才启动。原来 Start 会直接 `systemctl start`，于是可能按旧音源/旧目标推流。
- 写失败时清掉待启动标记并报 `config.writeFailed`，不会假装启动成功。
- **Stop 不受任何门禁影响**，随时可停。
- 新增 i18n `config.waiting`（等待中的提示）。

## 1.0.1 — 2026-12-12

市场 review（issue #18059）的两条 Medium 修复。

### 修复

- **先写配置，再重启服务**：写入与重启串成一步。写入失败不再重启、不再显示
  “已保存”，服务继续用原来的配置；重启失败单独提示（`config.writeFailed` /
  `config.restartFailed`）。
- **配置原子写入**：临时文件 + `mv`，服务不会读到半个 env 文件。
- **`app` 模式拒绝空目标**：以前会静默退回采集整个系统，现在 `start` 直接
  `exit 2`，`configure` 也不允许保存这种组合。
- **自动发现加上边界**：每次回复最多 256 KiB、最多探测 16 个候选、整轮最多
  12 秒（以前对局域网回来的数据没有任何上限）。

### 测试

- 新增 `tests/run-tests.sh`：18 项离线检查，stub 掉 avahi/curl/音频工具，覆盖
  候选上限、字节上限、时间上限、原子写入、空目标拒绝、app/system 采集分支。

# Changelog

## 1.0.0

首个公开版本。

- 状态栏图标：左键开始/停止推送，右键开面板，中键打开 Snapweb，每 2 秒同步 `systemctl --user is-active snapcast-push.service`
- 音源：整个系统声音（`parec -d @DEFAULT_MONITOR@`）或单个应用（`pw-record --target`，剥掉 24 字节 AU 头）
- 输出：48kHz / s16 / 2ch 裸 PCM，经 `socat` 推到 `TCP:<host>:5532`
- 服务器配置：面板内改地址/端口、`avahi-browse` + `Server.GetStatus` 自动发现、一键复制服务端 `[stream]` 配置
- 配置持久化：`~/.config/snapcast-push.env` 存推送参数，`omarchy-bar set huang.snapcast …` 存面板设置
- 汉化：简体中文、繁体中文、英文三套文案（`i18n/`）
- 发布前清理：默认服务器地址改为 `127.0.0.1`，仓库内不含任何真实 IP

代码由 AI 编码助手（pi）在 huang 的需求与验收下编写。
