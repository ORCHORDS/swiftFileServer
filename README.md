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

`POST /upload/:file` stores the body as `:file` directly inside the uploads directory. A name that would land anywhere else (`..`, `../../etc/passwd`, `nested/file.txt`, a symlink that points outside the directory, an existing directory) is answered with `400`; names that only contain double dots, such as `report..pdf`, are accepted.
