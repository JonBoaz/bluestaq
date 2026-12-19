# TeamNotes REST API — Rust + Axum + SQL Server

This project calls the eight existing TeamNotes stored procedures and converts their result sets into typed JSON. It does not add any audit functionality or change your five-table model. SQL Server remains responsible for persistence, referential integrity and the existing multi-table transactions.

## Architecture

```text
Browser / Mobile / Service
         | HTTP + JSON + bearer token
         v
Axum router and authentication middleware
         | typed request / authenticated actor ID
         v
Repository (db.rs)
         | bb8 connection pool + Tiberius parameter binding
         v
SQL Server / TeamNotes stored procedures
         | SQL result rows
         v
Serde JSON response / HTTP status
```

| File | Responsibility |
|---|---|
| `src/main.rs` | Configuration, listener and shutdown |
| `src/routes.rs` | Eight REST operations and a liveness endpoint |
| `src/auth.rs` | Token-to-UserId mapping and authenticated actor |
| `src/db.rs` | Pooled SQL Server calls and membership owner checks |
| `src/models.rs` | Request validation and SQL-to-JSON mapping |
| `src/error.rs` | Procedure-specific SQL error to HTTP/JSON mapping |
| `sql/TeamNotes.sql` | Your original schema/procedures, normalized from Markdown into an executable script |
| `sql/recommended_indexes.sql` | Optional indexes previously discussed |
| `sql/grant_permissions.sql` | Example least-privilege database grants |
| `sql/seed_test_users.sql` | Optional development identities |
| `openapi.json` | OpenAPI 3.0 description for Postman or Swagger tooling |
| `scripts/smoke_test.py` | Live HTTP integration checks; needs a running API and SQL Server |

## 1. Prerequisites and database

- Install the current stable Rust toolchain from https://rustup.rs/ (includes Cargo).
- Microsoft SQL Server 2017 or later, with TCP enabled and an accessible TCP port (1433 in the example).
- Run `sql/TeamNotes.sql` in SQL Server Management Studio (SSMS) **only if TeamNotes does not exist**. If you already created your database and procedures, skip this step. The script is not a migration for an existing installation.
- Optionally execute `sql/recommended_indexes.sql`.
- Provision a dedicated SQL Server login and database user `teamnotes_app`, then execute `sql/grant_permissions.sql` as a DBA. Do not run the service as `sa`, `db_owner`, or an account with general table write permission. The grants allow execution of the eight procedures and a column-limited ownership check on `Channel` for membership changes.
- Users must already exist in `dbo.[User]`; the supplied SQL model has no user-management procedure. For a disposable development database, run `sql/seed_test_users.sql` and record the two returned IDs.

## 2. Configuration

Copy `.env.example` to `.env` (`Copy-Item .env.example .env` in PowerShell, or `cp .env.example .env` in Bash). Set the real SQL Server connection string and token registry. Example configuration structure:

```dotenv
DATABASE_URL='Server=tcp:localhost,1433;Database=TeamNotes;User ID=teamnotes_app;Password=REPLACE_ME;Encrypt=true;TrustServerCertificate=false;'
TEAMNOTES_API_TOKENS='{"REPLACE_WITH_RANDOM_OWNER_TOKEN":1,"REPLACE_WITH_RANDOM_MEMBER_TOKEN":2}'
BIND_ADDRESS=127.0.0.1:3000
DB_POOL_SIZE=10
RUST_LOG=teamnotes_api=info
```

Generate two different 32-byte random tokens, expressed as 64 hexadecimal characters. For example, with Python installed:

```bash
python -c "import secrets; print(secrets.token_hex(32))"
```

Repeat for each user, and replace the token placeholders and the example IDs in `.env` with the actual values. Never share the tokens or commit `.env`.

The SQL driver uses an ADO-style connection string, not an HTTP URL. Use the hostname matching the SQL Server certificate and a trusted certificate chain. If you have a named SQL Server instance, enable TCP/IP and set/use its actual fixed TCP port. For isolated local development with a self-signed certificate only, `TrustServerCertificate=true` can temporarily allow the connection; do not disable server-certificate validation in production. The API binds to localhost by default.

## 3. Build and start

Open the project folder in a terminal or IDE.

```bash
cargo fmt
cargo check
cargo test
cargo run
```

The first build resolves dependencies from crates.io and generates `Cargo.lock`. Keep the resulting lockfile under source control. Once running, the liveness endpoint is `http://127.0.0.1:3000/health`. It returns `{"status":"ok"}` and does not test SQL Server connectivity. Initial startup requires one pool connection to SQL Server.

## 4. API endpoints

Each API call carries `Authorization: Bearer <token>`. The server resolves the actor's `UserId` from the token configuration, not from request parameters. All IDs are signed 64-bit integers; positive IDs are required. Mutations return the row produced by SQL Server. Lists return a JSON array. `POST` creates resources, `PATCH` changes them, and `DELETE` removes membership.

| HTTP | Route | SQL stored procedure | JSON body | Success |
|---|---|---|---|---|
| GET | `/api/channels` | GetChannelsByUserId | — | 200, array of channel summaries |
| GET | `/api/channels/{channel_id}/notes` | GetChannelNotesByUserId | — | 200, array of notes |
| POST | `/api/channels` | CreateChannel | `{"channelName":"Engineering"}` | 201, channel |
| PATCH | `/api/channels/{channel_id}` | UpdateChannelName | `{"channelName":"Development"}` | 200, channel |
| POST | `/api/channels/{channel_id}/users` | AddUserToChannel | `{"userId":2}` | 201, membership ID |
| DELETE | `/api/channels/{channel_id}/users/{user_id}` | RemoveUserFromChannel | — | 200, rows deleted |
| POST | `/api/channels/{channel_id}/notes` | CreateChannelNote | `{"message":"Hello team"}` | 201, note |
| PATCH | `/api/channels/{channel_id}/notes/{note_id}` | UpdateChannelNote | `{"message":"Updated message"}` | 200, note |

The target user's ID is sent only when adding or removing membership. For those two operations, the API first checks that the authenticated actor owns the channel. The other stored procedures receive the authenticated actor ID as their `@UserId` argument. No authentication claims are accepted from JSON.

### PowerShell examples (Windows)

Set `$token` to the owner token from your local configuration without sharing it. The example target member ID `2` must be replaced by a real user ID.

```powershell
$base = 'http://127.0.0.1:3000/api'
$headers = @{ Authorization = "Bearer $token" }

# Create channel (automatically adds the owner as a member)
$channel = Invoke-RestMethod -Method Post -Uri "$base/channels" -Headers $headers `
  -ContentType 'application/json' -Body (@{ channelName = 'Engineering' } | ConvertTo-Json)
$channelId = $channel.channelId

# Get channels
Invoke-RestMethod -Method Get -Uri "$base/channels" -Headers $headers

# Rename channel
Invoke-RestMethod -Method Patch -Uri "$base/channels/$channelId" -Headers $headers `
  -ContentType 'application/json' -Body (@{ channelName = 'Development' } | ConvertTo-Json)

# Add a member
$memberId = 2
Invoke-RestMethod -Method Post -Uri "$base/channels/$channelId/users" -Headers $headers `
  -ContentType 'application/json' -Body (@{ userId = $memberId } | ConvertTo-Json)

# Create note, then retrieve notes
$note = Invoke-RestMethod -Method Post -Uri "$base/channels/$channelId/notes" -Headers $headers `
  -ContentType 'application/json' -Body (@{ message = 'Database ready' } | ConvertTo-Json)
$noteId = $note.noteId
Invoke-RestMethod -Method Get -Uri "$base/channels/$channelId/notes" -Headers $headers

# Edit your own note
Invoke-RestMethod -Method Patch -Uri "$base/channels/$channelId/notes/$noteId" -Headers $headers `
  -ContentType 'application/json' -Body (@{ message = 'Database ready for testing' } | ConvertTo-Json)

# Remove member
Invoke-RestMethod -Method Delete -Uri "$base/channels/$channelId/users/$memberId" -Headers $headers
```

### curl example (Bash)

```bash
curl -sS http://127.0.0.1:3000/api/channels \
  -H "Authorization: Bearer $TEAMNOTES_OWNER_TOKEN"
```

### JSON response examples

List channels:

```json
[
  {
    "channelId": 10,
    "channelName": "Engineering",
    "timestamp": "2026-12-19T16:00:00.123Z"
  }
]
```

Create/rename channel:

```json
{
  "channelId": 10,
  "channelName": "Engineering",
  "createdByUserId": 1,
  "timestamp": "2026-12-19T16:00:00.123Z"
}
```

List channel notes (the CREATE and UPDATE results have the same note fields except `channelName`, which is not returned by those procedures):

```json
[
  {
    "channelId": 10,
    "channelName": "Engineering",
    "noteId": 101,
    "createdByUserId": 1,
    "message": "Database ready",
    "timestamp": "2026-12-19T16:01:00.456Z"
  }
]
```

Add member: `{"channelUserId":25}`. Remove member: `{"rowsDeleted":1}` (0 if no membership existed).

### Errors

All API-level errors use a consistent JSON envelope, for example:

```json
{"error":{"code":"forbidden","message":"The requested resource does not exist or you are not authorized."}}
```

| HTTP code | Meaning |
|---:|---|
| 400 | Invalid ID/name or malformed JSON |
| 401 | Missing or invalid bearer token |
| 403 | Stored procedure or membership owner check denied the write |
| 404 | Missing endpoint or user missing when creating a channel |
| 405 | Incorrect HTTP method |
| 409 | Duplicate membership or SQL constraint conflict |
| 413 | JSON body exceeds 1 MiB |
| 415 | Wrong request content type |
| 422 | JSON fields invalid or missing |
| 500 | Unexpected SQL error or result-contract mismatch |
| 503 | Pool unavailable, connectivity failure or transient SQL locking error |

As defined by your existing `GetChannelNotesByUserId`, an inaccessible, nonexistent, or empty channel all return `200 []`. The API deliberately preserves that behavior rather than adding a second SQL check.

## 5. Tests

`cargo test` runs unit tests for input validation, token authentication, error-code mapping and response serialization. For the actual integration flow, start the service with a disposable development database and two configured, distinct user tokens. Set these environment variables in the terminal running the Python smoke script:

```powershell
$env:TEAMNOTES_OWNER_TOKEN = '<owner token from local configuration>'
$env:TEAMNOTES_MEMBER_TOKEN = '<member token from local configuration>'
$env:TEAMNOTES_OWNER_ID = '1'  # replace with actual ID
$env:TEAMNOTES_MEMBER_ID = '2' # replace with actual ID
python scripts/smoke_test.py
```

It creates a uniquely named channel and tests all eight procedures, authorization failures, duplicate membership, invalid inputs and the empty-list behavior. It intentionally leaves the created channel and notes in SQL Server because your model has no deletion procedure for channels or notes. Use a test database only. No runtime tests were performed in the delivery environment because it lacks Rust/Cargo and SQL Server.

## 6. Important design decisions and limitations

- Authentication is a deliberate local-development mechanism using configured random bearer tokens. For production, replace `TokenRegistry` with a validated identity provider (OIDC/JWT), bind claims to your User table, rotate/revoke credentials, and require HTTPS in front of Axum. Token registry entries are trusted configuration, not a user-account service.
- `AddUserToChannel` and `RemoveUserFromChannel` only take a target user ID in the original schema. `db.rs` uses a parameterized SQL batch to check channel ownership before invoking either procedure. Your current API never transfers ownership or deletes channels. If those operations are added later, put owner authorization inside the stored procedures' transactions to avoid a check/use race. As in your SQL, the owner may remove their own membership without deleting the channel or transferring ownership.
- No API changes the SQL schema or adds audit logging. The API relies on the existing database constraints, sorting, and transactions; create channel/note do not open a second transaction in Rust.
- Channel names are trimmed and checked against SQL Server's 255 UTF-16-unit limit. Empty notes remain allowed by your existing schema; request JSON is limited to 1 MiB. SQL timestamps are assumed UTC and serialized as RFC 3339 (with `Z`); rename preserves original creation time and note update changes its timestamp.
- IDs are JSON integer numbers; JavaScript cannot represent all signed 64-bit values exactly. If IDs can exceed `Number.MAX_SAFE_INTEGER`, change the external JSON ID contract to decimal strings before production use.
- Shared notes are still updated in every channel they belong to. There is no optimistic concurrency version, pagination or real-time messaging yet. Add query/response limits and monitor timeouts and pool sizing for production workloads. No automatic retry is performed for mutations (avoids duplicating operations after an uncertain response).
- The application has diagnostic logs only, not an audit table or history of data modifications. Request bodies, credentials and raw SQL error messages are not intentionally logged.
- Review and run `cargo check`, `cargo test`, and the live smoke test before deployment. Dependency versions are compatible by documented version ranges; there is no generated `Cargo.lock` because Cargo is absent from the delivery environment.

## References

- Axum: https://docs.rs/axum/0.8/axum/
- SQL Server driver: https://docs.rs/tiberius/0.12.3/tiberius/struct.Client.html
- Connection pool: https://docs.rs/bb8-tiberius/0.16.0/bb8_tiberius/struct.ConnectionManager.html
