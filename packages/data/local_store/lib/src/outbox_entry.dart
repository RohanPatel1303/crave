import 'package:meta/meta.dart';

/// A request waiting in the outbox to be sent or retried.
@immutable
final class OutboxEntry {
  /// Creates an outbox entry.
  const OutboxEntry({
    required this.id,
    required this.kind,
    required this.payload,
    required this.idempotencyKey,
    required this.attempts,
    required this.nextAttemptAt,
    required this.dead,
    required this.lastError,
  });

  /// The local database ID, which also orders entries oldest first.
  final int id;

  /// The name of the request, such as `place_order`.
  final String kind;

  /// The request's JSON body.
  final String payload;

  /// The key sent with every attempt, so the server applies the request at
  /// most once.
  final String idempotencyKey;

  /// The number of failed attempts so far.
  final int attempts;

  /// The earliest time the entry may be sent again.
  final DateTime nextAttemptAt;

  /// Whether retries have stopped, so the entry is never due again.
  final bool dead;

  /// The error from the most recent failed attempt, if any.
  final String? lastError;

  @override
  bool operator ==(Object other) =>
      other is OutboxEntry &&
      other.id == id &&
      other.kind == kind &&
      other.payload == payload &&
      other.idempotencyKey == idempotencyKey &&
      other.attempts == attempts &&
      other.nextAttemptAt.isAtSameMomentAs(nextAttemptAt) &&
      other.dead == dead &&
      other.lastError == lastError;

  @override
  int get hashCode => Object.hash(
    id,
    kind,
    payload,
    idempotencyKey,
    attempts,
    nextAttemptAt.microsecondsSinceEpoch,
    dead,
    lastError,
  );

  /// Leaves out [payload], which may hold the user's details.
  @override
  String toString() =>
      'OutboxEntry($id, $kind, attempts: $attempts, next: $nextAttemptAt, '
      'dead: $dead)';
}

/// A request to add to the outbox.
@immutable
final class NewOutboxEntry {
  /// Creates a new outbox entry.
  ///
  /// Pass [idempotencyKey] when the request already has an identity the
  /// server should see, such as an order's ID. Leave it null to have
  /// `OutboxDao.enqueue` make a new v4 UUID.
  const NewOutboxEntry({
    required this.kind,
    required this.payload,
    this.idempotencyKey,
  });

  /// The name of the request, such as `place_order`.
  final String kind;

  /// The request's JSON body.
  final String payload;

  /// The key to send with every attempt, or null to have one made.
  ///
  /// It must be unique across the outbox.
  final String? idempotencyKey;

  @override
  bool operator ==(Object other) =>
      other is NewOutboxEntry &&
      other.kind == kind &&
      other.payload == payload &&
      other.idempotencyKey == idempotencyKey;

  @override
  int get hashCode => Object.hash(kind, payload, idempotencyKey);

  /// Leaves out [payload], which may hold the user's details.
  @override
  String toString() => 'NewOutboxEntry($kind)';
}
