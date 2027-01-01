import 'package:core/core.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orders_feature/orders_feature.dart';

Order _order({
  String id = 'o1',
  String restaurantId = 'taqueria-sol',
  int itemCount = 3,
  int total = 1375,
  OrderStatus status = OrderStatus.pending,
  String? failureReason,
}) => Order(
  id: id,
  restaurantId: restaurantId,
  itemCount: itemCount,
  total: Money(total, currency: 'USD'),
  status: status,
  failureReason: failureReason,
  // Given in UTC and shown in local time, so the test passes in any zone.
  placedAt: DateTime(2026, 11, 30, 18, 5).toUtc(),
);

void main() {
  const names = {'taqueria-sol': 'Taqueria Sol', 'pho-corner': 'Pho Corner'};

  Future<void> pumpView(WidgetTester tester, OrdersState state) =>
      tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: OrdersView(state: state, restaurantName: (id) => names[id]!),
        ),
      );

  Future<void> pumpOrders(WidgetTester tester, List<Order> orders) =>
      pumpView(tester, OrdersState(loaded: true, orders: orders));

  testWidgets('shows a spinner before the orders have loaded', (tester) async {
    await pumpView(tester, const OrdersState());

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('No orders yet'), findsNothing);
  });

  testWidgets('shows a message when there are no orders', (tester) async {
    await pumpOrders(tester, []);

    expect(find.text('No orders yet'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('an order shows its restaurant, item count, total and local '
      'time', (tester) async {
    await pumpOrders(tester, [_order()]);

    expect(find.text('Taqueria Sol'), findsOneWidget);
    expect(find.text('3 items'), findsOneWidget);
    expect(find.text(r'$13.75'), findsOneWidget);
    // The space before PM depends on the locale data, so it is not matched.
    expect(find.textContaining('Nov 30, 2026 6:05'), findsOneWidget);
  });

  testWidgets('one item is singular', (tester) async {
    await pumpOrders(tester, [_order(itemCount: 1)]);

    expect(find.text('1 item'), findsOneWidget);
  });

  testWidgets('a pending order is waiting to send, with a progress '
      'indicator', (tester) async {
    await pumpOrders(tester, [_order()]);

    expect(find.text('Waiting to send'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('Please try again'), findsNothing);
  });

  testWidgets('a confirmed order says so, with no progress indicator', (
    tester,
  ) async {
    await pumpOrders(tester, [_order(status: OrderStatus.confirmed)]);

    expect(find.text('Confirmed'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('Please try again'), findsNothing);
  });

  for (final (reason, advice) in [
    ('ConflictFailure 409', 'An item is no longer available'),
    ('ValidationFailure', 'Please try again'),
    ('ServerFailure 503', 'Please try again'),
    ('malformed payload', 'Please try again'),
    (null, 'Please try again'),
  ]) {
    testWidgets('an order that failed with $reason says "$advice"', (
      tester,
    ) async {
      await pumpOrders(tester, [
        _order(status: OrderStatus.failed, failureReason: reason),
      ]);

      expect(find.text("Couldn't place this order"), findsOneWidget);
      expect(find.text(advice), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      if (reason != null) expect(find.textContaining(reason), findsNothing);
    });
  }

  testWidgets('orders keep the order of the state', (tester) async {
    await pumpOrders(tester, [
      _order(id: 'o2', restaurantId: 'pho-corner'),
      _order(),
    ]);

    expect(
      tester.getTopLeft(find.text('Pho Corner')).dy,
      lessThan(tester.getTopLeft(find.text('Taqueria Sol')).dy),
    );
  });

  testWidgets('each row is read as one phrase that ends with its status', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await pumpOrders(tester, [
      _order(),
      _order(id: 'o2', itemCount: 1, status: OrderStatus.confirmed),
      _order(
        id: 'o3',
        restaurantId: 'pho-corner',
        status: OrderStatus.failed,
        failureReason: 'ConflictFailure 409',
      ),
    ]);

    const failed =
        r"Pho Corner, 3 items, $13.75, couldn't place this order, "
        'an item is no longer available';
    for (final label in [
      r'Taqueria Sol, 3 items, $13.75, waiting to send',
      r'Taqueria Sol, 1 item, $13.75, confirmed',
      failed,
    ]) {
      expect(find.semantics.byLabel(label), findsOne, reason: label);
    }
    semantics.dispose();
  });
}
