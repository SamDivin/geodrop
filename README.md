# GeoDrop

**Month 21 · Sep 2023 curriculum · verified retrospective implementation**

Next.js 16 App Router static frontend + real NestJS 11 controllers + PostgreSQL. Flutter 3.50.1 / Dart 3.14.0 + native SQLite outbox + PostGIS.

## What works

- Real Flutter/Dart Android + iOS project in `mobile/`; the Next.js browser console is supplementary, not a substitute mobile client.
- Native capture compresses JPEG to 1280px / quality 72, obtains GPS/accuracy, then atomically writes image + immutable manifest to SQLite before networking.
- Outbox entries are partitioned by origin and account. SQLite leases coordinate foreground/background workers; expired leases recover after process death. Exponential backoff and explicit retry preserve failed work.
- 32 KiB chunks use SHA-256 hashes, bounded lengths, unique `(upload,index)` keys, resumable server acknowledgements and payload-bound manifest idempotency. Completion verifies count, total bytes, whole-image hash and JPEG decoding before one transaction creates the inspection. Unique upload-to-inspection mapping prevents duplicates after lost final acknowledgements.
- Android WorkManager is constrained to network connectivity. OS scheduling is best-effort; not an immediate delivery guarantee. iOS currently uses foreground/resume sync only; background task entitlements/scheduling are not implemented or device-tested.
- PostgreSQL mode installs PostGIS geography(Point,4326), a GiST index, ST_DWithin radius filtering and metre-based distance. No substitute distance implementation is claimed as PostGIS.
- Portable PGlite preview intentionally returns 503 POSTGIS_REQUIRED for spatial queries. The browser console is online-only, with in-memory retry state, not a SQLite offline app.

## Run locally

Node 20.19+ (Node 22 recommended). From this repository:

```sh
npm ci
npm run build
npm start
# Open http://localhost:4021/apps/geodrop/
```

Without DATABASE_URL the app runs an in-memory PGlite PostgreSQL demo. Set DATABASE_PATH to a writable local directory for a persistent portable demo. In the aggregate Workbench only two heavy databases stay resident; LRU eviction resets in-memory demo data and disconnects its sockets. This is not a production persistence strategy.

```sh
export DATABASE_URL='postgresql://app:password@localhost:5432/geodrop'
npm start
```

