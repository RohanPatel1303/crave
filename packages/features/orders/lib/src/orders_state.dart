import 'package:flutter/foundation.dart';
import 'package:orders_feature/src/models.dart';

/// The state of `OrdersBloc`: the orders as stored on the device.
@immutable
final class OrdersState {
  /// Creates a state. The defaults describe a state before the database has
  /// emitted anything.
  const OrdersState({this.loaded = false, this.orders = const []});

  /// Whether the database has emitted at least once. When it is true and
  /// [orders] is empty, the user has placed no orders.
  final bool loaded;

  /// The orders, newest first. Empty when there are none or they are not yet
  /// loaded.
  final List<Order> orders;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is OrdersState &&
          other.loaded == loaded &&
          listEquals(other.orders, orders);

  @override
  int get hashCode => Object.hash(loaded, Object.hashAll(orders));

  @override
  String toString() => 'OrdersState(loaded: $loaded, orders: $orders)';
}
