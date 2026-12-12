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

`POST /upload/:file` stores the body as `:file` directly inside the uploads directory. A name that would land anywhere else is answered with `400`: `..`, `.`, `../../etc/passwd`, `nested/file.txt`, a symlink, an existing directory, or a name longer than 255 bytes. Names that only contain double dots, such as `report..pdf`, are accepted, and a name is stored exactly as sent (no trimming, no Unicode normalization).

`GET /download/:file` applies the same check and answers `404` for a name that is not a plain file inside the uploads directory.
