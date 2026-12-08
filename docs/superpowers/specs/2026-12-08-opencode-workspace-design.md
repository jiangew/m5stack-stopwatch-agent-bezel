# OpenCode 工作区设计（替换 SUPER）

日期：2026-12-08（Asia/Shanghai）。状态：设计稿。尚未修改固件、Companion、通知适配器或设备。

## 1. 用户决定与范围

- 第四屏由 SUPER（super.engineering）改为 OpenCode，四屏循环变为
  **Home → Codex → DSH → OpenCode → Home**。
- 彻底改名为 `opencode`：手表与 Companion 之间的线协议、固件枚举、Companion、
  测试，以及描述现状的文档全部更名。SUPER 的应用档案、命令路由、快捷键序列、
  通知采集器与 OPEN 路由全部移除。历史 spec/plan 属于存档，保留不改写。
- 手势：上 = 上一个会话，下 = 下一个会话，右 = 切换右侧面板，左 = 回 Home，
  中键 = 启动/激活。沿用现有规则：应用就绪时立即可用，缺失或后台时等中键；
  失败不跳页。实体按键不启用。
- 通知：新增来源 `opencode`，移除 `super`。只读（`canDecide:false`）；
  阅读、关闭和 OPEN 都不改变原生授权状态。

## 2. 已核实事实

| 事实 | 来源 | 状态 |
| --- | --- | --- |
| 桌面版 bundle `ai.opencode.desktop`（2.4.5），CLI 2.2.0 | 本机只读检查 | 已核实 |
| 内置命令与默认快捷键（见下表） | 已安装应用包内 `out/renderer` 的命令注册代码 | 静态读取；按键能否送达前台进程未实测 |
| 注册了 `opencode://` scheme，主进程用 `open-url` 收集链接 | `Info.plist`、`out/main/index.js` | 入口已核实；URL 格式及能否直达会话未实测 |
| 会话路由形如 `/server/:serverKey/session/:id` | 渲染进程路由代码 | 静态读取 |
| 事件类型 `session.idle`、`permission.asked`、`permission.replied`、`session.status` 等；HTTP API 有 `/api/event` | 官方 V2 API 文档 | 文档核实；鉴权与流格式未实测 |
| 桌面版使用"自带的后台服务" | 官方 GUI 插件文档 | 未实测它与 CLI/TUI 共享后台服务的会话归属 |

OpenCode Desktop 2.4.5 内置的相关命令：

| 命令 ID | 默认快捷键 | 作用 |
| --- | --- | --- |
| `tab.prev` / `tab.next` | `Ctrl+Shift+Tab` / `Ctrl+Tab`（或 ⌘⌥←/→） | 在顶部会话标签页间循环 |
| `session.previous` / `session.next` | ⌥↑ / ⌥↓ | 上一个/下一个会话 |
| 右侧区域 `toggle` | ⌘⇧Y | 打开/关闭右侧面板区域 |
| `sidebar.toggle` | ⌘⇧B | 侧栏开关 |
| `tab.new` / `tab.close` | ⌘T / ⌘W | 新建/关闭标签页 |

未找到"在右侧面板标签之间循环"的内置命令带默认快捷键。

## 3. 手势映射

| 手势 | OpenCode 命令 | Companion 发送的按键 |
| --- | --- | --- |
| 上 | `session.previous` | ⌥↑ |
| 下 | `session.next` | ⌥↓ |
| 右 | 右侧区域 `toggle` | ⌘⇧Y |

- 上/下按会话列表移动（用户选择）。`tab.prev`/`tab.next`（⌃Tab / ⌃⇧Tab）是另一个
  候选，改为在顶部标签页间循环；两者都只是 Companion 里的一张映射表。
- 右滑是右侧面板区域的开关（用户选择）；在面板标签之间循环不在本次范围内。
- 按键只发给经 bundle 校验的前台 OpenCode 进程，不做全局注入。用户在
  Settings > Shortcuts 改过默认键位后固定按键会失效，与 SUPER/DSH 的已知限制相同。
- 导航不依赖 OpenCode 插件，因此不受其实验性插件 API 影响。

## 4. 协议变更（固件与 Companion 必须一起更新）

- 手表 → Companion：`host.workspace_navigation` 的 `params.workspace`
  由 `"super"` 改为 `"opencode"`。
- Companion → 手表：`host.workspace_mode` 的 `mode` 改为 `"opencode"`，
  `state` 仍为 `idle|opening|error`，`ttl_ms` 不变。
- 固件不再接受 `"super"`，Companion 不再发送。版本混用时第四屏进不去
  （手表留在 Home 或等待页），不会误操作其它应用。
- 通知：私有事件与 BLE 卡片的 `source`/`src` 接受 `opencode`、拒绝 `super`。
  持久队列里的旧 `super` 记录沿用 Hermes 退役的做法：加载时校验后移除，
  不影响其它来源的记录。

## 5. 各层改动

### 固件

- `WorkspaceMode`：`Mode::Super*`、`Command::Super*` 更名为 `Opencode*`
  （枚举序号不变），`isSuper` → `isOpenencode`，解析 `"opencode"`。
- `WorkspaceNavigation`：`Workspace::Super` → `Workspace::Opencode`。
- `SuperWorkspaceUi`：`Profile::Super` → `Profile::Opencode`，标题
  `OPENCODE`（需确认标题区宽度），方向标签 PREV / NEXT / PANEL / CYCLE。
- `TaskNotification*`：来源标签 `OpenCode`、`OpenCode task`、
  `OpenCode needs input`；来源校验改为 `opencode`。
- 宿主测试与原生预览场景同步更名。

### Companion

- `WorkspaceAppProfile`：`.super` → `.opencode`（`ai.opencode.desktop`），
  更新 `selectableDesktops` 与循环顺序。
- 导航命令改为上一个会话/下一个会话/切换右侧面板；`WorkspaceKeySequence`
  增加对应序列，并补 ⌘ 修饰键的按下与释放。
- `SuperEngineeringKeyEmitter`、`SuperEngineeringCommandRouter`、
  `SuperEngineeringToggler` 更名为与具体应用无关的名称。
- `WorkspaceModeHIDWriter`、`HIDShortcutDecoder`、`TaskNotificationModel`
  的令牌与来源列表。
- 版本号与 build 号递增（当前 0.1.4 build19）。

### 通知

- 新增 `notifications/adapters/opencode_collector.py`：订阅 OpenCode 事件流。
  `session.idle` → `done`，`permission.asked` → `approval`（只读提醒），
  `permission.replied` → resolved；标题取会话标题；经现有 `Publisher`
  写入私有目录。
- `runtime.py`：`BUNDLES` 增加 `opencode`，移除 `super` 与 `SUPER_CLI`。
  OPEN 路由：深链直达（待实测），否则 `open -b ai.opencode.desktop`，
  并如实报告为 `application-activation-requested`。
- 移除 `super_collector.py`；`capabilities.json` 去掉 super、新增 opencode。

## 6. 验证

- 宿主：固件 C++/Ruby 回归、Companion 独立回归、通知桥与适配器测试在更名后
  全部通过；四个固件环境构建通过。
- 真机：四屏循环、中键冷启动 OpenCode、三个方向在 OpenCode 前台的实际效果、
  前台校验（其它应用在前台时不动）、通知到达/浏览/BACK/OPEN。
- 构建通过不代表真机通过，各层分别记录。

## 7. 未决项与风险

1. 右滑目前只能映射到右侧区域的开关。要在面板标签之间循环，需要一个
   OpenCode 桌面插件，而该插件 API 官方标注为实验性。
2. 深链的 URL 格式与直达会话未实测；v1 允许回退为激活应用。
3. 事件流的鉴权方式未实测；手表该跟随哪个后台服务（桌面版自带的还是
   CLI 共享的）也未实测。备选方案是写一个 OpenCode 服务端插件。
4. OpenCode 升级可能改变命令 ID 或默认键位；本设计以 2.4.5 为准。
5. 彻底改名后，旧 Companion 与新固件（或反之）不能混用。
