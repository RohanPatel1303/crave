import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:orders_feature/src/models.dart';
import 'package:orders_feature/src/orders_repository.dart';
import 'package:orders_feature/src/orders_state.dart';

part 'orders_event.dart';

/// The orders stored on the device.
///
/// It only reads. Placing an order is not an event here: the app calls
/// [OrdersRepository.placeOrderFromCart] itself, and the new order arrives
/// through [OrdersRepository.watchOrders].
class OrdersBloc extends Bloc<OrdersEvent, OrdersState> {
  /// Creates a bloc that reads the orders through `repository`.
  OrdersBloc({required this._repository}) : super(const OrdersState()) {
    on<OrdersStarted>(_onStarted);
    on<_OrdersChanged>(_onChanged);
  }

  final OrdersRepository _repository;
  StreamSubscription<List<Order>>? _subscription;

  void _onStarted(OrdersStarted event, Emitter<OrdersState> emit) {
    _subscription ??= _repository.watchOrders().listen(
      (orders) => add(_OrdersChanged(orders)),
    );
  }

  void _onChanged(_OrdersChanged event, Emitter<OrdersState> emit) {
    emit(OrdersState(loaded: true, orders: event.orders));
  }

  @override
  Future<void> close() async {
    await _subscription?.cancel();
    return super.close();
  }
}
