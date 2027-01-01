import 'package:core/core.dart';
import 'package:meta/meta.dart';

/// Where an [Order] is in being placed.
enum OrderStatus {
  /// Saved on the device, waiting to be sent or for the server's answer.
  pending,

  /// Accepted by the server.
  confirmed,

  /// Rejected by the server, or given up on.
  failed,
}

/// An order the user has placed.
@immutable
final class Order {
  /// Creates an order.
  const Order({
    required this.id,
    required this.restaurantId,
    required this.itemCount,
    required this.total,
    required this.status,
    required this.placedAt,
    this.failureReason,
  });

  /// The order's ID, made on the device when it was placed.
  final String id;

  /// The restaurant the order was placed with.
  final String restaurantId;

  /// The number of units, counting each line's quantity.
  final int itemCount;

  /// The cart's total when placed, or the server's total once confirmed.
  final Money total;

  /// Whether the order is pending, confirmed, or failed.
  final OrderStatus status;

  /// Why the order failed, or null if it has not.
  ///
  /// It is a failure type and status code, such as `ConflictFailure 409`, not
  /// text to show the user.
  final String? failureReason;

  /// When the user placed the order.
  final DateTime placedAt;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Order &&
          other.id == id &&
          other.restaurantId == restaurantId &&
          other.itemCount == itemCount &&
          other.total == total &&
          other.status == status &&
          other.failureReason == failureReason &&
          other.placedAt.isAtSameMomentAs(placedAt);

  @override
  int get hashCode => Object.hash(
    id,
    restaurantId,
    itemCount,
    total,
    status,
    failureReason,
    placedAt.microsecondsSinceEpoch,
  );

  @override
  String toString() => 'Order($id, ${status.name})';
}
