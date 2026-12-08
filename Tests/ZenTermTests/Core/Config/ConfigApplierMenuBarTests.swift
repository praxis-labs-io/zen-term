import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct ConfigApplierMenuBarTests {
    @Test func aMenuBarChangeReachesTheMenuBar_andNoOtherChangeDoes() {
        let saved = GeneralConfig.current
        defer { GeneralConfig.setCurrentForTesting(saved) }
        var config = GeneralConfig.builtIn
        config.menuBarWithWindows = false
        GeneralConfig.setCurrentForTesting(config)
        var applied: [Bool] = []
        let applier = ConfigApplier(
            sinks: ConfigApplier.Sinks(
                setKeymap: { _ in }, reportBackendShadow: {}, applyMotion: { _ in },
                announceDiagnostics: { _, _ in true }, retractDiagnostics: {},
                announceConflicts: { _ in true }, retractConflicts: {},
                applyAutoCheckSetting: {}, applyMenuBarSetting: { applied.append($0) }, publishTheme: {}))

        applier.apply(.motion)
        let change = ConfigChange.between(old: .builtIn, new: config, oldTheme: Theme.current, newTheme: Theme.current)
        applier.apply(change)

        #expect(applied == [false])
    }
}
