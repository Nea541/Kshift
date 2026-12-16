import CKshiftFFI
import Foundation
import XCTest
@testable import KshiftFFI

final class KshiftFFITests: XCTestCase {
    func testCreateInvalidCommandAndDestroy() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let ca = try Data(contentsOf: root.appendingPathComponent("fixtures/tls/ca.pem"))
        let client = try KshiftClient(
            endpoint: "https://localhost:65535",
            caPEM: ca,
            tlsDomain: "localhost",
            defaultDeadlineMilliseconds: 100
        )
        XCTAssertThrowsError(try client.executeCommand(Data("{not-json}".utf8))) { error in
            let error = error as? KshiftCFFIError
            XCTAssertEqual(error?.code, "invalid_argument")
        }
    }

    func testCancelTokenLifecycle() throws {
        let token = try KshiftCancelToken()
        token.cancel()
    }

    func testBufferDataTakesOwnershipAndFreesThroughDeallocator() {
        let handle: KshiftClientHandle? = nil
        var output = KshiftBuffer(data: nil, len: 0, capacity: 0)
        XCTAssertEqual(
            kshift_client_list_projects(handle, 0, nil, &output),
            KSHIFT_STATUS_INVALID_HANDLE
        )

        var errorBuffer = KshiftBuffer(data: nil, len: 0, capacity: 0)
        XCTAssertEqual(kshift_last_error_json(&errorBuffer), KSHIFT_STATUS_OK)
        let data = copyBuffer(&errorBuffer)
        XCTAssertNotNil(data)
        XCTAssertGreaterThan(data?.count ?? 0, 0)
        let json = try? JSONSerialization.jsonObject(with: data ?? Data())
        XCTAssertNotNil(json)
        XCTAssertNil(errorBuffer.data)
        XCTAssertEqual(errorBuffer.len, 0)
        XCTAssertEqual(errorBuffer.capacity, 0)
    }
}
