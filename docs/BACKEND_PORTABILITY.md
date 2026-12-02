# Bharat Saathi Backend Portability

Status: migration-readiness design; Supabase remains the active production backend.

## Goal
Keep the Flutter UI and app use-cases independent of Supabase/Appwrite SDKs. A future provider switch should be a controlled configuration + migration operation, not a rewrite of every screen. It cannot be guaranteed to take seconds: data transfer, identity linking, storage copying, function deployment, permissions, and verification take time.

## Current implementation inventory (checked 2026-12-02)
- Supabase project: `nlfdqkkrwthobvwqfepl` (Mumbai / ap-south-1).
- Flutter directly imports `supabase_flutter` in `lib/main.dart`, `lib/ai_teacher_academy.dart`, `lib/live_location_page.dart`, and `lib/utility_modules.dart`.
- Auth: email/password + Google OAuth; custom phone/password Edge Function.
- Data: profiles/accounts/account_members, khata and linked-khata, user_backups, wallet/ledger/subscriptions, AI quotas/charges, video model catalogue, family/friends location sharing.
- Server functions currently deployed: `delete-account`, `ai-creative-studio`, `ai-teacher-assistant`, `phone-password-login`, `video-model-catalog`.
- App also uses local SQLite for account-scoped records and SharedPreferences for some local settings/caches. Local-first behavior must be preserved.
- Several screens call Supabase tables, RPCs, Auth, and Edge Functions directly. This direct coupling must be removed before a provider can be swapped safely.

## Required target architecture
Create a provider-neutral application layer with these contracts:
- `AuthRepository`: current user, auth state stream, email sign-in/register/reset, Google sign-in, sign-out, account deletion.
- `DataRepository`: typed domain operations (profile, accounts, khata, wallet, subscriptions, AI usage, location sharing); screens must not pass raw SQL/table names.
- `FunctionRepository`: named use-cases (AI teacher answer, AI creative generation, video catalogue/quote/generate/status, phone login). Never expose provider-specific function invocation to screens.
- `FileStorageRepository`: upload/download/delete with logical file keys and metadata.
- `RealtimeRepository`: location and linked-khata subscriptions using domain events.
- `BackupRepository`: versioned export/import with checksums and restore preview.

Implement `Supabase*Repository` adapters first without changing current behavior. Add Appwrite adapters only after the contracts and tests are in place. Select provider through one app-level composition root and environment configuration; do not scatter provider checks through widgets.

## Portability rules
1. Keep domain IDs as app-generated UUID strings, not provider-generated document IDs.
2. Keep a provider-neutral `user_id` mapping table/record and never assume Supabase Auth UUID equals Appwrite user ID.
3. Store files in object storage, never as database blobs. Persist logical file key, MIME type, size, checksum, owner ID, and created time.
4. Keep database schema documented as versioned migrations; provide a matching Appwrite collection/index/permission manifest.
5. Move business logic out of PostgreSQL RPCs and Edge Functions into documented use-cases with provider adapters. Keep payment, wallet debit/refund, quota, and subscription operations server-side and atomic.
6. Keep RLS/row-level authorization semantics explicit in repository tests and implement equivalent Appwrite document permissions/server checks.
7. Maintain export/import jobs for every domain collection, including a dry-run, row counts, checksums, retry log, and rollback window.
8. Auth migration is not a transparent copy: Google OAuth provider setup, password reset, sessions, and phone-login security need reconfiguration. Existing sessions will not carry over; users may need to authenticate again.
9. Do not place service-role/API secret keys in the Android client. All privileged operations remain server-side.
10. Preserve offline-first SQLite and add conflict/version metadata before enabling multi-device write sync.

## Migration runbook (future)
1. Freeze writes briefly or enable a dual-write/catch-up window.
2. Export all domain tables and user identity mappings; export storage objects with checksums.
3. Provision Appwrite database collections, indexes, permissions, buckets, and server functions.
4. Import users through the supported identity migration flow; force re-authentication/reset where required.
5. Import records in dependency order while preserving domain UUIDs.
6. Copy files and verify checksums.
7. Deploy Appwrite functions and configure OAuth/API secrets.
8. Run parity tests for per-user isolation, wallet idempotency, quota limits, linked khata, location consent, backup restore, and AI workflows.
9. Switch app configuration only after verification; monitor and retain a rollback path.

## Acceptance criteria before calling this migration-ready
- No Flutter screen imports or references Supabase SDK.
- Repository contract tests pass for the Supabase adapter.
- Export/import dry-run matches row counts and checksums.
- Authorization tests prove users cannot read or write another user's data.
- Wallet, subscription, AI charges/refunds and quota changes remain atomic and idempotent.
- All server functions have provider-neutral request/response contracts and Appwrite implementations.
- A test Appwrite project completes a full migration rehearsal and rollback rehearsal.
