#if canImport(Glibc)
import Glibc
#else
import Darwin
#endif
import Foundation
import NIOCore
import Vapor

struct FileServerController {

  /// A name may not exceed the longest component the filesystems in use accept
  /// (255 bytes on ext4, XFS, Btrfs and ZFS), otherwise the open fails with
  /// ENAMETOOLONG and the request ends as a 500.
  static let maxNameBytes = 255

  /// Bytes one upload may hold. A streamed body has no limit of its own, so the
  /// handler enforces this one; `MAX_UPLOAD_BYTES` overrides the default.
  static var maxUploadBytes: Int =
    Environment.get("MAX_UPLOAD_BYTES").flatMap(Int.init) ?? 100 * 1024 * 1024

  /// Bytes the whole uploads directory may hold, or nil when no quota is set.
  /// A per-file cap does not stop many files from filling the volume, so
  /// `MAX_STORAGE_BYTES` turns on the total; the directory is flat, because a
  /// name can never hold a separator, so one listing measures it.
  static var maxStorageBytes: Int? = Environment.get("MAX_STORAGE_BYTES").flatMap(Int.init)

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

    let response = req.fileio.streamFile(at: filePath)
    response.headers.replaceOrAdd(
      name: .contentDisposition,
      value: self.contentDisposition(for: upload)
    )
    response.headers.replaceOrAdd(name: "X-Content-Type-Options", value: "nosniff")
    response.headers.replaceOrAdd(
      name: "Content-Security-Policy",
      value: "sandbox; default-src 'none'"
    )
    return response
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

    // A request that carries both framing headers can be read two ways by a
    // proxy and by this server (RFC 9112 section 6.1), so it is refused.
    if self.hasAmbiguousFraming(req.headers) {
      throw Abort(.badRequest)
    }

    let limit = self.maxUploadBytes
    if self.exceedsDeclaredLimit(req.headers, limit: limit) {
      throw Abort(.payloadTooLarge)
    }

    let used = self.maxStorageBytes.map { _ in self.usedBytes(in: req.application.uploadsDir()) } ?? 0
    if let quota = self.maxStorageBytes, used >= quota {
      throw Abort(.insufficientStorage)
    }

    // O_NOFOLLOW makes the kernel refuse the open when the name became a
    // symlink after the containment check, so the write cannot leave the
    // directory through a race. O_TRUNC drops what the file held: without it a
    // shorter body leaves the tail of the old content behind. Truncating is
    // safe here because a link, a directory and a file with several hard links
    // are refused before this open.
    return req.application.fileio.openFile(
      path: filePath,
      mode: .write,
      flags: .posix(
        flags: O_CREAT | O_TRUNC | O_NOFOLLOW,
        mode: NIOFileHandle.Flags.defaultPermissions
      ),
      eventLoop: req.eventLoop
    ).flatMap { fileHandle in
      let promise = req.eventLoop.makePromise(of: HTTPStatus.self)
      var written = 0
      var completed = false

      func fail(_ error: Error) {
        guard !completed else { return }
        completed = true
        promise.fail(error)
        // Close first, then drop what was written, so a refused upload leaves
        // nothing behind for a client to repeat until the disk is full.
        _ = req.eventLoop.submit {
          try? fileHandle.close()
          try? FileManager.default.removeItem(atPath: filePath)
        }
      }

      req.body.drain { part in
        switch part {
          case .buffer(let buffer):
            written += buffer.readableBytes
            if written > limit {
              return req.eventLoop.submit { fail(Abort(.payloadTooLarge)) }
            }
            if let quota = self.maxStorageBytes, used + written > quota {
              return req.eventLoop.submit { fail(Abort(.insufficientStorage)) }
            }
            return req.application.fileio.write(
              fileHandle: fileHandle,
              buffer: buffer,
              eventLoop: req.eventLoop
            ).flatMapError { error in
              req.eventLoop.submit { fail(error) }
            }
          case .error(let error):
            return req.eventLoop.submit { fail(error) }
          case .end:
            return req.eventLoop.submit {
              guard !completed else { return }
              completed = true
              promise.succeed(.ok)
              try? fileHandle.close()
            }
        }
      }
      return promise.futureResult
    }
  }

  static func hasAmbiguousFraming(_ headers: HTTPHeaders) -> Bool {
    headers.contains(name: .contentLength) && headers.contains(name: .transferEncoding)
  }

  /// Bytes the regular files of a flat directory hold.
  static func usedBytes(in directory: String) -> Int {
    guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory) else {
      return 0
    }
    return names.reduce(0) { total, name in
      let attributes = try? FileManager.default.attributesOfItem(atPath: directory + name)
      guard attributes?[.type] as? FileAttributeType == .typeRegular,
            let size = attributes?[.size] as? NSNumber else { return total }
      return total + size.intValue
    }
  }

  /// A client that announces more than the limit is refused before a byte is
  /// read; a chunked body is caught by the counter while it is written.
  static func exceedsDeclaredLimit(_ headers: HTTPHeaders, limit: Int) -> Bool {
    guard let declared = headers.first(name: .contentLength).flatMap(Int.init) else {
      return false
    }
    return declared > limit
  }

  /// `attachment` with an ASCII fallback and an RFC 5987 `filename*`, so the
  /// browser saves the file instead of rendering it. Control characters and
  /// quotes are dropped from the fallback, which keeps a name from breaking the
  /// header apart.
  static func contentDisposition(for name: String) -> String {
    let safe = String(name.unicodeScalars.filter { $0.value >= 0x20 && $0.value != 0x7F })
    let fallback = String(safe.unicodeScalars.map { scalar -> Character in
      if scalar.value > 0x7E || scalar == "\"" || scalar == "\\" { return "_" }
      return Character(scalar)
    })
    let encoded = safe.utf8.map { byte -> String in
      let isAttributeCharacter =
        (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x5A)
        || (byte >= 0x61 && byte <= 0x7A) || "!#$&+-.^_`|~".utf8.contains(byte)
      return isAttributeCharacter ? String(UnicodeScalar(byte)) : String(format: "%%%02X", byte)
    }.joined()
    return "attachment; filename=\"\(fallback)\"; filename*=UTF-8''\(encoded)"
  }

  /// Canonicalizes `name` against `uploadsDir` and returns it only when it lands
  /// directly inside that directory as a plain file, so `report..pdf` is kept
  /// while `..`, `.`, `../../etc/passwd`, `nested/file.txt`, a link, a directory,
  /// a file with several hard links and an overlong name are refused. The name
  /// is used exactly as given: no trimming and no Unicode normalization, so a
  /// name is never silently renamed.
  static func uploadPath(for name: String, in uploadsDir: String) -> String? {
    guard !name.isEmpty, !name.contains("\0") else { return nil }

    let root = URL(fileURLWithPath: uploadsDir)
      .standardizedFileURL
      .resolvingSymlinksInPath()
    let joined = root.path + "/" + name

    // The entry is inspected before any resolution: `resolvingSymlinksInPath`
    // leaves a relative link unresolved on older Foundation (Swift 5.6 on
    // Ubuntu 20.04) and resolves an absolute one to its target, and
    // `attributesOfItem` does not traverse the link. Only a regular file with a
    // single name is written to, because `O_NOFOLLOW` does not stop a hard link
    // from carrying the write to another file.
    if let attributes = try? FileManager.default.attributesOfItem(atPath: joined) {
      guard attributes[.type] as? FileAttributeType == .typeRegular else { return nil }
      if let links = attributes[.referenceCount] as? NSNumber, links.intValue > 1 {
        return nil
      }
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

    return candidate.path
  }
}
