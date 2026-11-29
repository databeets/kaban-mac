import Testing

@testable import KabanCore

private let e1 = eventID(1)
private let e2 = eventID(2)
private let e3 = eventID(3)
private let e4 = eventID(4)
private let e5 = eventID(5)
private let e6 = eventID(6)

/// A scheduler whose connect read has been answered with `lastEvent`.
private func connected(lastEvent: String?) -> ReadScheduler {
    var scheduler = ReadScheduler()
    #expect(scheduler.connect() == .connect)
    #expect(scheduler.answered(lastEvent: lastEvent) == nil)
    #expect(!scheduler.isOpen)
    return scheduler
}

@Suite struct ReadSchedulerTests {
    /// Spec `waiting-cards`, "Every kind of event": each id after `last_event` calls for one read.
    @Test func everyEventAfterTheAnswerCallsForARead() {
        var scheduler = connected(lastEvent: e1)
        for id in [e2, e3, e4, e5, e6] {
            #expect(scheduler.event(id) == .event)
            #expect(scheduler.isOpen)
            #expect(scheduler.answered(lastEvent: id) == nil)
        }
    }

    /// Spec `waiting-cards`, "An event already reflected": equal to and older than `last_event`.
    @Test func anEventAlreadyReflected() {
        var scheduler = connected(lastEvent: e5)
        #expect(scheduler.event(e5) == nil)
        #expect(scheduler.event(e3) == nil)
        #expect(!scheduler.isOpen)
    }

    /// Spec `waiting-cards`, "No event yet": a `null` `last_event` makes every event call for a read.
    @Test func noEventYet() {
        var scheduler = connected(lastEvent: nil)
        #expect(scheduler.event(e1) == .event)
        #expect(scheduler.answered(lastEvent: nil) == nil)
        #expect(scheduler.event("0") == .event)
    }

    /// Spec `waiting-cards`, "Events during a read lead to one more read".
    @Test func eventsDuringAReadLeadToOneMore() {
        var scheduler = connected(lastEvent: nil)
        #expect(scheduler.event(e1) == .event)
        #expect(scheduler.event(e2) == nil)
        #expect(scheduler.event(e3) == nil)
        #expect(scheduler.event(e4) == nil)
        #expect(scheduler.answered(lastEvent: e1) == .event)
        #expect(scheduler.isOpen)
        #expect(scheduler.answered(lastEvent: e4) == nil)
        #expect(!scheduler.isOpen)
    }

    /// Spec `waiting-cards`, "Events the answer already reflects".
    @Test func eventsTheAnswerReflects() {
        var scheduler = connected(lastEvent: nil)
        #expect(scheduler.event(e1) == .event)
        #expect(scheduler.event(e2) == nil)
        #expect(scheduler.answered(lastEvent: e2) == nil)
        #expect(!scheduler.isOpen)
    }

    /// An event during a read with an answer whose `last_event` is `null` (a server on fresh data) is read again.
    @Test func eventsDuringAReadAnsweredWithNull() {
        var scheduler = connected(lastEvent: e3)
        #expect(scheduler.event(e4) == .event)
        #expect(scheduler.event(e1) == nil)
        #expect(scheduler.answered(lastEvent: nil) == .event)
    }

    /// Events received in any order during a read: the newest decides.
    @Test func theNewestEventDuringAReadDecides() {
        var scheduler = connected(lastEvent: e1)
        #expect(scheduler.event(e2) == .event)
        #expect(scheduler.event(e5) == nil)
        #expect(scheduler.event(e3) == nil)
        #expect(scheduler.answered(lastEvent: e4) == .event)
    }

    /// Spec `server-connection`, "A move during the first read is counted", and `question-banners`, "Question
    /// during the first read": an event during the connect read that its answer does not reflect.
    @Test func anEventDuringTheConnectRead() {
        var scheduler = ReadScheduler()
        #expect(scheduler.connect() == .connect)
        #expect(scheduler.event(e2) == nil)
        #expect(scheduler.answered(lastEvent: e1) == .event)
        var reflected = ReadScheduler()
        _ = reflected.connect()
        #expect(reflected.event(e2) == nil)
        #expect(reflected.answered(lastEvent: e2) == nil)
    }

    /// Spec `waiting-cards`, "Reads never overlap": twenty events, at most one open and one waiting.
    @Test func manyEventsMakeTwoReads() {
        var scheduler = connected(lastEvent: e1)
        var reads = 0
        for number in 2...21 where scheduler.event(eventID(number)) != nil { reads += 1 }
        #expect(reads == 1)
        if scheduler.answered(lastEvent: e2) != nil { reads += 1 }
        #expect(scheduler.answered(lastEvent: eventID(21)) == nil)
        #expect(reads == 2)
    }

    /// Spec `waiting-cards`, "The interval adds no read during an open read": an interval falling due while a read is open
    /// is dropped, since that read's answer restarts the 60 seconds.
    @Test func theIntervalWaitsForAnOpenRead() {
        var scheduler = connected(lastEvent: e1)
        #expect(scheduler.event(e2) == .event)
        #expect(scheduler.intervalElapsed() == nil)
        #expect(scheduler.isOpen)
        #expect(scheduler.answered(lastEvent: e2) == nil)
        #expect(!scheduler.isOpen)
    }

    /// An interval and an event both waiting make one read, not two.
    @Test func anIntervalAndAnEventWaitingMakeOneRead() {
        var scheduler = connected(lastEvent: e1)
        #expect(scheduler.event(e2) == .event)
        #expect(scheduler.intervalElapsed() == nil)
        #expect(scheduler.event(e3) == nil)
        #expect(scheduler.answered(lastEvent: e2) == .event)
        #expect(scheduler.answered(lastEvent: e3) == nil)
    }

    @Test func theIntervalReadsAtOnceWhenNothingIsOpen() {
        var scheduler = connected(lastEvent: e1)
        #expect(scheduler.intervalElapsed() == .periodic)
        #expect(scheduler.isOpen)
        #expect(scheduler.event(e2) == nil)
        #expect(scheduler.answered(lastEvent: e1) == .event)
    }
}
