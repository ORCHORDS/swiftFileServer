@testable import App
import XCTVapor

final class AppTests: XCTestCase {
  func testHealthCheck() throws {
    let app = Application(.testing)
    defer { app.shutdown() }
    try configure(app)

    try app.test(.GET, "health", afterResponse: { res in
      XCTAssertEqual(res.status, .ok)
    })
  }

  func testSanitizedFileNameKeepsPlainNames() {
    XCTAssertEqual(FileServerController.sanitizedFileName("report.pdf"), "report.pdf")
    XCTAssertEqual(FileServerController.sanitizedFileName("  spaced.txt  "), "spaced.txt")
  }

  func testSanitizedFileNameRejectsPathsOutsideTheUploadsDir() {
    XCTAssertNil(FileServerController.sanitizedFileName("../../etc/passwd"))
    XCTAssertNil(FileServerController.sanitizedFileName("..%2F..%2Fsecret"))
    XCTAssertNil(FileServerController.sanitizedFileName("nested/file.txt"))
    XCTAssertNil(FileServerController.sanitizedFileName("nested\\file.txt"))
    XCTAssertNil(FileServerController.sanitizedFileName(".."))
    XCTAssertNil(FileServerController.sanitizedFileName("."))
    XCTAssertNil(FileServerController.sanitizedFileName(""))
  }
}
