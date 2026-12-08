# Authentication incident and fork identity — scoped brief

## Authorization and baseline
Daniel authorized correcting `/about` and investigating/fixing the recurring post-idle authorization prompt. Material authentication changes must not be merged/deployed before returning the demonstrated diagnosis and proposed solution. No production writes, logouts, token revocations, database resets, or spending are authorized as diagnostics.

Baseline: `bbe7fcd1c7ba1eeb5c8ea764046333d5123ae8c5` (master, PR #2); upstream master is `81253e9b1256147838520e76b8c3ab93b0974bcb`. Work is isolated in `.worktrees/auth-identity`, branch `fix/auth-identity`. Original attachment checkout is unchanged. Baseline local suite: 62 passed on Elixir 1.20.4 / OTP 29. CI pins Elixir 1.19.5 / OTP 28.3.

PR #2 modifies only VM flags, interactive release loading, Railway sleep configuration and documentation. Its body says serverless sleep was applied directly to the service and `railway.toml` is not read by that service. This is historical deployment context, NOT verification of today's deployed SHA, volume, or configuration.

## Evidence and constraints
- Authenticated Telegram `getChat(76097589)` returned username `dnkmp` and first name Daniel. Use exactly `@dnkmp`; do not infer from the agent bot username.
- Railway CLI is Unauthorized; managed browser is logged out. DN Agent vault metadata contains no Railway/Todoist/Telegram credential item. Browser vault has no matching login (its separate 1Password backend timed out; the approved op-sa wrapper itself works).
- GitHub deployment API returns no deployments. It cannot identify the live Railway revision.
- `users.access_token` is SQLite-persisted. `Interaction.load_user/2` updates only chat/profile fields on conflict. No auth idle timer, refresh timer, or expiration field exists in current code.
- Current `Commands.match/1` clears credentials only on capture `:authorization`; Capture maps Todoist HTTP 401 there. HTTP 403 maps to permission and does not clear credentials. Explicit confirmed logout deletes a user. An absent DB user (or a tokenless row with `auth_code: nil`) also prompts for authorization without any Todoist call. A legacy tokenless row with a non-null pending auth code instead falls through to the existing generic response; that is not established as this incident.
- The upstream baseline also persisted SQLite credentials; its old command path cleared on BOTH 401 and 403. No evidence yet connects any of these paths to Daniel's incident.

## Implementation decision
Implement ONLY the demonstrated identity defect. Add application-boundary tests for fork identity and credential preservation/error classification, plus an isolated fresh-process SQLite restart probe if feasible. Do not add refresh, disable sleep, move storage, or alter token invalidation speculatively. A test against a synthetic 401 proves the code path, not why production receives 401. Do not present unrelated race hardening as the incident solution.

## Journey and preservation
`/about` should begin with the existing product name, immediately identify this fork as maintained by Daniel's verified handle, link this fork's repository, retain original maintainer/repository as separate upstream credit, and retain the Doist disclaimer. Keep existing Telegram Markdown, response destination, and command recognition rules. Forwarded `/about` remains task content. No new UI controls or layout choices.

Preserve multi-user OAuth, owner access policy, task text/captions, attachments/albums, durable inbox and capture dedupe, logout confirmation, and stable Sync UUIDs. No schema or runtime configuration changes. No new retry/race semantics.

## Acceptance
1. A Processor-level `/about` test fails on baseline and passes after the correction; output includes `@dnkmp`, fork link, separated `@martosaur` attribution, and disclaimer.
2. Authenticated persisted users survive profile upsert, including old timestamps and a second user. At actual Processor boundary, successful tasks use the retained bearer token.
3. Synthetic Todoist 401 requests reauthorization; 403, throttling, server error, and transport failure do not clear credentials. Missing token requests authorization without calling Todoist. Label all as offline evidence.
4. Isolated fresh-process restart, if run, uses only synthetic credentials and a private temporary SQLite DB; never starts a live poller/webhook or reads production DB.
5. Full suite, formatter, independent adversarial review, exact-head GitHub CI, PR readback. No merge/deployment in this task without the specified review/diagnosis gate.

## Production gate and rollback
Need authenticated read-only Railway access to the exact project/service/environment: active deployment SHA, DB_PATH and volume mount correspondence, replica/delivery topology, sanitized logs around one failing request and sleep/wake, and credential-presence/row timestamps before and after wake (never token values). Distinguish the exact error wording: initial missing credential vs HTTP 401 invalidation. If necessary, use an approved benign message/restart only after preservation/backup and explicit operational approval. Do not dump env or database.

Identity-only rollback is reverting its commit; no migrations/data changes. Because today's deployed code/storage are unknown, no claim of production rollback compatibility is made.

## Checkpoint
Completed: source/upstream and PR #2 inspection, baseline suite, verified handle, access discovery, independently reviewed identity correction, 83 passing tests, and synthetic SQLite persistence across two fresh VM processes. The baseline reproduction returned 19/21 passes: only the two identity tests failed; authentication scenarios already passed. Remaining: PR publication/exact-head CI; production incident attribution blocked on Railway evidence. No auth fix or production success claimed. Pre-existing dependency advisories from `mix deps.get` were observed; no dependency versions were changed as part of this scoped identity patch.
