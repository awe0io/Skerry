import SkerryKit
import SwiftUI

@main struct SkerryApp: App {
    @State private var model = AppModel()
    @AppStorage("appearance") private var appearance = Appearance.system

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .preferredColorScheme(appearance.colorScheme)
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("hasSeenWelcome") private var hasSeenWelcome = false

    var body: some View {
        ZStack {
            Color.skerryBackground.ignoresSafeArea()
            if let session = model.session {
                // 换令牌、换账号就是一个新的 session，整棵界面重建，不会把两个账号的内容混在一起。
                MainView(session: session).id(session.id).transition(.opacity)
            } else if hasSeenWelcome {
                SignInView().transition(.opacity)
            } else {
                WelcomeView(onContinue: { hasSeenWelcome = true }, onDemo: { model.startDemo() }).transition(.opacity)
            }
        }
        .animation(Motion.gentle(reduceMotion), value: model.session?.id)
        .animation(Motion.gentle(reduceMotion), value: hasSeenWelcome)
    }
}

struct MainView: View {
    let session: Session

    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView {
            Tab("首页", systemImage: "house") { HomeView() }
            Tab("域名", systemImage: "globe") { ZonesView() }
            Tab("我", systemImage: "person.crop.circle") { MeView() }
        }
        .tabBarMinimizeBehavior(.never)
        .modifier(EmergencyAccessory(session: session))
        .environment(session)
        .task { await session.refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await session.refreshIfStale() } }
        }
        .overlay(alignment: .bottom) { UndoBar(undo: session.undo) }
        .overlay(alignment: .top) { NoticeBar(session: session) }
    }
}
