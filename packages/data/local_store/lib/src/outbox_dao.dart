import 'package:drift/drift.dart';
import 'package:local_store/src/crave_database.dart';
import 'package:local_store/src/outbox_entry.dart';
import 'package:local_store/src/tables.dart';
import 'package:uuid/uuid.dart';

part 'outbox_dao.g.dart';

/// Reads and writes the outbox of requests waiting to be sent.
///
/// It takes and returns only the plain [NewOutboxEntry] and [OutboxEntry]
/// classes. Call [enqueue] inside the same transaction as the local change
/// the request reports, so both are kept or both are rolled back.
@DriftAccessor(tables: [OutboxEntries])
class OutboxDao extends DatabaseAccessor<CraveDatabase> with _$OutboxDaoMixin {
  /// Creates a DAO bound to [db] that reads the time from `now`.
  OutboxDao(super.db, {required this._now});

  final DateTime Function() _now;

  static const _uuid = Uuid();

  /// Adds [entry], due now.
  ///
  /// Its idempotency key is `entry.idempotencyKey` when given, or a new v4
  /// UUID otherwise. A key already in the outbox throws a
  /// `SqliteException`, so call this inside the transaction that writes the
  /// local change, and both roll back.
  Future<void> enqueue(NewOutboxEntry entry) async {
    final now = _now();
    await into(outboxEntries).insert(
      OutboxEntriesCompanion.insert(
        kind: entry.kind,
        payload: entry.payload,
        idempotencyKey: entry.idempotencyKey ?? _uuid.v4(),
        nextAttemptAt: now,
        createdAt: now,
      ),
    );
  }

  /// Returns the oldest entry that is not dead and is due now, or null.
  Future<OutboxEntry?> nextDue() async {
    final query = select(outboxEntries)
      ..where(
        (e) =>
            e.dead.equals(false) &
            e.nextAttemptAt.isSmallerOrEqualValue(_now()),
      )
      ..orderBy([(e) => OrderingTerm.asc(e.id)])
      ..limit(1);
    final row = await query.getSingleOrNull();
    return row == null ? null : _entry(row);
  }

  /// Returns the earliest time an entry that is not dead may be sent, or null
  /// when there is none.
  ///
  /// The time is in the past when an entry is already due.
  Future<DateTime?> nextAttemptAt() {
    final earliest = outboxEntries.nextAttemptAt.min();
    final query = selectOnly(outboxEntries)
      ..addColumns([earliest])
      ..where(outboxEntries.dead.equals(false));
    return query.map((row) => row.read(earliest)).getSingle();
  }

  /// Deletes the entry with [id] once the server has accepted it.
  Future<void> markSent(int id) async {
    await (delete(outboxEntries)..where((e) => e.id.equals(id))).go();
  }

  /// Records a failed attempt of the entry with [id], keeping its key.
  ///
  /// Attempts are incremented in SQL, so concurrent calls never lose one.
  Future<void> markRetry(
    int id, {
    required DateTime nextAttemptAt,
    required String error,
  }) async {
    await (update(outboxEntries)..where((e) => e.id.equals(id))).write(
      OutboxEntriesCompanion.custom(
        attempts: outboxEntries.attempts + const Constant(1),
        nextAttemptAt: Variable(nextAttemptAt),
        lastError: Variable(error),
      ),
    );
  }

  /// Stops retrying the entry with [id], recording [error].
  Future<void> markDead(int id, {required String error}) async {
    await (update(outboxEntries)..where((e) => e.id.equals(id))).write(
      OutboxEntriesCompanion(dead: const Value(true), lastError: Value(error)),
    );
  }

  /// Emits the number of entries that are not dead, and again after each
  /// change.
  Stream<int> watchPendingCount() {
    final count = countAll();
    final query = selectOnly(outboxEntries)
      ..addColumns([count])
      ..where(outboxEntries.dead.equals(false));
    return query.map((row) => row.read(count)!).watchSingle();
  }

  /// Emits the dead entries oldest first, and again after each change.
  Stream<List<OutboxEntry>> watchDead() {
    final query = select(outboxEntries)
      ..where((e) => e.dead.equals(true))
      ..orderBy([(e) => OrderingTerm.asc(e.id)]);
    return query.watch().map((rows) => [for (final row in rows) _entry(row)]);
  }

  OutboxEntry _entry(OutboxRow row) => OutboxEntry(
    id: row.id,
    kind: row.kind,
    payload: row.payload,
    idempotencyKey: row.idempotencyKey,
    attempts: row.attempts,
    nextAttemptAt: row.nextAttemptAt,
    dead: row.dead,
    lastError: row.lastError,
  );
}
