# swiftFileServer
A tiny file server written in `swift` and built by docker.

#### Requirements
- swift 5+

#### Env vars
- VOLUME_PATH

#### Getting started
```sh
docker compose up --build
```
The uploads volume is mounted at `/run`, so set `VOLUME_PATH=/run` (the compose file does) to keep files across restarts.

#### Endpoints

|METHOD|PATH|RESPONSE|
|---|---|---|
|GET|/downloads|[String]|
|GET|/download/file.x|[HTTPStatus]|
|POST|/upload/file.x|[HTTPStatus]|

`POST /upload/:file` stores the body as `:file` directly inside the uploads directory. A name that would land anywhere else is answered with `400`: `..`, `.`, `../../etc/passwd`, `nested/file.txt`, a symlink, a directory or any other entry that is not a plain file, a file with more than one hard link, or a name longer than 255 bytes. Names that only contain double dots, such as `report..pdf`, are accepted, and a name is stored exactly as sent (no trimming, no Unicode normalization).

An upload may hold `MAX_UPLOAD_BYTES` bytes (100 MB by default). A body over the limit is answered with `413` and nothing is left on disk.

`MAX_STORAGE_BYTES` caps what the whole uploads directory may hold; an upload that would cross it is answered with `507` and nothing is left on disk. Without the variable there is no total cap. A request that carries both `Content-Length` and `Transfer-Encoding` is answered with `400`.

`GET /download/:file` applies the same name check, answers `404` for a name that is not a plain file inside the uploads directory, and sends `Content-Disposition: attachment`, `X-Content-Type-Options: nosniff` and `Content-Security-Policy: sandbox; default-src 'none'`, so an uploaded HTML or SVG file is saved instead of rendered on this origin.
