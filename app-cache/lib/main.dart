import 'dart:async';

import 'package:century_ai/core/network/api_client.dart';
import 'package:century_ai/core/bootstrap/app_dependencies.dart';
import 'package:century_ai/cubit/auth/auth_cubit.dart';
import 'package:century_ai/cubit/products/products_cubit.dart';
import 'package:century_ai/cubit/tips/tips_cubit.dart';
import 'package:century_ai/cubit/tokens/token_cubit.dart';
import 'package:century_ai/cubit/upload/upload_cubit.dart';
import 'package:century_ai/db/db_core.dart';
import 'package:century_ai/firebase_options.dart';
import 'package:century_ai/db/repositories/selected_images_repository.dart';
import 'package:century_ai/db/repositories/edit_history_repository.dart';
import 'package:century_ai/db/repositories/local_user_profile_repository.dart';
import 'package:century_ai/router/router.dart';
import 'package:century_ai/core/theme/theme.dart';
import 'package:century_ai/data/repositories/upload_repository.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:century_ai/utils/helpers/network_manager.dart';
import 'package:century_ai/utils/popups/loaders.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_portal/flutter_portal.dart';
import 'package:get_storage/get_storage.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  FlutterError.onError = FirebaseCrashlytics.instance.recordFlutterFatalError;
  PlatformDispatcher.instance.onError = (error, stack) {
    FirebaseCrashlytics.instance.recordError(error, stack, fatal: true);
    return true;
  };
  if (kDebugMode &&
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android) {
    // Local Android builds can receive a rejected Play Integrity verdict.
    await FirebaseAuth.instance.setSettings(forceRecaptchaFlow: true);
  }
  await GetStorage.init();
  await DbCore.database;
  await SelectedImagesRepository.initializeTable();
  await EditHistoryRepository.initializeTable();
  await LocalUserProfileRepository.initializeTable();
  final legacy = GetStorage();
  for (final key in [
    'auth_token',
    'auth_refresh_token',
    'auth_user_id',
    'auth_phone',
  ]) {
    await legacy.remove(key);
  }
  ApiClient.shared.addListener(LocalUserProfileRepository.syncCurrent);
  unawaited(ApiClient.shared.restore());
  runApp(Portal(child: MyApp()));
}

class MyApp extends StatelessWidget {
  MyApp({super.key});

  final AppDependencies _deps = AppDependencies.create();

  @override
  Widget build(BuildContext context) {
    return MultiRepositoryProvider(
      providers: [
        RepositoryProvider.value(value: _deps.authRepository),
        RepositoryProvider.value(value: _deps.userProfileRepository),
        RepositoryProvider.value(value: _deps.productRepository),
        RepositoryProvider.value(value: _deps.tipsRepository),
        RepositoryProvider.value(value: _deps.uploadRepository),
        RepositoryProvider.value(value: _deps.tokenService),
      ],
      child: MultiBlocProvider(
        providers: [
          BlocProvider(create: (_) => NetworkCubit()),
          BlocProvider(
            create: (_) =>
                ProductsCubit(_deps.productRepository)..loadProducts(),
          ),
          BlocProvider(
            create: (_) => TipsCubit(_deps.tipsRepository)..loadTips(),
          ),
          BlocProvider(create: (_) => AuthCubit(_deps.authRepository)),
          BlocProvider(create: (_) => TokenCubit(_deps.tokenService)),
          BlocProvider(
            create: (context) => UploadCubit(context.read<UploadRepository>()),
          ),
        ],
        child: _TokenSyncObserver(
          child: MaterialApp.router(
            title: 'Century Decor Studio',
            debugShowCheckedModeBanner: false,
            themeMode: ThemeMode.light,
            theme: TAppTheme.lightTheme,
            darkTheme: TAppTheme.darkTheme,
            routerConfig: router,
            builder: buildOfflineConnectionNotice,
          ),
        ),
      ),
    );
  }
}

class _TokenSyncObserver extends StatefulWidget {
  const _TokenSyncObserver({required this.child});

  final Widget child;

  @override
  State<_TokenSyncObserver> createState() => _TokenSyncObserverState();
}

class _TokenSyncObserverState extends State<_TokenSyncObserver>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ApiClient.shared.addListener(_onSessionChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _onSessionChanged());
  }

  void _onSessionChanged() {
    if (!mounted) return;
    final tokens = context.read<TokenCubit>();
    if (ApiClient.shared.user == null) {
      if (tokens.state.balance != null) tokens.clear();
      return;
    }
    if (tokens.state.balance == null && !tokens.state.isLoading) {
      unawaited(tokens.loadBalance());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && ApiClient.shared.user != null) {
      unawaited(context.read<TokenCubit>().loadBalance());
    }
  }

  @override
  void dispose() {
    ApiClient.shared.removeListener(_onSessionChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Attach the listener inside MaterialApp's ScaffoldMessenger.
Widget buildOfflineConnectionNotice(BuildContext context, Widget? child) {
  return BlocListener<NetworkCubit, List<ConnectivityResult>>(
    listenWhen: (previous, current) =>
        !previous.contains(ConnectivityResult.none) &&
        current.contains(ConnectivityResult.none),
    listener: (context, state) {
      final binding = WidgetsBinding.instance;
      binding.addPostFrameCallback((_) {
        if (!context.mounted ||
            !context.read<NetworkCubit>().state.contains(
              ConnectivityResult.none,
            )) {
          return;
        }
        TLoaders.customToast(
          context: context,
          message: 'No Internet Connection',
        );
      });
      binding.ensureVisualUpdate();
    },
    child: child,
  );
}
