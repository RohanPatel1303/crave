import 'package:core/core.dart';
import 'package:local_store/local_store.dart';
import 'package:orders_feature/src/models.dart';

/// The orders stored on the device.
final class OrdersRepository {
  /// Creates a repository that places and reads orders through `orderDao`.
  OrdersRepository({required this._orderDao});

  final OrderDao _orderDao;

  /// Emits every order, newest first, and again after each change.
  Stream<List<Order>> watchOrders() => _orderDao.watchOrders().map(
    (orders) => List.unmodifiable(orders.map(_order)),
  );

  /// Turns the cart into a pending order and returns the order's ID.
  ///
  /// The order, its outbox entry and the emptied cart are saved in one
  /// transaction. Nothing is sent here: the outbox sends the order, and its
  /// new status arrives through [watchOrders]. Throws a [StateError] if the
  /// cart is empty, so offer this only for a cart with items.
  Future<String> placeOrderFromCart() => _orderDao.placeOrderFromCart();

  Order _order(StoredOrder order) => Order(
    id: order.id,
    restaurantId: order.restaurantId,
    itemCount: order.itemCount,
    total: Money(order.totalMinorUnits, currency: order.currency),
    status: switch (order.status) {
      StoredOrderStatus.pending => OrderStatus.pending,
      StoredOrderStatus.confirmed => OrderStatus.confirmed,
      StoredOrderStatus.failed => OrderStatus.failed,
    },
    failureReason: order.failureReason,
    placedAt: order.placedAt,
  );
}
