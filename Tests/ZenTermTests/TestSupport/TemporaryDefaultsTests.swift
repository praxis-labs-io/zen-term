import Foundation
import Testing
import ZenTermTestSupport

@Suite(.leakChecked)
struct TemporaryDefaultsTests {
    @Test func isolatesValuesFromStandardAndOtherSuites() throws {
        let first = try TemporaryDefaults.make()
        let second = try TemporaryDefaults.make()
        let key = "TemporaryDefaultsTests.\(UUID().uuidString)"

        first.set(4, forKey: key)
        #expect(first.integer(forKey: key) == 4)
        #expect(second.integer(forKey: key) == 0)
        #expect(UserDefaults.standard.object(forKey: key) == nil)
    }

    @Test func roundTripsEveryTypedValueAndRemoval() throws {
        let defaults = try TemporaryDefaults.make()
        let url = URL(fileURLWithPath: "/tmp/zenterm-defaults")
        let data = Data([1, 2, 3])

        defaults.set(true, forKey: "bool")
        defaults.set(42, forKey: "int")
        defaults.set("hello", forKey: "string")
        defaults.set(["a", "b"], forKey: "strings")
        defaults.set(data, forKey: "data")
        defaults.set(url, forKey: "url")

        #expect(defaults.bool(forKey: "bool"))
        #expect(defaults.object(forKey: "bool") as? Bool == true)
        #expect(defaults.integer(forKey: "int") == 42)
        #expect(defaults.string(forKey: "string") == "hello")
        #expect(defaults.stringArray(forKey: "strings") == ["a", "b"])
        #expect(defaults.data(forKey: "data") == data)
        #expect(defaults.url(forKey: "url") == url)

        defaults.removeObject(forKey: "int")
        defaults.set(nil, forKey: "string")
        #expect(defaults.object(forKey: "int") == nil)
        #expect(defaults.string(forKey: "string") == nil)
    }
}
