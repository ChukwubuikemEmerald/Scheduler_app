# Engineering Audit — Student Scheduler

**Review date:** 2026-12-01  
**Repositories reviewed:** [Scheduler_app](https://github.com/ChukwubuikemEmerald/Scheduler_app) and [scheduler-backend](https://github.com/ChukwubuikemEmerald/scheduler-backend)  
**Review type:** Static source review through the connected GitHub repositories. No code was executed, no database was connected, and no automated tests were run.

## Executive assessment

The project has moved beyond a basic CRUD exercise. The mobile app has a local SQLite data model, versioned migrations, stable sync identifiers, an outbox, and a processor that batches pending operations. The backend has FastAPI endpoints, password hashing, JWT access tokens, hashed refresh tokens, and SQL upserts.

The main risk is that the current synchronisation and data APIs are not yet protected by authenticated per-user authorisation. The next priority should be defining ownership and access boundaries before adding more features or treating the sync API as deployable.

## Findings

### P0 — Protect synchronisation and user data with authentication and ownership

**Evidence:** The backend exposes `POST /api/sync` and course CRUD endpoints without an authentication dependency. The sync payload identifies records by UUID, but the endpoint does not establish which authenticated user owns a record or is allowed to modify it.

**Impact:** A caller who can reach the API can attempt to create, update, or delete records without proving account ownership. UUIDs reduce guessability but are not an authorisation mechanism.

**Required work:**
1. Require a valid access token for all private course and sync operations.
2. Add an explicit owner/user relationship to server-side records.
3. Scope every read, upsert, and delete to the authenticated user.
4. Ensure a sync identifier cannot be claimed or overwritten across accounts.
5. Add tests for unauthenticated access and cross-user access attempts.

### P1 — Make the mobile API endpoint environment-configurable

**Evidence:** `sync_processor_provider.dart` constructs the processor with `http://127.0.0.1:8000`.

**Impact:** Loopback refers to the device itself on a physical phone, not the developer's computer. The address is also unsuitable for a deployed application and uses unencrypted HTTP.

**Required work:**
- Inject a base URL through environment/build configuration.
- Document Android emulator, iOS simulator, physical-device, and production configurations.
- Require HTTPS for non-local deployments.
- Add tests that verify endpoint construction and configuration.

### P1 — Make database migrations safe for existing schedule data

**Evidence:** Migration from the pre-v6 schedule representation converts stored timestamps into recurring weekday/time values. It throws a `StateError` when a schedule spans different calendar dates.

**Impact:** A user with an overnight schedule can be blocked from upgrading the database. The migration needs an explicit product decision for preserving or transforming such records rather than aborting without a recovery path.

**Required work:**
- Define how overnight events should be represented.
- Add migration tests for ordinary, boundary, and overnight records.
- Preserve source data until conversion succeeds.
- Test upgrades from every supported historical schema version.

### P1 — Add automated backend tests and a reproducible dependency manifest

**Evidence:** The backend repository has no root `requirements.txt` at the reviewed path, and the README does not provide an exact dependency installation command. The visible Flutter widget test is a basic app-render smoke test.

**Impact:** A new contributor cannot reliably reproduce the backend environment, and critical authentication, CRUD, and sync behaviour lacks visible automated regression coverage.

**Required work:**
- Add a pinned or constrained dependency manifest and lock strategy.
- Add isolated test database configuration.
- Cover auth, token refresh/revocation, CRUD validation, and sync idempotency/dependency ordering.
- Add CI for backend tests and Flutter analysis/tests.

### P2 — Review refresh-token rotation for concurrent requests and failure handling

**Evidence:** The refresh endpoint selects a refresh-token row, checks its status, revokes it, commits, and then creates a replacement token in a separate transaction.

**Impact:** Concurrent refresh requests can race, and a failure while creating the replacement token can leave the client with a revoked token and no replacement.

**Required work:**
- Make token consumption atomic (for example, row locking or a conditional update).
- Persist the replacement token within the same transaction boundary.
- Test replay, concurrent refresh, expiry, revocation, and transaction failure.

### P2 — Remove development-only UI and harden error handling

**Evidence:** The course screen exposes an “Inspect Database” action. Some UI and notifier paths display or log raw exception strings.

**Impact:** Debug functionality can leak implementation details into a release UI, while raw errors may expose internal details to users.

**Required work:**
- Gate database inspection behind a development-only flag or remove it from normal navigation.
- Map technical exceptions to user-safe messages.
- Keep detailed diagnostics in controlled development logs.

### P2 — Standardise database naming and schema contracts

**Evidence:** The mobile database uses camelCase names such as `semesterId`, `startDate`, and `dayOfWeek`, while the API and PostgreSQL schema use snake_case names. The sync processor maps between them manually.

**Impact:** This is manageable but creates a recurring source of mapping errors as the data model grows.

**Required work:**
- Document a canonical wire format and field mapping.
- Keep explicit serializers/deserializers at the client boundary.
- Add contract tests that verify the client payloads match backend validation and persistence expectations.

## Positive engineering evidence

- SQLite foreign-key enforcement is enabled.
- The mobile schema uses stable UUID-based sync identifiers.
- The outbox enqueue operation replaces older pending operations for the same entity.
- Initial backfill queues parent entities before dependent entities.
- The processor stops after the first failed operation, preserving dependency order.
- Backend SQL uses bound parameters for request-supplied values in the inspected endpoints.
- Passwords are hashed, and refresh tokens are stored as hashes.

## Recommended order of work

1. Authentication, record ownership, and per-user authorisation.
2. Sync API contract and end-to-end integration tests.
3. Configurable mobile API environments and HTTPS.
4. Migration safety and historical migration tests.
5. Reproducible backend setup, CI, and broader test coverage.
6. UI cleanup, error handling, and naming/contract documentation.

## Review limitations

This is a source-level review of the files accessible through GitHub. It is not a penetration test, runtime verification, dependency vulnerability scan, schema inspection, or certification of production readiness. Findings should be confirmed with automated tests and a local integration environment before fixes are considered complete.
