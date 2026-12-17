# Migration application

- [x] Confirm the initial apartment blackout migration is already applied.
- [x] Apply apartment availability SQL (bucket creation handled separately).
- [x] Apply vehicle dashboard SQL (bucket creation handled separately).
- [x] Apply customer booking submission.
- [x] Apply role-based access; employee backfill excludes historical roles with no existing account.
- [ ] Create apartment-images and vehicle-images buckets — waiting for the user's storage choice; public buckets are blocked by workspace settings.
- [ ] Apply customer booking idempotency — waiting for the missing SQL file from the user.
- [x] Regenerate database types and verify migrations, 25 existing tests, admin pages, live quotes, and clean app checks. Full booking submission and multi-role end-to-end flows were not exercised.
