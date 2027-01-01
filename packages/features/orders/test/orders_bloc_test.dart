import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_store/testing.dart';
import 'package:orders_feature/orders_feature.dart';

import 'support/cart.dart';

void main() {
  late CraveDatabase db;
  late OrdersRepository repository;
  late OrdersBloc bloc;
  late List<OrdersState> states;
  late StreamSubscription<OrdersState> statesSubscription;

  setUp(() {
    db = inMemoryCraveDatabase();
    repository = OrdersRepository(orderDao: db.orderDao);
    bloc = OrdersBloc(repository: repository);
    states = [];
    statesSubscription = bloc.stream.listen(states.add);
  });

  tearDown(() async {
    await statesSubscription.cancel();
    await bloc.close();
    await db.close();
  });

  /// Starts the bloc and waits for the first orders from the database.
  Future<void> start() async {
    bloc.add(const OrdersStarted());
    await pumpEventQueue();
  }

  Future<String> placeOrder() async {
    await addTaco(db);
    return repository.placeOrderFromCart();
  }

  test('before the database emits, loaded is false', () {
    expect(bloc.state, const OrdersState());

    bloc.add(const OrdersStarted());

    expect(bloc.state.loaded, isFalse);
    expect(bloc.state.orders, isEmpty);
  });

  test('no orders gives loaded with an empty list', () async {
    await start();

    expect(states, [const OrdersState(loaded: true)]);
  });

  test('a stored order shows when the bloc starts', () async {
    final id = await placeOrder();

    await start();

    expect(states.last.loaded, isTrue);
    expect(states.last.orders.single.id, id);
  });

  test('an order shows as pending when placed, then as confirmed', () async {
    await start();

    final id = await placeOrder();
    await pumpEventQueue();
    expect(states.last.orders.single.status, OrderStatus.pending);

    await db.orderDao.markConfirmed(
      id,
      serverOrderId: 'ord_1',
      totalMinorUnits: 475,
    );
    await pumpEventQueue();

    final order = states.last.orders.single;
    expect(order.status, OrderStatus.confirmed);
    expect(order.total, Money(475, currency: 'USD'));
  });

  test('a failed order shows its reason', () async {
    final id = await placeOrder();
    await start();

    await db.orderDao.markFailed(id, reason: 'ConflictFailure 409');
    await pumpEventQueue();

    final order = states.last.orders.single;
    expect(order.status, OrderStatus.failed);
    expect(order.failureReason, 'ConflictFailure 409');
  });

  test('OrdersStarted twice keeps one subscription, which close '
      'cancels', () async {
    await start();
    await start();
    final countBeforeClose = states.length;

    await bloc.close();

    // A live subscription would add an event to the closed bloc, which
    // throws and fails this test.
    await placeOrder();
    await pumpEventQueue();

    expect(states, hasLength(countBeforeClose));
  });

  test('states with the same fields are equal', () {
    OrdersState state() => OrdersState(
      loaded: true,
      orders: [
        Order(
          id: 'o1',
          restaurantId: 'taqueria-sol',
          itemCount: 1,
          total: Money(450, currency: 'USD'),
          status: OrderStatus.pending,
          placedAt: DateTime.utc(2026, 11, 30, 12),
        ),
      ],
    );

    expect(state(), state());
    expect(state().hashCode, state().hashCode);
    expect(state(), isNot(const OrdersState(loaded: true)));
    expect(const OrdersState(), isNot(const OrdersState(loaded: true)));
    expect(
      state().toString(),
      'OrdersState(loaded: true, orders: [Order(o1, pending)])',
    );
  });
}
