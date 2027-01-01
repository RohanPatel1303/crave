import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_store/testing.dart';
import 'package:orders_feature/orders_feature.dart';

import 'support/cart.dart';

void main() {
  // Drift stores times in whole seconds.
  final placedAt = DateTime.utc(2026, 11, 30, 12);
  late DateTime now;
  late CraveDatabase db;
  late OrdersRepository repository;

  setUp(() {
    now = placedAt;
    db = inMemoryCraveDatabase(now: () => now);
    repository = OrdersRepository(orderDao: db.orderDao);
  });

  tearDown(() => db.close());

  test('with no orders, watchOrders emits an empty list', () async {
    expect(await repository.watchOrders().first, isEmpty);
  });

  test('placing an order saves it as pending, empties the cart and queues '
      'it to be sent', () async {
    await addTaco(db);
    await addTaco(db);

    final id = await repository.placeOrderFromCart();

    expect(await repository.watchOrders().first, [
      Order(
        id: id,
        restaurantId: 'taqueria-sol',
        itemCount: 2,
        total: Money(900, currency: 'USD'),
        status: OrderStatus.pending,
        placedAt: placedAt,
      ),
    ]);
    expect(await db.cartDao.watchLines().first, isEmpty);
    expect((await db.outboxDao.nextDue())!.idempotencyKey, id);
  });

  test("a confirmed order has the server's total", () async {
    await addTaco(db);
    final id = await repository.placeOrderFromCart();

    await db.orderDao.markConfirmed(
      id,
      serverOrderId: 'ord_1',
      totalMinorUnits: 475,
    );

    final order = (await repository.watchOrders().first).single;
    expect(order.status, OrderStatus.confirmed);
    expect(order.total, Money(475, currency: 'USD'));
    expect(order.failureReason, isNull);
  });

  test('a failed order has its reason', () async {
    await addTaco(db);
    final id = await repository.placeOrderFromCart();

    await db.orderDao.markFailed(id, reason: 'ConflictFailure 409');

    final order = (await repository.watchOrders().first).single;
    expect(order.status, OrderStatus.failed);
    expect(order.failureReason, 'ConflictFailure 409');
  });

  test('orders come newest first', () async {
    await addTaco(db);
    final older = await repository.placeOrderFromCart();
    now = now.add(const Duration(minutes: 1));
    await addTaco(db, restaurantId: 'taqueria-luna');
    final newer = await repository.placeOrderFromCart();

    final orders = await repository.watchOrders().first;
    expect(orders.map((order) => order.id), [newer, older]);
  });

  test('an empty cart throws a StateError and saves no order', () async {
    await expectLater(repository.placeOrderFromCart(), throwsStateError);

    expect(await repository.watchOrders().first, isEmpty);
  });
}
