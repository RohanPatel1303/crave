import 'dart:convert';

import 'package:drift/native.dart';
import 'package:local_store/local_store.dart';
import 'package:test/test.dart';

const _curry = NewCartLine(
  restaurantId: 'r1',
  itemId: 'curry',
  name: 'Green curry',
  unitPriceMinorUnits: 1250,
  currency: 'USD',
);
const _tea = NewCartLine(
  restaurantId: 'r1',
  itemId: 'tea',
  name: 'Thai tea',
  unitPriceMinorUnits: 450,
  currency: 'USD',
);
const _margherita = NewCartLine(
  restaurantId: 'r2',
  itemId: 'margherita',
  name: 'Margherita',
  unitPriceMinorUnits: 1400,
  currency: 'USD',
);

void main() {
  // drift stores times in whole seconds, so the clock starts on one.
  late DateTime now;
  late CraveDatabase db;
  late OrderDao orders;
  late int idsIssued;

  setUp(() {
    now = DateTime.utc(2026, 12, 5, 12);
    idsIssued = 0;
    db = CraveDatabase(NativeDatabase.memory(), now: () => now);
    orders = OrderDao(db, now: () => now, newId: () => 'order-${++idsIssued}');
  });

  tearDown(() => db.close());

  // Two curries and a tea: 3 items, 1250 × 2 + 450 = 2950.
  Future<void> fillCart() async {
    await db.cartDao.addOne(_curry);
    await db.cartDao.addOne(_curry);
    await db.cartDao.addOne(_tea);
  }

  test('placing an order empties the cart, saves a pending order and '
      "enqueues one entry whose key is the order's ID", () async {
    await fillCart();

    final id = await orders.placeOrderFromCart();

    expect(id, 'order-1');
    expect(await db.cartDao.watchLines().first, isEmpty);
    expect(await orders.watchOrders().first, [
      StoredOrder(
        id: 'order-1',
        restaurantId: 'r1',
        itemCount: 3,
        totalMinorUnits: 2950,
        currency: 'USD',
        status: StoredOrderStatus.pending,
        serverOrderId: null,
        failureReason: null,
        placedAt: now,
      ),
    ]);
    expect(await db.outboxDao.watchPendingCount().first, 1);
    final entry = (await db.outboxDao.nextDue())!;
    expect(entry.kind, 'place_order');
    expect(entry.idempotencyKey, id);
  });

  test('the payload has item IDs and quantities, and no prices', () async {
    await fillCart();

    await orders.placeOrderFromCart();

    final entry = (await db.outboxDao.nextDue())!;
    // An exact match, so any extra field such as a price or name fails it.
    expect(jsonDecode(entry.payload), {
      'restaurantId': 'r1',
      'lines': [
        {'itemId': 'curry', 'quantity': 2},
        {'itemId': 'tea', 'quantity': 1},
      ],
    });
  });

  test('the default ID is a v4 UUID', () async {
    final defaultIds = OrderDao(db, now: () => now);
    await db.cartDao.addOne(_tea);

    final id = await defaultIds.placeOrderFromCart();

    expect(
      id,
      matches(
        RegExp(
          '^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-'
          r'[0-9a-f]{12}$',
        ),
      ),
    );
    expect((await db.outboxDao.nextDue())!.idempotencyKey, id);
  });

  test('if the enqueue fails, nothing changes', () async {
    await fillCart();
    // Take the key the next order will use, so the unique key column
    // rejects its entry.
    await db.outboxDao.enqueue(
      const NewOutboxEntry(
        kind: 'other',
        payload: '{}',
        idempotencyKey: 'order-1',
      ),
    );

    await expectLater(
      orders.placeOrderFromCart(),
      throwsA(isA<SqliteException>()),
    );

    expect(await db.cartDao.watchLines().first, hasLength(2));
    expect(await orders.watchOrders().first, isEmpty);
    expect(await db.outboxDao.watchPendingCount().first, 1);
  });

  test('an empty cart throws and writes nothing', () async {
    await expectLater(orders.placeOrderFromCart(), throwsStateError);

    expect(await orders.watchOrders().first, isEmpty);
    expect(await db.outboxDao.watchPendingCount().first, 0);
  });

  test('a cart from two restaurants throws and writes nothing', () async {
    await db.cartDao.addOne(_curry);
    await db.cartDao.addOne(_margherita);

    await expectLater(orders.placeOrderFromCart(), throwsStateError);

    expect(await db.cartDao.watchLines().first, hasLength(2));
    expect(await orders.watchOrders().first, isEmpty);
    expect(await db.outboxDao.watchPendingCount().first, 0);
  });

  test('markConfirmed and markFailed change only that order', () async {
    for (final line in [_curry, _tea, _tea]) {
      await db.cartDao.addOne(line);
      await orders.placeOrderFromCart();
      now = now.add(const Duration(minutes: 1));
    }

    await orders.markConfirmed(
      'order-1',
      serverOrderId: 'ord_abc',
      totalMinorUnits: 1300,
    );
    await orders.markFailed('order-2', reason: 'ConflictFailure 409');

    final list = await orders.watchOrders().first;
    expect(list.map((o) => o.id), ['order-3', 'order-2', 'order-1']);

    final [third, second, first] = list;
    expect(first.status, StoredOrderStatus.confirmed);
    expect(first.serverOrderId, 'ord_abc');
    expect(first.totalMinorUnits, 1300);
    expect(first.failureReason, isNull);

    expect(second.status, StoredOrderStatus.failed);
    expect(second.failureReason, 'ConflictFailure 409');
    expect(second.serverOrderId, isNull);
    expect(second.totalMinorUnits, 450);

    expect(third.status, StoredOrderStatus.pending);
    expect(third.serverOrderId, isNull);
    expect(third.failureReason, isNull);
    expect(third.totalMinorUnits, 450);
  });

  test('marking an order that does not exist changes nothing', () async {
    await db.cartDao.addOne(_tea);
    await orders.placeOrderFromCart();
    final before = await orders.watchOrders().first;

    await orders.markConfirmed(
      'missing',
      serverOrderId: 'ord_x',
      totalMinorUnits: 1,
    );
    await orders.markFailed('missing', reason: 'NetworkFailure');

    expect(await orders.watchOrders().first, before);
  });

  test('orders placed in the same second stay newest first', () async {
    for (final line in [_curry, _tea, _tea, _curry]) {
      await db.cartDao.addOne(line);
      await orders.placeOrderFromCart();
    }

    expect((await orders.watchOrders().first).map((o) => o.id), [
      'order-4',
      'order-3',
      'order-2',
      'order-1',
    ]);
  });

  test('watchOrders emits again when an order changes', () async {
    final emitted = <List<StoredOrderStatus>>[];
    final subscription = orders.watchOrders().listen(
      (list) => emitted.add([for (final o in list) o.status]),
    );
    addTearDown(subscription.cancel);

    await db.cartDao.addOne(_tea);
    await orders.placeOrderFromCart();
    await pumpEventQueue();
    await orders.markFailed('order-1', reason: 'ValidationFailure 422');
    await pumpEventQueue();

    expect(emitted.last, [StoredOrderStatus.failed]);
    expect(emitted, anyElement(equals([StoredOrderStatus.pending])));
  });

  test('StoredOrder equality covers every field', () {
    StoredOrder order({String? failureReason}) => StoredOrder(
      id: 'o1',
      restaurantId: 'r1',
      itemCount: 1,
      totalMinorUnits: 450,
      currency: 'USD',
      status: StoredOrderStatus.pending,
      serverOrderId: null,
      failureReason: failureReason,
      placedAt: DateTime.utc(2026, 12, 5),
    );

    expect(order(), order());
    expect(order().hashCode, order().hashCode);
    expect(order(), isNot(order(failureReason: 'x')));
  });
}
