import 'package:meta/meta.dart';

/// Where an order is in being placed. The names match the 'status' column's
/// CHECK constraint.
enum StoredOrderStatus {
  /// Saved on the device, waiting in the outbox.
  pending,

  /// Accepted by the server.
  confirmed,

  /// Rejected by the server, or given up on.
  failed,
}

/// An order as stored on the device.
@immutable
final class StoredOrder {
  /// Creates a stored order.
  const StoredOrder({
    required this.id,
    required this.restaurantId,
    required this.itemCount,
    required this.totalMinorUnits,
    required this.currency,
    required this.status,
    required this.serverOrderId,
    required this.failureReason,
    required this.placedAt,
  });

  /// The order's UUID, which is also its outbox entry's idempotency key.
  final String id;

  /// The restaurant the order was placed with.
  final String restaurantId;

  /// The number of items, counting quantities.
  final int itemCount;

  /// The cart's total when placed; the server's total once confirmed.
  final int totalMinorUnits;

  /// The ISO 4217 currency code of the total.
  final String currency;

  /// Whether the order is pending, confirmed, or failed.
  final StoredOrderStatus status;

  /// The server's order ID, once confirmed.
  final String? serverOrderId;

  /// Why the order failed, if it did.
  final String? failureReason;

  /// When the user placed the order.
  final DateTime placedAt;

  @override
  bool operator ==(Object other) =>
      other is StoredOrder &&
      other.id == id &&
      other.restaurantId == restaurantId &&
      other.itemCount == itemCount &&
      other.totalMinorUnits == totalMinorUnits &&
      other.currency == currency &&
      other.status == status &&
      other.serverOrderId == serverOrderId &&
      other.failureReason == failureReason &&
      other.placedAt.isAtSameMomentAs(placedAt);

  @override
  int get hashCode => Object.hash(
    id,
    restaurantId,
    itemCount,
    totalMinorUnits,
    currency,
    status,
    serverOrderId,
    failureReason,
    placedAt.microsecondsSinceEpoch,
  );
}
