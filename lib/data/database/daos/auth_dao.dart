import 'package:drift/drift.dart';

import '../app_database.dart';
import '../tables/shop_users.dart';

part 'auth_dao.g.dart';

@DriftAccessor(tables: [ShopUsers])
class AuthDao extends DatabaseAccessor<AppDatabase> with _$AuthDaoMixin {
  AuthDao(super.attachedDatabase);
}
