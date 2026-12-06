# DSH Remote

把 [DeepSeek Harness](https://github.com/deepseek-ai) 搬到 iPhone 上的开源客户端。

和 Codex 的远程模式一样：你在手机上发消息，Agent 在电脑上跑；它的**思考过程、执行的命令、工具输出**都会实时出现在手机屏幕上，你随时可以打断。

> 项目状态：早期版本（v0.1）。核心链路已跑通，UI 仍在打磨。

---

## 它是什么

DSH 的 Web GUI 功能很全，但它是为桌面设计的：侧边栏、多列布局，在手机上几乎没法用。

这个项目做了两件事：

1. **一个原生 SwiftUI 客户端**，直连 DSH 已有的 HTTP + WebSocket 协议，不修改 DSH 本体。
2. **一个几十行的配对服务**（`Tools/dsh-pair.mjs`），解决 DSH 每次重启 token 都会变的问题——用固定口令换一个 30 天有效的签名 cookie，重启后不用重新配对。

```
┌─────────────┐   HTTP /api/*        ┌──────────────────┐
│  iPhone     │ ───────────────────▶ │  DSH Web 服务     │
│  DSH Remote │   WS /api/remote.mux │  (dsh --profile  │
│             │ ◀─────────────────── │   web)           │
└─────────────┘                      └──────────────────┘
       │                                      ▲
       │  ① 固定口令换 cookie                  │
       └────────▶ dsh-pair.mjs ───────────────┘
                   (读 ~/.dsh/.credentials.yaml)
```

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

### 1. 在电脑上启动 DSH Web 服务

```bash
dsh --profile web --port 3080 --host 192.168.1.20
```

`--host` 要填本机在局域网或 Tailscale 中的**具体地址**（DSH 拒绝绑定 `0.0.0.0` 这种通配地址，这是它的安全设计）。

如果 DSH 的 cookie 有效期不是默认的 30 天，可以在 profile 的 `cordis.patch.yml` 里调整 `cookieMaxAgeDays`。

### 2. 启动配对服务

```bash
node Tools/dsh-pair.mjs --code 你的口令
```

它会读取 `~/.dsh/.credentials.yaml` 里的签名密钥，在 `3081` 端口监听。**口令自己定，别用弱口令。**

### 3. 在手机上配对

打开 App，填写：

| 字段 | 值 |
| --- | --- |
| 主机地址 | `192.168.1.20`（或 Tailscale IP） |
| DSH 端口 | `3080` |
| 配对端口 | `3081` |
| 固定口令 | 你自己设的口令 |

点「连接」，成功后进入会话列表。

## 构建

### GitHub Actions（推荐，无需 Mac）

推送代码后 [`.github/workflows/build.yml`](.github/workflows/build.yml) 会自动编译：

1. 在仓库的 **Actions** 页打开最新一次 `Build IPA`
2. 下载 `DSHRemote-ipa` 产物
3. 用 LiveContainer / SideStore / AltStore 安装

产物是**未签名（ad-hoc）**的 IPA，侧载工具会在安装时重新签名。

### 本地 Xcode

需要 macOS 14+ 与 Xcode 16+：

```bash
brew install xcodegen
xcodegen generate
open DSHRemote.xcodeproj
```

工程文件由 `project.yml` 生成，不要直接提交 `.xcodeproj`。

## 协议说明

客户端只实现 DSH 已有的若干端点，不新增后端逻辑。

**一元调用**（`POST /api/<endpoint>`）：

```json
{
  "type": "client-request",
  "rpcId": "任意唯一串",
  "method": "session/list",
  "payload": { "args": { "_request": {} } }
}
```

响应：

```json
{ "type": "server-response", "rpcId": "…", "result": { "ok": true, "value": { … } } }
```

失败时 `result` 为 `{ "ok": false, "error": { "code": "…", "message": "…" } }`。

**流式调用**（`WS /api/remote.mux`），请求帧：

```json
{ "type": "open", "streamId": "s1", "endpoint": "session/follow", "payload": { "args": { "request": { … } } } }
```

下行帧：`{"type":"item","streamId":"s1","value":<帧>}`，其中 `<帧>` 可能是 `snapshot`、`event` 或 `assistant-stream`。

用到的端点：`session/list`、`session/page`、`session/create`、`session/prompt`、`session/cancel`、`session/follow`。

### 流式思考是怎么来的

DSH 的助手输出有两路：

- **持久事件**（`assistant/message`）：一条消息落盘后推送，内容是完整的 reasoning / text 块。
- **瞬时帧**（`assistant-stream`）：模型 token 级别的增量，只在 `session/follow` 里出现。

客户端把瞬时帧拼成光标下方的「思考中 / 生成中」区块，等持久事件到达后再用正式消息替换。

## 认证模型

DSH 的 Web 认证是这样的：

- 进程启动时生成一个随机 launch token，只出现在打印的 URL 里；
- 浏览器用它换一个 HMAC 签名的 HttpOnly cookie，有效期 `cookieMaxAgeDays`（默认 30 天）；
- 签名密钥持久化在 `~/.dsh/.credentials.yaml` 的 `client-connection/browser-session` 记录里。

`dsh-pair.mjs` 复用这个持久密钥，用固定口令签发同样格式的 cookie。所以：

- DSH 重启 → cookie 仍有效 → **不用重新配对**
- cookie 过期（30 天）→ App 用保存的口令自动续期

## 安全

- 配对服务只在**可信网络**（局域网 / Tailscale）暴露，不要直接映射到公网。
- 口令比较使用常量时间比较，连续失败会触发 60 秒限速。
- 口令与 cookie 存在 iOS Keychain（`kSecAttrAccessibleAfterFirstUnlock`）。
- 拿到 cookie 等于拿到这台电脑上 DSH 的完整操作权限——它的能力就是执行命令。请像对待 SSH 私钥一样对待它。

## 目录结构

```
DSHRemote/
  App/            入口
  Core/           协议客户端、模型、事件归约
  Features/       配对页、会话列表、对话页、组件
Tools/
  dsh-pair.mjs    配对服务
project.yml       XcodeGen 工程定义
.github/          CI
```

## License

MIT
