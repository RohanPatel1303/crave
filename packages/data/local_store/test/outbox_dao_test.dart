import 'package:drift/native.dart';
import 'package:local_store/local_store.dart';
import 'package:test/test.dart';

const _order = NewOutboxEntry(kind: 'place_order', payload: '{"order":1}');
const _review = NewOutboxEntry(kind: 'post_review', payload: '{"stars":5}');

const _curry = NewCartLine(
  restaurantId: 'r1',
  itemId: 'curry',
  name: 'Green curry',
  unitPriceMinorUnits: 1250,
  currency: 'USD',
);

void main() {
  // drift stores DateTime values in whole seconds, so the clock starts on a
  // whole second and only moves in whole seconds.
  late DateTime now;
  late CraveDatabase db;
  late OutboxDao dao;

  void advance(Duration by) => now = now.add(by);

  setUp(() {
    now = DateTime.utc(2026, 11, 28, 12);
    db = CraveDatabase(NativeDatabase.memory(), now: () => now);
    dao = db.outboxDao;
  });

  tearDown(() => db.close());

  test('a new database has nothing due and nothing pending', () async {
    expect(await dao.nextDue(), isNull);
    expect(await dao.watchPendingCount().first, 0);
    expect(await dao.watchDead().first, isEmpty);
  });

  test('two enqueued entries get different keys, and nextDue returns the '
      'older first', () async {
    await dao.enqueue(_order);
    advance(const Duration(seconds: 1));
    await dao.enqueue(_review);

    final first = (await dao.nextDue())!;
    expect(first.kind, 'place_order');
    expect(first.payload, '{"order":1}');
    expect(first.attempts, 0);
    expect(first.dead, isFalse);
    expect(first.lastError, isNull);
    expect(
      first.nextAttemptAt.isAtSameMomentAs(DateTime.utc(2026, 11, 28, 12)),
      isTrue,
    );

    await dao.markSent(first.id);
    final second = (await dao.nextDue())!;
    expect(second.kind, 'post_review');
    expect(second.idempotencyKey, isNot(first.idempotencyKey));
  });

  test('the idempotency key is a v4 UUID', () async {
    await dao.enqueue(_order);

    expect(
      (await dao.nextDue())!.idempotencyKey,
      matches(
        RegExp(
          '^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-'
          r'[0-9a-f]{12}$',
        ),
      ),
    );
  });

  test('enqueue uses the idempotency key it is given', () async {
    const key = '6f1c2a4e-9b7d-4e3a-8c51-2d0f7a9e4b13';

    await dao.enqueue(
      const NewOutboxEntry(
        kind: 'place_order',
        payload: '{"order":1}',
        idempotencyKey: key,
      ),
    );

    final entry = (await dao.nextDue())!;
    expect(entry.idempotencyKey, key);
    expect(entry.kind, 'place_order');

    await dao.markRetry(entry.id, nextAttemptAt: now, error: 'HTTP 503');
    expect((await dao.nextDue())!.idempotencyKey, key);
  });

  test('enqueue without a key makes a new v4 UUID for each entry', () async {
    await dao.enqueue(_order);
    final first = (await dao.nextDue())!;
    await dao.markSent(first.id);
    await dao.enqueue(_order);
    final second = (await dao.nextDue())!;

    final uuidV4 = RegExp(
      '^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-'
      r'[0-9a-f]{12}$',
    );
    expect(first.idempotencyKey, matches(uuidV4));
    expect(second.idempotencyKey, matches(uuidV4));
    expect(second.idempotencyKey, isNot(first.idempotencyKey));
  });

  test('a key already in the outbox is refused, and the transaction rolls '
      'back', () async {
    const withKey = NewOutboxEntry(
      kind: 'place_order',
      payload: '{"order":1}',
      idempotencyKey: 'order-1',
    );
    await dao.enqueue(withKey);

    await expectLater(
      db.transaction(() async {
        await db.cartDao.addOne(_curry);
        await dao.enqueue(withKey);
      }),
      throwsA(isA<SqliteException>()),
    );

    expect(await db.cartDao.watchLines().first, isEmpty);
    expect(await dao.watchPendingCount().first, 1);
  });

  test('an entry retried until a later time is not due now, and is due once '
      'the clock reaches it', () async {
    await dao.enqueue(_order);
    final entry = (await dao.nextDue())!;

    await dao.markRetry(
      entry.id,
      nextAttemptAt: now.add(const Duration(seconds: 30)),
      error: 'HTTP 503',
    );
    expect(await dao.nextDue(), isNull);

    advance(const Duration(seconds: 29));
    expect(await dao.nextDue(), isNull);

    advance(const Duration(seconds: 1));
    expect((await dao.nextDue())?.id, entry.id);
  });

  test('nextAttemptAt is null when the outbox is empty', () async {
    expect(await dao.nextAttemptAt(), isNull);
  });

  test('nextAttemptAt ignores dead entries', () async {
    await dao.enqueue(_order);
    final order = (await dao.nextDue())!;
    await dao.markDead(order.id, error: 'HTTP 422');
    expect(await dao.nextAttemptAt(), isNull);

    advance(const Duration(seconds: 10));
    await dao.enqueue(_review);

    expect((await dao.nextAttemptAt())!.isAtSameMomentAs(now), isTrue);
  });

  test('nextAttemptAt is the earliest of several entries, whatever their '
      'order', () async {
    final start = now;
    for (final seconds in [30, 10, 20]) {
      await dao.enqueue(_order);
      final entry = (await dao.nextDue())!;
      await dao.markRetry(
        entry.id,
        nextAttemptAt: start.add(Duration(seconds: seconds)),
        error: 'HTTP 503',
      );
    }

    expect(
      (await dao.nextAttemptAt())!.isAtSameMomentAs(
        start.add(const Duration(seconds: 10)),
      ),
      isTrue,
    );
  });

  test('markRetry keeps the key the same, adds one to attempts and records '
      'the error', () async {
    await dao.enqueue(_order);
    final before = (await dao.nextDue())!;

    await dao.markRetry(before.id, nextAttemptAt: now, error: 'HTTP 503');
    await dao.markRetry(before.id, nextAttemptAt: now, error: 'HTTP 429');

    final after = (await dao.nextDue())!;
    expect(after.idempotencyKey, before.idempotencyKey);
    expect(after.attempts, 2);
    expect(after.lastError, 'HTTP 429');
  });

  test('a dead entry is never due, and shows in watchDead', () async {
    await dao.enqueue(_order);
    final entry = (await dao.nextDue())!;

    await dao.markDead(entry.id, error: 'HTTP 422');
    advance(const Duration(days: 365));

    expect(await dao.nextDue(), isNull);
    expect(await dao.watchDead().first, [
      OutboxEntry(
        id: entry.id,
        kind: entry.kind,
        payload: entry.payload,
        idempotencyKey: entry.idempotencyKey,
        attempts: 0,
        nextAttemptAt: entry.nextAttemptAt,
        dead: true,
        lastError: 'HTTP 422',
      ),
    ]);
  });

  test('markSent removes the entry, and watchPendingCount counts only live '
      'entries', () async {
    final counts = <int>[];
    final subscription = dao.watchPendingCount().listen(counts.add);
    addTearDown(subscription.cancel);

    await dao.enqueue(_order);
    await dao.enqueue(_review);
    final order = (await dao.nextDue())!;
    await dao.markDead(order.id, error: 'HTTP 422');
    expect(await dao.watchPendingCount().first, 1);

    final review = (await dao.nextDue())!;
    await dao.markSent(review.id);

    expect(await dao.nextDue(), isNull);
    expect(await dao.watchPendingCount().first, 0);
    expect(await dao.watchDead().first, hasLength(1));
    await pumpEventQueue();
    expect(counts.last, 0);
  });

  test('the outbox rolls back with the change it reports', () async {
    final failure = StateError('the order could not be saved');

    await expectLater(
      db.transaction(() async {
        await db.cartDao.addOne(_curry);
        await dao.enqueue(_order);
        throw failure;
      }),
      throwsA(same(failure)),
    );

    expect(await db.cartDao.watchLines().first, isEmpty);
    expect(await dao.nextDue(), isNull);
    expect(await dao.watchPendingCount().first, 0);
  });
}
