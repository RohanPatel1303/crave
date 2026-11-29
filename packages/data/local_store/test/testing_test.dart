import 'package:local_store/testing.dart';
import 'package:test/test.dart';

void main() {
  test('inMemoryCraveDatabase opens an empty database', () async {
    final db = inMemoryCraveDatabase();
    addTearDown(db.close);

    expect(await db.menuDao.watchRestaurants().first, isEmpty);
  });

  test('inMemoryCraveDatabase passes its clock to the outbox', () async {
    final at = DateTime.utc(2026, 11, 28, 12);
    final db = inMemoryCraveDatabase(now: () => at);
    addTearDown(db.close);

    await db.outboxDao.enqueue(
      const NewOutboxEntry(kind: 'place_order', payload: '{}'),
    );

    expect(
      (await db.outboxDao.nextDue())!.nextAttemptAt.isAtSameMomentAs(at),
      isTrue,
    );
  });
}
