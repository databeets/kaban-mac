import Foundation
import Testing

@testable import KabanCore

/// An overview answer's text around the given `waiting-on-me` entries, with the group's count.
private func overview(
    entries: [String], count: Int? = nil, lastEvent: String = "null", extraGroups: String = "", extraTop: String = ""
) -> Data {
    let group =
        "{\"group\":\"waiting-on-me\",\"count\":\(count ?? entries.count),\"entries\":[\(entries.joined(separator: ","))]}"
    let groups = extraGroups.isEmpty ? group : group + "," + extraGroups
    return Data("{\"at\":\"2026-11-28T10:00:00Z\",\"last_event\":\(lastEvent),\"groups\":[\(groups)]\(extraTop)}".utf8)
}

/// One entry's text; `card` and `rest` replace the card's and the entry's keys.
private func entry(
    card: String =
        "\"id\":\"task-0001\",\"board\":\"alpha\",\"title\":\"One\",\"lane\":\"approve\",\"lane_revision\":2",
    rest: String =
        "\"board_name\":\"Alpha project\",\"lane_name\":\"Approve\",\"lane_entered\":\"2026-11-28T09:00:00Z\",\"reasons\":[]"
) -> String {
    "{\"card\":{\(card)},\(rest)}"
}

private func decode(_ data: Data) throws(NotKabanError) -> OverviewAnswer {
    try KabanDecoding.overview(from: data)
}

@Suite struct OverviewDecodingTests {
    @Test func readsWhatTheAppNeeds() throws {
        let answer = try decode(overview(entries: [entry()], lastEvent: "\"1764324000000-000007\""))
        #expect(answer.lastEvent == "1764324000000-000007")
        #expect(answer.count == 1)
        #expect(
            answer.entries == [
                OverviewEntry(
                    id: "task-0001", board: "alpha", title: "One", lane: .approve, laneRevision: 2, openQuestions: [],
                    boardName: "Alpha project", laneName: "Approve")
            ])
        #expect(answer.isComplete)
    }

    @Test func lastEventMayBeNull() throws {
        #expect(try decode(overview(entries: [])).lastEvent == nil)
    }

    /// Spec `waiting-cards`, "Keys added later" and "Other groups are not counted".
    @Test func keysAndGroupsAddedLaterAreIgnored() throws {
        let card =
            "\"id\":\"task-0001\",\"board\":\"alpha\",\"title\":\"One\",\"lane\":\"approve\",\"lane_revision\":2,\"priority\":9,\"run\":null"
        let rest = "\"board_name\":\"A\",\"lane_name\":\"Approve\",\"nudge\":{\"x\":1}"
        let stuck = "{\"group\":\"stuck\",\"count\":5,\"entries\":[{\"what\":1},{},{},{},{}]}"
        let answer = try decode(
            overview(
                entries: [entry(card: card, rest: rest), entry()],
                extraGroups: stuck + ",{\"group\":\"agents-working\",\"count\":0,\"entries\":[]}",
                extraTop: ",\"next_change\":\"soon\""))
        #expect(answer.count == 2)
        #expect(answer.entries.count == 2)
    }

    /// Spec `waiting-cards`, "Open questions may be absent".
    @Test func openQuestions() throws {
        let base = "\"id\":\"t-1\",\"board\":\"a\",\"title\":\"T\",\"lane\":\"approve\",\"lane_revision\":1"
        #expect(try decode(overview(entries: [entry(card: base)])).entries[0].openQuestions == [])
        #expect(
            try decode(overview(entries: [entry(card: base + ",\"open_questions\":null")])).entries[0].openQuestions
                == [])
        #expect(
            try decode(overview(entries: [entry(card: base + ",\"open_questions\":[]")])).entries[0].openQuestions == []
        )
        #expect(
            try decode(overview(entries: [entry(card: base + ",\"open_questions\":[\"c1\",\"c2\"]")])).entries[0]
                .openQuestions == ["c1", "c2"])
        for wrong in ["\"c1\"", "1", "{}", "[1]", "[\"c1\",null]", "true"] {
            #expect(throws: NotKabanError.self, "open_questions \(wrong)") {
                try decode(overview(entries: [entry(card: base + ",\"open_questions\":\(wrong)")]))
            }
        }
    }

    /// Spec `server-connection`, "What an overview answer must hold": "Missing group", "Count that is not a number".
    @Test(arguments: [
        "{\"at\":\"2026-11-28T10:00:00Z\",\"last_event\":null,\"groups\":[]}",
        "{\"last_event\":null}",
        "{\"groups\":[{\"group\":\"waiting-on-me\",\"count\":0,\"entries\":[]}]}",
        "{\"last_event\":7,\"groups\":[{\"group\":\"waiting-on-me\",\"count\":0,\"entries\":[]}]}",
        "{\"last_event\":null,\"groups\":{}}",
        "{\"last_event\":null,\"groups\":[{\"group\":\"waiting-on-me\",\"count\":\"3\",\"entries\":[]}]}",
        "{\"last_event\":null,\"groups\":[{\"group\":\"waiting-on-me\",\"count\":-1,\"entries\":[]}]}",
        "{\"last_event\":null,\"groups\":[{\"group\":\"waiting-on-me\",\"count\":1.5,\"entries\":[]}]}",
        "{\"last_event\":null,\"groups\":[{\"group\":\"waiting-on-me\",\"count\":true,\"entries\":[]}]}",
        "{\"last_event\":null,\"groups\":[{\"group\":\"waiting-on-me\",\"count\":0}]}",
        "{\"last_event\":null,\"groups\":[{\"group\":\"waiting-on-me\",\"count\":0,\"entries\":{}}]}",
        "{\"last_event\":null,\"groups\":[{\"group\":\"stuck\",\"count\":0,\"entries\":[]}]}",
        "[]",
        "<html></html>",
    ])
    func answersThatAreNotKaban(text: String) {
        #expect(throws: NotKabanError.self) { try decode(Data(text.utf8)) }
    }

    /// Exactly one `waiting-on-me` group: a second one is not Kaban.
    @Test func aSecondWaitingGroupIsRefused() {
        let second = "{\"group\":\"waiting-on-me\",\"count\":0,\"entries\":[]}"
        #expect(throws: NotKabanError.self) { try decode(overview(entries: [], extraGroups: second)) }
    }

    /// Spec `server-connection`, "What an overview entry must hold": "Entry without a lane name", "Entry without a
    /// board name", "Card without a lane revision", and every other required key missing or mistyped.
    @Test(arguments: [
        entry(rest: "\"board_name\":\"A\""),
        entry(rest: "\"lane_name\":\"Approve\""),
        entry(rest: "\"board_name\":1,\"lane_name\":\"Approve\""),
        entry(rest: "\"board_name\":\"A\",\"lane_name\":null"),
        entry(card: "\"id\":\"t-1\",\"board\":\"a\",\"title\":\"T\",\"lane\":\"approve\""),
        entry(card: "\"id\":\"t-1\",\"board\":\"a\",\"title\":\"T\",\"lane\":\"approve\",\"lane_revision\":\"2\""),
        entry(card: "\"id\":\"t-1\",\"board\":\"a\",\"title\":\"T\",\"lane\":\"approve\",\"lane_revision\":2.5"),
        entry(card: "\"board\":\"a\",\"title\":\"T\",\"lane\":\"approve\",\"lane_revision\":2"),
        entry(card: "\"id\":\"t-1\",\"title\":\"T\",\"lane\":\"approve\",\"lane_revision\":2"),
        entry(card: "\"id\":\"t-1\",\"board\":\"a\",\"lane\":\"approve\",\"lane_revision\":2"),
        entry(card: "\"id\":\"t-1\",\"board\":\"a\",\"title\":null,\"lane\":\"approve\",\"lane_revision\":2"),
        entry(card: "\"id\":\"t-1\",\"board\":\"a\",\"title\":\"T\",\"lane_revision\":2"),
        "{\"board_name\":\"A\",\"lane_name\":\"Approve\"}",
        "{\"card\":[],\"board_name\":\"A\",\"lane_name\":\"Approve\"}",
        "\"task-0001\"",
    ])
    func entriesThatAreNotKaban(item: String) {
        #expect(throws: NotKabanError.self) { try decode(overview(entries: [entry(), item])) }
    }

    /// Nothing checks the count against the entries: more is a cut answer, fewer is believed.
    @Test func theCountIsBelieved() throws {
        let cut = try decode(overview(entries: [entry()], count: 620))
        #expect(cut.count == 620 && cut.entries.count == 1 && !cut.isComplete)
        let fewer = try decode(overview(entries: [entry(), entry()], count: 1))
        #expect(fewer.count == 1 && fewer.entries.count == 2 && fewer.isComplete)
    }
}

@Suite struct EventIDTests {
    @Test func idsSortAsStrings() {
        #expect(EventID.isAfter("1764324000000-000010", "1764324000000-000009"))
        #expect(!EventID.isAfter("1764324000000-000009", "1764324000000-000010"))
        #expect(!EventID.isAfter("1764324000000-000005", "1764324000000-000005"))
        #expect(EventID.isAfter("1764324000001-000000", "1764324000000-999999"))
        #expect(EventID.isAfter("1764324000000-000001", nil))
    }

    /// Code point by code point, not by Unicode's canonical equivalence: a precomposed letter and its decomposed
    /// form are different ids, ordered by their first differing code point.
    @Test func codePointOrder() {
        let precomposed = "\u{00E9}"
        let decomposed = "e\u{0301}"
        #expect(EventID.isAfter(precomposed, decomposed))
        #expect(!EventID.isAfter(decomposed, precomposed))
        #expect(EventID.isAfter("b", "a"))
        #expect(EventID.isAfter("ab", "a"))
    }
}
