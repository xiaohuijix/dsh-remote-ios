# DSH Remote

把 [DeepSeek Harness](https://github.com/deepseek-ai) 搬到 iPhone 上的开源客户端。

和 Codex 的远程模式一样：你在手机上发消息，Agent 在电脑上跑；它的**思考过程、执行的命令、工具输出**都会实时出现在手机屏幕上，你随时可以打断。

> 项目状态：v0.1，核心链路已跑通并在真机链路上验证。

---

## 它解决什么问题

DSH 的 Web GUI 很完整，但有两个障碍让它没法直接当手机 App 用：

1. **布局是桌面优先的**——侧边栏、多列，手机上几乎没法操作。
2. **只监听 127.0.0.1，而且每次启动都换访问 token**——手机连不上，连上了也会因为 token 变化而失效。

这个项目对应做了两件事：一个原生 SwiftUI 客户端，加一个几十行的桥接服务。

```
┌─────────────┐   HTTP /api/*          ┌──────────────┐
│  iPhone     │ ─────────────────────▶ │  dsh-bridge  │
│  DSH Remote │   WS /api/remote.mux   │  :3080       │
└─────────────┘ ◀───────────────────── └──────┬───────┘
       │                                       │ 原样转发
       │  ① 固定口令换 30 天 cookie            ▼
       └──────────────▶              ┌──────────────────┐
                                     │  DSH 桌面版       │
                                     │  127.0.0.1:57918 │
                                     └──────────────────┘
```

桥接做三件事：

1. 自动发现本机正在运行的 DSH 端口（探测带认证挑战的本地 HTTP 服务）；
2. 把 HTTP 与 WebSocket 原样转发过去，只改写 `Host`，让 DSH 的信任检查通过；
3. 提供 `/pair`，用固定口令签发一个 30 天有效的签名 cookie——DSH 重启也不用重新配对。

不修改 DSH 本体，不新增后端能力，只复用它的持久签名密钥。

## 功能

- **会话列表**：标题、运行状态、工作目录、模型、最近活动时间
- **实时对话**：发消息、流式显示回复
- **思考过程**：Agent 的 reasoning 单独折叠展示，点开看全文
- **工具调用**：每个工具一张卡片，显示执行摘要、参数、退出码和输出
- **计划**：Agent 的 todo 进度
- **打断**：一键中止当前回合
- **断线重连**：指数退避自动恢复

暂不支持（欢迎 PR）：审批交互、终端面板、文件浏览、图片附件。

## 快速开始

### 1. 打开 DeepSeek Harness 桌面版

桥接会自动发现它在跑的端口，不需要额外配置。

### 2. 启动桥接

双击仓库根目录的 `start-bridge.cmd`，或者：

```bash
node Tools/dsh-bridge.mjs --code 你的口令
```

它会打印出手机该填的地址，例如：

```
  DSH 目标：  127.0.0.1:57918
  监听：      http://0.0.0.0:3080
  手机填：    192.168.1.20
  口令：      你的口令
```

### 3. 在手机上配对

打开 App，填写：

| 字段 | 值 |
| --- | --- |
| 主机地址 | 上一步打印的「手机填」那一行（或 Tailscale IP） |
| DSH 端口 | `3080` |
| 配对端口 | 留空（默认与 DSH 端口相同） |
| 固定口令 | 你自己设的口令 |

点「连接」，成功后进入会话列表。

### 4. 出门在外也想用：Tailscale

局域网方案只在家里有效。想在任何网络下访问，用 [Tailscale](https://tailscale.com) 把设备组进同一个虚拟局域网：

```bash
# 电脑端（Windows 装完后）
tailscale up
```

- **电脑和手机都要装**，并用**同一个账号**登录（Tailscale 支持用 GitHub / Google / Microsoft 登录）。
- 登录后电脑会拿到一个 `100.x.x.x` 地址：`tailscale ip -4`。
- 手机 App 里「主机地址」填这个 `100.64.x.x`，端口仍是 `3080`。

Tailscale 免费版个人使用 3 用户、100 台设备，够用。打洞成功时是点对点直连（几十毫秒），打洞失败才走中继，仍然可用。

**Windows 防火墙**需要放行桥接端口。只放行 Tailscale 网段与局域网最安全：

```bat
netsh advfirewall firewall add rule name="DSH Bridge 3080" dir=in action=allow ^
  protocol=TCP localport=3080 remoteip=100.64.0.0/10,192.168.0.0/16,10.0.0.0/8,172.16.0.0/12
```

## 构建

### GitHub Actions（推荐，无需 Mac）

推送代码后 [`.github/workflows/build.yml`](.github/workflows/build.yml) 会自动编译：

1. 打开仓库的 **Actions** 页，进入最新一次 `Build IPA`
2. 在页面底部下载 `DSHRemote-ipa` 产物
3. 解压得到 `.ipa`，用 LiveContainer / SideStore / AltStore 安装

产物是 ad-hoc 签名的 IPA，侧载工具会在安装时重新签名。

### 本地 Xcode

需要 macOS 14+ 与 Xcode 16+：

```bash
brew install xcodegen
xcodegen generate
open DSHRemote.xcodeproj
```

工程文件由 `project.yml` 生成，不要直接提交 `.xcodeproj`。

## 协议说明

客户端只实现 DSH 已有的端点，不新增后端逻辑。

**一元调用**（`POST /api/<endpoint>`）：

```json
{
  "type": "client-request",
  "rpcId": "任意唯一串",
  "method": "session/list",
  "payload": { "args": { "_request": {} } }
}
```

响应是 `{ "type": "server-response", "result": { "ok": true, "value": … } }`；失败时 `result` 为 `{ "ok": false, "error": { "code", "message" } }`。

**流式调用**（`WS /api/remote.mux`）的请求帧：

```json
{ "type": "open", "streamId": "s1", "endpoint": "session/follow", "payload": { "args": { "request": { … } } } }
```

下行帧是 `{"type":"item","streamId":"s1","value":<帧>}`，`<帧>` 可能是 `snapshot`、`event` 或 `assistant-stream`。

用到的端点：`session/list`、`session/page`、`session/create`、`session/prompt`、`session/cancel`、`session/follow`。

### 流式思考是怎么来的

DSH 的助手输出有两路：

- **持久事件**（`assistant/message`）：消息落盘后推送，内容是完整的 reasoning / text 块；
- **瞬时帧**（`assistant-stream`）：模型 token 级别的增量，只在 `session/follow` 里出现。

客户端把瞬时帧拼成光标下方的「思考中 / 生成中」区块，等持久事件到达后再用正式消息替换。代码在 `DSHRemote/Core/Timeline.swift`。

## 认证模型

DSH 的 Web 认证：

- 进程启动时生成随机 launch token，只出现在打印的 URL 里；
- 用它换一个 HMAC 签名的 HttpOnly cookie，有效期 `cookieMaxAgeDays`（默认 30 天）；
- 签名密钥持久化在 `~/.dsh/.credentials.yaml` 的 `client-connection/browser-session` 记录里。

`dsh-bridge` 复用这个持久密钥，用固定口令签发同样格式的 cookie。因此：

- DSH 重启 → cookie 仍有效 → **不用重新配对**
- cookie 过期（30 天）→ App 用保存的口令自动续期

cookie 里的 authority 是 DSH 自己的 `127.0.0.1:<port>`，桥接转发时把 `Host` 改写成同样的值，所以 DSH 的校验能通过。

## 安全

- 桥接只应暴露在**可信网络**（局域网 / Tailscale），不要直接映射到公网。
- 口令比较使用常量时间比较，连续失败触发 60 秒限速。
- 口令与 cookie 存在 iOS Keychain（`kSecAttrAccessibleAfterFirstUnlock`）。
- 拿到 cookie 等于拿到这台电脑上 DSH 的完整操作权限——它的能力就是执行命令。请像对待 SSH 私钥一样对待它。
- 桥接会转发 DSH 的全部接口，包括 `${HOME}` 下的文件读写等能力。别把它暴露给不受信的人。

## 目录结构

```
DSHRemote/
  App/            入口
  Core/           协议客户端、模型、事件归约
  Features/       配对页、会话列表、对话页、组件
Tools/
  dsh-bridge.mjs  局域网桥接 + 固定口令配对（推荐）
  dsh-pair.mjs    只做配对，适合 DSH 已监听局域网的场景
start-bridge.cmd  Windows 一键启动桥接
project.yml       XcodeGen 工程定义
.github/          CI
```

## License

MIT
