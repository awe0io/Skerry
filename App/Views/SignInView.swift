import SkerryKit
import SwiftUI

struct SignInView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var model = SignInModel()
    @State private var submission: Task<Void, Never>?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                switch model.step {
                case .access: accessStep.transition(.opacity)
                case .token: tokenStep.transition(.opacity)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 48)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            if app.canCancelAdding {
                Button("不加了，回到原来的账号") {
                    submission?.cancel()
                    app.cancelAdding()
                }
                    .font(.subheadline)
                    .buttonStyle(.glass)
                    .buttonBorderShape(.capsule)
                    .padding(.bottom, 8)
            }
        }
        .animation(Motion.standard(reduceMotion), value: model.step)
        .sensoryFeedback(.selection, trigger: model.step)
        .sensoryFeedback(.error, trigger: model.failures)
    }

    // MARK: 选能做什么

    @ViewBuilder private var accessStep: some View {
        title("想让 Skerry 做什么")
        VStack(spacing: 0) {
            choice(.readOnly, icon: "eye", title: "只看", detail: "看流量、解析记录和设置，什么都改不了")
            Divider().padding(.leading, 60)
            choice(.readWrite, icon: "slider.horizontal.3", title: "看和改", detail: "还能改解析、改设置、清缓存")
        }
        .background(Color.skerrySurface, in: .rect(cornerRadius: 26, style: .continuous))
        hint(app.signInNotice ?? "下一步会打开 Cloudflare，权限已经选好。以后想换，重新生成一个就行。", isProblem: app.signInNotice != nil)
    }

    private func choice(_ access: TokenAccess, icon: String, title: String, detail: String) -> some View {
        Button { model.choose(access) } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.title3).foregroundStyle(Color.accentColor).frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    Text(detail).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    // MARK: 贴令牌

    @ViewBuilder private var tokenStep: some View {
        Button { model.back() } label: {
            HStack(spacing: 12) {
                Image(systemName: model.access == .readOnly ? "eye" : "slider.horizontal.3").foregroundStyle(.secondary)
                Text(model.access == .readOnly ? "只看" : "看和改")
                Spacer(minLength: 8)
                Text("修改").foregroundStyle(Color.accentColor)
            }
            .font(.subheadline)
            .padding(.horizontal, 20)
            .frame(minHeight: 44)
            .background(Color.skerrySurface, in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)

        title("贴上令牌")
        VStack(alignment: .leading, spacing: 12) {
            instruction(1, "打开 Cloudflare，往下滑，点“继续以显示摘要”，再点“创建令牌”。")
            instruction(2, "拷贝显示的那一长串，回到这里贴上。")
        }
        .padding(.horizontal, 4)

        Button { openURL(model.access.createURL) } label: {
            Label("打开 Cloudflare", systemImage: "arrow.up.right").font(.subheadline.weight(.medium))
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.capsule)

        HStack(spacing: 8) {
            SecureField("令牌", text: $model.text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .onSubmit(submit)
            // 系统的粘贴按钮：点了才给内容，不会弹“允许粘贴”。
            PasteButton(payloadType: String.self) { pasted in
                Task { @MainActor in
                    guard let first = pasted.first else { return }
                    model.text = first
                    submit()
                }
            }
            .labelStyle(.titleOnly)
            .buttonBorderShape(.capsule)
            .controlSize(.small)
        }
        .padding(.leading, 20)
        .padding(.trailing, 12)
        .frame(minHeight: 53)
        .background(Color.skerrySurface, in: .rect(cornerRadius: 26, style: .continuous))
        .modifier(Shake(trigger: model.failures, enabled: !reduceMotion))
        hint(model.problem ?? "令牌只存在这台手机的钥匙串里，直接发给 Cloudflare。", isProblem: model.problem != nil)

        OnboardingButton(title: "登录", isWorking: model.isWorking, action: submit)
            .disabled(!model.canSubmit)
            .frame(maxWidth: .infinity)
            .padding(.top, 8)
    }

    private func instruction(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)").font(.headline).foregroundStyle(Color.accentColor).monospacedDigit()
            Text(text).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func title(_ text: String) -> some View {
        Text(text).font(.title.bold()).accessibilityAddTraits(.isHeader)
    }

    private func hint(_ text: String, isProblem: Bool) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(isProblem ? Color.red : Color.secondary)
            .padding(.horizontal, 20)
    }

    private func submit() {
        guard submission == nil else { return }
        submission = Task {
            defer { submission = nil }
            // 验证到一半说“不加了”，验证通过也不能再登录进去。
            guard let (token, summary) = await model.submit(), !Task.isCancelled else { return }
            app.signIn(token: token, access: model.access, summary: summary)
        }
    }
}

/// 出错时左右晃一下。
private struct Shake: ViewModifier {
    let trigger: Int
    let enabled: Bool

    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: CGFloat.zero, trigger: enabled ? trigger : 0) { view, x in
            view.offset(x: x)
        } keyframes: { _ in
            CubicKeyframe(-8, duration: 0.07)
            CubicKeyframe(7, duration: 0.07)
            CubicKeyframe(-4, duration: 0.07)
            CubicKeyframe(0, duration: 0.07)
        }
    }
}
