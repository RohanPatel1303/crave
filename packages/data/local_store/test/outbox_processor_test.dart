import 'dart:async';
import 'dart:collection';
import 'dart:math';

import 'package:drift/native.dart';
import 'package:local_store/local_store.dart';
import 'package:local_store/src/crave_database.dart' show OutboxRow;
import 'package:test/test.dart';

const _order = NewOutboxEntry(kind: 'place_order', payload: '{"order":1}');
const _review = NewOutboxEntry(kind: 'post_review', payload: '{"stars":5}');
const _address = NewOutboxEntry(kind: 'save_address', payload: '{"id":7}');

/// A sender that answers with scripted outcomes and records what it got.
///
/// Each script item is a [SendOutcome], a [Future] of one, or an [Error] to
/// throw. With the script empty, it answers [Sent].
final class _FakeSender {
  final script = Queue<Object>();
  final received = <OutboxEntry>[];

  Future<SendOutcome> call(OutboxEntry entry) async {
    received.add(entry);
    if (script.isEmpty) return const Sent();
    final next = script.removeFirst();
    return switch (next) {
      final SendOutcome outcome => outcome,
      final Future<SendOutcome> future => future,
      final Error error => throw error,
      _ => throw ArgumentError.value(next, 'script'),
    };
  }
}

void main() {
  // drift stores DateTime values in whole seconds, so the clock starts on a
  // whole second and only moves in whole seconds.
  late DateTime now;
  late CraveDatabase db;
  late OutboxDao dao;
  late _FakeSender sender;

  void advance(Duration by) => now = now.add(by);

  OutboxProcessor processor({
    int maxAttempts = 20,
    int seed = 1,
    OutboxGiveUp? onGiveUp,
  }) => OutboxProcessor(
    outbox: dao,
    send: sender.call,
    now: () => now,
    onGiveUp: onGiveUp,
    random: Random(seed),
    maxAttempts: maxAttempts,
  );

  /// Reads the stored row for [kind], whether due, waiting or dead.
  Future<OutboxRow> stored(String kind) => (db.select(
    db.outboxEntries,
  )..where((e) => e.kind.equals(kind))).getSingle();

  setUp(() {
    now = DateTime.utc(2026, 11, 29, 12);
    db = CraveDatabase(NativeDatabase.memory(), now: () => now);
    dao = db.outboxDao;
    sender = _FakeSender();
  });

  tearDown(() => db.close());

  test('entries are sent in order, and sent ones are removed', () async {
    await dao.enqueue(_order);
    await dao.enqueue(_review);
    await dao.enqueue(_address);

    await processor().drain();

    expect(sender.received.map((e) => e.kind), [
      'place_order',
      'post_review',
      'save_address',
    ]);
    expect(await dao.nextDue(), isNull);
    expect(await dao.watchPendingCount().first, 0);
    expect(await dao.watchDead().first, isEmpty);
  });

  test('an empty outbox sends nothing', () async {
    await processor().drain();

    expect(sender.received, isEmpty);
  });

  test('Rejected marks the entry dead and moves on to the next', () async {
    await dao.enqueue(_order);
    await dao.enqueue(_review);
    sender.script.add(const Rejected('ValidationFailure 422'));

    await processor().drain();

    expect(sender.received.map((e) => e.kind), ['place_order', 'post_review']);
    final dead = await dao.watchDead().first;
    expect(dead.single.kind, 'place_order');
    expect(dead.single.lastError, 'ValidationFailure 422');
    expect(await dao.watchPendingCount().first, 0);
  });

  test('RetryLater sets nextAttemptAt within the bound for that attempt and '
      'stops the drain', () async {
    await dao.enqueue(_order);
    await dao.enqueue(_review);
    final start = now;
    sender.script.add(const RetryLater('NetworkFailure'));

    await processor().drain();

    expect(sender.received.map((e) => e.kind), ['place_order']);
    var entry = await stored('place_order');
    expect(entry.dead, isFalse);
    expect(entry.attempts, 1);
    expect(entry.lastError, 'NetworkFailure');
    // Attempt 0 waits at most baseDelay, 2 seconds.
    expect(entry.nextAttemptAt.isBefore(start), isFalse);
    expect(
      entry.nextAttemptAt.isAfter(start.add(const Duration(seconds: 2))),
      isFalse,
    );

    // The next attempt is attempt 1, so it waits at most 4 seconds.
    advance(const Duration(seconds: 2));
    final second = now;
    sender.script.add(const RetryLater('NetworkFailure'));
    await processor(seed: 2).drain();

    entry = await stored('place_order');
    expect(entry.attempts, 2);
    expect(entry.nextAttemptAt.isBefore(second), isFalse);
    expect(
      entry.nextAttemptAt.isAfter(second.add(const Duration(seconds: 4))),
      isFalse,
    );
  });

  test('the delay for attempt n is in whole seconds and stays within '
      'min(maxDelay, baseDelay × 2ⁿ)', () {
    final p = processor();
    for (var attempt = 0; attempt < 10; attempt++) {
      final bound = Duration(seconds: min(300, 2 * pow(2, attempt).toInt()));
      for (var i = 0; i < 200; i++) {
        final delay = p.delayFor(attempt);
        expect(delay, greaterThanOrEqualTo(Duration.zero));
        expect(delay, lessThanOrEqualTo(bound));
        expect(delay.inMicroseconds % Duration.microsecondsPerSecond, 0);
      }
    }
  });

  test('the jitter spreads delays across the range', () {
    final p = processor();
    final delays = {for (var i = 0; i < 200; i++) p.delayFor(8).inSeconds};

    expect(delays.length, greaterThan(100));
  });

  test('the delay never exceeds maxDelay, even at attempt 20', () async {
    final p = processor(maxAttempts: 30);
    for (var i = 0; i < 1000; i++) {
      expect(p.delayFor(20), lessThanOrEqualTo(const Duration(minutes: 5)));
    }
    expect(p.delayFor(1000), lessThanOrEqualTo(const Duration(minutes: 5)));

    await dao.enqueue(_order);
    final id = (await dao.nextDue())!.id;
    for (var i = 0; i < 20; i++) {
      await dao.markRetry(id, nextAttemptAt: now, error: 'NetworkFailure');
    }
    sender.script.add(const RetryLater('NetworkFailure'));
    final start = now;

    await p.drain();

    final entry = await stored('place_order');
    expect(entry.attempts, 21);
    expect(
      entry.nextAttemptAt.isAfter(start.add(const Duration(minutes: 5))),
      isFalse,
    );
  });

  test('by default, an entry survives 19 failures and is dead after the '
      '20th', () async {
    await dao.enqueue(_order);
    final p = OutboxProcessor(
      outbox: dao,
      send: sender.call,
      now: () => now,
      random: Random(1),
    );

    for (var attempt = 1; attempt <= 19; attempt++) {
      sender.script.add(const RetryLater('NetworkFailure'));
      await p.drain();
      advance(const Duration(minutes: 5));
    }
    var entry = await stored('place_order');
    expect(entry.dead, isFalse);
    expect(entry.attempts, 19);

    sender.script.add(const RetryLater('NetworkFailure'));
    await p.drain();

    entry = await stored('place_order');
    expect(entry.dead, isTrue);
    expect(sender.received, hasLength(20));
  });

  test('after maxAttempts retries, the entry is dead', () async {
    await dao.enqueue(_order);
    final p = processor(maxAttempts: 3);

    for (var attempt = 1; attempt <= 3; attempt++) {
      sender.script.add(RetryLater('HTTP 503 #$attempt'));
      await p.drain();
      advance(const Duration(minutes: 5));
    }

    expect(sender.received, hasLength(3));
    final entry = await stored('place_order');
    expect(entry.dead, isTrue);
    expect(entry.lastError, 'HTTP 503 #3');
    expect(entry.attempts, 2);

    await p.drain();
    expect(sender.received, hasLength(3));
  });

  test('a throwing send counts as a retry, and the next drain still '
      'works', () async {
    await dao.enqueue(_order);
    await dao.enqueue(_review);
    sender.script.add(StateError('Bearer secret-token'));
    final p = processor();

    await expectLater(p.drain(), completes);

    expect(sender.received.map((e) => e.kind), ['place_order']);
    final failed = await stored('place_order');
    expect(failed.attempts, 1);
    expect(failed.dead, isFalse);
    expect(failed.lastError, 'send threw StateError');

    advance(const Duration(minutes: 5));
    await p.drain();

    expect(sender.received.map((e) => e.kind), [
      'place_order',
      'place_order',
      'post_review',
    ]);
    expect(await dao.watchPendingCount().first, 0);
  });

  test('every attempt for one entry sends the same idempotency key', () async {
    await dao.enqueue(_order);
    final key = (await dao.nextDue())!.idempotencyKey;
    final p = processor();
    sender.script.addAll([
      const RetryLater('NetworkFailure'),
      StateError('boom'),
      const RetryLater('HTTP 503'),
    ]);

    for (var i = 0; i < 4; i++) {
      await p.drain();
      advance(const Duration(minutes: 5));
    }

    expect(sender.received, hasLength(4));
    expect(sender.received.map((e) => e.idempotencyKey).toSet(), {key});
    expect(await dao.watchPendingCount().first, 0);
  });

  test('two drain calls at once send each entry once', () async {
    await dao.enqueue(_order);
    await dao.enqueue(_review);
    final held = Completer<SendOutcome>();
    sender.script.add(held.future);
    final p = processor();

    final first = p.drain();
    final second = p.drain();
    expect(identical(first, second), isTrue);

    await pumpEventQueue();
    expect(sender.received, hasLength(1));

    held.complete(const Sent());
    await Future.wait([first, second]);

    expect(sender.received.map((e) => e.kind), ['place_order', 'post_review']);
    expect(await dao.watchPendingCount().first, 0);

    // Once a drain finishes, the next call starts a new one.
    await dao.enqueue(_address);
    final third = p.drain();
    expect(identical(third, first), isFalse);
    await third;
    expect(sender.received.last.kind, 'save_address');
  });

  test('a drain that fails in the database does not block later '
      'drains', () async {
    await dao.enqueue(_order);
    final p = processor();
    await db.close();

    final failed = p.drain();
    await expectLater(failed, throwsA(anything));

    final next = p.drain();
    expect(identical(next, failed), isFalse);
    await expectLater(next, throwsA(anything));
  });

  group('onGiveUp', () {
    /// Records each call, with whether the entry was already dead in the
    /// database when it ran.
    late List<({String kind, String reason, bool deadWhenCalled})> gaveUp;

    Future<void> recordGiveUp(OutboxEntry entry, String reason) async {
      final row = await stored(entry.kind);
      gaveUp.add((kind: entry.kind, reason: reason, deadWhenCalled: row.dead));
    }

    setUp(() => gaveUp = []);

    test('is called after markDead when the entry is Rejected', () async {
      await dao.enqueue(_order);
      await dao.enqueue(_review);
      final key = (await dao.nextDue())!.idempotencyKey;
      final entries = <OutboxEntry>[];
      sender.script.add(const Rejected('ValidationFailure 422'));

      await processor(
        onGiveUp: (entry, reason) async {
          entries.add(entry);
          await recordGiveUp(entry, reason);
        },
      ).drain();

      expect(gaveUp, [
        (
          kind: 'place_order',
          reason: 'ValidationFailure 422',
          deadWhenCalled: true,
        ),
      ]);
      expect(entries.single.idempotencyKey, key);
      expect(entries.single.payload, _order.payload);
      // The sent entry does not give up.
      expect(sender.received.map((e) => e.kind), [
        'place_order',
        'post_review',
      ]);
    });

    test('is called once, after markDead, when the entry reaches '
        'maxAttempts', () async {
      await dao.enqueue(_order);
      final p = processor(maxAttempts: 3, onGiveUp: recordGiveUp);

      for (var attempt = 1; attempt <= 2; attempt++) {
        sender.script.add(RetryLater('HTTP 503 #$attempt'));
        await p.drain();
        advance(const Duration(minutes: 5));
      }
      expect(gaveUp, isEmpty);

      sender.script.add(const RetryLater('HTTP 503 #3'));
      await p.drain();

      expect(gaveUp, [
        (kind: 'place_order', reason: 'HTTP 503 #3', deadWhenCalled: true),
      ]);

      advance(const Duration(minutes: 5));
      await p.drain();
      expect(gaveUp, hasLength(1));
    });

    test('is called when a send that throws reaches maxAttempts', () async {
      await dao.enqueue(_order);
      sender.script.add(StateError('Bearer secret-token'));

      await processor(maxAttempts: 1, onGiveUp: recordGiveUp).drain();

      expect(gaveUp, [
        (
          kind: 'place_order',
          reason: 'send threw StateError',
          deadWhenCalled: true,
        ),
      ]);
    });

    test('that throws after Rejected does not stop the drain', () async {
      await dao.enqueue(_order);
      await dao.enqueue(_review);
      await dao.enqueue(_address);
      sender.script.addAll([
        const Rejected('ValidationFailure 422'),
        const Rejected('ConflictFailure 409'),
      ]);
      final calls = <String>[];

      await expectLater(
        processor(
          onGiveUp: (entry, reason) async {
            calls.add(entry.kind);
            throw StateError('could not mark the order failed');
          },
        ).drain(),
        completes,
      );

      expect(calls, ['place_order', 'post_review']);
      expect(sender.received.map((e) => e.kind), [
        'place_order',
        'post_review',
        'save_address',
      ]);
      final dead = await dao.watchDead().first;
      expect(dead.map((e) => e.kind), ['place_order', 'post_review']);
      expect(await dao.watchPendingCount().first, 0);
    });

    test('that throws at maxAttempts leaves the entry dead and later drains '
        'working', () async {
      await dao.enqueue(_order);
      await dao.enqueue(_review);
      sender.script.add(const RetryLater('NetworkFailure'));
      final p = processor(
        maxAttempts: 1,
        onGiveUp: (_, _) => Future.error(StateError('boom')),
      );

      await expectLater(p.drain(), completes);

      final entry = await stored('place_order');
      expect(entry.dead, isTrue);
      expect(entry.lastError, 'NetworkFailure');

      await p.drain();
      expect(sender.received.map((e) => e.kind), [
        'place_order',
        'post_review',
      ]);
      expect(await dao.watchPendingCount().first, 0);
    });

    test('is not called for Sent or for a retry below maxAttempts', () async {
      await dao.enqueue(_order);
      await dao.enqueue(_review);
      sender.script.addAll([const Sent(), const RetryLater('NetworkFailure')]);

      await processor(onGiveUp: recordGiveUp).drain();

      expect(sender.received, hasLength(2));
      expect(gaveUp, isEmpty);
    });
  });

  test('invalid settings are rejected', () {
    expect(
      () => OutboxProcessor(
        outbox: dao,
        send: sender.call,
        now: () => now,
        baseDelay: Duration.zero,
      ),
      throwsArgumentError,
    );
    expect(
      () => OutboxProcessor(
        outbox: dao,
        send: sender.call,
        now: () => now,
        baseDelay: const Duration(seconds: 10),
        maxDelay: const Duration(seconds: 5),
      ),
      throwsArgumentError,
    );
    expect(
      () => OutboxProcessor(
        outbox: dao,
        send: sender.call,
        now: () => now,
        maxAttempts: 0,
      ),
      throwsArgumentError,
    );
  });
}
