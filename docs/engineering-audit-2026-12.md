# Student Scheduler Engineering Audit

**Review date:** 2026-12-01  
**Repositories:** [Scheduler_app](https://github.com/ChukwubuikemEmerald/Scheduler_app) and [scheduler-backend](https://github.com/ChukwubuikemEmerald/scheduler-backend)  
**Review type:** Static source review. No application was run against a live database, and no deployment environment was tested.

## Executive assessment

The project has a credible local-first foundation. The Flutter client separates feature data sources, repositories, Riverpod state, and some domain logic. Local writes and their sync-outbox entries are committed in the same SQLite transaction. The processor performs sequential delivery and preserves dependency ordering. The FastAPI service uses parameterised SQL, password hashing, signed access tokens, hashed refresh tokens, and role checks for the protected example routes.

The main blockers are not basic code organisation. They are the security boundary around the public API, incomplete end-to-end sync semantics, insufficient automated tests, and development configuration that was previously fixed to loopback.

## Changes made during this review

1. **Course deletion / sync consistency:** deleting a course now queues schedule upserts with `course_sync_id: null` before queuing the course delete. This mirrors SQLite's `ON DELETE SET NULL` behaviour on the server and prevents a stale server-side schedule relationship from blocking the course deletion.
2. **Regression test:** added a SQLite FFI test that verifies local detachment and the order/content of the queued sync operations.
3. **Configurable API URL:** the sync processor now reads `API_BASE_URL` from a Dart compile-time environment value instead of requiring a source-code edit for each device/runtime.
4. **Flutter CI:** added a GitHub Actions workflow to run `flutter analyze` and `flutter test` on pushes and pull requests targeting `main`.
5. **Backend dependencies:** added a `requirements.txt` covering FastAPI, Uvicorn, SQLAlchemy, Pydantic Settings, PyJWT, pwdlib with Argon2 support, SlowAPI, and the Psycopg 3 PostgreSQL driver.
6. **Backend CI:** added a GitHub Actions workflow to install dependencies, compile Python sources, and verify that the FastAPI app imports with CI-only environment settings. This is a syntax/import check, not a substitute for API tests.

These changes have been committed. GitHub did not return check statuses for the inspected latest commits at review time, so neither workflow is being reported as green.

## Flutter client

### Architecture observed

- App bootstrap uses `ProviderScope` and `MaterialApp.router`.
- Navigation is centralised with `go_router`.
- Courses and semesters use data-source/repository abstractions and Riverpod notifiers.
- Schedules have a service and validator layer.
- SQLite schema is version 10 and includes semesters, courses, schedules, `sync_metadata`, and `sync_outbox`.
- Course, semester, and schedule records use stable sync IDs.
- The outbox coalesces pending operations for the same entity and records attempts/errors.
- Initial backfill queues existing local records in dependency order.

### Findings and recommended work

| Priority | Finding | Recommended action |
|---|---|---|
| High | The client only has a push path in the reviewed sync flow. The backend exposes a POST sync operation, but no change-feed/download path was found. | Define pull sync, server change cursors, conflict policy, and deletion tombstones before describing sync as bidirectional. |
| High | Sync requests contain no user credential, and the server sync route has no authentication dependency. | Design account ownership and authenticated device/session identity before multi-user or internet-facing use. |
| High | The API URL was hard-coded to loopback. | Fixed by adding `--dart-define=API_BASE_URL=...`. |
| High | Database migration from the earlier schedule timestamp representation throws for overnight schedules. A failed migration can prevent the database from opening. | Decide whether overnight events are unsupported or need a representation that spans days; add migration tests for every supported old schema version. |
| Medium | The sync processor has no explicit request timeout. | Add a configurable timeout and distinguish timeout, network, authentication, validation, and conflict failures. |
| Medium | Sync is manually triggered by the UI button; no automatic connectivity/resume strategy was found in the reviewed path. | Add controlled background/foreground retry when the product is ready, while retaining manual sync and clear user feedback. |
| Medium | A failed outbox item stops the current batch to preserve dependency order. This is safe for ordering but a persistent conflict can block later items indefinitely. | Add retry/backoff policy, a visible blocked-item state, and a deliberate conflict-resolution path. |
| Medium | The outbox query filters/coalesces by entity type and sync ID but has no supporting composite index in the current schema. | Add an index after measuring queue size and query plans; include it in a new migration. |
| Medium | The edit-course route casts `state.extra` directly to `Course`. A direct/deep link without that extra value can fail at runtime. | Use a path parameter and load the entity, or provide a guarded route error state. |
| Medium | Course add/edit screens await notifier methods that rethrow errors; their subsequent AsyncValue error branches may not run on those thrown paths. | Catch errors at the screen boundary or make notifier methods return/retain a consistent result state. |
| Low | The course screen exposes a database-inspection action and imports debug tooling. | Gate developer tools behind a debug-only flag or remove them from release UI. |
| Low | The course, semester, and schedule layers are not fully consistent in where interfaces and domain services live. | Standardise module boundaries gradually; avoid a broad rewrite solely for naming consistency. |

### Testing gap

The reviewed test directory contained a widget smoke test. The new course-deletion sync regression test is an initial step, not comprehensive coverage.

Recommended next tests:

- Database creation and every migration path, including rollback/failure behaviour.
- Outbox coalescing: upsert → upsert, upsert → delete, and delete → upsert.
- Backfill marker and retry behaviour.
- Dependency ordering across semesters, courses, and schedules.
- Network failure, timeout, HTTP conflict, and retry behaviour.
- Schedule overlap validation, including edits and boundary times.
- Repository tests for all three entity types.
- Widget tests for failed saves, empty states, and route error handling.

## FastAPI backend

### Architecture and security observations

- `main.py` currently combines course CRUD, sync request handling, and app configuration.
- `registration.py` contains registration, login, refresh, logout, and example protected routes.
- `security.py` provides password hashing, JWT validation, user lookup, and role checks.
- Database access is performed with SQLAlchemy connections and parameterised SQL statements.
- Configuration is loaded from environment variables through Pydantic Settings.

### Findings and recommended work

| Priority | Finding | Recommended action |
|---|---|---|
| Critical before public deployment | Course CRUD routes and `POST /api/sync` do not require authentication. A sync UUID is an identifier, not proof of ownership. | Require authentication on all user data routes. Add an owner/user relationship to synced records and scope every read, update, and delete by the authenticated owner. |
| Critical before public deployment | The sync schema does not demonstrate per-user or per-device ownership. | Design ownership, device registration, revocation, and data isolation before enabling multiple users. |
| High | Refresh-token rotation selects a token and revokes it in separate logical steps without an explicit row lock. Concurrent refresh requests may both observe an active token. | Make token consumption atomic (for example, row-lock the token inside the transaction) and create the replacement token in the same transaction. |
| High | The backend initially had no dependency manifest. | Added a bounded `requirements.txt` including the Psycopg 3 driver and updated setup instructions. Pin and lock exact versions when the deployment environment is selected. |
| High | No backend automated tests were found at the reviewed test paths. The new CI currently checks compilation and application import only. | Add isolated tests for auth, course CRUD, sync validation, idempotency, FK conflicts, and concurrent refresh. |
| Medium | Registration maps any database integrity error to “username already exists”, even if the email constraint caused the failure. | Inspect the violated constraint and return an accurate, non-sensitive conflict response. |
| Medium | PATCH permits explicit null values for fields that are non-null in the database; the resulting integrity error is reported as a duplicate-code conflict. | Reject null for non-nullable fields and separate validation, uniqueness, and other integrity failures. |
| Medium | Login is rate-limited, but registration and refresh do not show equivalent abuse controls. | Add appropriate endpoint-specific throttling and monitoring. |
| Medium | CORS origins are hard-coded. | Move allowed origins into environment configuration and use environment-specific values. |
| Medium | Course list responses have no pagination in the reviewed implementation. | Add pagination before datasets become large. |
| Low | CRUD, auth, and sync concerns are concentrated in a small number of modules. | Split routers, schemas, services, and persistence operations as the API grows; preserve the current working behaviour during extraction. |

## Sync contract: current observed behaviour

The client sends one outbox item at a time to `POST /api/sync`. The server upserts by stable `sync_id`, resolves parent references by sync ID, and treats deletion of an already-absent entity as success. The client removes an outbox entry after a successful HTTP response and records failures for later retry.

This provides a useful **at-least-once push foundation**. It is not yet a complete multi-device synchronisation protocol.

Before production use, define:

1. Authenticated owner/device identity on every sync request.
2. A pull/change-feed endpoint with a stable cursor.
3. Tombstones or another durable representation of server-side deletions.
4. Conflict detection and resolution for concurrent edits from multiple devices.
5. Atomic batch semantics or explicit per-item acknowledgements.
6. Request idempotency and replay guarantees.
7. Retry/backoff, dead-letter handling, and observability.
8. Schema/version compatibility between old clients and new server payloads.

## Recommended implementation order

1. **Security boundary:** account ownership, authenticated CRUD, authenticated sync, and device/session handling.
2. **Sync correctness:** pull protocol, tombstones, conflict policy, and retry/timeout behaviour.
3. **Data safety:** migration tests, migration handling for overnight schedules, and backup/restore strategy.
4. **Automated verification:** meaningful Flutter repository/domain tests and FastAPI test suite with an isolated test database.
5. **Maintainability:** split backend modules, standardise feature boundaries, and remove/gate debug UI.
6. **Release readiness:** dependency manifests/lock strategy, environment configuration, CI, deployment, logs, and monitoring.

## Review limitations

This review is based on source files retrieved from the connected GitHub repositories. It did not include a live database schema inspection, execution of Flutter or Python tests, dependency vulnerability scanning, penetration testing, or deployment review. Findings should be revalidated when those environments are available.
