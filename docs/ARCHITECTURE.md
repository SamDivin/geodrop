# GeoDrop architecture and trust boundaries

## Request flow

Browser Next.js export → same-origin NestJS controllers → strict Zod validation → authenticated role check → database transaction / row locks → audit entry → post-commit notification where applicable. SQL uses bound parameters. Authentication/audit and database adapters live in src/server/runtime.ts and database.ts; domain operations live in service.ts; constraints and stored procedures live in db/schema.sql.

## Domain invariants

- Real Flutter/Dart Android + iOS project in `mobile/`; the Next.js browser console is supplementary, not a substitute mobile client.
- Native capture compresses JPEG to 1280px / quality 72, obtains GPS/accuracy, then atomically writes image + immutable manifest to SQLite before networking.
- Outbox entries are partitioned by origin and account. SQLite leases coordinate foreground/background workers; expired leases recover after process death. Exponential backoff and explicit retry preserve failed work.
- 32 KiB chunks use SHA-256 hashes, bounded lengths, unique `(upload,index)` keys, resumable server acknowledgements and payload-bound manifest idempotency. Completion verifies count, total bytes, whole-image hash and JPEG decoding before one transaction creates the inspection. Unique upload-to-inspection mapping prevents duplicates after lost final acknowledgements.
- Android WorkManager is constrained to network connectivity. OS scheduling is best-effort; not an immediate delivery guarantee. iOS currently uses foreground/resume sync only; background task entitlements/scheduling are not implemented or device-tested.
- PostgreSQL mode installs PostGIS geography(Point,4326), a GiST index, ST_DWithin radius filtering and metre-based distance. No substitute distance implementation is claimed as PostGIS.
- Portable PGlite preview intentionally returns 503 POSTGIS_REQUIRED for spatial queries. The browser console is online-only, with in-memory retry state, not a SQLite offline app.

## Operational limits

