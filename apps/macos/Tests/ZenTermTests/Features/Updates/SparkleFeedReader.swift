import Foundation
import ObjectiveC
import Sparkle
import Testing

// Parses an appcast with the linked Sparkle, whose XML initializer is in no public header.
enum SparkleFeedReader {
    private typealias Initializer =
        @convention(c) (
            AnyObject, Selector, NSData, NSURL?, AnyObject?, Int, AutoreleasingUnsafeMutablePointer<NSError?>?
        ) -> Unmanaged<SUAppcast>?

    static func item(in xml: String) throws -> SUAppcastItem {
        let selector = NSSelectorFromString(
            "initWithXMLData:relativeToURL:stateResolver:signingValidationStatus:error:")
        let method = try #require(
            class_getInstanceMethod(SUAppcast.self, selector), "Sparkle renamed its appcast initializer")
        let initialize = unsafeBitCast(method_getImplementation(method), to: Initializer.self)
        let allocated = try #require(
            (SUAppcast.self as AnyObject).perform(NSSelectorFromString("alloc"))?.takeUnretainedValue())
        var error: NSError?
        let feed = initialize(allocated, selector, Data(xml.utf8) as NSData, nil, nil, 0, &error)
        if let error { throw error }
        return try #require(feed?.takeRetainedValue().items.first)
    }
}
