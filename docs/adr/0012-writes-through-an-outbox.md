# 0012. Writes through an outbox

- Status: Accepted
- Date: 2026-11-29

## Context

[ADR 0011](0011-offline-first-reads.md) makes the local database the single
source of truth for reads, and leaves writes to this ADR. The first write is
placing an order (`place_order`). Others, such as cancelling an order or
saving an address, will follow.

A write is harder than a read, for four reasons:

- **The app can be killed at any moment.** The OS reclaims background apps,
  users swipe them away, and phones run out of battery. A write the user has
  made must not vanish because the process ended before it was sent.
- **A request can succeed without the app knowing.** If the connection drops
  after the server has applied a request but before the response arrives,
  `ApiClient` reports a `NetworkFailure`. Sending it again without protection
  would place a second order and charge the user twice.
- **Order can matter.** Several writes queued while offline should reach the
  server in the order the user made them, where one depends on another.
- **The server can reject a write.** A `VALIDATION` or `CONFLICT` error (for
  example, an item that is no longer sold) will fail the same way on every
  retry, and the user has to find out.

Some building blocks already exist in `local_store`
([ADR 0010](0010-local-database-with-drift.md)):

- The `OutboxEntries` table holds each request's `kind`, JSON `payload`, a
  unique `idempotencyKey`, `attempts`, `nextAttemptAt`, `dead`, and
  `lastError`.
- `OutboxDao.enqueue` gives each entry a new v4 UUID as its idempotency key
  and should run in the same transaction as the local change it reports.
- `nextDue()` returns the oldest entry that is not dead and whose
  `nextAttemptAt` has passed. `markSent`, `markRetry` and `markDead` record
  each outcome. `watchPendingCount()` and `watchDead()` let the UI show what
  is waiting and what failed.

The server has no write endpoints yet, and does not read an
`Idempotency-Key` header.

## Options considered

### 1. The BLoC calls the API directly

The BLoC calls a repository method that sends the request straight away and
returns its `Result`.

- **Killed app:** nothing survives. If the app dies before the request is
  sent, the write is lost. If it dies while the request is in flight, nobody
  knows whether the server applied it.
- **Duplicates:** nothing prevents them. A user who sees a timeout and taps
  "Place order" again sends a second order, even if the first one succeeded.
  A key generated per tap does not help, because each tap makes a new one.
- **Order:** whatever order the requests happen to finish in. Two taps can
  run at the same time.
- **Rejected request:** the BLoC shows the error at once, while the user is
  still on the screen and can fix it. This is the one thing this option does
  well.
- It does not work offline at all, which contradicts ADR 0011's promise that
  the app stays usable without a network. It also puts sending and retrying
  in every BLoC that writes, against
  [ADR 0004](0004-bloc-for-state-management.md).

### 2. An in-memory retry queue

A service keeps a list of pending requests in memory, sends them one at a
time, and retries failures with backoff.

- **Killed app:** the queue is lost with the process. Requests waiting for
  the network, which is when a queue matters most, are the ones lost.
- **Duplicates:** a key generated when the request is queued and reused on
  each retry stops duplicates while the process lives. After a restart the
  key is gone. If the user makes the write again, it gets a new key, and the
  server cannot tell it from the first.
- **Order:** first in, first out, but only within one process lifetime.
- **Rejected request:** the queue can report it, but only to a screen that is
  listening at that moment. The failure is lost on restart, so the user can
  believe an order was placed when it never was.

### 3. An outbox table in the local database

The repository writes the local change and an outbox entry in one drift
transaction. A processor in the app reads due entries and sends them.

- **Killed app:** the entry survives, because it is a row in SQLite that was
  committed with the local change. Either both exist or neither does. The
  processor picks it up again on the next launch.
- **Duplicates:** the idempotency key is created once, at `enqueue`, and
  stored with the entry. Every attempt, including those after a restart,
  sends the same key, so the server can recognise a repeat and return the
  first result instead of applying it again. A user who retries from the UI
  is shown the pending entry instead of making a new one.
- **Order:** the processor sends one entry at a time, oldest due first
  (`nextDue()` orders by `id`). An entry waiting out a backoff does not block
  the entries after it, so a later entry can reach the server before an
  earlier one that is still retrying.
- **Rejected request:** the processor calls `markDead`, which keeps the entry
  with its `lastError` instead of deleting it. `watchDead()` lets the UI show
  the failure on any later launch, and the user can fix it or discard it.
- The cost is a processor to write and test, and a pending state in the UI
  for writes the server has not confirmed yet.

### 4. A platform background job on its own

Each write is scheduled as a job with the OS, such as WorkManager on Android
(through a Flutter plugin) and `BGTaskScheduler` on iOS. The job sends the
request and the OS retries it.

- **Killed app:** on Android the job survives, because WorkManager stores it
  in its own database and runs it after a restart or reboot. On iOS the OS
  decides whether and when a background task runs, and may not run it for
  hours or at all.
- **Duplicates:** the job must carry the idempotency key in its input data.
  The job lives in WorkManager's database, not ours, so it cannot be written
  in the same transaction as the local change. A crash between the two leaves
  a local change with no job, or a job with no local change.
- **Order:** separate jobs run in no fixed order. Ordering needs chained
  unique work, where one failed job cancels every job after it.
- **Rejected request:** the job ends as failed inside WorkManager. The app
  has to read WorkManager's state to find out, and that state is separate
  from the data the screens render.
- The job runs in a separate background isolate. It needs its own database
  connection, `ApiClient`, and `TokenStore` access, built outside
  `di.dart`. Its own `AuthSession` would refresh tokens apart from the app's.
  That breaks the rule that `AuthSession.refresh()` is the only,
  single-flight refresh path
  ([ADR 0009](0009-token-storage-and-refresh.md)), and with refresh token
  rotation two refreshes at once can sign the user out. Android also limits a
  job's input data to 10 KB.

### Summary

| | Survives a killed app | Prevents duplicates | Order | Rejected request |
| --- | --- | --- | --- | --- |
| 1. Direct call | No | No | None | Shown at once |
| 2. In-memory queue | No | Until restart | FIFO until restart | Lost on restart |
| 3. Outbox table | Yes | Yes, stored key | Oldest due first | Kept as dead |
| 4. Background job | Android only | Not atomic with the change | Only if chained | Hidden in WorkManager |

## Decision

Use option 3. Every write reaches the server through the outbox.

**Delivery guarantee:** writes are delivered at least once, because the
outbox resends an entry until the server accepts or rejects it, and the
idempotency key sent with every attempt makes those resends safe, so the
server applies each write only once.

How it works:

- **Enqueue.** A feature repository writes the local change and calls
  `OutboxDao.enqueue` in the same transaction. It returns `Result<void>`
  ([ADR 0003](0003-errors-as-values.md)) and never calls `ApiClient` for a
  write. The BLoC shows the change from the database as pending.
- **Process.** One `OutboxProcessor` per app process sends entries one at a
  time, oldest due first. It lives in `local_store`, next to the `OutboxDao`
  it drives, and does not depend on `api_client`. Instead it takes an
  `OutboxSender`, a function that sends one entry and returns a
  `SendOutcome`: `Sent`, `RetryLater(reason)`, or `Rejected(reason)`. This is
  how `ApiClient` takes its token functions. Because the processor imports no
  other layer 1 package, it fits in layer 1 under
  [ADR 0005](0005-layered-package-dependencies.md), and its tests run with a
  fake sender instead of HTTP. Each feature provides a sender for its own
  `kind`, which calls `ApiClient`, and `di.dart` combines them into the one
  `OutboxSender` the processor takes.

  `di.dart` starts a drain when the app starts, when an entry is enqueued,
  when the app returns to the foreground, and when the next `nextAttemptAt`
  comes due, and only while the device is online, so a phone with no signal
  does not use up attempts. Calling `drain()` while a drain is running
  returns the running drain's future, so each entry is sent once.
- **Idempotency key.** Every attempt sends the entry's key as an
  `Idempotency-Key` header. The server stores each key with the user and the
  response, and answers a repeat with the stored response. A repeated key
  with a different body gets `409 CONFLICT`. This must be in `docs/api.md`
  and on the server before the first write endpoint ships.
- **Outcomes.** Each sender maps `ApiClient`'s `Result` to a `SendOutcome`,
  and the processor maps that outcome to one DAO call:

  | Result | Outcome | Processor |
  | --- | --- | --- |
  | Success | `Sent`, after the sender writes the server's response to the database | `markSent`, then the next entry |
  | `ValidationFailure`, `ConflictFailure`, `ServerFailure` with a 4xx status other than 429 | `Rejected`, because retrying would fail the same way | `markDead`, then the next entry |
  | `NetworkFailure`, `ServerFailure` with a 5xx or 429 status, `UnexpectedFailure`, `UnauthorizedFailure` | `RetryLater` | `markRetry` with a backoff, then the drain ends |

  A sender that throws counts as `RetryLater`, so one bug cannot stop the
  queue.

  **A retry ends the drain**, because the network is probably down and the
  entries after it would fail too. The next trigger starts a new drain.
  `nextDue()` skips entries still in backoff, so an entry waiting out a
  backoff does not hold back the entries after it.
- **Backoff and giving up.** The delay before retry `n`, counting from 0, is
  a random whole number of seconds from 0 up to
  `min(maxDelay, baseDelay × 2ⁿ)`, with `baseDelay` 2 seconds and `maxDelay`
  5 minutes. An entry is marked dead when it fails for the `maxAttempts`-th
  time, 20 by default. Its 19 waits before then are at most 2 + 4 + … + 256
  = 510 seconds for the first eight and 300 seconds for each of the other
  eleven, so an entry that keeps failing is given up after at most 3,810
  seconds of waiting, about 64 minutes. With jitter it is about half that,
  32 minutes, on average. A train through a five-minute tunnel uses only a
  few of those attempts, and while the phone is offline it uses none. The
  server keeps idempotency keys for at least 48 hours, far longer than this
  window.

  Marking the entry dead is not enough on its own: the local change it
  reports, such as an order, would stay pending forever. So the processor
  takes an optional `onGiveUp(entry, reason)`, which it calls after
  `markDead` on both paths to a dead entry, `Rejected` and reaching
  `maxAttempts`. `di.dart` passes a callback that marks the order failed.
  `onGiveUp` runs after `markDead`, not in the same transaction, so if it
  throws, the processor ignores the error: the entry stays dead and the
  drain goes on.
- **Signed out.** Before returning `UnauthorizedFailure`, `ApiClient` has
  already refreshed once through `AuthSession.refresh()`.
  `SendOutcome` has no outcome that pauses the processor, so the sender
  returns `RetryLater` and the 401 counts as an attempt. Sign-out handles
  the user's pending entries.
- **Errors stored on the device.** `lastError` holds only the failure type
  and status code. It never holds headers, tokens, or the response body.

## Consequences

- A write made offline or just before the app is killed is never lost
  silently. It is sent later or shown as failed.
- Duplicates are prevented only if the server checks idempotency keys. Until
  it does, at least once delivery can apply a write twice. That is why the
  server work is a precondition for the first write endpoint, not a
  follow-up.
- **The UI must show three states for a write:** pending (the entry is
  waiting), confirmed (the sender has written the server's response), and
  failed (the entry is dead, and `onGiveUp` has recorded the failure in the
  local change). A screen cannot treat a successful enqueue as a placed
  order.
- **A failed `onGiveUp` leaves the local change pending.** The entry is
  dead, so nothing calls `onGiveUp` for it again, and the order shows as
  pending while `watchDead()` lists the entry. The callback should be one
  small local write that is unlikely to fail. Revisit this, by calling
  `markDead` and `onGiveUp` in one transaction, if that state is ever seen.
- **Rejections arrive late.** The user may have left the screen, or closed
  the app, by the time the server rejects a write. Dead entries need a place
  in the UI that shows them on any later launch, with a way to fix or discard
  each one.
- **Order is not strict across retries.** Entries are attempted oldest first,
  but an entry in backoff does not hold back later ones. That is right for
  independent writes such as separate orders. A write that depends on an
  earlier one, such as cancelling an order not yet confirmed, must not be
  enqueued as its own entry until that earlier one is confirmed.
- Writes are sent only while the app process is running and the device is
  online. Pending entries wait for the next launch, foreground, or
  connection.
- **Retries are bounded by attempts, not time.** An entry that keeps failing
  is marked dead after at most about 64 minutes of waiting between attempts,
  and shows in `watchDead()` for the user to retry or discard. Revisit
  `maxAttempts` and `maxDelay` if entries are marked dead too often.
- **A 401 counts as an attempt.** Until `SendOutcome` can pause the
  processor, an expired session uses up attempts like a network failure.
  Revisit this, with an outcome that pauses without counting, if entries are
  marked dead while the user is signed out.
- Revisit this decision if writes must be sent while the app is closed. A
  background job could then wake the app to drain the outbox, which keeps the
  outbox as the source of truth. That needs its own ADR on how the job shares
  token refresh with the app.
- Revisit it if dependent writes become common enough that per-entry ordering
  is not enough. The outbox could then block later entries behind any earlier
  one with the same ordering key.
