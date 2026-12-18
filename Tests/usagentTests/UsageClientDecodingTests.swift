import XCTest
@testable import usagent

final class UsageClientDecodingTests: XCTestCase {
    private func decode(_ resetsAt: String) throws -> UsageSnapshot {
        let json = #"{"five_hour":{"utilization":21.0,"resets_at":"\#(resetsAt)"},"seven_day":null,"seven_day_opus":null}"#
        return try UsageClient.dateDecoder.decode(UsageSnapshot.self, from: Data(json.utf8))
    }

    func testDecodesResetTimeWithoutFractionalSeconds() throws {
        let snapshot = try decode("2026-12-18T19:40:00+00:00")
        XCTAssertEqual(snapshot.fiveHour?.resetsAt, Date(timeIntervalSince1970: 1_797_622_800))
    }

    func testDecodesResetTimeWithFractionalSeconds() throws {
        let snapshot = try decode("2026-12-18T19:40:00.500+00:00")
        XCTAssertEqual(snapshot.fiveHour?.resetsAt?.timeIntervalSince1970 ?? 0, 1_797_622_800.5, accuracy: 0.001)
    }
}
