import Testing
@testable import LightPad

@Suite("Launcher ordering")
struct LauncherOrderingTests {
    @Test func movingItemToEnd() {
        #expect(
            LauncherOrdering.moving("a", in: ["a", "b", "c"], to: 2)
                == ["b", "c", "a"]
        )
    }

    @Test func movingItemBackward() {
        #expect(
            LauncherOrdering.moving("c", in: ["a", "b", "c"], to: 0)
                == ["c", "a", "b"]
        )
    }

    @Test func movingClampsDestination() {
        #expect(
            LauncherOrdering.moving("a", in: ["a", "b", "c"], to: 99)
                == ["b", "c", "a"]
        )
        #expect(
            LauncherOrdering.moving("c", in: ["a", "b", "c"], to: -99)
                == ["c", "a", "b"]
        )
    }

    @Test func movingReturnsNilWhenNothingMovesOrItemIsMissing() {
        #expect(LauncherOrdering.moving("a", in: ["a", "b"], to: 0) == nil)
        #expect(LauncherOrdering.moving("missing", in: ["a", "b"], to: 1) == nil)
        #expect(LauncherOrdering.moving("a", in: [], to: 0) == nil)
    }

    @Test func replacingProjectionPreservesHiddenEntries() {
        let full = ["hidden-before", "a", "hidden-middle", "b", "c", "hidden-after"]
        let visible = ["a", "b", "c"]
        let newVisible = ["c", "a", "b"]

        #expect(
            LauncherOrdering.replacingProjection(
                in: full,
                visible: visible,
                with: newVisible
            )
                == ["hidden-before", "c", "hidden-middle", "a", "b", "hidden-after"]
        )
    }

    @Test func replacingProjectionRejectsMismatchedInputs() {
        #expect(
            LauncherOrdering.replacingProjection(
                in: ["a", "b"],
                visible: ["a", "b"],
                with: ["a"]
            ) == nil
        )
        #expect(
            LauncherOrdering.replacingProjection(
                in: ["a", "b"],
                visible: ["a", "b"],
                with: ["a", "a"]
            ) == nil
        )
        #expect(
            LauncherOrdering.replacingProjection(
                in: ["a", "b"],
                visible: ["a", "c"],
                with: ["c", "a"]
            ) == nil
        )
        #expect(
            LauncherOrdering.replacingProjection(
                in: ["a", "a"],
                visible: ["a"],
                with: ["a"]
            ) == nil
        )
    }
}
