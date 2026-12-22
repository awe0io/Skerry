# 架构

状态：2026-12-22 定稿（Codex 严审、Gemini 补充后）。标“已核实”的是用只读请求在真实账号（4 个免费版域名）上看到的。

## 模块

- `SkerryKit`（Swift Package，只用 Foundation，Linux 能测）：请求、信封解码、错误、分页、模型、GraphQL 查询、令牌模板链接、日志事件解码。
- `DemoTransport`（在 SkerryKit 里）：演示模式和测试共用的假服务器。
- `App`（SwiftUI，iOS 26）：钥匙串、状态、界面、WebSocket。

数据流：`CloudflareClient`（无状态的 Sendable 结构体，带令牌和 `HTTPTransport`）→ `Session`（一个令牌加一个账号）→ 视图。换令牌或换账号就换一个新的 `Session`，整棵界面重建，不同权限看到的内容不会混。内容只在内存里，不落盘。先显示上次的内容，后台取新的，失败时留着旧内容并在原地提示。

## 接口事实

- 根地址 `https://api.cloudflare.com/client/v4`。REST 信封 `{success, errors:[{code,message}], messages, result, result_info}`。
- 分页有两套：`page/per_page`（zones、dns_records、D1）和 `cursor`（R2 对象、KV 键）。R2 对象的 `result_info` 是 `{cursor, is_truncated, per_page, delimited}`，`delimited` 是文件夹前缀（已核实）。
- R2 桶列表在 `result.buckets`；`/r2/buckets/{name}/usage` 的数字都是字符串（已核实）。
- 限流：REST 每用户每 5 分钟 1,200 次，网页后台也算在内；超了 5 分钟内全部 429，带 `retry-after`。响应头 `Ratelimit: "名字";r=剩余;t=秒`（已核实）。GraphQL 每用户每 5 分钟约 300 次。清空缓存另有额度，免费版每分钟 5 次。
- **403 分不清是缺权限还是令牌失效。** 代码 10000、9109 两种情况都会回（9109 的消息是“Invalid access token”时才是令牌的事，已核实）。所以先只在那一块写“这个令牌看不了 xx”，再去问验证接口，明确说无效、停用或过期才退出登录；连不上、被限流都不算。
- 令牌分用户的（`cfut_`，`GET /user/tokens/verify`）和账号的（`cfat_`，`GET /accounts/{id}/tokens/verify`），老令牌没有前缀，两边都要问。登录时以“能列出账号或域名”为准。

### 流量（GraphQL）

`POST /graphql`，GraphQL 的错误和 200 一起回来，要看 `errors`；`extensions.code` 是 `authz` 表示没权限，`quota` 表示时间范围超了（已核实）。`threats` 字段官方已废弃，不用。各数据集的限制可以从 `settings` 节点查，免费版（已核实）：

| 数据集 | 一次最多查 | 最早 |
|---|---|---|
| zone `httpRequests1hGroups` | 3 天 | 约 3 天前 |
| zone `httpRequests1dGroups` | 365 天 | 365 天前 |
| zone `httpRequestsAdaptiveGroups` | 30 天 | 31 天前 |
| account `httpRequestsOverviewAdaptiveGroups` | 32 天 | 32 天前 |
| account `workersInvocationsAdaptive` | 32 天 | 90 天前 |

- 24 小时用 `1h`，7 天和 30 天用 `1d`。按天的边界是 UTC，要在界面上说清。
- 首页所有域名的小曲线用**一个**账号级查询：`httpRequestsOverviewAdaptiveGroups` 按 `zoneTag` + `datetimeHour` 分组，不一个域名一个请求。一次最多回 10,000 行，所以总量另用不分组的查询取，不从这些行里加。

### Workers 实时日志

（还没做）`POST /accounts/{a}/workers/scripts/{s}/tails` → `{id, url, expires_at}`，用 `URLSessionWebSocketTask`、子协议 `trace-v1` 连 `url`，每帧一条 JSON（文本或二进制帧都有）。等 `didOpenWithProtocol` 才算连上，连上后发一条 `{"debug":false}`（wrangler 也这样做）。按 `expires_at` 续，离开页面、进后台都要 `DELETE` 掉 tail。每个 Worker 同时最多 10 个客户端，流量大时会采样丢消息。内存里最多留 500 条，不落盘。

## 登录

1. **第一期：API 令牌。** 打开带参数的官方模板链接，权限已经选好，用户点两下生成，回来用系统 `PasteButton` 粘贴（不会弹剪贴板提示）：
   `https://dash.cloudflare.com/profile/api-tokens?permissionGroupKeys=[…]&accountId=*&zoneId=all&name=Skerry`
   提供“只能看”和“能看也能改”两种，默认只能看。认不出的权限键后台会静默丢掉，所以缺什么以实际请求为准。官方短键表里没有 Workers Tail、Tunnel、Zone WAF；`workers_tail` 照样带上，不生效时在日志页提示手动加。清缓存的类型是 `purge`，不是 `edit`。
2. **第二期：OAuth + PKCE（S256，公开客户端，没有 secret）。** 端点 `https://dash.cloudflare.com/oauth2/{auth,token,revoke}`。用系统 `ASWebAuthenticationSession` 的 https 回调加关联域名，不经过中转页（中转页被攻破会泄露授权码）。免签包重签后没有关联域名权限，只能继续用令牌，所以令牌登录一直保留。前提：用户在自己的账号里建 OAuth 客户端、验证域名并设为公开（**设为公开后不能撤回**）。

令牌存钥匙串（`WhenUnlockedThisDeviceOnly`；以后做小组件要后台读时再议），不同步、不进日志。可以存多个令牌，一个令牌下可以有多个 Cloudflare 账号。

## 写操作

- 每次写完用服务器返回的结果更新界面，不自己拼。
- 不自动重试写请求。
- 修改 DNS 用 PATCH，只发变了的字段，别处加的标签和设置不会被冲掉。
- DNS 删除先从列表里拿掉，4 秒撤销期过后才真发请求。这时切到后台，用系统给的后台时间把撤销期照常走完；App 被杀就是没删，记录还在。失败或超时重新取列表，以服务器为准。
- 打开攻击防护前记下原来的安全级别，关掉时恢复；没有记录就用接口默认的 `medium`。关之前先看服务器上现在是什么，已经在别处改过就不动。
- 清空全部缓存、删除 KV 键和 R2 对象不能撤销，弹确认。

## 分期

1. **域名能用**：令牌登录、演示模式、首页、域名（流量、快捷操作、DNS 增删改、常用设置）、多令牌。
2. **开发能用**：Workers（列表、指标、部署、实时日志）、R2 浏览和预览、KV 查看、D1 概览、Tunnel 状态。
3. **融进系统**：小组件、控制中心和操作按钮（攻击防护、开发模式、清缓存）、开发模式倒计时的实时活动、快捷指令、R2 分享扩展、OAuth、英文。
4. **深入**：Workers 和 Pages 回滚、R2 接入“文件”App、临时封 IP、邮件别名、免费额度提醒、DNS 历史和生效检查、iPad。

不做：Workers 日志的实时活动（后台连不住 WebSocket，只会停在最后一帧）、手机上写 SQL、完整的 WAF 规则编辑器。
