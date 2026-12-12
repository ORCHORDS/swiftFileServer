#if canImport(Glibc)
import Glibc
#else
import Darwin
#endif
import NIOCore
import Vapor

struct FileServerController {

  /// A name may not exceed the longest component the filesystems in use accept
  /// (255 bytes on ext4, XFS, Btrfs and ZFS), otherwise the open fails with
  /// ENAMETOOLONG and the request ends as a 500.
  static let maxNameBytes = 255

  static func downloads(req: Request) async throws -> [String] {
    return try FileManager.default.contentsOfDirectory(
      atPath: req.application.uploadsDir()
    )
  }

  static func download(req: Request) async throws -> Response {
    guard let upload = req.parameters.get("file") else {
      throw Abort(.badRequest)
    }

    guard let filePath = self.uploadPath(
      for: upload,
      in: req.application.uploadsDir()
    ) else {
      throw Abort(.notFound)
    }

    guard FileManager.default.fileExists(atPath: filePath) else {
      throw Abort(.notFound)
    }

    return req.fileio.streamFile(at: filePath)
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

    // O_NOFOLLOW makes the kernel refuse the open when the name became a
    // symlink after the containment check, so the write cannot leave the
    // directory through a race.
    return req.application.fileio.openFile(
      path: filePath,
      mode: .write,
      flags: .posix(
        flags: O_CREAT | O_NOFOLLOW,
        mode: NIOFileHandle.Flags.defaultPermissions
      ),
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
  /// `../../etc/passwd`, `nested/file.txt`, a symlink, an existing directory and
  /// an overlong name are refused. The name is used
  /// exactly as given: no trimming and no Unicode normalization, so a name is
  /// never silently renamed.
  static func uploadPath(for name: String, in uploadsDir: String) -> String? {
    guard !name.isEmpty, !name.contains("\0") else { return nil }

    let root = URL(fileURLWithPath: uploadsDir)
      .standardizedFileURL
      .resolvingSymlinksInPath()
    let joined = root.path + "/" + name

    // A link in the uploads directory is refused outright, before any
    // resolution: `resolvingSymlinksInPath` leaves a relative link unresolved
    // on older Foundation (Swift 5.6 on Ubuntu 20.04) and resolves an absolute
    // one to its target, and `attributesOfItem` does not traverse the link.
    if let attributes = try? FileManager.default.attributesOfItem(atPath: joined),
       attributes[.type] as? FileAttributeType == .typeSymbolicLink {
      return nil
    }

    let candidate = URL(fileURLWithPath: joined)
      .standardizedFileURL
      .resolvingSymlinksInPath()

    guard candidate.deletingLastPathComponent().path == root.path else {
      return nil
    }

    guard candidate.lastPathComponent.utf8.count <= self.maxNameBytes else {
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
