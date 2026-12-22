# Skerry

Cloudflare 的第三方原生 iOS 客户端，开源、免费。Claude Code、Codex、Antigravity 都读这份。

## 产品定位（用户 2026-12-22 定）

- **深度适配 Cloudflare 的 iOS 原生液态玻璃应用，作为开源项目。** 不做付费、不做内购、不做数据统计。
- 目标不是把网页后台搬到手机上，而是把**离开电脑时真会做的事**做到最好：看一眼有没有出事、改一条 DNS、清缓存、开攻击防护、看 Workers 实时日志、找 R2 里的文件。
- SwiftUI 为主，最低 iOS 26，系统液态玻璃直接用，不做低版本退回。UIKit 只在 SwiftUI 做不到时用（现在只有底栏跟手淡出 `TabBarFade`、后台时间）。
- 手机直连 `api.cloudflare.com`，没有自己的服务器经手令牌或数据。
- 名字和标识守 Cloudflare 商标规定：App 叫 Skerry，说明里写“for Cloudflare”，不用它的标志、橙色云朵图形，不写成官方。名字里也不放 Orange（橙云就是因为这个被投诉下架的）。

## 先看

- `docs/ARCHITECTURE.md`：接口事实、模块、登录、限流、分期。动架构前先看，新发现的坑补进去。
- `docs/DESIGN.md`：界面方案。优先于全局的 `~/.claude/skills/ui-design/SKILL.md`，两者冲突先指出来。

## 规矩

- **许可**：本仓库 GPL-3.0。可以移植 Apache-2.0（ResistanceTo/CFPanel、8ugustdev/rcf）和 MIT（binbankm/Cloudns）的代码，用了就写进 `THIRD_PARTY_NOTICES.md`。**不抄** chen2he/orange-cloud（AGPL 加 Commons Clause）和 katagaki/Workers（没写许可）。Beam、Cove 是用户自己的项目，可以直接搬。
- **拿不准的接口去核实，不猜**：先查官方文档，再用只读请求看真实返回。用户自己的 Cloudflare 账号在线上跑着东西，**测试只发 GET 和 GraphQL 查询**，要写入先问用户。
- 仓库公开：代码、测试数据、提交、截图、日志里不放令牌、账号 ID、区域 ID、域名、邮箱、IP。
- `SkerryKit` 只用 Foundation，单元测试要能在 Linux runner 上跑。
- 这台 Linux 跑不了 Xcode 和 Swift，编译测试全在 GitHub Actions 上。

## 目录和构建

- `project.yml`：XcodeGen 工程，`.xcodeproj` 不进仓库。`SkerryKit/`：接口层和单元测试。`App/`：界面。
- 演示模式（欢迎页“先用演示数据逛逛”，或启动参数 `-demo`）走 `DemoTransport`：不联网，数据全是编的。加了新接口就在里面补上数据，单元测试和界面测试都靠它。
- `.github/workflows/apple.yml`：PR 上先在 Linux 跑 `SkerryKit` 测试，过了再在 mac（`xcode-27`）上编译 App；再用演示数据跑一遍界面（`SkerryUITests`）；main 上手动触发就打免签 IPA、发 Release。mac 没分到机器由 `rerun-stranded.yml` 自动重跑，不手动重跑。
- 合并用 squash，合完马上 `gh workflow run apple.yml --ref main` 发版。版本号 `x.y.z`，每位一位数，在最新正式版上加一，9 往前进位。
- TestFlight 还没接：要用户先在 App Store Connect 建 App（`io.awe0.skerry`），做法照 Beam。
