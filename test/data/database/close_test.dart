import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/test_db.dart';

/// The restore hang: drift's close() waits until every stream listener has
/// received "done", and Riverpod 3 pauses a StreamProvider's subscription when
/// nothing listens to it. A paused subscription never receives "done".
void main() {
  const limit = Duration(seconds: 3);

  test('close() finishes while a stream subscription is paused', () async {
    final db = await createTestDb();
    await seedUsers(db);
    final sub = db.select(db.shopUsers).watch().listen((_) {});
    await pumpEventQueue();
    sub.pause();

    await db.close().timeout(limit);
    expect(db.isClosed, isTrue);
    await sub.cancel();
  });

  test('close() finishes after a StreamProvider lost its last listener (Riverpod pauses it)',
      () async {
    final db = await createTestDb();
    await seedUsers(db);
    final usersProvider = StreamProvider<int>(
      (ref) => db.select(db.shopUsers).watch().map((rows) => rows.length),
    );
    final container = ProviderContainer();
    addTearDown(container.dispose);

    // A screen listens, gets data, then unmounts.
    final listener = container.listen(usersProvider, (_, _) {});
    await container.read(usersProvider.future);
    listener.close();
    await pumpEventQueue();

    await db.close().timeout(limit);
    expect(db.isClosed, isTrue);
  });

  test('close() is idempotent and later queries fail instead of reopening', () async {
    final db = await createTestDb();
    await seedUsers(db);
    await Future.wait([db.close(), db.close()]).timeout(limit);
    await expectLater(db.select(db.shopUsers).get(), throwsA(anything));
  });
}
