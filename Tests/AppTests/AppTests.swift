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

  func testUploadPathKeepsPlainNames() {
    XCTAssertEqual(
      FileServerController.uploadPath(for: "report.pdf", in: "/tmp/uploads/"),
      "/tmp/uploads/report.pdf"
    )
  }

  func testUploadPathKeepsDoubleDotsInsideTheName() {
    XCTAssertEqual(
      FileServerController.uploadPath(for: "report..pdf", in: "/tmp/uploads/"),
      "/tmp/uploads/report..pdf"
    )
    XCTAssertEqual(
      FileServerController.uploadPath(for: "v1..2.zip", in: "/tmp/uploads/"),
      "/tmp/uploads/v1..2.zip"
    )
  }

  func testUploadPathRejectsAnythingOutsideTheUploadsDir() {
    XCTAssertNil(FileServerController.uploadPath(for: "../../etc/passwd", in: "/tmp/uploads/"))
    XCTAssertNil(FileServerController.uploadPath(for: "nested/file.txt", in: "/tmp/uploads/"))
    XCTAssertNil(FileServerController.uploadPath(for: "..", in: "/tmp/uploads/"))
    XCTAssertNil(FileServerController.uploadPath(for: ".", in: "/tmp/uploads/"))
    XCTAssertNil(FileServerController.uploadPath(for: "", in: "/tmp/uploads/"))
    XCTAssertNil(FileServerController.uploadPath(for: "/etc/passwd", in: "/tmp/uploads/"))
  }

  func testUploadRejectsPathTraversal() throws {
    let (app, root) = try makeApp()
    defer { shutdown(app, root) }

    try app.test(.POST, "upload/..%2F..%2Fetc%2Fpasswd", beforeRequest: { req in
      req.body = ByteBuffer(string: "pwned")
    }, afterResponse: { res in
      XCTAssertEqual(res.status, .badRequest)
    })
  }

  func testUploadAcceptsDoubleDotsInsideTheName() throws {
    let (app, root) = try makeApp()
    defer { shutdown(app, root) }

    try app.test(.POST, "upload/report..pdf", beforeRequest: { req in
      req.body = ByteBuffer(string: "hello")
    }, afterResponse: { res in
      XCTAssertEqual(res.status, .ok)
    })

    let written = try String(contentsOfFile: "\(root)/uploads/report..pdf", encoding: .utf8)
    XCTAssertEqual(written, "hello")
  }

  private func makeApp() throws -> (Application, String) {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString).path
    let app = Application(.testing)
    app.directory = DirectoryConfiguration(workingDirectory: root)
    try configure(app)
    return (app, root)
  }

  private func shutdown(_ app: Application, _ root: String) {
    app.shutdown()
    try? FileManager.default.removeItem(atPath: root)
  }
}
