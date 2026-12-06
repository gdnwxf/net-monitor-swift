# Net Monitor（Swift 版）

macOS 网络时延监控悬浮窗，从 Python/PySide6 版（`net-monitor`）重写而来：全部用 Swift + AppKit 实现，无第三方依赖，探测历史用系统 `libsqlite3`。

功能与 Python 版一致：按固定间隔探测多个地址，悬浮窗显示时延与状态色，可折叠成单行轮播、展开列表、菜单栏常驻；额外显示每个目标当前实际走的代理线路（通过 mihomo external-controller 查询）。

## 环境与构建

需要 macOS 14+ 与 Xcode Command Line Tools（提供 `swift` / `iconutil` / `codesign`），不需要 Xcode 与任何第三方包：

```bash
cd net-monitor-swift
swift build -c release          # 编译
swift run -c release            # 直接跑（源码模式，配置写在当前目录）
NET_MONITOR_CONFIG=/path/to/config.json swift run -c release   # 指定配置文件
.build/release/net-monitor --check                            # 不开窗口跑一轮探测，命令行验证
```

打应用包：

```bash
./scripts/build-app.sh
```

脚本编译 release、生成 `build/AppIcon.icns`、组装 `dist/Net Monitor.app`、ad-hoc 签名，并输出 `dist/net-monitor-swift-<版本>-macos-<架构>.zip`。版本号来自仓库根目录的 `VERSION` 文件。

## 运行方式与配置文件位置

| 运行方式 | 配置目录 |
|----------|----------|
| 应用包（`.app`） | `~/Library/Application Support/net-monitor/`（`config.json`、`history.db`） |
| `swift run` / 直接跑二进制 | 当前工作目录 |
| 设置 `NET_MONITOR_CONFIG` | 以该环境变量指向的文件为准 |

仓库不跟踪个人配置 `config.json`；首次启动若文件不存在会按默认值生成，也可以先复制模板：`cp config.json.example config.json`。修改后从菜单栏菜单或悬浮窗右键菜单选「重载配置」生效，无需重启。

## 配置项

| 配置项 | 默认值 | 说明 |
|--------|--------|------|
| `interval_seconds` | `3` | 探测间隔（秒），上一轮结束后再等待该时长 |
| `timeout_seconds` | `5` | 单次请求的连接/读取超时（秒） |
| `cycle_seconds` | `2` | 折叠后循环切换分类的间隔（秒） |
| `history_hours` | `2` | 探测历史保留时长（小时），超期记录自动删除 |
| `good_ms` | `150` | 时延 ≤ 该值为绿色 |
| `warn_ms` | `400` | 时延 ≤ 该值为黄色，超过为红色 |
| `verify_tls` | `true` | 是否校验 HTTPS 证书；内网自签证书可设为 `false` |
| `trust_env` | `true` | 为 `true` 时按 `HTTP_PROXY`/`HTTPS_PROXY`/`ALL_PROXY` 环境变量设置代理，否则不走代理 |
| `always_on_top` | `true` | 悬浮窗是否置顶 |
| `opacity` | `0.94` | 窗口不透明度，范围 0.2–1 |
| `mihomo_socket` | `""` | mihomo API 的 unix socket；留空自动探测 `external-controller-unix` |
| `mihomo_api` | `""` | mihomo API 的 TCP 地址（如 `http://127.0.0.1:9097`）；留空不启用 |
| `mihomo_secret` | `""` | TCP 通道的 API secret，无密钥留空 |
| `targets` | 见 `config.json.example` | 目标数组，每项含 `name`（唯一）与 `url`（http/https） |

默认目标是 `xxx.com` 占位地址，首次启动后请改成自己的内网 / 外网 / 跳板机地址。配置校验失败（未知配置项、URL 非 http/https、名称为空或重复、阈值倒置、类型不符等）会弹窗提示并保留当前配置。

## 界面与交互

- **展开列表**：每个目标两行——时延与状态色，以及实际线路（过长省略，悬停看完整地址、结果与线路）。
- **折叠为单行**：按 `cycle_seconds` 循环显示各目标时延；点 `▼` 展开。
- **拖动**：按住窗口空白处移动，位置记入 `UserDefaults`。
- **菜单栏图标**：颜色反映整体最差状态，点击弹出菜单（显示/隐藏悬浮窗、立即检测、重载配置、打开配置文件、退出）。
- **隐藏**：点 `×` 隐藏到菜单栏，再次显示会立刻触发一次探测。

时延为发出请求到收到响应头的耗时（毫秒），包含 DNS、TCP 与 TLS 握手，不读取响应体；任意 HTTP 状态码都算「可达」，非 2xx 的状态码在悬停提示中显示。

线路查询：探测请求保持连接期间查询 mihomo 的 `/connections`，按主机匹配该连接实际使用的链路。macOS 上走 `external-controller-unix`（留空 `mihomo_socket` 时自动探测 `/var/run/clash-verge-service/users/<uid>/verge-mihomo.sock` 与 `$TMPDIR/verge-mihomo.sock`），也可配置 `mihomo_api` 走 TCP。未运行 Clash Verge 或拿不到连接时显示「—」。

## 历史记录

每轮探测结果写入 SQLite（`history.db`，与 `config.json` 同目录），包含时间、分类、URL、是否成功、时延与结果详情；启动、重载配置及每轮写入时删除超过 `history_hours` 的记录。当前版本仅记录，不在界面展示历史。

## 命令行参数

| 参数 | 作用 |
|------|------|
| `--check` | 不开窗口跑一轮探测并写入历史，打印每个目标的结果；有任一目标可达则为 0 |
| `--version` | 打印应用包内版本号（源码运行时为 `0.0.0`） |
| `--make-icns <path>` | 生成 .icns 图标（打包脚本用） |
| `--ui-smoke` | 构建悬浮窗并跑 UI 断言（尺寸/层级/透明度/文案/轮播/重载/隐藏），不需截图权限 |

## 自测

```bash
./scripts/self-test.sh
```

会自动完成：release 构建、CLI 与默认配置生成、配置校验矩阵（10 种非法配置的报错文案）、超时映射、自签证书 `verify_tls` 开关、`trust_env` 代理开关（静默代理 → 超时/直连成功）、历史超期清理、`--ui-smoke` 的 16 项 UI 断言（尺寸/层级/透明度/文案/轮播/重载/隐藏）、应用包（Info.plist、`LSUIElement`、图标、codesign、zip 完整性、体积）、以及用 `CGWindowList` 确认悬浮窗真实上屏（owner、宽 280、layer=3）。全部通过时退出码 0。

单独跑某个断言：

```bash
.build/release/net-monitor --ui-smoke              # UI 断言，无需截图权限
swift scripts/window-probe.swift                    # 列出本应用的可见窗口
.build/release/net-monitor --check                  # 跑一轮探测并打印结果
UI_SNAPSHOT=/tmp/ui .build/release/net-monitor --ui-smoke   # 另存展开/折叠快照：/tmp/ui-expanded、/tmp/ui-compact
```

外观可用 `UI_SNAPSHOT` 快照离线检查（不需要屏幕录制权限）；未覆盖：菜单栏菜单与鼠标拖拽的交互（需人工点）、Intel/Universal 架构打包。

## 与 Python 版差异

- 不再有 Dock 图标：以 `.accessory` 方式常驻菜单栏（`LSUIElement`）。
- 隐藏到菜单栏时不做系统通知（Python 版有一次性提示），避免申请通知权限。
- `trust_env` 语义：`true` 时按 `HTTP_PROXY`/`HTTPS_PROXY`/`ALL_PROXY` 环境变量配置 `URLSession` 代理；`false` 时显式禁用代理（不读系统代理设置）。
- 代理与 TLS 校验通过 `URLSessionConfiguration`/`URLSessionDelegate` 实现，`verify_tls: false` 时接受任意服务端证书。

## 常见问题

1. **时延持续失败**：确认网络可达；走代理时保持 `trust_env: true` 并导出代理环境变量（`.app` 可用 `open -a "Net Monitor" --env HTTPS_PROXY=http://127.0.0.1:7890`）。
2. **HTTPS 报证书错误**：内网自签证书可临时 `verify_tls: false`。
3. **线路恒为「—」**：确认 Clash Verge Rev 在跑，且 `external-controller-unix` 的 socket 可见；或在配置里填 `mihomo_socket` / `mihomo_api`。
4. **应用打不开**：未签名包首次启动需在「系统设置 → 隐私与安全性」放行，或右键 → 打开。
5. **配置改了不生效**：确认改的是「打开配置文件」指向的文件，再点「重载配置」。
