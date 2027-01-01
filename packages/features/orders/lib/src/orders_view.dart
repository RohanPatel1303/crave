import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:orders_feature/src/models.dart';
import 'package:orders_feature/src/orders_state.dart';

/// The orders screen for [state].
///
/// Shows a spinner until the orders have loaded, a message when there are
/// none, and otherwise each order with its status, newest first.
class OrdersView extends StatelessWidget {
  /// Creates the view.
  const OrdersView({
    required this.state,
    required this.restaurantName,
    super.key,
  });

  /// The orders and whether they have loaded.
  final OrdersState state;

  /// Returns the display name of the restaurant with the given ID.
  ///
  /// An order stores only the restaurant's ID, so the app looks up the name
  /// and chooses what to show when it has none.
  final String Function(String restaurantId) restaurantName;

  @override
  Widget build(BuildContext context) {
    final orders = state.orders;
    return Scaffold(
      appBar: AppBar(title: const Text('Orders')),
      body: switch ((state.loaded, orders.isEmpty)) {
        (false, _) => const Center(child: CircularProgressIndicator()),
        (true, true) => const Center(
          child: Padding(
            padding: EdgeInsets.all(Spacing.lg),
            child: Text('No orders yet', textAlign: TextAlign.center),
          ),
        ),
        (true, false) => ListView.builder(
          padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
          itemCount: orders.length,
          itemBuilder: (context, index) => _OrderRow(
            order: orders[index],
            restaurantName: restaurantName(orders[index].restaurantId),
          ),
        ),
      },
    );
  }
}

class _OrderRow extends StatelessWidget {
  const _OrderRow({required this.order, required this.restaurantName});

  final Order order;
  final String restaurantName;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final itemCount = order.itemCount;
    final items = itemCount == 1 ? '1 item' : '$itemCount items';
    final total = formatMoney(order.total);
    final placedAt = DateFormat.yMMMd().add_jm().format(
      order.placedAt.toLocal(),
    );
    final status = switch (order.status) {
      OrderStatus.pending => 'Waiting to send',
      OrderStatus.confirmed => 'Confirmed',
      OrderStatus.failed => "Couldn't place this order",
    };
    final advice = order.status == OrderStatus.failed
        ? _failureAdvice(order.failureReason)
        : null;

    return Semantics(
      container: true,
      // One phrase, so a screen reader reads the status with the order it
      // belongs to.
      label: [
        restaurantName,
        items,
        total,
        _lowerFirst(status),
        if (advice != null) _lowerFirst(advice),
      ].join(', '),
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: Spacing.md,
          vertical: Spacing.sm,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(restaurantName, style: textTheme.titleMedium),
                ),
                const SizedBox(width: Spacing.sm),
                Text(total, style: textTheme.titleMedium),
              ],
            ),
            Text(items, style: textTheme.bodyMedium),
            Text(placedAt, style: textTheme.bodySmall),
            const SizedBox(height: Spacing.xs),
            _StatusLine(status: order.status, text: status),
            if (advice != null) Text(advice, style: textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}

class _StatusLine extends StatelessWidget {
  const _StatusLine({required this.status, required this.text});

  final OrderStatus status;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        if (status == OrderStatus.pending) ...[
          const SizedBox.square(
            dimension: Sizing.spinnerSize,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: Spacing.sm),
        ],
        Flexible(
          child: Text(
            text,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: status == OrderStatus.failed
                  ? theme.colorScheme.error
                  : null,
            ),
          ),
        ),
      ],
    );
  }
}

/// What to tell the user about a failed order. [reason] is a failure type,
/// with its status code when it has one, such as `ConflictFailure 409`.
String _failureAdvice(String? reason) =>
    reason?.split(' ').first == 'ConflictFailure'
    ? 'An item is no longer available'
    : 'Please try again';

String _lowerFirst(String text) =>
    text.replaceRange(0, 1, text[0].toLowerCase());
