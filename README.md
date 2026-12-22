# Skerry

A native, open-source iOS client **for Cloudflare®**, built with SwiftUI and Liquid Glass. Free, no tracking, no server in between.

[中文](#中文)

> Skerry is an independent project. It is not affiliated with, endorsed by, or sponsored by Cloudflare, Inc. Cloudflare is a trademark of Cloudflare, Inc.

**What works today**

- Home: what needs attention, and the last 24 hours across all your domains
- Domains: traffic for 24 hours, 7 days or 30 days; purge cache, development mode, Under Attack mode
- DNS: search, filter, add and edit A, AAAA, CNAME, TXT and MX records; delete with undo
- Everyday settings: SSL mode, minimum TLS, Always Use HTTPS, browser cache, HTTP/3 and more
- Several tokens and accounts; a demo mode that needs no account

Next: Workers with live logs, R2, KV, D1 and Tunnels. The full plan is in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md). The interface is in Simplified Chinese for now; English is planned.

**Install.** Requires iOS 26. Each [release](https://github.com/awe0io/Skerry/releases) has an unsigned IPA to sideload with AltStore, SideStore or your own certificate.

**Your token** is kept in this device's Keychain and is only ever sent to `api.cloudflare.com`. Skerry opens Cloudflare's own token page with the permissions already picked; choose “只看” (read only) if you never need to change anything.

**Build.** `brew install xcodegen && xcodegen generate`, then open `Skerry.xcodeproj` in Xcode 26 or later. The networking layer is a plain Foundation package you can work on from Linux: `swift test --package-path SkerryKit`.

## 中文

Cloudflare 的第三方原生 iOS 客户端，SwiftUI 加系统液态玻璃。开源、免费、不收集数据，没有中间服务器。

- **首页**：有什么要处理，所有域名过去 24 小时的流量
- **域名**：24 小时、7 天、30 天的流量；清缓存、开发模式、攻击防护
- **DNS**：搜索、筛选、添加、修改（A、AAAA、CNAME、TXT、MX），删除可以撤销
- **常用设置**：加密模式、最低 TLS、总是跳到 HTTPS、浏览器缓存、HTTP/3 等
- 支持多个令牌和账号；没有账号也能用演示数据先看看

接下来做 Workers 实时日志、R2、KV、D1 和 Tunnel，计划见 [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)。

**安装**：需要 iOS 26。[Releases](https://github.com/awe0io/Skerry/releases) 里有免签 IPA，用 AltStore、SideStore 或自己的证书安装。

**令牌**只存在这台手机的钥匙串里，只发给 `api.cloudflare.com`。

Skerry 是独立项目，和 Cloudflare, Inc. 没有关系。

## License

[GPL-3.0](LICENSE)
