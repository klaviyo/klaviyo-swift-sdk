//
//  InboxCaptureTests.swift
//  klaviyo-swift-sdk
//
//  Created by Isobelle Lim on 10/8/26.
//

import Foundation
import KlaviyoInboxCore
import KlaviyoInboxTestSupport
#if canImport(Testing)
import Testing

@Suite
struct InboxCaptureTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeCapture(sink: InboxCaptureSink, authorized: Bool = true) -> InboxCapture {
        InboxCapture(isAuthorized: { authorized }, sink: sink, now: { [now] in now })
    }

    private var klaviyoPush: [AnyHashable: Any] {
        InboxPayloadFixtures.userInfo(InboxPayloadFixtures.full)
    }

    @Test
    func authorizedAndValidPayloadReachesTheSinkWithTheDeviceTime() async {
        let sink = RecordingInboxCaptureSink(result: .captured)
        let result = await makeCapture(sink: sink).capture(userInfo: klaviyoPush)
        #expect(result == .captured)
        #expect(sink.records.count == 1)
        #expect(sink.records.first?.attribution.transmissionID == InboxPayloadFixtures.transmissionID)
        if case let .push(push)? = sink.records.first?.content {
            #expect(push.receivedAt == now)
        } else {
            Issue.record("expected a push")
        }
    }

    @Test(arguments: ["true", "1", #""true""#, #""TRUE""#, #""TrUe""#, #"" true ""#, #""1""#, #"" 1 ""#])
    func sendToInboxTrueReachesTheSink(value: String) async {
        let sink = RecordingInboxCaptureSink(result: .captured)
        let userInfo = InboxPayloadFixtures.userInfo(InboxPayloadFixtures.minimal(sendToInbox: value))
        let result = await makeCapture(sink: sink).capture(userInfo: userInfo)
        #expect(result == .captured)
        #expect(sink.records.count == 1)
    }

    /// Raw JSON values for `send_to_inbox` that do not opt in; `nil` leaves the key out.
    private static let nonOptInValues: [String?] = [
        nil, "false", "0", "2", "-1", "1.5", "null", "{}", "\"false\"", "\"0\"", "\"2\"", "\"yes\"", "\"\""
    ]

    @Test(arguments: nonOptInValues)
    func absentOrNonTrueSendToInboxIsSkippedWithoutCallingTheSink(value: String?) async {
        let sink = RecordingInboxCaptureSink()
        let userInfo = InboxPayloadFixtures.userInfo(InboxPayloadFixtures.minimal(sendToInbox: value))
        let result = await makeCapture(sink: sink).capture(userInfo: userInfo)
        #expect(result == .skipped)
        #expect(sink.records.isEmpty)
    }

    @Test
    func aPushWithNoTitleAndNoBodyIsSkippedWithoutCallingTheSink() async {
        let sink = RecordingInboxCaptureSink()
        let userInfo = InboxPayloadFixtures.userInfo(InboxPayloadFixtures.minimalWithoutText())
        let result = await makeCapture(sink: sink).capture(userInfo: userInfo)
        #expect(result == .skipped)
        #expect(sink.records.isEmpty)
    }

    @Test
    func aPushWithOnlyATitleOrOnlyABodyReachesTheSink() async {
        for members in [#""aps": {"alert": {"title": "T"}}"#, #""aps": {"alert": {"body": "B"}}"#] {
            let sink = RecordingInboxCaptureSink(result: .captured)
            let userInfo = InboxPayloadFixtures.userInfo(InboxPayloadFixtures.minimalWithoutText(members))
            let result = await makeCapture(sink: sink).capture(userInfo: userInfo)
            #expect(result == .captured, Comment(rawValue: members))
            #expect(sink.records.count == 1)
        }
    }

    @Test
    func withoutNotificationPermissionSkipsWithoutCallingTheSink() async {
        let sink = RecordingInboxCaptureSink()
        let result = await makeCapture(sink: sink, authorized: false).capture(userInfo: klaviyoPush)
        #expect(result == .skipped)
        #expect(sink.records.isEmpty)
    }

    @Test
    func nonKlaviyoPushIsSkippedSilently() async {
        let sink = RecordingInboxCaptureSink()
        let result = await makeCapture(sink: sink).capture(userInfo: ["aps": ["alert": "hi"]])
        #expect(result == .skipped)
        #expect(sink.records.isEmpty)
    }

    @Test
    func klaviyoPushWithoutTransmissionIDIsSkipped() async {
        let sink = RecordingInboxCaptureSink()
        let userInfo = InboxPayloadFixtures.userInfo(#"{"body": {"_k": {"$flow": "F1"}}}"#)
        let result = await makeCapture(sink: sink).capture(userInfo: userInfo)
        #expect(result == .skipped)
        #expect(sink.records.isEmpty)
    }

    @Test
    func klaviyoPushWithoutCompanyIDIsSkipped() async {
        let sink = RecordingInboxCaptureSink()
        let userInfo = InboxPayloadFixtures.userInfo(
            #"{"body": {"_k": {"tm": "\#(InboxPayloadFixtures.transmissionID)"}}}"#
        )
        let result = await makeCapture(sink: sink).capture(userInfo: userInfo)
        #expect(result == .skipped)
        #expect(sink.records.isEmpty)
    }

    @Test
    func klaviyoPushWithoutAValidTimestampIsSkipped() async {
        let ids = #""tm": "\#(InboxPayloadFixtures.transmissionID)", "c": "\#(InboxPayloadFixtures.companyID)""#
        for timestamp in ["", #", "timestamp": "garbage""#] {
            let sink = RecordingInboxCaptureSink()
            let userInfo = InboxPayloadFixtures.userInfo(#"{"body": {"_k": {\#(ids)\#(timestamp)}}}"#)
            let result = await makeCapture(sink: sink).capture(userInfo: userInfo)
            #expect(result == .skipped, Comment(rawValue: timestamp))
            #expect(sink.records.isEmpty, Comment(rawValue: timestamp))
        }
    }

    @Test
    func sinkResultsPassThrough() async {
        for expected in [InboxCaptureResult.duplicate, .skipped, .captured, .failed, .timedOut] {
            let sink = RecordingInboxCaptureSink(result: expected)
            let result = await makeCapture(sink: sink).capture(userInfo: klaviyoPush)
            #expect(result == expected)
        }
    }

    @Test
    func capturingTheSamePushTwiceHandsTheSinkTwoRecordsForItToDeduplicate() async {
        // Deduplication by `tm` is the store's job; capture must not drop it silently.
        let sink = RecordingInboxCaptureSink()
        let capture = makeCapture(sink: sink)
        _ = await capture.capture(userInfo: klaviyoPush)
        _ = await capture.capture(userInfo: klaviyoPush)
        #expect(sink.records.map(\.attribution.transmissionID).count == 2)
        #expect(Set(sink.records.map(\.attribution.transmissionID)).count == 1)
    }

    @Test
    func theDefaultSinkIsTheStoreBackedOne() {
        #expect(InboxCapture.sink is InboxStoreCaptureSink)
    }

    @Test
    func slowSinkTimesOutWithoutWaitingForTheWrite() async {
        let sink = SlowSink(delay: 60)
        let capture = InboxCapture(isAuthorized: { true }, sink: sink, now: { [now] in now }, timeout: 0.05)
        let result = await capture.capture(userInfo: klaviyoPush)
        // The sink only ever answers `.captured`, so `.timedOut` means capture returned without waiting for
        // it. No wall-clock bound: a loaded CI runner can stall the timer past any fixed limit.
        #expect(result == .timedOut)
    }

    @Test
    func sinkThatAnswersBeforeTheTimeoutReturnsItsResult() async {
        let sink = SlowSink(delay: 0.01)
        let capture = InboxCapture(isAuthorized: { true }, sink: sink, now: { [now] in now }, timeout: 5)
        let result = await capture.capture(userInfo: klaviyoPush)
        #expect(result == .captured)
    }
}

private struct SlowSink: InboxCaptureSink {
    let delay: TimeInterval

    func capture(_ record: InboxRecord) async -> InboxCaptureResult {
        try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
        return .captured
    }
}

#endif
