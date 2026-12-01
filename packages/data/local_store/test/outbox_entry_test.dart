import 'package:local_store/local_store.dart';
import 'package:test/test.dart';

void main() {
  group('OutboxEntry', () {
    OutboxEntry entry({int attempts = 0, DateTime? nextAttemptAt}) =>
        OutboxEntry(
          id: 1,
          kind: 'place_order',
          payload: '{"order":1}',
          idempotencyKey: 'key-1',
          attempts: attempts,
          nextAttemptAt: nextAttemptAt ?? DateTime.utc(2026, 11, 28, 12),
          dead: false,
          lastError: null,
        );

    test('entries with the same fields are equal and share a hash code', () {
      expect(entry(), entry());
      expect(entry().hashCode, entry().hashCode);
    });

    test('the same moment in another time zone is equal', () {
      final utc = DateTime.utc(2026, 11, 28, 12);

      expect(entry(nextAttemptAt: utc.toLocal()), entry(nextAttemptAt: utc));
    });

    test('entries with different attempts are not equal', () {
      expect(entry(), isNot(entry(attempts: 1)));
    });

    test('toString names the entry and leaves out the payload', () {
      final text = entry().toString();

      expect(text, startsWith('OutboxEntry(1, place_order, attempts: 0'));
      expect(text, isNot(contains('order":1')));
    });
  });

  group('NewOutboxEntry', () {
    NewOutboxEntry entry({
      String payload = '{"order":1}',
      String? idempotencyKey,
    }) => NewOutboxEntry(
      kind: 'place_order',
      payload: payload,
      idempotencyKey: idempotencyKey,
    );

    test('entries with the same fields are equal and share a hash code', () {
      expect(entry(), entry());
      expect(entry().hashCode, entry().hashCode);
    });

    test('entries with different payloads are not equal', () {
      expect(entry(), isNot(entry(payload: '{"order":2}')));
    });

    test('the idempotency key is null unless given', () {
      expect(entry().idempotencyKey, isNull);
      expect(entry(idempotencyKey: 'k1').idempotencyKey, 'k1');
    });

    test('entries with different idempotency keys are not equal', () {
      expect(entry(idempotencyKey: 'k1'), entry(idempotencyKey: 'k1'));
      expect(
        entry(idempotencyKey: 'k1').hashCode,
        entry(idempotencyKey: 'k1').hashCode,
      );
      expect(entry(idempotencyKey: 'k1'), isNot(entry(idempotencyKey: 'k2')));
      expect(entry(idempotencyKey: 'k1'), isNot(entry()));
    });

    test('toString names the kind and leaves out the payload', () {
      expect(entry().toString(), 'NewOutboxEntry(place_order)');
    });
  });
}
