import 'dart:async';

import 'package:api_client/testing.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_store/testing.dart';
import 'package:orders_feature/orders_feature.dart';

// The server's total differs from the cart's 900, so a test can tell which
// one was stored.
const _orderBody = {
  'id': 'ord_1',
  'restaurantId': 'taqueria-sol',
  'status': 'confirmed',
  'lines': [
    {
      'itemId': 'al-pastor',
      'name': 'Al pastor taco',
      'quantity': 2,
      'unitPrice': {'minorUnits': 475, 'currency': 'USD'},
    },
  ],
  'total': {'minorUnits': 950, 'currency': 'USD'},
  'createdAt': '2026-11-30T23:15:00Z',
};

const _secret = 'secret message';

FakeResponse _error(int status, String code) =>
    FakeResponse(status, {'code': code, 'message': _secret, 'requestId': 'r1'});

OutboxEntry _withPayload(OutboxEntry entry, String payload) => OutboxEntry(
  id: entry.id,
  kind: entry.kind,
  payload: payload,
  idempotencyKey: entry.idempotencyKey,
  attempts: entry.attempts,
  nextAttemptAt: entry.nextAttemptAt,
  dead: entry.dead,
  lastError: entry.lastError,
);

Matcher _retryLater(String reason) =>
    isA<RetryLater>().having((o) => o.reason, 'reason', reason);

Matcher _rejected(String reason) =>
    isA<Rejected>().having((o) => o.reason, 'reason', reason);

void main() {
  late CraveDatabase db;
  late FakeApiServer server;
  late PlaceOrderSender sender;
  late String orderId;
  late OutboxEntry entry;

  setUp(() async {
    db = inMemoryCraveDatabase();
    server = FakeApiServer((_, _) => const FakeResponse(201, _orderBody));
    sender = PlaceOrderSender(apiClient: server.client, orderDao: db.orderDao);

    const taco = NewCartLine(
      restaurantId: 'taqueria-sol',
      itemId: 'al-pastor',
      name: 'Al pastor taco',
      unitPriceMinorUnits: 450,
      currency: 'USD',
    );
    await db.cartDao.addOne(taco);
    await db.cartDao.addOne(taco);
    orderId = await db.orderDao.placeOrderFromCart();
    entry = (await db.outboxDao.nextDue())!;
  });

  tearDown(() => db.close());

  Future<StoredOrder> storedOrder() async =>
      (await db.orderDao.watchOrders().first).single;

  test("a 201 confirms the order with the server's ID and total", () async {
    final before = await storedOrder();
    expect(before.status, StoredOrderStatus.pending);
    expect(before.totalMinorUnits, 900);

    expect(await sender.send(entry), isA<Sent>());

    final order = await storedOrder();
    expect(order.id, orderId);
    expect(order.status, StoredOrderStatus.confirmed);
    expect(order.serverOrderId, 'ord_1');
    expect(order.totalMinorUnits, 950);
  });

  test("the request carries the entry's key", () async {
    await sender.send(entry);

    expect(server.requests, ['POST /orders']);
    expect(entry.idempotencyKey, orderId);
    expect(server.requestHeaders.single['idempotency-key'], orderId);
  });

  group('failures', () {
    final cases = <(String, FutureOr<FakeResponse> Function(), Matcher)>[
      (
        'no connection',
        () => Future.error(const NetworkFailure()),
        _retryLater('NetworkFailure'),
      ),
      (
        'a 201 whose body is not an order',
        () => const FakeResponse(201, {'id': 1}),
        _retryLater('UnexpectedFailure'),
      ),
      (
        'a 401',
        () => _error(401, 'UNAUTHORIZED'),
        _retryLater('UnauthorizedFailure 401'),
      ),
      (
        'a 429',
        () => const FakeResponse(429),
        _retryLater('ServerFailure 429'),
      ),
      (
        'a 500',
        () => _error(500, 'INTERNAL'),
        _retryLater('ServerFailure 500'),
      ),
      (
        'a 503',
        () => const FakeResponse(503),
        _retryLater('ServerFailure 503'),
      ),
      (
        'a 400',
        () => _error(400, 'VALIDATION'),
        _rejected('ValidationFailure'),
      ),
      (
        'a 422',
        () => _error(422, 'VALIDATION'),
        _rejected('ValidationFailure'),
      ),
      (
        'a 409',
        () => _error(409, 'CONFLICT'),
        _rejected('ConflictFailure 409'),
      ),
      ('a 404', () => _error(404, 'NOT_FOUND'), _rejected('ServerFailure 404')),
    ];

    for (final (name, respond, outcome) in cases) {
      test(
        '$name gives the right outcome and leaves the order pending',
        () async {
          server.respond = (_, _) => respond();

          expect(await sender.send(entry), outcome);
          expect((await storedOrder()).status, StoredOrderStatus.pending);
        },
      );
    }
  });

  test('the reason never holds the message of a failure', () async {
    const failures = <AppFailure>[
      NetworkFailure(message: _secret),
      UnexpectedFailure(message: _secret),
      UnauthorizedFailure(message: _secret),
      ServerFailure(statusCode: 503, message: _secret),
      ServerFailure(statusCode: 404, message: _secret),
      ValidationFailure(message: _secret),
      ConflictFailure(message: _secret),
    ];

    for (final failure in failures) {
      // The client returns an AppFailure from the server as it is.
      server.respond = (_, _) => Future.error(failure);

      final reason = switch (await sender.send(entry)) {
        RetryLater(:final reason) || Rejected(:final reason) => reason,
        Sent() => fail('${failure.runtimeType} was sent'),
      };
      expect(reason, startsWith('${failure.runtimeType}'));
      expect(reason, isNot(contains(_secret)));
    }
  });

  for (final payload in [
    'not json',
    '[]',
    '{"lines":[]}',
    '{"restaurantId":"taqueria-sol","lines":{}}',
    '{"restaurantId":"taqueria-sol","lines":[{"itemId":"al-pastor"}]}',
  ]) {
    test(
      'the malformed payload $payload is rejected without a request',
      () async {
        expect(
          await sender.send(_withPayload(entry, payload)),
          _rejected('malformed payload'),
        );
        expect(server.requests, isEmpty);
      },
    );
  }

  test('onGiveUp marks the order failed with the reason', () async {
    await sender.onGiveUp(entry, 'ConflictFailure 409');

    final order = await storedOrder();
    expect(order.status, StoredOrderStatus.failed);
    expect(order.failureReason, 'ConflictFailure 409');
  });
}
