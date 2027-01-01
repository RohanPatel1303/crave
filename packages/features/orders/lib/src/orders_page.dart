import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:orders_feature/src/orders_bloc.dart';
import 'package:orders_feature/src/orders_state.dart';
import 'package:orders_feature/src/orders_view.dart';

/// Shows the [OrdersBloc]'s state, read from the widget tree.
///
/// The app provides the bloc and adds [OrdersStarted].
class OrdersPage extends StatelessWidget {
  /// Creates the page.
  const OrdersPage({required this.restaurantName, super.key});

  /// Returns the display name of the restaurant with the given ID.
  final String Function(String restaurantId) restaurantName;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<OrdersBloc, OrdersState>(
      builder: (context, state) =>
          OrdersView(state: state, restaurantName: restaurantName),
    );
  }
}
