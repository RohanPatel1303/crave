import 'package:local_store/testing.dart';

/// Adds one $4.50 taco to the cart.
Future<void> addTaco(
  CraveDatabase db, {
  String restaurantId = 'taqueria-sol',
}) => db.cartDao.addOne(
  NewCartLine(
    restaurantId: restaurantId,
    itemId: 'al-pastor',
    name: 'Al pastor taco',
    unitPriceMinorUnits: 450,
    currency: 'USD',
  ),
);
