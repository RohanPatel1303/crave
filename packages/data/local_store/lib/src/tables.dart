import 'package:drift/drift.dart';

/// Restaurants in the order the server listed them.
@DataClassName('RestaurantRow')
class Restaurants extends Table {
  /// The server's restaurant ID.
  TextColumn get id => text()();

  /// The display name.
  TextColumn get name => text()();

  /// The cuisine label, such as "Thai".
  TextColumn get cuisine => text()();

  /// The zero-based index in the server's list.
  IntColumn get position => integer()();

  @override
  Set<Column> get primaryKey => {id};
}

/// One cached menu per restaurant, with the ETag used to revalidate it.
@DataClassName('MenuRow')
class Menus extends Table {
  /// The restaurant this menu belongs to.
  TextColumn get restaurantId =>
      text().references(Restaurants, #id, onDelete: KeyAction.cascade)();

  /// The ISO 4217 currency code for the menu's prices.
  TextColumn get currency => text().withLength(min: 3, max: 3)();

  /// The ETag the server returned, or null if it sent none.
  TextColumn get etag => text().nullable()();

  /// When the menu was last fetched from the server.
  DateTimeColumn get fetchedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {restaurantId};
}

/// Items currently stored in the user's cart.
@DataClassName('CartLineRow')
class CartLines extends Table {
  /// The local database ID for this cart line.
  IntColumn get id => integer().autoIncrement()();

  /// The restaurant that offers the cart item.
  TextColumn get restaurantId => text()();

  /// The server's item ID in the restaurant's menu.
  TextColumn get itemId => text()();

  /// The display name of the cart item.
  TextColumn get name => text()();

  /// The item's unit price in the currency's minor units.
  IntColumn get unitPriceMinorUnits => integer()();

  /// The ISO 4217 currency code for the unit price.
  TextColumn get currency => text().withLength(min: 3, max: 3)();

  /// The number of units of this item in the cart.
  IntColumn get quantity => integer()();

  @override
  List<Set<Column>> get uniqueKeys => [
    {restaurantId, itemId},
  ];

  @override
  List<String> get customConstraints => [
    'CHECK (quantity >= 1 AND quantity <= 99)',
  ];
}

/// Categories of a menu. Category IDs are only unique within a menu.
@DataClassName('MenuCategoryRow')
class MenuCategories extends Table {
  /// The restaurant whose menu holds this category.
  TextColumn get restaurantId =>
      text().references(Menus, #restaurantId, onDelete: KeyAction.cascade)();

  /// The server's category ID, unique within the menu.
  TextColumn get id => text()();

  /// The display name.
  TextColumn get name => text()();

  /// The zero-based index within the menu.
  IntColumn get position => integer()();

  @override
  Set<Column> get primaryKey => {restaurantId, id};
}

/// Items of a menu category. The price is stored as minor units plus an
/// ISO 4217 currency code.
@DataClassName('MenuItemRow')
class MenuItems extends Table {
  /// The restaurant whose menu holds this item.
  TextColumn get restaurantId => text()();

  /// The category this item is listed under.
  TextColumn get categoryId => text()();

  /// The server's item ID, unique within the menu.
  TextColumn get id => text()();

  /// The display name.
  TextColumn get name => text()();

  /// The item's description.
  TextColumn get description => text()();

  /// The price in the currency's minor units, such as cents.
  IntColumn get priceMinorUnits => integer()();

  /// The ISO 4217 currency code for [priceMinorUnits].
  TextColumn get currency => text().withLength(min: 3, max: 3)();

  /// Whether the item can currently be ordered.
  BoolColumn get available => boolean()();

  /// The zero-based index within its category.
  IntColumn get position => integer()();

  @override
  Set<Column> get primaryKey => {restaurantId, id};

  @override
  List<String> get customConstraints => [
    // drift_dev reads this statically to export the schema, so it must be a
    // string literal here, not a reference to a constant.
    // ignore: no_adjacent_strings_in_list
    'FOREIGN KEY (restaurant_id, category_id) '
        'REFERENCES menu_categories (restaurant_id, id) ON DELETE CASCADE',
  ];
}

/// Requests waiting to be sent to the server, oldest first.
///
/// An entry is written in the same transaction as the local change it
/// reports, and deleted once the server accepts it.
@DataClassName('OutboxRow')
class OutboxEntries extends Table {
  /// The local ID, which also orders entries oldest first.
  IntColumn get id => integer().autoIncrement()();

  /// The name of the request, such as `place_order`.
  TextColumn get kind => text()();

  /// The request's JSON body.
  TextColumn get payload => text()();

  /// Sent with every attempt, so the server applies the request at most once.
  TextColumn get idempotencyKey => text().unique()();

  /// The number of failed attempts so far.
  IntColumn get attempts => integer().withDefault(const Constant(0))();

  /// The earliest time the entry may be sent again.
  DateTimeColumn get nextAttemptAt => dateTime()();

  /// Whether retries have stopped for good, such as after the server
  /// rejected the request.
  BoolColumn get dead => boolean().withDefault(const Constant(false))();

  /// The error from the most recent failed attempt, if any.
  TextColumn get lastError => text().nullable()();

  /// When the entry was enqueued.
  DateTimeColumn get createdAt => dateTime()();
}

/// Orders the user has placed, newest last.
///
/// An order is written as `pending` when it is placed, in the same
/// transaction as its outbox entry. It becomes `confirmed` with the server's
/// order ID and total, or `failed` with a reason.
@DataClassName('OrderRow')
class Orders extends Table {
  /// The order's UUID, made on the device when it is placed.
  TextColumn get id => text()();

  /// The restaurant the order was placed with.
  TextColumn get restaurantId => text()();

  /// The number of items in the order, counting quantities.
  IntColumn get itemCount => integer()();

  /// The total in the currency's minor units.
  ///
  /// It is the cart's total when the order is placed, and the server's total
  /// once the order is confirmed.
  IntColumn get totalMinorUnits => integer()();

  /// The ISO 4217 currency code for [totalMinorUnits].
  TextColumn get currency => text().withLength(min: 3, max: 3)();

  /// `pending`, `confirmed`, or `failed`.
  TextColumn get status => text()();

  /// The server's order ID, once the order is confirmed.
  TextColumn get serverOrderId => text().nullable()();

  /// Why the order failed, such as the failure type and status code.
  TextColumn get failureReason => text().nullable()();

  /// When the user placed the order.
  DateTimeColumn get placedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<String> get customConstraints => [
    "CHECK (status IN ('pending', 'confirmed', 'failed'))",
  ];
}
