import 'dart:async';

import 'package:api_client/testing.dart';
import 'package:auth/auth.dart';
import 'package:auth/testing.dart';
import 'package:auth_feature/auth_feature.dart';
import 'package:cart_feature/cart_feature.dart';
import 'package:core/core.dart';
import 'package:customer_app/app/app.dart';
import 'package:customer_app/app/router.dart';
import 'package:customer_app/app/stream_listenable.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_store/testing.dart';
import 'package:menu_feature/menu_feature.dart';

import 'support/test_config.dart';

final _tokens = TokenSet(
  accessToken: 'access',
  refreshToken: 'refresh',
  idToken: 'id',
  accessTokenExpiresAt: DateTime.utc(2100),
);

const _restaurantsBody = {
  'restaurants': [
    {'id': 'taqueria-sol', 'name': 'Taqueria Sol', 'cuisine': 'Mexican'},
    {'id': 'pho-corner', 'name': 'Pho Corner', 'cuisine': 'Vietnamese'},
  ],
};

const _menuBody = {
  'restaurantId': 'taqueria-sol',
  'currency': 'USD',
  'categories': [
    {
      'id': 'tacos',
      'name': 'Tacos',
      'items': [
        {
          'id': 'al-pastor',
          'name': 'Al pastor taco',
          'description': 'Pork, pineapple, onion, cilantro',
          'price': {'minorUnits': 450, 'currency': 'USD'},
          'available': true,
        },
      ],
    },
  ],
};

const _phoMenuBody = {
  'restaurantId': 'pho-corner',
  'currency': 'USD',
  'categories': [
    {
      'id': 'soups',
      'name': 'Soups',
      'items': [
        {
          'id': 'pho-bo',
          'name': 'Pho bo',
          'description': 'Beef noodle soup',
          'price': {'minorUnits': 1200, 'currency': 'USD'},
          'available': true,
        },
      ],
    },
  ],
};

void main() {
  late FakeIdentityGateway gateway;
  late InMemoryTokenStore store;
  late FakeApiServer server;
  late AuthBloc authBloc;
  late CartRepository cartRepository;

  setUp(() {
    gateway = FakeIdentityGateway();
    store = InMemoryTokenStore();
    server = FakeApiServer(
      (_, path) => switch (path) {
        '/restaurants' => const FakeResponse(200, _restaurantsBody),
        '/restaurants/taqueria-sol/menu' => const FakeResponse(200, _menuBody),
        '/restaurants/pho-corner/menu' => const FakeResponse(200, _phoMenuBody),
        _ => const FakeResponse(200, {'id': 'u1', 'email': 'ada@x.test'}),
      },
    );
  });

  /// Pumps until [done] returns true. The database finishes its work, and
  /// closes its streams, only as real time passes, which the widget test's
  /// fake clock does not advance, so this alternates a little real time with
  /// frames.
  Future<void> pumpUntil(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 50 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(done(), isTrue, reason: 'pumpUntil timed out');
  }

  Future<void> pumpUntilFound(WidgetTester tester, Finder finder) =>
      pumpUntil(tester, () => finder.evaluate().isNotEmpty);

  // Built in the test body so the bloc's async work runs in the widget
  // test's fake-async zone.
  Future<void> pumpApp(
    WidgetTester tester, {
    Flavor flavor = Flavor.staging,
    String initialLocation = Routes.home,
    bool start = true,
    bool settle = true,
  }) async {
    final session = AuthSession(gateway: gateway, store: store);
    authBloc = AuthBloc(session: session);
    if (start) authBloc.add(const AuthStarted());
    final refreshListenable = StreamListenable(authBloc.stream);
    final database = inMemoryCraveDatabase();
    cartRepository = CartRepository(cartDao: database.cartDao);
    final cartBloc = CartBloc(repository: cartRepository)
      ..add(const CartStarted());
    final router = createRouter(
      authBloc: authBloc,
      apiClient: server.client,
      menuRepository: MenuRepository(
        apiClient: server.client,
        menuDao: database.menuDao,
      ),
      cartRepository: cartRepository,
      refreshListenable: refreshListenable,
      initialLocation: initialLocation,
    );
    // Teardown runs after the fake-async zone stops being pumped, so awaiting
    // close here would hang. Start it and let it finish on its own.
    addTearDown(() {
      router.dispose();
      refreshListenable.dispose();
      unawaited(authBloc.close());
      unawaited(cartBloc.close());
      unawaited(session.dispose());
      unawaited(database.close());
    });
    await tester.pumpWidget(
      CraveApp(
        config: testConfig(flavor),
        authBloc: authBloc,
        cartBloc: cartBloc,
        router: router,
      ),
    );
    // A spinner never settles, so the not-started case pumps one frame.
    if (start && settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
    }
  }

  testWidgets('shows a non-production flavor banner and the app theme', (
    tester,
  ) async {
    await pumpApp(tester);

    expect(
      tester.widget<Banner>(find.byType(Banner)).message,
      Flavor.staging.name,
    );
    final materialApp = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(materialApp.title, 'Crave staging');
    expect(materialApp.theme, AppTheme.light);
    expect(materialApp.darkTheme, AppTheme.dark);
  });

  testWidgets('does not show a flavor banner in production', (tester) async {
    await pumpApp(tester, flavor: Flavor.prod);

    expect(find.byType(Banner), findsNothing);
    expect(tester.widget<MaterialApp>(find.byType(MaterialApp)).title, 'Crave');
  });

  testWidgets('shows a spinner until the stored session is checked', (
    tester,
  ) async {
    await pumpApp(tester, start: false);

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('Sign in'), findsNothing);
    expect(server.requests, isEmpty);
  });

  testWidgets('follows the auth state from sign-in to home', (tester) async {
    await pumpApp(tester, start: false);

    authBloc.emit(const Unauthenticated());
    await tester.pumpAndSettle();
    expect(find.text('Sign in'), findsOneWidget);
    expect(find.text('What are you craving?'), findsNothing);

    authBloc.emit(const Authenticated());
    await tester.pumpAndSettle();
    expect(find.text('Sign in'), findsNothing);
    expect(find.text('What are you craving?'), findsOneWidget);
    expect(find.text('ada@x.test'), findsOneWidget);
  });

  testWidgets('signing in goes home, and signing out returns to sign-in', (
    tester,
  ) async {
    gateway.onSignIn = () async => _tokens;
    await pumpApp(tester);

    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    expect(find.text('ada@x.test'), findsOneWidget);

    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();
    expect(find.text('Sign in'), findsOneWidget);
  });

  testWidgets('shows a not-found page for an unknown location', (tester) async {
    store.tokens = _tokens;
    await pumpApp(tester, initialLocation: '/missing');

    expect(find.text('Page not found'), findsOneWidget);
  });

  group('ordering', () {
    setUp(() => store.tokens = _tokens);

    testWidgets('Start an order shows the restaurant list', (tester) async {
      await pumpApp(tester);

      await tester.tap(find.text('Start an order'));
      await pumpUntilFound(tester, find.text('Taqueria Sol'));

      expect(find.widgetWithText(AppBar, 'Restaurants'), findsOneWidget);
      expect(find.text('Taqueria Sol'), findsOneWidget);
    });

    testWidgets('selecting a restaurant shows its menu under its name, and '
        'back returns to the list', (tester) async {
      await pumpApp(tester, initialLocation: Routes.restaurants);
      await pumpUntilFound(tester, find.text('Taqueria Sol'));

      await tester.tap(find.text('Taqueria Sol'));
      await pumpUntilFound(tester, find.text('Al pastor taco'));

      expect(find.widgetWithText(AppBar, 'Taqueria Sol'), findsOneWidget);
      expect(find.text('Al pastor taco'), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(find.widgetWithText(AppBar, 'Restaurants'), findsOneWidget);
    });

    testWidgets('a deep-linked menu is titled "Menu", loads, and goes back to '
        'the list', (tester) async {
      // A loading spinner never settles.
      await pumpApp(
        tester,
        initialLocation: Routes.menu('taqueria-sol'),
        settle: false,
      );
      await pumpUntilFound(tester, find.text('Al pastor taco'));

      expect(find.widgetWithText(AppBar, 'Menu'), findsOneWidget);
      expect(find.text('Al pastor taco'), findsOneWidget);
      expect(
        server.requests,
        containsAllInOrder([
          'GET /restaurants',
          'GET /restaurants/taqueria-sol/menu',
        ]),
      );

      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(find.widgetWithText(AppBar, 'Restaurants'), findsOneWidget);
    });

    testWidgets("each page's bloc is closed when the page is popped", (
      tester,
    ) async {
      await pumpApp(tester);
      await tester.tap(find.text('Start an order'));
      await pumpUntilFound(tester, find.text('Taqueria Sol'));
      final restaurantsBloc = tester
          .element(find.byType(RestaurantListPage))
          .read<RestaurantsBloc>();
      await tester.tap(find.text('Taqueria Sol'));
      await pumpUntilFound(tester, find.text('Al pastor taco'));
      final menuBloc = tester.element(find.byType(MenuPage)).read<MenuBloc>();

      await tester.pageBack();
      await pumpUntil(tester, () => menuBloc.isClosed);

      expect(restaurantsBloc.isClosed, isFalse);

      await tester.pageBack();
      await pumpUntil(tester, () => restaurantsBloc.isClosed);

      expect(find.text('What are you craving?'), findsOneWidget);
    });
  });

  group('cart', () {
    setUp(() => store.tokens = _tokens);

    /// The badge's count, as a screen reader reads it.
    Finder badge(String label) => find.bySemanticsLabel(label);

    /// Puts one taco from [restaurantId] in the cart.
    Future<void> seedCart(WidgetTester tester, String restaurantId) async {
      await tester.runAsync(
        () => cartRepository.add(
          restaurantId: restaurantId,
          itemId: 'al-pastor',
          name: 'Al pastor taco',
          unitPrice: Money(450, currency: 'USD'),
        ),
      );
    }

    /// Opens the app at the list, puts a taco from each of [seed] in the
    /// cart, then opens [restaurant]'s menu, waiting for [item] to show.
    Future<void> openMenu(
      WidgetTester tester,
      String restaurant,
      String item, {
      List<String> seed = const [],
    }) async {
      await pumpApp(tester, initialLocation: Routes.restaurants);
      for (final restaurantId in seed) {
        await seedCart(tester, restaurantId);
      }
      await pumpUntilFound(tester, find.text(restaurant));
      await tester.tap(find.text(restaurant));
      await pumpUntilFound(tester, find.text(item));
    }

    Future<Cart?> storedCart(WidgetTester tester) =>
        tester.runAsync<Cart?>(() => cartRepository.watchCart().first);

    /// Lets the SnackBar's timer run out, so no timer is left pending.
    Future<void> dismissSnackBar(WidgetTester tester) =>
        tester.pump(const Duration(seconds: 3));

    testWidgets('the list and menu show the cart badge, which opens the '
        'cart', (tester) async {
      await openMenu(tester, 'Taqueria Sol', 'Al pastor taco');
      expect(badge('Cart, 0 items'), findsOneWidget);

      await tester.tap(find.byType(CartBadge));
      await pumpUntilFound(tester, find.text('Your cart is empty'));

      expect(find.widgetWithText(AppBar, 'Cart'), findsOneWidget);
      expect(find.byType(CartBadge), findsNothing);

      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, 'Restaurants'), findsOneWidget);
      expect(badge('Cart, 0 items'), findsOneWidget);
    });

    testWidgets('adding an item shows a SnackBar and updates the badge, and '
        'the cart shows the item', (tester) async {
      await openMenu(tester, 'Taqueria Sol', 'Al pastor taco');

      await tester.tap(find.bySemanticsLabel('Add Al pastor taco to cart'));
      await pumpUntilFound(tester, badge('Cart, 1 item'));

      expect(find.text('Added Al pastor taco'), findsOneWidget);
      expect(
        find.descendant(of: find.byType(CartBadge), matching: find.text('1')),
        findsOneWidget,
      );

      await tester.tap(find.bySemanticsLabel('Add Al pastor taco to cart'));
      await pumpUntilFound(tester, badge('Cart, 2 items'));
      await dismissSnackBar(tester);

      await tester.tap(find.byType(CartBadge));
      await pumpUntilFound(tester, find.byType(CartPage));
      await pumpUntilFound(tester, find.text('Al pastor taco'));
      expect(find.text(r'$9.00'), findsWidgets);
    });

    testWidgets('adding from a second restaurant asks to start a new cart, '
        'naming the first', (tester) async {
      await openMenu(tester, 'Pho Corner', 'Pho bo', seed: ['taqueria-sol']);

      await tester.tap(find.bySemanticsLabel('Add Pho bo to cart'));
      await pumpUntilFound(tester, find.byType(AlertDialog));

      expect(find.text('Start a new cart?'), findsOneWidget);
      expect(
        find.text(
          'Your cart has items from Taqueria Sol. Starting a new cart '
          'removes them.',
        ),
        findsOneWidget,
      );
      expect(find.widgetWithText(TextButton, 'Cancel'), findsOneWidget);
      expect(find.widgetWithText(TextButton, 'Start new cart'), findsOneWidget);
      expect(find.text('Added Pho bo'), findsNothing);
    });

    testWidgets('Cancel leaves the cart as it was', (tester) async {
      await openMenu(tester, 'Pho Corner', 'Pho bo', seed: ['taqueria-sol']);
      await tester.tap(find.bySemanticsLabel('Add Pho bo to cart'));
      await pumpUntilFound(tester, find.byType(AlertDialog));

      await tester.tap(find.text('Cancel'));
      await pumpUntil(
        tester,
        () => find.byType(AlertDialog).evaluate().isEmpty,
      );

      final cart = await storedCart(tester);
      expect(cart!.restaurantId, 'taqueria-sol');
      expect(cart.lines.single.itemId, 'al-pastor');
      expect(badge('Cart, 1 item'), findsOneWidget);
    });

    testWidgets('Start new cart replaces the cart with the new item', (
      tester,
    ) async {
      await openMenu(
        tester,
        'Pho Corner',
        'Pho bo',
        seed: ['taqueria-sol', 'taqueria-sol'],
      );
      await pumpUntilFound(tester, badge('Cart, 2 items'));
      await tester.tap(find.bySemanticsLabel('Add Pho bo to cart'));
      await pumpUntilFound(tester, find.byType(AlertDialog));

      await tester.tap(find.text('Start new cart'));
      await pumpUntilFound(tester, badge('Cart, 1 item'));

      expect(find.byType(AlertDialog), findsNothing);
      final cart = await storedCart(tester);
      expect(cart!.restaurantId, 'pho-corner');
      expect(cart.lines.single.itemId, 'pho-bo');
    });

    testWidgets('a restaurant missing from the stored list is called '
        '"another restaurant"', (tester) async {
      await openMenu(tester, 'Pho Corner', 'Pho bo', seed: ['closed-place']);

      await tester.tap(find.bySemanticsLabel('Add Pho bo to cart'));
      await pumpUntilFound(tester, find.byType(AlertDialog));

      expect(
        find.textContaining('Your cart has items from another restaurant.'),
        findsOneWidget,
      );
    });
  });

  group('menuTitle', () {
    const restaurant = Restaurant(
      id: 'taqueria-sol',
      name: 'Taqueria Sol',
      cuisine: 'Mexican',
    );

    test("is the restaurant's name when it matches the route", () {
      expect(menuTitle('taqueria-sol', restaurant), 'Taqueria Sol');
    });

    test('is "Menu" without a restaurant, or for another one', () {
      expect(menuTitle('taqueria-sol', null), 'Menu');
      expect(menuTitle('pho-corner', restaurant), 'Menu');
    });
  });

  test('Routes.menu builds the menu location', () {
    expect(Routes.menu('taqueria-sol'), '/restaurants/taqueria-sol');
  });

  group('authRedirect', () {
    // What Routes.menu('taqueria-sol') builds, as a constant for the table.
    const menu = '${Routes.restaurants}/taqueria-sol';
    const cases = <(AuthState, String, String?)>[
      (AuthUnknown(), Routes.splash, null),
      (AuthUnknown(), Routes.signIn, Routes.splash),
      (AuthUnknown(), Routes.home, Routes.splash),
      (Unauthenticated(), Routes.splash, Routes.signIn),
      (Unauthenticated(), Routes.signIn, null),
      (Unauthenticated(), Routes.home, Routes.signIn),
      (Authenticated(), Routes.splash, Routes.home),
      (Authenticated(), Routes.signIn, Routes.home),
      (Authenticated(), Routes.home, null),
      // The restaurant list and menus are behind sign-in.
      (AuthUnknown(), Routes.restaurants, Routes.splash),
      (AuthUnknown(), menu, Routes.splash),
      (Unauthenticated(), Routes.restaurants, Routes.signIn),
      (Unauthenticated(), menu, Routes.signIn),
      (Authenticated(), Routes.restaurants, null),
      (Authenticated(), menu, null),
      // So is the cart.
      (AuthUnknown(), Routes.cart, Routes.splash),
      (Unauthenticated(), Routes.cart, Routes.signIn),
      (Authenticated(), Routes.cart, null),
    ];

    for (final (auth, location, expected) in cases) {
      test('${auth.runtimeType} at $location '
          '${expected == null ? 'stays' : 'goes to $expected'}', () {
        expect(authRedirect(auth, location), expected);
      });
    }
  });
}
