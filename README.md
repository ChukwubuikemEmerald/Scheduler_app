# Student Scheduler

A Flutter application for organising academic information, beginning with courses and semesters and a local SQLite data layer. This repository is the mobile client for the Student Scheduler project.

> **Status:** Active development. This README describes the current repository structure and dependencies; it does not imply every planned feature is complete.

## Technology

- Flutter / Dart
- Riverpod for application state
- SQLite (sqflite) for local relational persistence
- SharedPreferences for lightweight preferences
- go_router for navigation
- UUID for stable record identifiers
- HTTP for backend communication

## Current functionality and structure

The application entry point wraps the app in a Riverpod `ProviderScope`. Navigation is configured with `go_router`, with routes for courses, semesters, adding courses, and editing courses.

The local database layer defines semesters, courses, and schedules. It includes database versioning and migration logic, foreign-key enforcement, sync metadata, and an outbox table.

## Local development

Requirements: Flutter SDK compatible with the Dart SDK constraint in `pubspec.yaml`, plus a configured emulator or supported device.

```bash
flutter pub get
flutter analyze
flutter test
```

For Android Emulator, use the host machine's emulator bridge address when running the backend locally:

```bash
flutter run --dart-define=API_BASE_URL=http://10.0.2.2:8000
```

For a physical device, use the development machine's reachable LAN address instead (and bind the API server to `0.0.0.0`). The default remains `http://127.0.0.1:8000` for local runtimes where loopback reaches the API.

## Repository map

```text
lib/
  app/
    routes/
  core/
    database/
  features/
    courses/
    semesters/
    schedule/
```

## Engineering focus

This project is used to practise maintainable mobile development: feature separation, state management, relational data modelling, schema migrations, and preparing a local-first app for backend synchronisation.

## Related repository

The companion API is maintained in [scheduler-backend](https://github.com/ChukwubuikemEmerald/scheduler-backend).

## Engineering review

The current source review and prioritised remediation plan are documented in [docs/engineering-audit-2026-12.md](docs/engineering-audit-2026-12.md). GitHub Actions runs Flutter analysis and tests for pushes and pull requests targeting `main`.

The current sync implementation is a local-first, push-oriented foundation; bidirectional multi-device synchronisation and production security controls remain future work.

## Development notes

- Do not commit secrets or local environment files.
- Keep database migrations consistent with the current schema version.
- Add or update tests when changing business rules, persistence, or navigation.
