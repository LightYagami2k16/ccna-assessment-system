# CLI Duel capacity and recovery implementation plan

**Goal:** Reduce verified command latency and background database contention while preserving scoring, browser ownership, strict case, idempotency, permanent damage, pause, deadlines and disconnect safety.

**Architecture:** Keep the existing React, Edge simulator and authoritative PostgreSQL model. Add migration 086 for one verified full-operation commit, safe navigation-grade reuse, due-only damage work, and one combined presence/player snapshot RPC. Keep legacy APIs compatible. Preserve buffered commands during temporary transport failures and reconcile exact command IDs from protected snapshots.

**Approved scope:** Owner requested implementing the recommendations following the 25-duel investigation. Work locally in the existing checkout so localhost:5174 continues serving the changed code. No hosted deployment, capacity-setting changes, commit or push in this task. The recommendations and investigation are the brief; routine implementation choices do not require another approval cycle.

**Alternatives:** Increasing pool size can worsen measured CPU contention; optimistic local scoring weakens fairness; a new server architecture adds migration risk. First remove repeated work in the established protected pipeline and validate the same workload.

## Constraints and review focus

- Never trust client state, score, heartbeat timestamps or command outcomes. Only the Edge service can commit simulator outcomes.
- Validate actor/class, browser lease, participant/match status, revision and deadline in the command transaction; duplicates retain exact identity/content validation.
- Navigation-grade reuse is allowed only for fully mapped criteria, valid evaluator generation, matching definition/cache state and configuration unchanged after removing explicitly known navigation fields. Unknown/complex types retain normal evaluation; final grading stays canonical.
- Presence/snapshot synchronization must keep match-before-participant lock order when countdown/deadline settlement can mutate the match. Healthy active heartbeats must not acquire a match lock after a participant lock.
- Disconnect freshness stays three seconds during countdown; allow additional phase-acknowledgement processing time only while both players remain fresh and eligible.
- A soft connection/freshness failure retains buffered work; pause/terminal/ownership denial discards unsent operations. No retry after leaving, revocation or replacing a queue entry.
- Snapshot reconciliation requires exact command ID, sequence, device and command content; a newer revision alone is not proof of acceptance.

## Tasks

- [x] Add failing queue/sync and SQL regressions for these invariants; record red results.
- [x] Implement migration 086 with reduced commit/grading/damage work, combined synchronization, transcript command IDs and countdown phase acknowledgement handling.
- [x] Implement consolidated frontend synchronization, soft-suspend/resume of queued operations, exact-ID reconciliation, and clear pending feedback.
- [x] Run full unit, SQL, focused browser, locking, lint/security/build checks; review the whole diff and correct findings.
- [x] Repeat the corrected 25-match / 50-player / >=180-second local test with one writer per player, measure accepted commands and latency, replay all saved commands and verify grade/HP invariants. Exercise real countdowns separately. Record limitations and deployment/rollback steps.

## Ledger

- Baseline: d7e83f3; application tree clean. Existing disposable Docker backend and localhost:5174 are running; hosted services untouched.
- Baseline corrected load: 25 matches/50 players/180.8 seconds, 205/3727 failed HTTP requests, ACK p50 5605ms / p95 17035ms; 1010 durable commands within window; all 1398 saved commands replayed correctly, scores canonical. Countdown admission stalled at match 13 in the exploratory ramp.
- Profiling: 20 evaluator-fingerprint calls ~89ms versus 20 full-grader calls ~2061ms on the local 32-criterion fixture; incremental cache generation is valid and audit is disabled. Preserve fingerprint validation rather than guessing it is the bottleneck.
- Ruling: work in the current checkout and keep changes uncommitted — the owner requested implementation and local testing, and the running browser test harness targets this source tree.
- Targeted queue/sync and SQL regressions observed failing against baseline, then passing. Full isolated SQL passed through 086 repeat installation and real simulator KO/duplicate tests; post-086 incremental matrix also passes. Local two-connection regressions confirm combined active sync does not wait on a healthy match lock. An SQL ambiguous-variable finding was corrected before workload testing.
- Ruling: consolidate active presence/read traffic, but preserve independent small pregame heartbeats — a delayed full snapshot must not suppress the three-second disconnect safety signal. Verified command ACKs renew existing active presence, allowing periodic status polling to skip recent successful ACKs.
- Fresh-context review identified pre-dispatch soft readiness, stale authorization denial, and retry identity races. Each was reproduced red and corrected green. Payload identity is retained across every uncertain retry; late 401/403 invalidates access even after reconciliation, while obsolete transient failures are ignored. Reviewer follow-up reports no remaining blocker.
- Verification completed: 193 unit tests, 45 distinct focused browser checks, full isolated SQL through repeat installation of 086, native PostgreSQL contracts and two-connection lock regressions, lint, secret scan and production build. Unknown criteria explicitly remain on the ordinary evaluator path.
- Host workspace summaries use private helpers behind a policy/presentation fingerprint. Original access filtering remains; changes to public policy or summary functions trigger the guarded path. Payload parity, instructor class isolation and a newly denying access guard are covered by SQL tests.
- Final 180.134-second run: 25 matches/50 accounts, 1,654 durable commands within the window, ACK median 2,781ms/p95 10,398ms, 60/2,458 raw HTTP failures. All 1,888 saved commands replayed correctly, including 150 enable transitions; scores canonical, academic counts unchanged, diagnostic matches cancelled and caches cleared.
- Two real browser players and 48 protocol clients; 44 UI samples had no disabled or Draft-only input, but one prolonged scripted command delay remained. Separate real-countdown admission reached all 25 matches; matches 23 and 25 required retries. This is not certification of hosted capacity. Deployment and rollback are in docs/CLI_DUEL_ACCEPTANCE.md; detailed local evidence is in ignored test-results/duel-load25/COMPARISON.md.
