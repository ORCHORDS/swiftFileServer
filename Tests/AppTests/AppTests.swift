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

  func testUploadPathRejectsASymlinkThatStaysInsideTheUploadsDir() throws {
    let dir = try makeUploadsDir()
    defer { try? FileManager.default.removeItem(atPath: dir) }

    FileManager.default.createFile(atPath: dir + "/target.txt", contents: Data("old".utf8))
    try FileManager.default.createSymbolicLink(
      atPath: dir + "/alias",
      withDestinationPath: dir + "/target.txt"
    )

    XCTAssertNil(FileServerController.uploadPath(for: "alias", in: dir))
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

  func testUploadPathKeepsNamesThatOnlyLookLikeTraversal() throws {
    let dir = try makeUploadsDir()
    defer { try? FileManager.default.removeItem(atPath: dir) }

    for name in ["\u{2025}", "\u{FF0E}\u{FF0E}", "\u{2024}\u{2024}\u{FF0F}etc", "caf\u{00E9}", "cafe\u{0301}"] {
      XCTAssertEqual(
        FileServerController.uploadPath(for: name, in: dir),
        resolved(dir) + "/" + name,
        "expected \(name) to stay a plain file name"
      )
    }
  }

  func testUploadPathEnforcesTheNameLengthInBytes() throws {
    let dir = try makeUploadsDir()
    defer { try? FileManager.default.removeItem(atPath: dir) }

    let ascii = String(repeating: "a", count: 255)
    XCTAssertEqual(FileServerController.uploadPath(for: ascii, in: dir), resolved(dir) + "/" + ascii)
    XCTAssertNil(FileServerController.uploadPath(for: ascii + "a", in: dir))

    let wide = String(repeating: "\u{65E5}", count: 85)
    XCTAssertEqual(wide.utf8.count, 255)
    XCTAssertEqual(FileServerController.uploadPath(for: wide, in: dir), resolved(dir) + "/" + wide)
    XCTAssertNil(FileServerController.uploadPath(for: wide + "\u{65E5}", in: dir))
  }

  func testUploadKeepsADoubleEncodedNameInsideTheUploadsDir() throws {
    let (app, root) = try makeApp()
    defer { shutdown(app, root) }

    try app.test(.POST, "upload/%252e%252e%252fetc%252fpasswd", beforeRequest: { req in
      req.body = ByteBuffer(string: "hello")
    }, afterResponse: { res in
      XCTAssertEqual(res.status, .ok)
    })

    let written = try String(
      contentsOfFile: "\(root)/uploads/%2e%2e%2fetc%2fpasswd",
      encoding: .utf8
    )
    XCTAssertEqual(written, "hello")
  }

  func testUploadRejectsAnOverlongName() throws {
    let (app, root) = try makeApp()
    defer { shutdown(app, root) }

    let name = String(repeating: "a", count: 256)
    try app.test(.POST, "upload/\(name)", beforeRequest: { req in
      req.body = ByteBuffer(string: "hello")
    }, afterResponse: { res in
      XCTAssertEqual(res.status, .badRequest)
    })
  }

  func testDownloadServesAFileAndRefusesASymlinkThatLeavesTheUploadsDir() throws {
    let (app, root) = try makeApp()
    defer { shutdown(app, root) }

    FileManager.default.createFile(
      atPath: "\(root)/uploads/notes.txt",
      contents: Data("hello".utf8)
    )
    try FileManager.default.createSymbolicLink(
      atPath: "\(root)/uploads/escape",
      withDestinationPath: "/etc/passwd"
    )

    try app.test(.GET, "download/notes.txt", afterResponse: { res in
      XCTAssertEqual(res.status, .ok)
      XCTAssertEqual(res.body.string, "hello")
    })

    try app.test(.GET, "download/escape", afterResponse: { res in
      XCTAssertEqual(res.status, .notFound)
    })
  }

  func testUploadPathRejectsAFileWithSeveralHardLinks() throws {
    let dir = try makeUploadsDir()
    defer { try? FileManager.default.removeItem(atPath: dir) }

    FileManager.default.createFile(atPath: dir + "/shared.txt", contents: Data("old".utf8))
    try FileManager.default.linkItem(atPath: dir + "/shared.txt", toPath: dir + "/alias.txt")

    XCTAssertNil(FileServerController.uploadPath(for: "alias.txt", in: dir))
    XCTAssertNil(FileServerController.uploadPath(for: "shared.txt", in: dir))
  }

  func testUploadRejectsABodyOverTheLimitAndLeavesNoFile() throws {
    let (app, root) = try makeApp()
    defer { shutdown(app, root) }

    let previous = FileServerController.maxUploadBytes
    FileServerController.maxUploadBytes = 8
    defer { FileServerController.maxUploadBytes = previous }

    try app.test(.POST, "upload/big.bin", beforeRequest: { req in
      req.body = ByteBuffer(string: String(repeating: "a", count: 64))
    }, afterResponse: { res in
      XCTAssertEqual(res.status, .payloadTooLarge)
    })

    XCTAssertFalse(FileManager.default.fileExists(atPath: "\(root)/uploads/big.bin"))
  }

  func testDeclaredLengthIsComparedWithTheLimit() {
    XCTAssertTrue(
      FileServerController.exceedsDeclaredLimit(["content-length": "999999"], limit: 8)
    )
    XCTAssertFalse(
      FileServerController.exceedsDeclaredLimit(["content-length": "8"], limit: 8)
    )
    XCTAssertFalse(FileServerController.exceedsDeclaredLimit([:], limit: 8))
  }

  func testUploadKeepsAFileThatFitsTheLimit() throws {
    let (app, root) = try makeApp()
    defer { shutdown(app, root) }

    let previous = FileServerController.maxUploadBytes
    FileServerController.maxUploadBytes = 64
    defer { FileServerController.maxUploadBytes = previous }

    try app.test(.POST, "upload/small.bin", beforeRequest: { req in
      req.body = ByteBuffer(string: String(repeating: "a", count: 64))
    }, afterResponse: { res in
      XCTAssertEqual(res.status, .ok)
    })

    XCTAssertTrue(FileManager.default.fileExists(atPath: "\(root)/uploads/small.bin"))
  }

  func testUploadReplacesTheWholeFileWhenOverwriting() throws {
    let (app, root) = try makeApp()
    defer { shutdown(app, root) }

    FileManager.default.createFile(
      atPath: "\(root)/uploads/replace.bin",
      contents: Data(String(repeating: "x", count: 100).utf8)
    )

    try app.test(.POST, "upload/replace.bin", beforeRequest: { req in
      req.body = ByteBuffer(string: "short")
    }, afterResponse: { res in
      XCTAssertEqual(res.status, .ok)
    })

    let written = try String(contentsOfFile: "\(root)/uploads/replace.bin", encoding: .utf8)
    XCTAssertEqual(written, "short")
  }

  func testDownloadSendsAttachmentHeaders() throws {
    let (app, root) = try makeApp()
    defer { shutdown(app, root) }

    FileManager.default.createFile(
      atPath: "\(root)/uploads/page.html",
      contents: Data("<script>alert(1)</script>".utf8)
    )

    try app.test(.GET, "download/page.html", afterResponse: { res in
      XCTAssertEqual(res.status, .ok)
      XCTAssertEqual(res.headers.first(name: "X-Content-Type-Options"), "nosniff")
      let disposition = res.headers.first(name: .contentDisposition) ?? ""
      XCTAssertTrue(disposition.hasPrefix("attachment; filename=\"page.html\""))
      XCTAssertTrue(disposition.contains("filename*=UTF-8''page.html"))
      XCTAssertEqual(
        res.headers.first(name: "Content-Security-Policy"),
        "sandbox; default-src 'none'"
      )
    })
  }

  func testContentDispositionKeepsAHostileNameInsideTheHeader() {
    let value = FileServerController.contentDisposition(for: "a\"b\r\nc\u{00E9}.txt")

    XCTAssertFalse(value.contains("\r"))
    XCTAssertFalse(value.contains("\n"))
    XCTAssertTrue(value.hasPrefix("attachment; filename=\"a_bc_.txt\""))
    XCTAssertTrue(value.contains("filename*=UTF-8''a%22bc%C3%A9.txt"))
  }

  func testAmbiguousFramingIsRecognised() {
    XCTAssertTrue(
      FileServerController.hasAmbiguousFraming([
        "content-length": "5", "transfer-encoding": "chunked",
      ])
    )
    XCTAssertFalse(FileServerController.hasAmbiguousFraming(["content-length": "5"]))
    XCTAssertFalse(FileServerController.hasAmbiguousFraming(["transfer-encoding": "chunked"]))
    XCTAssertFalse(FileServerController.hasAmbiguousFraming([:]))
  }

  func testUploadRejectsAFileThatWouldExceedTheStorageQuota() throws {
    let (app, root) = try makeApp()
    defer { shutdown(app, root) }

    FileManager.default.createFile(
      atPath: "\(root)/uploads/kept.bin",
      contents: Data(String(repeating: "x", count: 10).utf8)
    )

    let previous = FileServerController.maxStorageBytes
    FileServerController.maxStorageBytes = 16
    defer { FileServerController.maxStorageBytes = previous }

    try app.test(.POST, "upload/extra.bin", beforeRequest: { req in
      req.body = ByteBuffer(string: String(repeating: "y", count: 10))
    }, afterResponse: { res in
      XCTAssertEqual(res.status, .insufficientStorage)
    })

    XCTAssertFalse(FileManager.default.fileExists(atPath: "\(root)/uploads/extra.bin"))
  }

  func testUploadKeepsAFileThatFitsTheStorageQuota() throws {
    let (app, root) = try makeApp()
    defer { shutdown(app, root) }

    FileManager.default.createFile(
      atPath: "\(root)/uploads/kept.bin",
      contents: Data(String(repeating: "x", count: 10).utf8)
    )

    let previous = FileServerController.maxStorageBytes
    FileServerController.maxStorageBytes = 16
    defer { FileServerController.maxStorageBytes = previous }

    try app.test(.POST, "upload/extra.bin", beforeRequest: { req in
      req.body = ByteBuffer(string: String(repeating: "y", count: 6))
    }, afterResponse: { res in
      XCTAssertEqual(res.status, .ok)
    })

    XCTAssertTrue(FileManager.default.fileExists(atPath: "\(root)/uploads/extra.bin"))
  }

  func testUsedBytesCountsTheRegularFilesOfTheDirectory() throws {
    let dir = try makeUploadsDir()
    defer { try? FileManager.default.removeItem(atPath: dir) }

    FileManager.default.createFile(atPath: dir + "/a.bin", contents: Data(repeating: 0, count: 7))
    FileManager.default.createFile(atPath: dir + "/b.bin", contents: Data(repeating: 0, count: 5))
    try FileManager.default.createSymbolicLink(atPath: dir + "/c", withDestinationPath: "/etc/passwd")

    XCTAssertEqual(FileServerController.usedBytes(in: dir), 12)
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
