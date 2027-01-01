part of 'orders_bloc.dart';

/// Input to [OrdersBloc].
sealed class OrdersEvent {
  const OrdersEvent();
}

/// Starts watching the stored orders.
final class OrdersStarted extends OrdersEvent {
  /// Creates the start event.
  const OrdersStarted();
}

/// Added by the bloc itself when the stored orders change.
final class _OrdersChanged extends OrdersEvent {
  const _OrdersChanged(this.orders);

  final List<Order> orders;
}
