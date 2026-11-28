import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:auth_feature/auth_feature.dart';
import 'package:cart_feature/cart_feature.dart';
import 'package:customer_app/app/add_to_cart.dart';
import 'package:customer_app/features/home/home_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:menu_feature/menu_feature.dart';

abstract final class Routes {
  static const home = '/';
  static const splash = '/splash';
  static const signIn = '/sign-in';
  static const restaurants = '/restaurants';
  static const cart = '/cart';

  /// The menu route's path. Build a location with [menu].
  static const menuPath = '$restaurants/:id';

  /// The location of the menu of the restaurant with [restaurantId].
  static String menu(String restaurantId) =>
      '$restaurants/${Uri.encodeComponent(restaurantId)}';
}

/// Builds the app's router.
///
/// Every navigation, and every notification from [refreshListenable], is
/// redirected to match [authBloc]'s state: [Routes.splash] until the stored
/// session has been checked, [Routes.signIn] when signed out, and away from
/// both once signed in. [refreshListenable] should notify on each [authBloc]
/// state. The caller owns it and disposes it after the router.
///
/// Each menu route creates its bloc over [menuRepository] in its builder, so
/// the bloc lives exactly as long as the page. Menu items are added to
/// [cartRepository]. The cart route, and the cart button on the list and
/// menu pages, read the app's single `CartBloc` from the widget tree, which
/// `CraveApp` provides above the router.
GoRouter createRouter({
  required AuthBloc authBloc,
  required ApiClient apiClient,
  required MenuRepository menuRepository,
  required CartRepository cartRepository,
  required Listenable refreshListenable,
  String initialLocation = Routes.home,
}) => GoRouter(
  initialLocation: initialLocation,
  refreshListenable: refreshListenable,
  redirect: (context, state) =>
      authRedirect(authBloc.state, state.matchedLocation),
  routes: [
    GoRoute(
      path: Routes.home,
      builder: (context, state) => HomePage(
        apiClient: apiClient,
        onStartOrder: () => context.push(Routes.restaurants),
      ),
    ),
    GoRoute(
      path: Routes.restaurants,
      builder: (context, state) => BlocProvider(
        create: (_) =>
            RestaurantsBloc(repository: menuRepository)
              ..add(const RestaurantsStarted()),
        child: RestaurantListPage(
          onSelect: (restaurant) =>
              context.push(Routes.menu(restaurant.id), extra: restaurant),
          actions: const [_CartButton()],
        ),
      ),
      routes: [
        // Nested, so a deep-linked menu has the list to go back to.
        GoRoute(
          path: ':id',
          builder: (context, state) {
            final id = state.pathParameters['id']!;
            return _MenuRoute(
              restaurantId: id,
              title: menuTitle(id, state.extra),
              menuRepository: menuRepository,
              cartRepository: cartRepository,
            );
          },
        ),
      ],
    ),
    GoRoute(path: Routes.cart, builder: (context, state) => const CartPage()),
    GoRoute(
      path: Routes.splash,
      builder: (context, state) =>
          const Scaffold(body: Center(child: CircularProgressIndicator())),
    ),
    GoRoute(
      path: Routes.signIn,
      builder: (context, state) => const SignInPage(),
    ),
  ],
  errorBuilder: (context, state) =>
      const Scaffold(body: Center(child: Text('Page not found'))),
);

/// Where [location] should go for the auth state [auth], or `null` to stay.
String? authRedirect(AuthState auth, String location) => switch (auth) {
  AuthUnknown() => location == Routes.splash ? null : Routes.splash,
  Unauthenticated() => location == Routes.signIn ? null : Routes.signIn,
  Authenticated() =>
    location == Routes.signIn || location == Routes.splash ? Routes.home : null,
};

/// The menu page's title: the name of the [Restaurant] passed as [extra] by
/// the list, or "Menu" when there is none for [restaurantId], such as after
/// a deep link.
String menuTitle(String restaurantId, Object? extra) => switch (extra) {
  Restaurant(:final id, :final name) when id == restaurantId => name,
  _ => 'Menu',
};

/// The fallback name for a restaurant that isn't in the stored list.
const otherRestaurantFallback = 'another restaurant';

/// The menu page for one restaurant, with Add buttons that add to the cart.
///
/// It watches the stored restaurant list, the one the list page shows, so
/// the "Start a new cart?" dialog can name the restaurant already in the
/// cart.
class _MenuRoute extends StatefulWidget {
  const _MenuRoute({
    required this.restaurantId,
    required this.title,
    required this.menuRepository,
    required this.cartRepository,
  });

  final String restaurantId;
  final String title;
  final MenuRepository menuRepository;
  final CartRepository cartRepository;

  @override
  State<_MenuRoute> createState() => _MenuRouteState();
}

class _MenuRouteState extends State<_MenuRoute> {
  late final StreamSubscription<List<Restaurant>> _restaurants;
  Map<String, String> _names = const {};

  @override
  void initState() {
    super.initState();
    _restaurants = widget.menuRepository.watchRestaurants().listen(
      (restaurants) => _names = {
        for (final restaurant in restaurants) restaurant.id: restaurant.name,
      },
    );
  }

  @override
  void dispose() {
    unawaited(_restaurants.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (_) => MenuBloc(
        repository: widget.menuRepository,
        restaurantId: widget.restaurantId,
      )..add(const MenuStarted()),
      child: MenuPage(
        title: widget.title,
        actions: const [_CartButton()],
        onAddItem: (item) => unawaited(
          addToCart(
            context,
            cart: widget.cartRepository,
            restaurantId: widget.restaurantId,
            item: item,
            restaurantName: (id) => _names[id] ?? otherRestaurantFallback,
          ),
        ),
      ),
    );
  }
}

/// The app bar's cart button, showing the app's cart and opening
/// [Routes.cart].
class _CartButton extends StatelessWidget {
  const _CartButton();

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<CartBloc, CartState>(
      buildWhen: (previous, current) =>
          previous.cart?.itemCount != current.cart?.itemCount,
      builder: (context, state) => CartBadge(
        itemCount: state.cart?.itemCount ?? 0,
        onPressed: () => context.push(Routes.cart),
      ),
    );
  }
}
