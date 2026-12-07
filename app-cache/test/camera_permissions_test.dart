import 'dart:io';

import 'package:century_ai/features/camera_pages/presentation/pages/camera_pages_index.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const camera = MethodChannel('plugins.flutter.io/camera');
  const orientation = MethodChannel('native_device_orientation');
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
  const orientationEvents = MethodChannel('native_device_orientation_events');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory storageDirectory;

  setUpAll(() async {
    storageDirectory = await Directory.systemTemp.createTemp('camera-test-');
    messenger.setMockMethodCallHandler(
      pathProvider,
      (_) async => storageDirectory.path,
    );
    await GetStorage.init();
    GetStorage().writeInMemory('dont_show_camera_tips', true);
  });

  tearDownAll(() async {
    messenger.setMockMethodCallHandler(pathProvider, null);
    await storageDirectory.delete(recursive: true);
  });

  setUp(() {
    messenger.setMockMethodCallHandler(orientation, (_) async => null);
    messenger.setMockMethodCallHandler(orientationEvents, (_) async => null);
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(camera, null);
    messenger.setMockMethodCallHandler(orientation, null);
    messenger.setMockMethodCallHandler(orientationEvents, null);
  });

  testWidgets('camera denial allows retry, settings, and gallery import', (
    tester,
  ) async {
    var attempts = 0;
    messenger.setMockMethodCallHandler(camera, (call) async {
      if (call.method == 'availableCameras') {
        attempts++;
        return [
          {'name': 'back', 'lensFacing': 'back', 'sensorOrientation': 90},
        ];
      }
      if (call.method == 'dispose') return null;
      expect(call.method, 'create');
      expect(call.arguments['enableAudio'], false);
      throw PlatformException(code: 'CameraAccessDenied');
    });

    await tester.pumpWidget(const MaterialApp(home: CameraPagesIndex()));
    await tester.pumpAndSettle();

    expect(find.text('Allow camera access to take a photo.'), findsOneWidget);
    expect(find.text('Open app settings'), findsOneWidget);
    expect(find.text('Choose from gallery'), findsOneWidget);

    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(attempts, 2);
  });

  testWidgets('devices without cameras can choose a gallery photo', (
    tester,
  ) async {
    messenger.setMockMethodCallHandler(camera, (_) async => []);

    await tester.pumpWidget(const MaterialApp(home: CameraPagesIndex()));
    await tester.pumpAndSettle();

    expect(find.text('No camera is available on this device.'), findsOneWidget);
    expect(find.text('Choose from gallery'), findsOneWidget);
    expect(find.text('Open app settings'), findsNothing);
  });
}
