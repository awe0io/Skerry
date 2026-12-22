import Foundation
import Observation
import SkerryKit

/// 分步登录：选能做什么 → 去 Cloudflare 生成令牌 → 贴回来当场验证。
@MainActor @Observable final class SignInModel {
    enum Step { case access, token }

    private(set) var step = Step.access
    private(set) var access = TokenAccess.readOnly
    private(set) var isWorking = false
    private(set) var problem: String?
    /// 每次出错加一，界面靠它晃一下、震一下。
    private(set) var failures = 0
    var text = ""

    func choose(_ access: TokenAccess) {
        self.access = access
        problem = nil
        step = .token
    }

    func back() {
        guard !isWorking else { return }
        text = ""
        problem = nil
        step = .access
    }

    var canSubmit: Bool { !isWorking && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// 令牌能用就返回它和它能看到的东西。
    func submit() async -> (token: String, summary: TokenSummary)? {
        guard canSubmit else { return nil }
        guard let token = TokenText.extract(text) else {
            fail("这不像令牌，请把 Cloudflare 显示的那一长串完整拷过来")
            return nil
        }
        isWorking = true
        problem = nil
        defer { isWorking = false }
        do { return (token, try await CloudflareClient(token: token).inspect()) } catch {
            switch error as? CloudflareError {
            case .tokenInvalid: fail("Cloudflare 不认这个令牌，请检查有没有拷全")
            case .forbidden: fail("令牌能用，但看不到任何账号或域名。请加上“账号设置 读取”和“区域 读取”两项权限")
            case let error?: fail(error.userMessage)
            case nil: fail(CloudflareError.unreachable.userMessage)
            }
            return nil
        }
    }

    private func fail(_ message: String) {
        problem = message
        failures += 1
    }
}
