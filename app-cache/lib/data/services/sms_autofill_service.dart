import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Reads incoming verification codes via Android Google Play Services SMS User
/// Consent API (`SmsRetriever.startSmsUserConsent`) without requiring `READ_SMS`.
class SmsAutofillService {
  SmsAutofillService({MethodChannel? channel, bool? isAndroidOverride})
    : _channel = channel ?? const MethodChannel(_channelName),
      _isAndroidOverride = isAndroidOverride,
      _isShared = false {
    _channel.setMethodCallHandler(_handleMethodCall);
  }

  SmsAutofillService._shared()
    : _channel = const MethodChannel(_channelName),
      _isAndroidOverride = null,
      _isShared = true {
    _channel.setMethodCallHandler(_handleMethodCall);
  }

  static final SmsAutofillService shared = SmsAutofillService._shared();

  static const String _channelName = 'century_ai/sms_consent';

  final MethodChannel _channel;
  final bool? _isAndroidOverride;
  final bool _isShared;
  final StreamController<String> _otpController =
      StreamController<String>.broadcast();
  bool _isListening = false;
  String? _pendingOtp;
  DateTime? _pendingOtpAt;

  Stream<String> get otpStream => _otpController.stream;

  bool get _isAndroid => _isAndroidOverride ?? (!kIsWeb && Platform.isAndroid);

  /// Extracts a 6-digit OTP from an SMS body, or `null` if none is found.
  static String? extractOtp(String? message) {
    if (message == null || message.trim().isEmpty) return null;
    final match =
        RegExp(r'\b(\d{6})\b').firstMatch(message) ??
        RegExp(r'(\d{6})').firstMatch(message);
    return match?.group(1);
  }

  Future<dynamic> _handleMethodCall(MethodCall call) async {
    if (call.method == 'onOtpReceived') {
      _isListening = false;
      final raw = call.arguments?.toString();
      final code = extractOtp(raw);
      if (code != null && !_otpController.isClosed) {
        _pendingOtp = code;
        _pendingOtpAt = DateTime.now();
        _otpController.add(code);
      }
    }
    return null;
  }

  String? consumePendingOtp() {
    final code = _pendingOtp;
    final at = _pendingOtpAt;
    _pendingOtp = null;
    _pendingOtpAt = null;
    if (code == null || at == null) return null;
    if (DateTime.now().difference(at) > const Duration(seconds: 90)) {
      return null;
    }
    return code;
  }

  void clearPendingOtp() {
    _pendingOtp = null;
    _pendingOtpAt = null;
  }

  /// Ensures SMS User Consent is listening if not already armed.
  Future<bool> ensureListening() async {
    if (_isListening) return true;
    return startListening();
  }

  /// Starts listening for the next SMS consent prompt on Android.
  /// No-op on iOS (which uses native `AutofillHints.oneTimeCode`).
  Future<bool> startListening() async {
    if (!_isAndroid) return false;
    try {
      final started = await _channel.invokeMethod<bool>('startListening');
      _isListening = started ?? false;
      return _isListening;
    } on MissingPluginException {
      _isListening = false;
      return false;
    } on PlatformException {
      _isListening = false;
      return false;
    }
  }

  Future<void> stopListening() async {
    _isListening = false;
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod<void>('stopListening');
    } on MissingPluginException {
      // Ignored in tests or unsupported environments.
    } on PlatformException {
      // Ignored.
    }
  }

  Future<void> dispose() async {
    await stopListening();
    if (_isShared) return;
    _channel.setMethodCallHandler(null);
    await _otpController.close();
  }
}
