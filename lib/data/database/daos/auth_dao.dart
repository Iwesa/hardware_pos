import 'package:drift/drift.dart';

import '../../../core/constants/roles.dart';
import '../app_database.dart';
import '../tables/shop_users.dart';

part 'auth_dao.g.dart';

@DriftAccessor(tables: [ShopUsers])
class AuthDao extends DatabaseAccessor<AppDatabase> with _$AuthDaoMixin {
  AuthDao(super.attachedDatabase);

  Future<ShopUser?> byRole(Role role) =>
      (select(shopUsers)..where((u) => u.role.equalsValue(role))).getSingleOrNull();

  Future<ShopUser?> byId(int id) =>
      (select(shopUsers)..where((u) => u.id.equals(id))).getSingleOrNull();

  Future<List<ShopUser>> all() => select(shopUsers).get();

  Stream<List<ShopUser>> watchAll() => select(shopUsers).watch();

  Future<int> insertUser(ShopUsersCompanion user) =>
      into(shopUsers).insert(user);

  Future<void> updateUser(int id, ShopUsersCompanion changes) =>
      (update(shopUsers)..where((u) => u.id.equals(id))).write(changes);
}
