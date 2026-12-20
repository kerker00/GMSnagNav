import Testing

@testable import GMSnagNav

@Suite struct MultipleSelectionTests {
  @Test func oneRowShowsTheShownElement() {
    #expect(OutlineSelectedRows.displayed(shown: "a", rows: ["a"]) == ["a"])
    #expect(OutlineSelectedRows.displayed(shown: "a", rows: []) == ["a"])
    #expect(OutlineSelectedRows.displayed(shown: nil as String?, rows: []) == [])
  }

  @Test func severalRowsShowAllOfThem() {
    #expect(OutlineSelectedRows.displayed(shown: "x", rows: ["a", "b"]) == ["a", "b"])
  }

  @Test func selectingOneRowChangesTheShownElement() {
    let change = OutlineSelectedRows.userSelected(["b"], shown: "a")
    #expect(change.rows == ["b"])
    #expect(change.shown == "b")
    let none = OutlineSelectedRows.userSelected([], shown: "a")
    #expect(none.rows == [])
    #expect(none.shown == nil)
  }

  @Test func selectingSeveralRowsKeepsTheShownElement() {
    let change = OutlineSelectedRows.userSelected(["b", "c"], shown: "a")
    #expect(change.rows == ["b", "c"])
    #expect(change.shown == "a")
  }

  @Test func theHostShowingAnotherElementEndsSeveralRows() {
    #expect(OutlineSelectedRows.afterHostChange(shown: "d", rows: ["b", "c"]) == ["d"])
    #expect(OutlineSelectedRows.afterHostChange(shown: "b", rows: ["b", "c"]) == ["b", "c"])
    #expect(OutlineSelectedRows.afterHostChange(shown: "b", rows: ["a"]) == ["b"])
    #expect(OutlineSelectedRows.afterHostChange(shown: nil as String?, rows: ["a"]) == [])
    #expect(
      OutlineSelectedRows.afterHostChange(shown: nil as String?, rows: ["a", "b"]) == ["a", "b"])
  }
}
