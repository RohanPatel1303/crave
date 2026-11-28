import 'package:cart_feature/cart_feature.dart';
import 'package:flutter/material.dart';
import 'package:menu_feature/menu_feature.dart';

/// Adds one unit of [item], from the restaurant with [restaurantId], to
/// [cart].
///
/// On success, shows a short "Added <name>" SnackBar. When the cart holds
/// another restaurant's items, asks whether to start a new cart, naming that
/// restaurant with [restaurantName], and replaces the cart only if the user
/// agrees.
///
/// This lives in the app because it connects `menu_feature` and
/// `cart_feature`, which must not depend on each other.
Future<void> addToCart(
  BuildContext context, {
  required CartRepository cart,
  required String restaurantId,
  required MenuItem item,
  required String Function(String id) restaurantName,
}) async {
  final outcome = await cart.add(
    restaurantId: restaurantId,
    itemId: item.id,
    name: item.name,
    unitPrice: item.price,
  );
  if (!context.mounted) return;
  switch (outcome) {
    case AddedToCart():
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('Added ${item.name}'),
            duration: const Duration(seconds: 2),
          ),
        );
    case CartHasOtherRestaurant(restaurantId: final otherId):
      final startNew = await showDialog<bool>(
        context: context,
        builder: (context) =>
            _StartNewCartDialog(otherRestaurantName: restaurantName(otherId)),
      );
      if (startNew ?? false) {
        await cart.startNewCartWith(
          restaurantId: restaurantId,
          itemId: item.id,
          name: item.name,
          unitPrice: item.price,
        );
      }
  }
}

class _StartNewCartDialog extends StatelessWidget {
  const _StartNewCartDialog({required this.otherRestaurantName});

  final String otherRestaurantName;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Start a new cart?'),
      content: Text(
        'Your cart has items from $otherRestaurantName. Starting a new cart '
        'removes them.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Start new cart'),
        ),
      ],
    );
  }
}
