import 'dart:convert';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core/core.dart';
import 'package:test/test.dart';

/// The `201 Created` example from docs/api.md, copied verbatim.
Map<String, Object?> _orderJson() =>
    jsonDecode(File('test/fixtures/order.json').readAsStringSync())
        as Map<String, Object?>;

Map<String, Object?> _line(Map<String, Object?> order) =>
    (order['lines']! as List<Object?>).single! as Map<String, Object?>;

final _expected = ApiOrder(
  id: 'ord_8f3a...',
  restaurantId: 'taqueria-sol',
  status: 'confirmed',
  lines: [
    ApiOrderLine(
      itemId: 'al-pastor',
      name: 'Al pastor taco',
      quantity: 2,
      unitPrice: Money(450, currency: 'USD'),
    ),
  ],
  total: Money(900, currency: 'USD'),
  createdAt: DateTime.utc(2026, 11, 30, 23, 15),
);

void main() {
  group('ApiOrder.fromJson', () {
    test('decodes the docs/api.md example', () {
      final order = ApiOrder.fromJson(_orderJson());

      expect(order, _expected);
      expect(order.createdAt.isUtc, isTrue);
    });

    test('ignores fields it does not know', () {
      final json = _orderJson()..['estimatedMinutes'] = 20;
      _line(json)['notes'] = 'extra salsa';

      expect(ApiOrder.fromJson(json), _expected);
    });

    test('keeps a status it does not know', () {
      final json = _orderJson()..['status'] = 'preparing';

      expect(ApiOrder.fromJson(json).status, 'preparing');
    });

    test('stores a timestamp with an offset in UTC', () {
      final json = _orderJson()..['createdAt'] = '2026-12-01T00:15:00+01:00';

      final createdAt = ApiOrder.fromJson(json).createdAt;
      expect(createdAt, DateTime.utc(2026, 11, 30, 23, 15));
      expect(createdAt.isUtc, isTrue);
    });

    test('lines cannot be changed', () {
      final order = ApiOrder.fromJson(_orderJson());

      expect(() => order.lines.add(order.lines.first), throwsUnsupportedError);
    });

    for (final field in [
      'id',
      'restaurantId',
      'status',
      'lines',
      'total',
      'createdAt',
    ]) {
      test('rejects an order without $field', () {
        final json = _orderJson()..remove(field);

        expect(() => ApiOrder.fromJson(json), throwsFormatException);
      });
    }

    for (final field in ['itemId', 'name', 'quantity', 'unitPrice']) {
      test('rejects a line without $field', () {
        final json = _orderJson();
        _line(json).remove(field);

        expect(() => ApiOrder.fromJson(json), throwsFormatException);
      });
    }

    test('rejects a quantity that is not an int', () {
      final json = _orderJson();
      _line(json)['quantity'] = '2';

      expect(() => ApiOrder.fromJson(json), throwsFormatException);
    });

    test('rejects a price in decimal units', () {
      final json = _orderJson()
        ..['total'] = {'minorUnits': 9.0, 'currency': 'USD'};

      expect(() => ApiOrder.fromJson(json), throwsFormatException);
    });

    test('rejects an invalid currency code', () {
      final json = _orderJson();
      _line(json)['unitPrice'] = {'minorUnits': 450, 'currency': 'usd'};

      expect(() => ApiOrder.fromJson(json), throwsFormatException);
    });

    test('rejects a timestamp that is not ISO 8601', () {
      final json = _orderJson()..['createdAt'] = 'yesterday';

      expect(() => ApiOrder.fromJson(json), throwsFormatException);
    });

    test('rejects a body that is not an object', () {
      expect(() => ApiOrder.fromJson(null), throwsFormatException);
      expect(() => ApiOrder.fromJson([_orderJson()]), throwsFormatException);
    });
  });

  group('equality', () {
    test('orders with the same fields are equal and hash alike', () {
      final a = ApiOrder.fromJson(_orderJson());
      final b = ApiOrder.fromJson(_orderJson());

      expect(a, b);
      expect(a.hashCode, b.hashCode);
    });

    test('orders differ when a line differs', () {
      final json = _orderJson();
      _line(json)['quantity'] = 3;

      expect(ApiOrder.fromJson(json), isNot(_expected));
    });

    test('toString leaves out the lines', () {
      expect(_expected.toString(), 'ApiOrder(ord_8f3a..., confirmed)');
      expect(_expected.toString(), isNot(contains('al-pastor')));
    });
  });
}
