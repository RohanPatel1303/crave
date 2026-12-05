import 'package:drift/drift.dart';
import 'package:local_store/src/cart_dao.dart';
import 'package:local_store/src/crave_database.steps.dart';
import 'package:local_store/src/menu_dao.dart';
import 'package:local_store/src/order_dao.dart';
import 'package:local_store/src/outbox_dao.dart';
import 'package:local_store/src/tables.dart';

part 'crave_database.g.dart';

/// The customer app's on-device database.
@DriftDatabase(
  tables: [
    Restaurants,
    Menus,
    MenuCategories,
    MenuItems,
    CartLines,
    OutboxEntries,
    Orders,
  ],
  daos: [MenuDao, CartDao],
)
class CraveDatabase extends _$CraveDatabase {
  /// Opens the database on [executor].
  ///
  /// [now] is the clock the outbox uses, and defaults to [DateTime.now].
  CraveDatabase(super.executor, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final DateTime Function() _now;

  /// The outbox of requests waiting to be sent.
  ///
  /// It is built here rather than listed in `daos`, because it needs the
  /// clock.
  late final OutboxDao outboxDao = OutboxDao(this, now: _now);

  /// The user's orders, built here like [outboxDao] because it needs the
  /// clock.
  late final OrderDao orderDao = OrderDao(this, now: _now);

  /// The current schema version. Bump it with a migration for every change.
  @override
  int get schemaVersion => 4;

  /// Enables foreign keys on every connection, so deletes cascade.
  @override
  MigrationStrategy get migration => MigrationStrategy(
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
    },
    onUpgrade: stepByStep(
      from1To2: (m, schema) async {
        await m.createTable(schema.cartLines);
      },
      from2To3: (m, schema) async {
        await m.createTable(schema.outboxEntries);
      },
      from3To4: (m, schema) async {
        await m.createTable(schema.orders);
      },
    ),
  );

  /// Adds the category-to-item cascade, which drift cannot see because it
  /// is a custom constraint, so streams over items re-emit when it runs.
  @override
  StreamQueryUpdateRules get streamUpdateRules => StreamQueryUpdateRules([
    ...super.streamUpdateRules.rules,
    const WritePropagation(
      on: TableUpdateQuery.onTableName(
        'menu_categories',
        limitUpdateKind: UpdateKind.delete,
      ),
      result: [TableUpdate('menu_items', kind: UpdateKind.delete)],
    ),
  ]);
}
