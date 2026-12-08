import 'package:century_ai/main.dart';
import 'package:century_ai/utils/helpers/network_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('shows the offline snackbar when the app starts offline', (
    tester,
  ) async {
    const channel = MethodChannel(
      'dev.fluttercommunity.plus/connectivity_status',
    );
    const codec = StandardMethodCodec();
    final messenger = tester.binding.defaultBinaryMessenger;

    messenger.setMockMethodCallHandler(channel, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      BlocProvider(
        create: (_) => NetworkCubit(),
        child: MaterialApp(
          builder: buildOfflineConnectionNotice,
          home: const Scaffold(body: Text('Login')),
        ),
      ),
    );
    await messenger.handlePlatformMessage(
      channel.name,
      codec.encodeSuccessEnvelope(<String>['none']),
      (_) {},
    );
    await tester.pumpAndSettle();

    expect(find.text('Login'), findsOneWidget);
    expect(find.text('No Internet Connection'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
