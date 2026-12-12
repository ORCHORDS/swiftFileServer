import Vapor

struct FileServerController {

  static func downloads(req: Request) async throws -> [String] {
    return try FileManager.default.contentsOfDirectory(
      atPath: req.application.uploadsDir()
    )
  }

  static func download(req: Request) async throws -> Response {
    guard let upload = req.parameters.get("file") else {
      throw Abort(.badRequest)
    }
            
    guard let _ = try await self.downloads(
      req: req
    ).first(where: { $0 == upload }) else {
      throw Abort(.notFound)
    }
    
    return req.fileio.streamFile(
      at: req.application.uploadsDir() + upload
    )
  }

  static func upload(req: Request) throws -> EventLoopFuture<HTTPStatus> {
    guard let fileName = req.parameters.get("file") else {
      throw Abort(.badRequest)
    }

    guard let filePath = self.uploadPath(
      for: fileName,
      in: req.application.uploadsDir()
    ) else {
      throw Abort(.badRequest)
    }
    
    return req.application.fileio.openFile(
      path: filePath,
      mode: .write,
      flags: .allowFileCreation(),
      eventLoop: req.eventLoop
    ).flatMap { fileHandle in
      let promise = req.eventLoop.makePromise(of: HTTPStatus.self)
      req.body.drain { part in
        switch part {
          case .buffer(let buffer):
            return req.application.fileio.write(
              fileHandle: fileHandle,
              buffer: buffer,
              eventLoop: req.eventLoop
            )
          case .error(let error):
            return req.eventLoop.submit {
              promise.fail(error)
              try fileHandle.close()
            }
          case .end:
            return req.eventLoop.submit {
              promise.succeed(.ok)
              try fileHandle.close()
            }
        }
      }
      return promise.futureResult
    }
  }

  /// Canonicalizes `name` against `uploadsDir` and returns it only when it lands
  /// directly inside that directory, so `report..pdf` is kept while `..`, `.`,
  /// `../../etc/passwd`, `nested/file.txt` and a symlink that leaves the
  /// directory are refused. The name is used exactly as given: no trimming, so
  /// a name is never silently renamed.
  static func uploadPath(for name: String, in uploadsDir: String) -> String? {
    guard !name.isEmpty, !name.contains("\0") else { return nil }

    let root = URL(fileURLWithPath: uploadsDir)
      .standardizedFileURL
      .resolvingSymlinksInPath()
    let candidate = root
      .appendingPathComponent(name)
      .standardizedFileURL
      .resolvingSymlinksInPath()

    guard candidate.deletingLastPathComponent().path == root.path else {
      return nil
    }

    var isDirectory: ObjCBool = false
    if FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDirectory),
       isDirectory.boolValue {
      return nil
    }

    return candidate.path
  }
}
