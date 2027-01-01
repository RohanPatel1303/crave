import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_store/testing.dart';
import 'package:orders_feature/orders_feature.dart';

import 'support/cart.dart';

void main() {
  testWidgets('the page shows the bloc state and follows its changes', (
    tester,
  ) async {
    // The database runs real async work, so the test drives it in runAsync.
    final db = inMemoryCraveDatabase();
    final repository = OrdersRepository(orderDao: db.orderDao);
    final bloc = OrdersBloc(repository: repository)..add(const OrdersStarted());

    Future<void> settle() async {
      await tester.runAsync(pumpEventQueue);
      await tester.pump();
    }

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: BlocProvider.value(
          value: bloc,
          child: OrdersPage(restaurantName: (id) => 'Name of $id'),
        ),
      ),
    );
    await settle();
    expect(find.text('No orders yet'), findsOneWidget);

    final id = (await tester.runAsync(() async {
      await addTaco(db);
      return repository.placeOrderFromCart();
    }))!;
    await settle();
    expect(find.text('Name of taqueria-sol'), findsOneWidget);
    expect(find.text('Waiting to send'), findsOneWidget);

    await tester.runAsync(
      () => db.orderDao.markConfirmed(
        id,
        serverOrderId: 'ord_1',
        totalMinorUnits: 475,
      ),
    );
    await settle();
    expect(find.text('Confirmed'), findsOneWidget);
    expect(find.text(r'$4.75'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      await bloc.close();
      await db.close();
    });
  });
}
