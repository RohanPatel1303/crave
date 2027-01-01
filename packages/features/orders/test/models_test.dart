import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orders_feature/orders_feature.dart';

/// Not const, so equality never passes only because two constants are the
/// same instance.
Order _order({
  String id = 'o1',
  String restaurantId = 'taqueria-sol',
  int itemCount = 2,
  int total = 900,
  OrderStatus status = OrderStatus.pending,
  String? failureReason,
  DateTime? placedAt,
}) => Order(
  id: id,
  restaurantId: restaurantId,
  itemCount: itemCount,
  total: Money(total, currency: 'USD'),
  status: status,
  failureReason: failureReason,
  placedAt: placedAt ?? DateTime.utc(2026, 11, 30, 12),
);

void main() {
  test('orders with the same fields are equal', () {
    expect(_order(), _order());
    expect(_order().hashCode, _order().hashCode);
  });

  test('the same moment in another time zone is equal', () {
    final utc = DateTime.utc(2026, 11, 30, 12);

    expect(_order(placedAt: utc.toLocal()), _order(placedAt: utc));
    expect(
      _order(placedAt: utc.toLocal()).hashCode,
      _order(placedAt: utc).hashCode,
    );
  });

  test('orders differ when any field differs', () {
    for (final other in [
      _order(id: 'o2'),
      _order(restaurantId: 'pho-corner'),
      _order(itemCount: 3),
      _order(total: 950),
      _order(status: OrderStatus.confirmed),
      _order(failureReason: 'ConflictFailure 409'),
      _order(placedAt: DateTime.utc(2026, 11, 30, 13)),
    ]) {
      expect(other, isNot(_order()));
    }
  });

  test('toString gives the ID and status', () {
    expect(_order().toString(), 'Order(o1, pending)');
  });
}
