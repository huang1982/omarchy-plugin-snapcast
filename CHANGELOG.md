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
