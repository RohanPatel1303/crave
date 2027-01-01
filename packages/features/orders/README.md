# Orders feature

This package owns the customer app's orders: placing one from the cart,
sending it to the server, and showing whether it is pending, confirmed or
failed. It has no code yet.

Orders are sent through the outbox in `local_store`, as
[ADR 0012](../../../docs/adr/0012-writes-through-an-outbox.md) describes, so
an order placed offline is sent later.

The package is named `orders_feature` to match the other feature packages,
`auth_feature`, `cart_feature` and `menu_feature`, and to keep package names
unique in the workspace.

## Dependencies

This is a layer 2 feature package. It depends on:

- `api_client` for sending orders with `placeOrder`
- `core` for shared values such as `Result<T>`, `AppFailure`, and `Money`
- `design_system` for components, spacing tokens, and `formatMoney`
- `local_store` for the Drift database, `OrderDao`, and the outbox types
- `bloc` and `flutter_bloc` for the BLoCs and the widgets that read them
- `meta` for annotations such as `@immutable`

As with every feature package, it must not depend on another feature
package, including `cart_feature`. The cart screen and the order screens are
connected through routes owned by the app, as
[ADR 0005](../../../docs/adr/0005-layered-package-dependencies.md) describes.
Run `dart run melos run deps:check` after changing this package's
dependencies.
