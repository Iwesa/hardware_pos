// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'reservation_dao.dart';

// ignore_for_file: type=lint
mixin _$ReservationDaoMixin on DatabaseAccessor<AppDatabase> {
  $CustomersTable get customers => attachedDatabase.customers;
  $ShopUsersTable get shopUsers => attachedDatabase.shopUsers;
  $ReservationsTable get reservations => attachedDatabase.reservations;
  $ProductsTable get products => attachedDatabase.products;
  $ReservationItemsTable get reservationItems =>
      attachedDatabase.reservationItems;
  ReservationDaoManager get managers => ReservationDaoManager(this);
}

class ReservationDaoManager {
  final _$ReservationDaoMixin _db;
  ReservationDaoManager(this._db);
  $$CustomersTableTableManager get customers =>
      $$CustomersTableTableManager(_db.attachedDatabase, _db.customers);
  $$ShopUsersTableTableManager get shopUsers =>
      $$ShopUsersTableTableManager(_db.attachedDatabase, _db.shopUsers);
  $$ReservationsTableTableManager get reservations =>
      $$ReservationsTableTableManager(_db.attachedDatabase, _db.reservations);
  $$ProductsTableTableManager get products =>
      $$ProductsTableTableManager(_db.attachedDatabase, _db.products);
  $$ReservationItemsTableTableManager get reservationItems =>
      $$ReservationItemsTableTableManager(
        _db.attachedDatabase,
        _db.reservationItems,
      );
}
