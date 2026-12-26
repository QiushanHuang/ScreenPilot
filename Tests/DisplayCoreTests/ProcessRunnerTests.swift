import Foundation
import XCTest
@testable import DisplayCore

final class ProcessRunnerTests: XCTestCase {
    private func shell(_ script: String, timeout: TimeInterval = 4) throws -> ProcessResult {
        try ProcessRunner.run(executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", script], timeout: timeout)
    }

    func testPreservesInterleavedOutputAndNonzeroExit() throws {
        let result = try shell("printf first; printf error >&2; printf last; exit 7")
        XCTAssertEqual(result.output, Data("firsterrorlast".utf8))
        XCTAssertEqual(result.code, 7)
        XCTAssertFalse(result.timedOut)
    }

    func testDrainsBinaryOutputLargerThanPipeCapacity() throws {
        let size = 2 * 1024 * 1024 + 31
        let result = try shell("printf start; /usr/bin/head -c \(size) /dev/zero >&2; printf end")
        XCTAssertEqual(result.code, 0)
        XCTAssertFalse(result.timedOut)
        XCTAssertEqual(result.output, Data("start".utf8) + Data(count: size) + Data("end".utf8))
    }

    func testTimeoutPreservesPartialOutputEvenWhenTermIsIgnored() throws {
        let start = ProcessInfo.processInfo.systemUptime
        let result = try shell("trap '' TERM; printf started >&2; exec /bin/sleep 5", timeout: 0.25)
        XCTAssertTrue(result.timedOut)
        XCTAssertEqual(result.code, -1)
        XCTAssertEqual(result.output, Data("started".utf8))
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 2)
    }

    func testExitDoesNotWaitForInheritedWriterToClose() throws {
        let start = ProcessInfo.processInfo.systemUptime
        let result = try shell("/bin/sleep 2 & printf done")
        XCTAssertEqual(result.code, 0)
        XCTAssertFalse(result.timedOut)
        XCTAssertEqual(result.output, Data("done".utf8))
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 1.5)
    }

    func testContinuousOutputDoesNotExtendTheDeadline() throws {
        let start = ProcessInfo.processInfo.systemUptime
        let result = try shell(#"i=0; while [ "$i" -lt 5000000 ]; do printf x; i=$((i+1)); done"#, timeout: 0.25)
        XCTAssertTrue(result.timedOut)
        XCTAssertEqual(result.code, -1)
        XCTAssertFalse(result.output.isEmpty)
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 2)
    }

    func testClosedStreamsAreNotAnExitSignal() throws {
        let result = try shell("exec 1>&- 2>&-; exec /bin/sleep 5", timeout: 0.15)
        XCTAssertTrue(result.timedOut)
        XCTAssertEqual(result.code, -1)
        XCTAssertTrue(result.output.isEmpty)
    }

    func testLaunchErrorThrows() {
        XCTAssertThrowsError(try ProcessRunner.run(executable: URL(fileURLWithPath: "/nonexistent/ScreenPilotFixture"), arguments: []))
    }

    func testRunawayOutputIsRejectedInsteadOfReturningTruncatedJSON() {
        let size = ProcessRunner.maximumOutputBytes + 1024 * 1024
        XCTAssertThrowsError(try shell("exec /usr/bin/head -c \(size) /dev/zero")) { error in
            XCTAssertEqual((error as? POSIXError)?.code, .EFBIG)
        }
    }
}
