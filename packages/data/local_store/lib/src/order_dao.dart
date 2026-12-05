import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:local_store/src/crave_database.dart';
import 'package:local_store/src/outbox_entry.dart';
import 'package:local_store/src/stored_order.dart';
import 'package:local_store/src/tables.dart';
import 'package:uuid/uuid.dart';

part 'order_dao.g.dart';

/// Places orders from the cart and records what the server said.
///
/// It takes and returns only the plain [StoredOrder] class.
@DriftAccessor(tables: [Orders, CartLines])
class OrderDao extends DatabaseAccessor<CraveDatabase> with _$OrderDaoMixin {
  /// Creates a DAO bound to [db] that reads the time from `now` and makes
  /// order IDs with [newId], which defaults to a v4 UUID.
  OrderDao(super.db, {required this._now, String Function()? newId})
    : _newId = newId ?? const Uuid().v4;

  final DateTime Function() _now;
  final String Function() _newId;

  /// Turns the cart into a pending order, in one transaction, and returns
  /// the order's ID.
  ///
  /// Saves the order with the cart's item count and total, enqueues a
  /// `place_order` entry whose idempotency key is the order's ID and whose
  /// payload is the `POST /orders` body, and clears the cart. If any step
  /// fails, none of them is kept. Throws a [StateError] if the cart is empty
  /// or mixes restaurants or currencies, which the UI never allows.
  Future<String> placeOrderFromCart() {
    return transaction(() async {
      final lines = await (select(
        cartLines,
      )..orderBy([(l) => OrderingTerm.asc(l.id)])).get();
      if (lines.isEmpty) {
        throw StateError('Cannot place an order from an empty cart.');
      }
      final first = lines.first;
      if (lines.any(
        (l) =>
            l.restaurantId != first.restaurantId ||
            l.currency != first.currency,
      )) {
        throw StateError('The cart mixes restaurants or currencies.');
      }

      final id = _newId();
      var itemCount = 0;
      var totalMinorUnits = 0;
      for (final line in lines) {
        itemCount += line.quantity;
        totalMinorUnits += line.unitPriceMinorUnits * line.quantity;
      }

      await into(orders).insert(
        OrdersCompanion.insert(
          id: id,
          restaurantId: first.restaurantId,
          itemCount: itemCount,
          totalMinorUnits: totalMinorUnits,
          currency: first.currency,
          status: StoredOrderStatus.pending.name,
          placedAt: _now(),
        ),
      );

      // Item IDs and quantities only: the server prices the order.
      await attachedDatabase.outboxDao.enqueue(
        NewOutboxEntry(
          kind: 'place_order',
          idempotencyKey: id,
          payload: jsonEncode({
            'restaurantId': first.restaurantId,
            'lines': [
              for (final line in lines)
                {'itemId': line.itemId, 'quantity': line.quantity},
            ],
          }),
        ),
      );

      await delete(cartLines).go();
      return id;
    });
  }

  /// Marks the order [id] as confirmed, with the server's order ID and
  /// total. Does nothing if there is no such order.
  Future<void> markConfirmed(
    String id, {
    required String serverOrderId,
    required int totalMinorUnits,
  }) async {
    await (update(orders)..where((o) => o.id.equals(id))).write(
      OrdersCompanion(
        status: Value(StoredOrderStatus.confirmed.name),
        serverOrderId: Value(serverOrderId),
        totalMinorUnits: Value(totalMinorUnits),
        failureReason: const Value(null),
      ),
    );
  }

  /// Marks the order [id] as failed with [reason]. Does nothing if there is
  /// no such order.
  ///
  /// [reason] is stored on the device, so it holds only the failure type and
  /// status code, never a response body or token.
  Future<void> markFailed(String id, {required String reason}) async {
    await (update(orders)..where((o) => o.id.equals(id))).write(
      OrdersCompanion(
        status: Value(StoredOrderStatus.failed.name),
        failureReason: Value(reason),
      ),
    );
  }

  /// Emits every order, newest first, and again after each change.
  Stream<List<StoredOrder>> watchOrders() {
    final query = select(orders)
      ..orderBy([
        (o) => OrderingTerm.desc(o.placedAt),
        // placedAt is stored in whole seconds and IDs are random, so the
        // insertion order breaks ties.
        (o) => OrderingTerm.desc(o.rowId),
      ]);
    return query.watch().map((rows) => [for (final row in rows) _order(row)]);
  }

  StoredOrder _order(OrderRow row) => StoredOrder(
    id: row.id,
    restaurantId: row.restaurantId,
    itemCount: row.itemCount,
    totalMinorUnits: row.totalMinorUnits,
    currency: row.currency,
    status: StoredOrderStatus.values.byName(row.status),
    serverOrderId: row.serverOrderId,
    failureReason: row.failureReason,
    placedAt: row.placedAt,
  );
}
