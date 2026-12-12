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

  func testUploadPathKeepsPlainNames() throws {
    let dir = try makeUploadsDir()
    defer { try? FileManager.default.removeItem(atPath: dir) }

    XCTAssertEqual(
      FileServerController.uploadPath(for: "report.pdf", in: dir),
      resolved(dir) + "/report.pdf"
    )
  }

  func testUploadPathKeepsDoubleDotsInsideTheName() throws {
    let dir = try makeUploadsDir()
    defer { try? FileManager.default.removeItem(atPath: dir) }

    XCTAssertEqual(
      FileServerController.uploadPath(for: "report..pdf", in: dir),
      resolved(dir) + "/report..pdf"
    )
    XCTAssertEqual(
      FileServerController.uploadPath(for: "v1..2.zip", in: dir),
      resolved(dir) + "/v1..2.zip"
    )
  }

  func testUploadPathRejectsAnythingOutsideTheUploadsDir() throws {
    let dir = try makeUploadsDir()
    defer { try? FileManager.default.removeItem(atPath: dir) }

    XCTAssertNil(FileServerController.uploadPath(for: "../../etc/passwd", in: dir))
    XCTAssertNil(FileServerController.uploadPath(for: "nested/file.txt", in: dir))
    XCTAssertNil(FileServerController.uploadPath(for: "/etc/passwd", in: dir))
    XCTAssertNil(FileServerController.uploadPath(for: "..", in: dir))
    XCTAssertNil(FileServerController.uploadPath(for: ".", in: dir))
    XCTAssertNil(FileServerController.uploadPath(for: "", in: dir))
  }

  func testUploadPathRejectsASymlinkThatLeavesTheUploadsDir() throws {
    let dir = try makeUploadsDir()
    defer { try? FileManager.default.removeItem(atPath: dir) }

    try FileManager.default.createSymbolicLink(
      atPath: dir + "/escape",
      withDestinationPath: "/etc/passwd"
    )

    XCTAssertNil(FileServerController.uploadPath(for: "escape", in: dir))
  }

  func testUploadPathRejectsASymlinkWithARelativeTarget() throws {
    let dir = try makeUploadsDir()
    let root = URL(fileURLWithPath: dir).deletingLastPathComponent().path
    defer { try? FileManager.default.removeItem(atPath: root) }

    FileManager.default.createFile(atPath: root + "/outside.txt", contents: Data("secret".utf8))
    try FileManager.default.createSymbolicLink(
      atPath: dir + "/escape",
      withDestinationPath: "../outside.txt"
    )

    XCTAssertNil(FileServerController.uploadPath(for: "escape", in: dir))
  }

  func testUploadPathRejectsAnExistingDirectory() throws {
    let dir = try makeUploadsDir()
    defer { try? FileManager.default.removeItem(atPath: dir) }

    try FileManager.default.createDirectory(
      atPath: dir + "/folder",
      withIntermediateDirectories: true
    )

    XCTAssertNil(FileServerController.uploadPath(for: "folder", in: dir))
    XCTAssertNil(FileServerController.uploadPath(for: "folder/", in: dir))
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

  private func makeUploadsDir() throws -> String {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString).path + "/uploads/"
    try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    return dir
  }

  private func resolved(_ dir: String) -> String {
    URL(fileURLWithPath: dir).standardizedFileURL.resolvingSymlinksInPath().path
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
