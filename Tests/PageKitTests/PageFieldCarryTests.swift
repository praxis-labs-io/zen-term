import Foundation
import JavaScriptCore
import Testing
import ZenTermTestSupport

@testable import PageKit

@Suite(.leakChecked)
@MainActor
struct PageFieldCarryTests {
    private let context = JSContext()!

    init() {
        run("var window = { addEventListener() {} }; var document = {}; class MutationObserver { observe() {} }")
        run(PageFieldCarry.library)
    }

    @discardableResult
    private func run(_ script: String) -> String? {
        let value = context.evaluateScript(script)?.toString()
        #expect(context.exception == nil, "\(context.exception?.toString() ?? "")")
        return value
    }

    private func settled(_ fresh: String) -> String? {
        run(
            """
            JSON.stringify(zenFields.settle(
                [{ key: 'reply', initial: '', value: 'to a branch' }, { key: 'ok', initial: false, value: true }],
                \(fresh)))
            """)
    }

    @Test func aFieldIsKeyedByItsId_thenItsName_thenItsPlaceAndCountAmongItsKind() throws {
        let keys = run(
            """
            JSON.stringify(zenFields.keysOf([
                { id: 'reply', name: 'body', kind: 'textarea', option: '' },
                { id: '', name: 'pick', kind: 'checkbox', option: 'a' },
                { id: '', name: 'pick', kind: 'checkbox', option: 'b' },
                { id: '', name: '', kind: 'text', option: '' },
                { id: '', name: '', kind: 'text', option: '' },
            ]))
            """)

        let decoded = try JSONDecoder().decode([String].self, from: Data(try #require(keys).utf8))
        #expect(
            decoded == [
                #"["id","reply"]#0/1"#,
                #"["name","checkbox","pick","a"]#0/1"#,
                #"["name","checkbox","pick","b"]#0/1"#,
                #"["at","text"]#0/2"#,
                #"["at","text"]#1/2"#,
            ])
    }

    @Test func aChangedFieldGoesBackWhereThePageShowsTheValueItHadBeforeTheEdit() {
        let answer = settled("[{ key: 'other', value: '' }, { key: 'reply', value: '' }]")

        #expect(answer == #"{"puts":[{"index":1,"key":"reply","initial":"","value":"to a branch"}],"done":[]}"#)
    }

    @Test func aFieldThePageGaveAnotherValueKeepsIt_andWaitsForThePage() {
        #expect(settled("[{ key: 'reply', value: 'from the agent' }]") == #"{"puts":[],"done":[]}"#)
    }

    @Test func aFieldThePersonTouchedSince_orOfAnotherShape_isLeftAlone() {
        #expect(settled("[{ key: 'reply', value: '', touched: true }]") == #"{"puts":[],"done":["reply"]}"#)
        #expect(settled("[{ key: 'ok', value: '' }]") == #"{"puts":[],"done":["ok"]}"#)
    }

    @Test func aRadioGroupWithNoChoiceStillTakesThePersonsChoice() {
        let answer = run(
            """
            JSON.stringify(zenFields.settle(
                [{ key: 'pick', initial: null, value: 'b' }], [{ key: 'pick', value: null }]))
            """)

        #expect(answer == #"{"puts":[{"index":0,"key":"pick","initial":null,"value":"b"}],"done":[]}"#)
    }

    @Test func aPageThatCancelsTheChangeTakesIt_andAnyOtherAnswersWithWhatItsReloadKeeps() {
        #expect(PageChangeAnswer(["taken": true]) == .taken)
        #expect(
            PageChangeAnswer(["taken": false, "scroll": [0.0, 1200.0], "fields": "{}"])
                == .reload(PageReloadKept(offset: CGPoint(x: 0, y: 1200), fields: "{}")))
        #expect(
            PageChangeAnswer(["taken": false, "scroll": [0.0, 0.0], "fields": NSNull()])
                == .reload(PageReloadKept(offset: .zero, fields: nil)))
        #expect(PageChangeAnswer(nil) == .reload(PageReloadKept()))
    }
}
