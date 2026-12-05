import 'dart:async';
import 'dart:math';

import 'package:local_store/src/outbox_dao.dart';
import 'package:local_store/src/outbox_entry.dart';
import 'package:meta/meta.dart';

/// What happened when an [OutboxSender] tried to send an entry.
sealed class SendOutcome {
  const SendOutcome();
}

/// The server accepted the entry, so it can be removed.
final class Sent extends SendOutcome {
  /// Creates a [Sent] outcome.
  const Sent();
}

/// The entry could not be sent now, such as when the network is down, and
/// should be retried after a backoff.
final class RetryLater extends SendOutcome {
  /// Creates a [RetryLater] outcome with a short [reason].
  const RetryLater(this.reason);

  /// The failure type and status code, stored as the entry's `lastError`.
  ///
  /// It must never hold headers, tokens, or a response body.
  final String reason;
}

/// The server rejected the entry, and retrying would fail the same way.
final class Rejected extends SendOutcome {
  /// Creates a [Rejected] outcome with a short [reason].
  const Rejected(this.reason);

  /// The failure type and status code, stored as the entry's `lastError`.
  ///
  /// It must never hold headers, tokens, or a response body.
  final String reason;
}

/// Sends one outbox entry and reports the outcome.
///
/// It must send the entry's `idempotencyKey` with the request, so a resent
/// entry is applied only once.
typedef OutboxSender = Future<SendOutcome> Function(OutboxEntry entry);

/// Called once an entry has been marked dead, with the [reason] stored as its
/// `lastError`.
///
/// [entry] is the entry as it was read before the last attempt, so its
/// `dead` and `lastError` are not yet updated. Use it to record the failure
/// in the local change the entry reports, such as marking an order failed.
typedef OutboxGiveUp = Future<void> Function(OutboxEntry entry, String reason);

/// Sends due outbox entries one at a time, oldest first.
///
/// It does not depend on `api_client`: the app passes a [OutboxSender] that
/// calls `ApiClient` and maps its `Result` to a [SendOutcome].
final class OutboxProcessor {
  /// Creates a processor that reads entries from `outbox` and sends them with
  /// `send`.
  ///
  /// `now` should be the same clock the outbox uses. [random] picks the
  /// backoff jitter; pass a seeded one in tests. The delay before retry `n`,
  /// counting from 0, is up to `min(maxDelay, baseDelay × 2ⁿ)`. An entry is
  /// marked dead after `maxAttempts` failed attempts.
  ///
  /// `onGiveUp` is called after an entry is marked dead, whether it was
  /// [Rejected] or reached `maxAttempts`. If it throws, the error is ignored
  /// and the drain goes on as if it had returned: the entry stays dead.
  OutboxProcessor({
    required this._outbox,
    required this._send,
    required this._now,
    this._onGiveUp,
    Random? random,
    this._baseDelay = const Duration(seconds: 2),
    this._maxDelay = const Duration(minutes: 5),
    this._maxAttempts = 20,
  }) : _random = random ?? Random() {
    if (_baseDelay <= Duration.zero) {
      throw ArgumentError.value(_baseDelay, 'baseDelay', 'must be positive');
    }
    if (_maxDelay < _baseDelay) {
      throw ArgumentError.value(_maxDelay, 'maxDelay', 'must be >= baseDelay');
    }
    if (_maxAttempts < 1) {
      throw ArgumentError.value(_maxAttempts, 'maxAttempts', 'must be >= 1');
    }
  }

  final OutboxDao _outbox;
  final OutboxSender _send;
  final DateTime Function() _now;
  final OutboxGiveUp? _onGiveUp;
  final Random _random;
  final Duration _baseDelay;
  final Duration _maxDelay;
  final int _maxAttempts;

  Future<void>? _running;

  /// Sends every due entry until none is left or one has to be retried.
  ///
  /// A [RetryLater] stops the drain, because the network is probably down
  /// and the entries after it would fail too. A send that throws counts as a
  /// [RetryLater]. Calling this while a drain is running returns the running
  /// drain's future, so each entry is sent once.
  Future<void> drain() =>
      _running ??= _drain().whenComplete(() => _running = null);

  Future<void> _drain() async {
    while (true) {
      final entry = await _outbox.nextDue();
      if (entry == null) return;

      final outcome = await _sendSafely(entry);
      switch (outcome) {
        case Sent():
          await _outbox.markSent(entry.id);
        case Rejected(:final reason):
          await _giveUp(entry, reason);
        case RetryLater(:final reason):
          if (entry.attempts + 1 >= _maxAttempts) {
            await _giveUp(entry, reason);
          } else {
            await _outbox.markRetry(
              entry.id,
              nextAttemptAt: _now().add(delayFor(entry.attempts)),
              error: reason,
            );
          }
          return;
      }
    }
  }

  Future<void> _giveUp(OutboxEntry entry, String reason) async {
    await _outbox.markDead(entry.id, error: reason);
    final onGiveUp = _onGiveUp;
    if (onGiveUp == null) return;
    try {
      await onGiveUp(entry, reason);
    } on Object {
      // The entry is already dead, so a failing hook must not stop the
      // drain or make it throw. There is no logger in this package, and the
      // error could hold a token or a response body, so it is dropped.
    }
  }

  Future<SendOutcome> _sendSafely(OutboxEntry entry) async {
    try {
      return await _send(entry);
    } on Object catch (error) {
      // Only the type: the message could hold a token or a response body.
      return RetryLater('send threw ${error.runtimeType}');
    }
  }

  /// The backoff before retrying an entry that has failed [attempt] times
  /// before, counting from 0.
  ///
  /// It is a random duration from 0 up to `min(maxDelay, baseDelay × 2ⁿ)`,
  /// rounded down to whole seconds, which is how the database stores times.
  @visibleForTesting
  Duration delayFor(int attempt) {
    var cap = _baseDelay;
    // Doubling step by step stops at maxDelay, so a large attempt can't
    // overflow.
    for (var i = 0; i < attempt && cap < _maxDelay; i++) {
      cap *= 2;
    }
    if (cap > _maxDelay) cap = _maxDelay;

    final micros = (_random.nextDouble() * cap.inMicroseconds).floor();
    return Duration(seconds: Duration(microseconds: micros).inSeconds);
  }
}
