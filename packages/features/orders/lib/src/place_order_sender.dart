import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:core/core.dart';
import 'package:local_store/local_store.dart';

/// Sends `place_order` outbox entries to the server and records the result in
/// the order they report.
///
/// An entry's idempotency key is also its order's ID.
final class PlaceOrderSender {
  /// Creates a sender that posts through `apiClient` and updates orders
  /// through `orderDao`.
  PlaceOrderSender({required this._apiClient, required this._orderDao});

  final ApiClient _apiClient;
  final OrderDao _orderDao;

  /// Places the order in [entry], and confirms it once the server accepts it.
  ///
  /// The order is confirmed before this returns [Sent]. If the app is killed
  /// in between, the entry is sent again with the same key, and the server
  /// returns the same order.
  Future<SendOutcome> send(OutboxEntry entry) async {
    final request = _decode(entry.payload);
    // Retrying can't fix a payload that can't be read.
    if (request == null) return const Rejected('malformed payload');

    final result = await _apiClient.placeOrder(
      idempotencyKey: entry.idempotencyKey,
      restaurantId: request.restaurantId,
      lines: request.lines,
    );
    switch (result) {
      case Ok(value: final order):
        await _orderDao.markConfirmed(
          entry.idempotencyKey,
          serverOrderId: order.id,
          totalMinorUnits: order.total.minorUnits,
        );
        return const Sent();
      case Err(:final failure):
        return _outcomeFor(failure);
    }
  }

  /// Marks the order [entry] reports as failed with [reason].
  Future<void> onGiveUp(OutboxEntry entry, String reason) =>
      _orderDao.markFailed(entry.idempotencyKey, reason: reason);
}

/// Maps [failure] to an outcome whose reason is only its type and status
/// code. The reason is stored on the device, so it never holds the message.
SendOutcome _outcomeFor(AppFailure failure) => switch (failure) {
  NetworkFailure() => const RetryLater('NetworkFailure'),
  UnexpectedFailure() => const RetryLater('UnexpectedFailure'),
  UnauthorizedFailure(:final statusCode) => RetryLater(
    'UnauthorizedFailure $statusCode',
  ),
  ServerFailure(:final statusCode)
      when statusCode >= 500 || statusCode == 429 =>
    RetryLater('ServerFailure $statusCode'),
  ServerFailure(:final statusCode) => Rejected('ServerFailure $statusCode'),
  ConflictFailure(:final statusCode) => Rejected('ConflictFailure $statusCode'),
  // A ValidationFailure carries no status code.
  ValidationFailure() => const Rejected('ValidationFailure'),
};

typedef _PlaceOrderRequest = ({
  String restaurantId,
  List<({String itemId, int quantity})> lines,
});

/// Reads the `POST /orders` body in [payload], or returns null if it is not
/// one.
_PlaceOrderRequest? _decode(String payload) {
  final Object? json;
  try {
    json = jsonDecode(payload);
  } on FormatException {
    return null;
  }
  if (json case {
    'restaurantId': final String restaurantId,
    'lines': final List<Object?> jsonLines,
  }) {
    final lines = <({String itemId, int quantity})>[];
    for (final line in jsonLines) {
      if (line case {
        'itemId': final String itemId,
        'quantity': final int quantity,
      }) {
        lines.add((itemId: itemId, quantity: quantity));
      } else {
        return null;
      }
    }
    return (restaurantId: restaurantId, lines: lines);
  }
  return null;
}
