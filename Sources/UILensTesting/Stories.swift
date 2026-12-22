import Testing

/// Says which stories a test, or every test of a suite, is about (KMP `@StoryTest`), so the Tests
/// panel lists it with those stories and can run the tests of the story on show. It changes
/// nothing at run time: the probe reads it from the source next to the test's location.
public struct StoriesTrait: TestTrait, SuiteTrait {
    public let ids: [String]
    public var isRecursive: Bool { true }
}

extension Trait where Self == StoriesTrait {
    /// `@Test(.stories("design-system/card--default"))`. Use string literals: the probe reads them
    /// from the source without running anything.
    public static func stories(_ ids: String...) -> StoriesTrait { StoriesTrait(ids: ids) }
}
