# Snapcast Push

Omarchy 状态栏小组件：把桌面声音（整个系统，或只挑一个应用）推到 [Snapcast](https://github.com/badaix/snapcast) 服务器的 TCP 音源，实现多房间同步播放。

左键开始/停止，右键开面板选音源，中键打开 Snapweb。

| | |
|---|---|
| 插件 id | `huang.snapcast` |
| 类型 | bar widget（`bar-widget`） |
| 依赖 | PipeWire（`parec` / `pw-record`）、`socat`、`curl`、`jq`、`avahi`（可选，仅自动发现）、`wl-clipboard`（可选，仅复制配置）、Omarchy shell |
| 许可 | MIT |

## 谁写的代码

**AI 写的**。这个插件的全部代码由 AI 编码助手（pi）在 huang 的需求与逐项验收下完成：huang 提出"状态栏一键把桌面声音推到 Snapcast"的想法，并负责测试、指出问题、决定合并。没有复制任何上游插件代码。

## 界面

状态栏右侧一个图标：

- 未推送 `󱜡` / 推送中 `󱜠`，每 2 秒查一次 `systemctl --user is-active snapcast-push.service` 刷新状态
- **左键** 开始 / 停止推送
- **右键** 打开面板
- **中键** 打开 Snapweb（`http://<host>:<webPort>/`）

面板是键盘驱动的列表（`↑`/`↓` 移动、`Enter` 选择、`Esc` 关闭、`s` 快速开始/停止）：

```
Snapcast 音源
  整个系统声音          ← 推 @DEFAULT_MONITOR@
  YouTube Music         ← 推单个应用（PipeWire 里所有可录的播放流）
  配置服务器
当前推送：整个系统声音
```

选"整个系统声音"用 `parec -d @DEFAULT_MONITOR@`，选某个应用用 `pw-record --target <节点名>`。选完立即生效并写入配置。

## 服务器配置

面板 →「配置服务器」里可以：

1. 直接填 **服务器地址** 和 **TCP 音源端口**（默认 5532），保存后写入 `~/.config/snapcast-push.env` 并重启推送服务
2. 点「自动发现服务器」——用 `avahi-browse` 找局域网里的 `_snapcast._tcp`，再对每台机器请求 `Server.GetStatus`（先试 Snapweb 的 `http://<ip>:1780/jsonrpc`，失败则退回 `socat TCP:<ip>:1705`），列出所有带 TCP 音源的服务器，点一下就连上
3. 找不到 TCP 音源时，面板会直接给出服务端该加的配置，按 `c` 复制到剪贴板

服务端 `/etc/snapserver.conf` 需要一段 `[stream]`（面板里复制的就是这段）：

```ini
[stream]
source = tcp://0.0.0.0:5532?name=Desktop&sampleformat=48000:16:2&codec=flac&chunk_ms=20
```

改完 `systemctl restart snapserver`。注意这里是 `0.0.0.0`（snapserver 要监听），不是 `127.0.0.1`。

## 安装

**A. 从 git 仓库装（推荐）**

```bash
omarchy plugin add https://github.com/huang1982/omarchy-plugin-snapcast --enable
```

**B. 手动放到插件目录**

从 GitHub 页面 Code → Download ZIP 下载，解压后把目录放到
`~/.config/omarchy/plugins/huang.snapcast`，然后：

```bash
omarchy plugin enable huang.snapcast
```

**C. 依赖**（Arch，需要管理员权限）

```bash
pacman -S --needed socat jq avahi
# curl、pipewire、wl-clipboard 一般已装
```

插件本身不提权，也不需要 root：只有这一步装系统包需要管理员权限。

`avahi` 只影响"自动发现"，不装也能手动填地址。

**D. 建用户级服务**（必须，插件只是启停它）

```bash
mkdir -p ~/.config/systemd/user
cp ~/.config/omarchy/plugins/huang.snapcast/systemd/snapcast-push.service \
   ~/.config/systemd/user/
systemctl --user daemon-reload
```

不用 `enable`——点状态栏图标就是 start，再点就是 stop。

## 写入与重启的顺序

改配置时先原子写入 `~/.config/snapcast-push.env`（临时文件 + `mv`），写成功
才重启服务；写失败不重启、也不会显示“已保存”，服务继续用原来的配置。
重启失败会单独提示。`app` 模式没有目标节点时直接拒绝，不会退回去采集整个系统。

## 工作原理

```
parec @DEFAULT_MONITOR@  ┐
                         ├─ 48kHz / s16 / 2ch 裸 PCM ─ socat ─ TCP:<host>:5532 ─> snapserver
pw-record --target <app> ┘（pw-record 会先吐 24 字节 AU 头，用 tail -c +25 剥掉）
```

采样率、位深、声道写死为 48000:16:2，和上面服务端 `sampleformat` 对应。想改要同时改 `bin/snapcast-push` 和服务端配置。

## 权限边界

这个插件会碰的东西，全部是**用户级**的：

| 行为 | 触发条件 |
|---|---|
| `systemctl --user start/stop/restart snapcast-push.service` | 只有你点图标、或改了音源/服务器配置时 |
| 写 `~/.config/snapcast-push.env` | 保存服务器配置时 |
| `omarchy-bar set huang.snapcast <键> <值>` | 保存配置 / 选音源时（把设置写进 shell.json） |
| 读 `Server.GetStatus` | 只有你点「自动发现服务器」时，且只发往局域网 `_snapcast._tcp` 广播出来的地址 |

不需要 root，不需要任何提权（polkit 也不用），不联网下载任何东西，没有自更新。

## 已知限制

- 一次只推一路（`allowMultiple: false`）
- 只连 **TCP 音源**（`tcp://`）；Pipe/ALSA/文件音源不在范围内
- 固定 48kHz/16bit/立体声，不做重采样
- 不实现 Snapcast 控制协议：音量、分组、延迟补偿请用 Snapweb 或 `snapclient`
- 应用音源列表来自 PipeWire 里当前正在播放的流；应用没出声就不会出现

## 卸载

```bash
systemctl --user stop snapcast-push.service
rm -f ~/.config/systemd/user/snapcast-push.service ~/.config/snapcast-push.env
omarchy plugin remove huang.snapcast
```

## 许可

MIT，见 [LICENSE](LICENSE)。
