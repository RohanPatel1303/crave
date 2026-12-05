// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'order_dao.dart';

// ignore_for_file: type=lint
mixin _$OrderDaoMixin on DatabaseAccessor<CraveDatabase> {
  $OrdersTable get orders => attachedDatabase.orders;
  $CartLinesTable get cartLines => attachedDatabase.cartLines;
  OrderDaoManager get managers => OrderDaoManager(this);
}

class OrderDaoManager {
  final _$OrderDaoMixin _db;
  OrderDaoManager(this._db);
  $$OrdersTableTableManager get orders =>
      $$OrdersTableTableManager(_db.attachedDatabase, _db.orders);
  $$CartLinesTableTableManager get cartLines =>
      $$CartLinesTableTableManager(_db.attachedDatabase, _db.cartLines);
}
