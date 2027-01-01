# Local store

This package owns the customer app's on-device database: restaurant and menu
data, the cart, placed orders, and an outbox of requests waiting to be sent, stored with [drift](https://pub.dev/packages/drift) on SQLite, so screens
can render from local data and refresh it from the API. See
[ADR 0010](../../../docs/adr/0010-local-database-with-drift.md) for why drift
was chosen.

## What it contains

- **`CraveDatabase`:** the drift database. It takes a `QueryExecutor` and an
  optional `now` clock for the outbox, which defaults to `DateTime.now`, and
  turns on SQLite foreign keys every time it opens.
- **Menu tables:** `Restaurants`, `Menus`, `MenuCategories` and `MenuItems`.
  Each list keeps the server's order in a `position` column. Deleting a
  restaurant cascades to its menu, categories and items. Category and item IDs
  are only unique within a menu, so those tables use `{restaurantId, id}` as
  their primary key.
- **`MenuDao`:** reads and writes the tables using the plain, immutable
  `StoredRestaurant`, `StoredMenu`, `StoredCategory` and `StoredMenuItem`
  classes, never drift row classes.
  - `watchRestaurants()` and `watchMenu(restaurantId)` emit again whenever the
    data they read changes. `watchMenu` emits `null` when there is no menu.
  - `replaceRestaurants(list)` stores the full list. Restaurants that are still
    listed keep their menus, and the rest are deleted with theirs.
  - `replaceMenu(menu)` replaces a menu in one transaction, so watchers never
    see it half written.
  - `markMenuFetched(restaurantId, at)` moves only a stored menu's
    `fetchedAt` forward, keeping its categories and ETag, such as after a
    304 confirms it is current. It does nothing if there is no stored menu.
- **`CartLines` table:** one line per `{restaurantId, itemId}`, with a
  database `CHECK` that keeps `quantity` between 1 and 99. It has no foreign
  key to the menu tables, so replacing a menu or the restaurant list never
  changes the cart.
- **`CartDao`:** reads and writes the cart using the plain `StoredCartLine`
  and `NewCartLine` classes.
  - `watchLines()` emits the lines in the order first added.
  - `addOne(line)` is a single upsert that inserts quantity 1 or adds 1, so
    concurrent calls never lose an increment. It throws a `SqliteException`
    at 99.
  - `setQuantity(restaurantId, itemId, quantity)` deletes the line at 0 and
    throws an `ArgumentError` below 0 or above 99.
  - `clear()` empties the cart, and `replaceWith(line)` clears it and adds
    one line in one transaction, so watchers never see an empty cart.
- **`OutboxEntries` table:** requests waiting to be sent or retried, such as
  `place_order`, with a JSON `payload` and a unique `idempotencyKey`. Write an
  entry in the same transaction as the local change it reports, so if the
  transaction fails, neither is kept.
- **`Orders` table:** one row per order the user has placed, keyed by a UUID
  made on the device. It stores the restaurant, the item count, the total in
  minor units with its currency, a `status`, an optional `serverOrderId` and
  `failureReason`, and `placedAt`. A database `CHECK` keeps `status` to
  `pending`, `confirmed` or `failed`. The total is the cart's snapshot when
  the order is placed, and the server's total replaces it when the order is
  confirmed. It was added in schema version 4.
- **`OrderDao`:** reads and writes orders using the plain `StoredOrder` class,
  whose `status` is a `StoredOrderStatus`. It reads the time from the
  database's `now`.
  - `placeOrderFromCart()` turns the cart into a `pending` order in one
    transaction. It saves the order with the cart's item count and total,
    enqueues a `place_order` entry whose idempotency key is the order's ID and
    whose payload is the `POST /orders` body, with item IDs and quantities
    only, then clears the cart and returns the ID. If any step fails, nothing
    is kept. It throws a `StateError` for an empty cart, or one that mixes
    restaurants or currencies.
  - `markConfirmed(id, serverOrderId:, totalMinorUnits:)` stores the server's
    order ID and replaces the cart's total with the server's.
    `markFailed(id, reason:)` stores why it failed.
  - `watchOrders()` emits every order, newest first.
- **`OutboxDao`:** reads and writes the outbox using the plain `OutboxEntry`
  and `NewOutboxEntry` classes, reading the time from the database's `now`.
  - `enqueue(entry)` adds an entry, due now. Its idempotency key is
    `entry.idempotencyKey` when given, such as an order's ID, or a new v4 UUID
    otherwise. A key already in the outbox throws a `SqliteException`.
  - `nextDue()` returns the oldest entry that is not dead and whose
    `nextAttemptAt` is at or before now, or `null`.
  - `nextAttemptAt()` returns the earliest `nextAttemptAt` among entries that
    are not dead, or `null` when there are none.
  - `markSent(id)` deletes the entry. `markRetry(id, nextAttemptAt:, error:)`
    keeps the key and adds 1 to `attempts` in SQL. `markDead(id, error:)`
    stops retries, so the entry is never due again.
  - `watchPendingCount()` emits the number of entries that are not dead, and
    `watchDead()` emits the dead entries oldest first.
  - Times are stored in whole seconds, so tests should use a clock that
    starts on a whole second and moves in whole seconds.
- **`OutboxProcessor`:** sends due entries one at a time, oldest first, through
  an `OutboxSender` the app passes in, so this package needs no `api_client`.
  The sender returns a `SendOutcome`:
  - `Sent` calls `markSent` and moves on to the next entry.
  - `Rejected(reason)` calls `markDead` and moves on.
  - `RetryLater(reason)` calls `markRetry` with a backoff, or `markDead` once
    the entry has failed `maxAttempts` times (20 by default), then stops the
    drain, because the network is probably down. A sender that throws counts
    as `RetryLater`, and only the error's type is stored.
  - The delay before retry `n`, counting from 0, is a random whole number of
    seconds from 0 up to `min(maxDelay, baseDelay × 2ⁿ)`, which defaults to
    2 seconds doubling up to 5 minutes. Pass a seeded `Random` in tests.
  - `onGiveUp(entry, reason)`, if given, is called after `markDead` on both
    paths, `Rejected` and reaching `maxAttempts`, so the app can mark the
    entry's local change failed, such as an order. If it throws, the error
    is ignored: the entry stays dead and the drain goes on.
  - Calling `drain()` while a drain is running returns the running drain's
    future, so each entry is sent once.
  - Reasons become `lastError`, so they hold only the failure type and status
    code, never headers, tokens, or a response body.
- **`package:local_store/testing.dart`:** `inMemoryCraveDatabase()` opens an
  empty database in memory, so tests in other packages need not import drift.
  It takes the same optional `now` clock. Close it in `tearDown`. Import this
  library only from tests.

## Dependencies

This is a layer 1 data package. It depends only on `drift`, `meta` and `uuid`.
Dependencies point one way: feature packages may depend on this package, never
the reverse, so this package knows nothing about Bloc or UI.

It also does not depend on `api_client` or `auth`, which sit in the same
layer. This package has no repositories: feature packages own them, combining
`MenuDao` with `ApiClient` and returning `Result<T>`. Features never import
drift directly.

## Code generation

drift generates typed table and query code. After changing a table or query,
run from this package:

```sh
dart run build_runner build
```

Generated `.g.dart` files are committed, and CI fails if they are out of date.
They are excluded from analysis and from the coverage gate.

## Migrations

`build.yaml` points drift at the database, `drift_schemas/` and `test/drift/`.
After bumping `schemaVersion`, run from this package:

```sh
dart run drift_dev make-migrations
```

It saves the new schema version and generates migration tests. Commit the
schema file for every released version.
