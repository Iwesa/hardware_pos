import 'package:drift/drift.dart';

import '../../../core/constants/domain_enums.dart';

/// Stores [MovementType] as its snake_case `dbValue` (`return` is a Dart keyword).
class MovementTypeConverter extends TypeConverter<MovementType, String> {
  const MovementTypeConverter();

  @override
  MovementType fromSql(String fromDb) => MovementType.fromDbValue(fromDb);

  @override
  String toSql(MovementType value) => value.dbValue;
}
