import 'package:api_client/api_client.dart';
import 'package:auth/auth.dart';
import 'package:auth_feature/auth_feature.dart';
import 'package:cart_feature/cart_feature.dart';
import 'package:core/core.dart';
import 'package:customer_app/app/app_bloc_observer.dart';
import 'package:customer_app/app/di.dart';
import 'package:customer_app/app/stream_listenable.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:local_store/testing.dart';
import 'package:menu_feature/menu_feature.dart';

import 'support/test_config.dart';

void main() {
  setUp(resetDependencies);
  tearDown(resetDependencies);

  group('configureDependencies', () {
    final config = testConfig(Flavor.dev);
    final logger = ConsoleLogger(minLevel: LogLevel.debug, sink: (_) {});

    // SecureTokenStore needs the platform plugin; this swaps in its
    // in-memory test implementation, with no stored session.
    setUp(() => FlutterSecureStorage.setMockInitialValues({}));

    // Uses an in-memory database instead of opening a file; resetting
    // closes it.
    Future<void> configure() => configureDependencies(
      config: config,
      logger: logger,
      database: inMemoryCraveDatabase(),
    );

    test('registers config and logger singletons', () async {
      await configure();

      expect(getIt<AppConfig>(), same(config));
      expect(getIt<AppLogger>(), same(logger));
    });

    test('registers the session, API client and auth bloc', () async {
      await configure();

      expect(getIt.isRegistered<AuthSession>(), isTrue);
      expect(getIt.isRegistered<ApiClient>(), isTrue);
      expect(getIt.isRegistered<AuthBloc>(), isTrue);
    });

    test('registers the router and the listenable that refreshes it', () async {
      await configure();

      expect(getIt.isRegistered<StreamListenable>(), isTrue);
      expect(getIt.isRegistered<GoRouter>(), isTrue);
    });

    test('registers the database and the menu repository', () async {
      final database = inMemoryCraveDatabase();
      await configureDependencies(
        config: config,
        logger: logger,
        database: database,
      );

      expect(getIt<CraveDatabase>(), same(database));
      expect(getIt.isRegistered<MenuRepository>(), isTrue);
    });

    test('registers the cart repository and one cart bloc', () async {
      await configure();

      expect(getIt.isRegistered<CartRepository>(), isTrue);
      expect(getIt<CartBloc>(), same(getIt<CartBloc>()));
    });

    test('starts the cart bloc once, which loads the empty cart', () async {
      await configure();
      final bloc = getIt<CartBloc>();

      final state = bloc.state.loaded ? bloc.state : await bloc.stream.first;

      expect(state, const CartState(loaded: true));
    });

    test('the cart bloc reads the cart in the registered database', () async {
      await configure();
      final bloc = getIt<CartBloc>();
      if (!bloc.state.loaded) await bloc.stream.first;

      await getIt<CartRepository>().add(
        restaurantId: 'taqueria-sol',
        itemId: 'al-pastor',
        name: 'Al pastor taco',
        unitPrice: Money(450, currency: 'USD'),
      );
      final state = await bloc.stream.firstWhere((s) => s.cart != null);

      expect(state.cart!.itemCount, 1);
      expect(
        await getIt<CraveDatabase>().cartDao.watchLines().first,
        hasLength(1),
      );
    });

    test('starts the auth bloc, which finds no stored session', () async {
      await configure();
      final bloc = getIt<AuthBloc>();

      final state = bloc.state is AuthUnknown
          ? await bloc.stream.first
          : bloc.state;

      expect(state, isA<Unauthenticated>());
    });

    test('createApp builds the app from the registered dependencies', () async {
      await configure();

      final app = createApp();

      expect(app.config, same(config));
      expect(app.authBloc, same(getIt<AuthBloc>()));
      expect(app.cartBloc, same(getIt<CartBloc>()));
      expect(app.router, same(getIt<GoRouter>()));
    });

    test('resetting disposes the router and its listenable and closes the '
        'auth and cart blocs', () async {
      await configure();
      final router = getIt<GoRouter>();
      final listenable = getIt<StreamListenable>();
      final bloc = getIt<AuthBloc>();
      final cartBloc = getIt<CartBloc>();

      await resetDependencies();

      // Both throw only once disposed.
      expect(
        () => ChangeNotifier.debugAssertNotDisposed(router.routerDelegate),
        throwsFlutterError,
      );
      expect(
        () => ChangeNotifier.debugAssertNotDisposed(listenable),
        throwsFlutterError,
      );
      expect(bloc.isClosed, isTrue);
      expect(cartBloc.isClosed, isTrue);
    });

    test('resetting closes the database', () async {
      await configure();
      final database = getIt<CraveDatabase>();
      // Opens the database, so there is a connection to close.
      await database.customSelect('SELECT 1').get();

      await resetDependencies();

      await expectLater(
        database.customSelect('SELECT 1').get(),
        throwsA(anything),
      );
    });
  });

  group('AppBlocObserver', () {
    late List<String> logs;
    late ConsoleLogger logger;
    late AppBlocObserver observer;
    late _TestCubit cubit;
    late BlocObserver previousObserver;

    setUp(() {
      previousObserver = Bloc.observer;
      logs = [];
      logger = ConsoleLogger(minLevel: LogLevel.debug, sink: logs.add);
      observer = AppBlocObserver(logger);
      Bloc.observer = observer;
      cubit = _TestCubit();
    });

    tearDown(() async {
      Bloc.observer = previousObserver;
      await cubit.close();
    });

    test('logs only state types at debug level', () {
      observer.onChange(
        cubit,
        const Change<String>(
          currentState: 'private-current-state',
          nextState: 'private-next-state',
        ),
      );

      expect(logs.single, contains('[DEBUG]'));
      expect(logs.single, contains('_TestCubit'));
      expect(logs.single, contains('String -> String'));
      expect(logs.single, isNot(contains('private-')));
    });

    test('forwards cubit errors to the logger', () {
      final error = StateError('test failure');
      final stackTrace = StackTrace.current;
      cubit.reportError(error, stackTrace);

      expect(logs, hasLength(1));
      expect(logs.single, contains('[ERROR]'));
      expect(logs.single, contains('_TestCubit'));
      expect(logs.single, contains(error.toString()));
      expect(logs.single, contains(stackTrace.toString()));
    });
  });
}

class _TestCubit extends Cubit<String> {
  _TestCubit() : super('initial-state');

  void reportError(Object error, StackTrace stackTrace) =>
      addError(error, stackTrace);
}
