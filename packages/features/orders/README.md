# Orders feature

This package owns the customer app's orders: placing one from the cart,
sending it to the server, and showing whether it is pending, confirmed or
failed. `OrdersRepository` places and reads the orders `local_store` keeps on
the device, `OrdersBloc` holds them for the screen, `OrdersPage` and
`OrdersView` show them, and `PlaceOrderSender` sends them.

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
- `design_system` for spacing tokens, `formatMoney`, and `AppTheme` in tests
- `local_store` for the Drift database, `OrderDao`, and the outbox types
- `flutter`, which the package's tests and UI need
- `bloc` and `flutter_bloc` for the BLoCs and the widgets that read them
- `intl` for the time an order was placed
- `meta` for annotations such as `@immutable`

As with every feature package, it must not depend on another feature
package, including `cart_feature`. The cart screen and the order screens are
connected through routes owned by the app, as
[ADR 0005](../../../docs/adr/0005-layered-package-dependencies.md) describes.
Run `dart run melos run deps:check` after changing this package's
dependencies.

## Model

`Order` has `id`, `restaurantId`, `itemCount`, `total` as `Money`, `status`,
`failureReason` and `placedAt`. It is immutable and compares by value.

`OrderStatus` is `pending`, `confirmed` or `failed`. `total` is the cart's
total until the order is confirmed, then the server's. `failureReason` is a
failure type and status code, such as `ConflictFailure 409`, so screens should
show their own text instead.

## Repository

`OrdersRepository` takes an `OrderDao` through its constructor.

| Method | Effect |
| --- | --- |
| `watchOrders()` | Emits every order, newest first, and again after each change |
| `placeOrderFromCart()` | Saves the cart as a pending order, queues it in the outbox, empties the cart, and returns the order's ID |

`placeOrderFromCart` throws a `StateError` for an empty cart, so offer it only
when the cart has items.

## Bloc

`OrdersBloc` takes an `OrdersRepository` through its constructor and emits an
`OrdersState`. `loaded` is false until the database first emits, and `orders`
is empty when there are none.

`OrdersStarted` starts watching `watchOrders()`. A second `OrdersStarted`
keeps the same subscription, and closing the bloc cancels it. The bloc does
not place orders: the app calls `placeOrderFromCart()` itself, and the new
order arrives through the stream.

## UI

The app provides the bloc and starts it, as it does for `CartBloc`:

```dart
BlocProvider(
  create: (_) =>
      OrdersBloc(repository: ordersRepository)..add(const OrdersStarted()),
  child: OrdersPage(restaurantName: (id) => names[id] ?? 'Restaurant'),
)
```

`OrdersPage` reads the bloc and passes its state to `OrdersView`. Widget tests
pump `OrdersView` with hand-built states.

An order stores only its restaurant's ID, and this package can't depend on
`menu_feature`, so the app passes `restaurantName`, which turns an ID into a
name and chooses the fallback. The view calls it only when it builds, so
rebuild the page when the names change.

`OrdersView(state, restaurantName)` shows a spinner until the orders have
loaded, then "No orders yet" when there are none. Each order shows the
restaurant's name, the item count, the total, the local time it was placed,
and its status:

| Status | Text | Also shows |
| --- | --- | --- |
| `pending` | "Waiting to send" | A small progress indicator |
| `confirmed` | "Confirmed" | |
| `failed` | "Couldn't place this order" | "An item is no longer available" when the reason is a `ConflictFailure`, otherwise "Please try again" |

### Semantics

Each row is read as one phrase that includes the status, such as "Taqueria
Sol, 3 items, $13.75, waiting to send". A failed order's phrase ends with the
second line. The time placed is shown but not read.

## Sending an order

`PlaceOrderSender` takes an `ApiClient` and an `OrderDao` through its
constructor. Its `send` is an `OutboxSender` for `place_order` entries, and
its `onGiveUp` is an `OutboxGiveUp`. An entry's idempotency key is also its
order's ID.

`send` calls `placeOrder` with the entry's key and maps the result:

| Result | Outcome |
| --- | --- |
| The order | `Sent`, after the order is confirmed with the server's ID and total |
| `NetworkFailure`, `UnexpectedFailure`, `UnauthorizedFailure`, `ServerFailure` with a 5xx or 429 status | `RetryLater` |
| `ValidationFailure`, `ConflictFailure`, any other `ServerFailure` | `Rejected` |
| A payload that can't be decoded | `Rejected('malformed payload')`, without a request |

The reason is the failure's type and its status code when it has one, such as
`ConflictFailure 409` or `NetworkFailure`. It is stored on the device, so it
never holds the failure's message.

`onGiveUp` marks the order failed with the reason.

## Testing

Tests use `inMemoryCraveDatabase()` from `package:local_store/testing.dart`
with the real DAOs, and place real orders from a cart; nothing in the database
is mocked. Close it in `tearDown`.

- Sender tests answer requests with `FakeApiServer` from
  `package:api_client/testing.dart`, and cover every row of the table above.
- Bloc tests collect `bloc.stream`.
- View tests pump `OrdersView` with hand-built states for every status, and
  check the semantics with `find.semantics.byLabel`.
- The page test drives a real bloc and database inside `tester.runAsync`,
  because Drift does real async work that a widget test's fake clock does not
  advance.
