import Testing
@testable import RemoteMic

struct PhoneRemoteButtonTitlePolicyTests {
    @Test func fullTitlesIncludeFactoryDefaults() {
        // TV / 菜单的默认动作从图标看不出来，必须下发，否则手机端是空白。
        #expect(PhoneRemoteButtonTitlePolicy.publishesFullTitle(
            action: .appSwitcher, hasProfileTitle: false, title: "切换 App"
        ))
        #expect(PhoneRemoteButtonTitlePolicy.publishesFullTitle(
            action: .contextMenu, hasProfileTitle: false, title: "上下文菜单"
        ))
        #expect(PhoneRemoteButtonTitlePolicy.publishesFullTitle(
            action: .escape, hasProfileTitle: false, title: "Esc"
        ))
    }

    @Test func fullTitlesSkipDisabledKeysButKeepProfileOverrides() {
        #expect(!PhoneRemoteButtonTitlePolicy.publishesFullTitle(
            action: .disabled, hasProfileTitle: false, title: "未设置"
        ))
        // 键位方案可以覆盖一个基础映射里禁用的键，标题仍要下发。
        #expect(PhoneRemoteButtonTitlePolicy.publishesFullTitle(
            action: .disabled, hasProfileTitle: true, title: "打开 Chrome"
        ))
    }

    @Test func fullTitlesSkipEmptyTitles() {
        // 客户端把「有标题」当作「渲染文字」，空串会占位并把图标挤小。
        #expect(!PhoneRemoteButtonTitlePolicy.publishesFullTitle(
            action: .appSwitcher, hasProfileTitle: true, title: ""
        ))
    }

    @Test func compactTitlesDropFactoryDefaults() {
        // Watch 的 ready 消息靠这条规则维持小体积：默认动作一个都不发。
        #expect(!PhoneRemoteButtonTitlePolicy.publishesCompactTitle(
            action: .appSwitcher,
            hasProfileTitle: false,
            defaultAction: .appSwitcher
        ))
    }

    @Test func compactTitlesKeepCustomizedActions() {
        #expect(PhoneRemoteButtonTitlePolicy.publishesCompactTitle(
            action: .arrowRight,
            hasProfileTitle: false,
            defaultAction: .appSwitcher
        ))
        #expect(PhoneRemoteButtonTitlePolicy.publishesCompactTitle(
            action: .appSwitcher,
            hasProfileTitle: true,
            defaultAction: .appSwitcher
        ))
    }

    @Test func compactTitlesSkipDisabledUnlessAProfileOverrides() {
        #expect(!PhoneRemoteButtonTitlePolicy.publishesCompactTitle(
            action: .disabled,
            hasProfileTitle: false,
            defaultAction: .appSwitcher
        ))
        #expect(PhoneRemoteButtonTitlePolicy.publishesCompactTitle(
            action: .disabled,
            hasProfileTitle: true,
            defaultAction: .appSwitcher
        ))
    }

    @Test func compactTitlesIncludeConfiguredKeysWithoutAFactoryDefault() {
        // Chromecast 的 YouTube / Netflix / 输入源没有出厂默认，配了动作就算自定义。
        #expect(PhoneRemoteButtonTitlePolicy.publishesCompactTitle(
            action: .openCodex,
            hasProfileTitle: false,
            defaultAction: nil
        ))
        #expect(!PhoneRemoteButtonTitlePolicy.publishesCompactTitle(
            action: .disabled,
            hasProfileTitle: false,
            defaultAction: nil
        ))
    }
}
