import Testing

@testable import ZenTerm

@Suite(.leakChecked)
struct TitlebarDoubleClickTests {
    @Test(
        arguments: [
            ("Maximize", .zoom), ("Fill", .zoom), ("Minimize", .minimize), ("None", .nothing), (nil, .zoom),
        ] as [(String?, TitlebarDoubleClick)])
    func theSystemSettingDecides(_ setting: String?, does action: TitlebarDoubleClick) {
        #expect(TitlebarDoubleClick(setting: setting) == action)
    }
}
