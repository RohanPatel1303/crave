import 'package:api_client/src/json_helpers.dart';
import 'package:core/core.dart';
import 'package:meta/meta.dart';

// Like the menu models, each fromJson matches only the fields it needs, so
// fields the server adds later are ignored. A missing field or a field of the
// wrong type throws a FormatException.

/// An order from `POST /orders`, priced by the server.
@immutable
final class ApiOrder {
  /// Creates an order. [lines] is copied into an unmodifiable list.
  ApiOrder({
    required this.id,
    required this.restaurantId,
    required this.status,
    required List<ApiOrderLine> lines,
    required this.total,
    required this.createdAt,
  }) : lines = List.unmodifiable(lines);

  /// Creates an order from an API response.
  factory ApiOrder.fromJson(Object? json) {
    if (json case {
      'id': final String id,
      'restaurantId': final String restaurantId,
      'status': final String status,
      'lines': final List<Object?> lines,
      'total': final Object? total,
      'createdAt': final String createdAt,
    }) {
      final created = DateTime.tryParse(createdAt);
      if (created == null) {
        throw FormatException('Invalid order timestamp.', createdAt);
      }
      return ApiOrder(
        id: id,
        restaurantId: restaurantId,
        status: status,
        lines: lines.map(ApiOrderLine.fromJson).toList(),
        total: _money(total),
        createdAt: created.toUtc(),
      );
    }

    throw const FormatException('Invalid order response.');
  }

  /// The server's identifier for the order.
  final String id;

  /// The restaurant the order was placed with.
  final String restaurantId;

  /// The order's status, such as `confirmed`.
  ///
  /// It is a string, not an enum, so a status added later does not make an
  /// older app version fail to read the order.
  final String status;

  /// The lines in the order they were sent.
  final List<ApiOrderLine> lines;

  /// The sum of every line's price times its quantity.
  final Money total;

  /// When the server placed the order, in UTC.
  final DateTime createdAt;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ApiOrder &&
          other.id == id &&
          other.restaurantId == restaurantId &&
          other.status == status &&
          listEquals(other.lines, lines) &&
          other.total == total &&
          other.createdAt == createdAt;

  @override
  int get hashCode => Object.hash(
    id,
    restaurantId,
    status,
    Object.hashAll(lines),
    total,
    createdAt,
  );

  /// Leaves out the lines, which describe what the user ordered.
  @override
  String toString() => 'ApiOrder($id, $status)';
}

/// A line of an [ApiOrder].
@immutable
final class ApiOrderLine {
  /// Creates an order line.
  const ApiOrderLine({
    required this.itemId,
    required this.name,
    required this.quantity,
    required this.unitPrice,
  });

  /// Creates a line from one entry of an order's `lines` array.
  factory ApiOrderLine.fromJson(Object? json) {
    if (json case {
      'itemId': final String itemId,
      'name': final String name,
      'quantity': final int quantity,
      'unitPrice': final Object? unitPrice,
    }) {
      return ApiOrderLine(
        itemId: itemId,
        name: name,
        quantity: quantity,
        unitPrice: _money(unitPrice),
      );
    }

    throw const FormatException('Invalid order line.');
  }

  /// The menu item's identifier.
  final String itemId;

  /// The item's name when the order was placed.
  final String name;

  /// How many were ordered.
  final int quantity;

  /// The price of one, from the server's menu.
  final Money unitPrice;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ApiOrderLine &&
          other.itemId == itemId &&
          other.name == name &&
          other.quantity == quantity &&
          other.unitPrice == unitPrice;

  @override
  int get hashCode => Object.hash(itemId, name, quantity, unitPrice);
}

Money _money(Object? json) {
  if (json case {
    'minorUnits': final int minorUnits,
    'currency': final String currency,
  }) {
    return Money(minorUnits, currency: checkCurrency(currency));
  }
  throw const FormatException('Invalid price.');
}
