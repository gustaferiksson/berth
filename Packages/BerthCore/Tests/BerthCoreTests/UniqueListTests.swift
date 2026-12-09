import BerthCore
import Testing

private struct Item: Identifiable, Equatable {
    let id: Int
    var label = ""
}

struct UniqueListTests {
    @Test func appendingAnExistingIDKeepsTheFirstElement() {
        var list = UniqueList<Item>()
        let first = list.append(Item(id: 1, label: "a"))
        let second = list.append(Item(id: 1, label: "b"))
        #expect(first)
        #expect(!second)
        #expect(list.map(\.label) == ["a"])
    }

    @Test func insertingAnExistingIDIsRefused() {
        var list = UniqueList([Item(id: 1), Item(id: 2)])
        let duplicate = list.insert(Item(id: 2), at: 0)
        let fresh = list.insert(Item(id: 3), at: 0)
        #expect(!duplicate)
        #expect(fresh)
        #expect(list.map(\.id) == [3, 1, 2])
    }

    @Test func replacingAllDropsLaterDuplicatesAndKeepsOrder() {
        let list = UniqueList([Item(id: 3), Item(id: 1), Item(id: 3, label: "dup"), Item(id: 2), Item(id: 1)])
        #expect(list.map(\.id) == [3, 1, 2])
        #expect(list[0].label.isEmpty)
    }

    @Test func removingKeepsTheOrderOfTheRest() {
        var list = UniqueList([Item(id: 1), Item(id: 2), Item(id: 3)])
        list.remove(id: 2)
        list.remove(id: 9)
        #expect(list.map(\.id) == [1, 3])
    }

    @Test func assigningThroughAnIndexCannotChangeTheID() {
        var list = UniqueList([Item(id: 1), Item(id: 2)])
        list[0] = Item(id: 2, label: "x")
        #expect(list.map(\.id) == [1, 2])
        list[0].label = "y"
        #expect(list[0].label == "y")
    }
}
