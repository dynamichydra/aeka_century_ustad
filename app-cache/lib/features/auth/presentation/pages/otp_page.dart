import 'dart:async';

import 'package:century_ai/core/constants/colors.dart';
import 'package:century_ai/cubit/auth/auth_cubit.dart';
import 'package:century_ai/cubit/auth/auth_state.dart';
import 'package:century_ai/data/repositories/auth_repository.dart';
import 'package:century_ai/data/services/sms_autofill_service.dart';
import 'package:century_ai/features/auth/presentation/pages/login_support_page.dart';
import 'package:century_ai/features/auth/presentation/widgets/auth_widgets.dart';
import 'package:century_ai/router/app_routes.dart';
import 'package:century_ai/utils/popups/loaders.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';

class OtpPage extends StatefulWidget {
  final String phone;
  final SmsAutofillService? smsAutofill;

  const OtpPage({super.key, required this.phone, this.smsAutofill});

  @override
  State<OtpPage> createState() => _OtpPageState();
}

class _OtpPageState extends State<OtpPage> {
  // Firebase sends 6-digit codes.
  static const _otpLength = 6;

  final _otpController = TextEditingController();
  final _otpFocus = FocusNode();

  late final SmsAutofillService _smsAutofill =
      widget.smsAutofill ?? SmsAutofillService.shared;
  StreamSubscription<String>? _autoCodeSub;
  StreamSubscription<String>? _smsConsentSub;

  @override
  void initState() {
    super.initState();
    _otpController.addListener(() => setState(() {}));
    // Android: show the code Firebase read from the SMS; it signs in by itself.
    _autoCodeSub = context.read<AuthRepository>().autoCodes.listen((code) {
      if (mounted) _otpController.text = code;
    });
    // Android Google SMS User Consent API: autofill and verify once user taps Allow.
    _smsConsentSub = _smsAutofill.otpStream.listen(_handleAutoCode);
    if (_smsAutofill.consumePendingOtp() case final pendingCode?) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _handleAutoCode(pendingCode);
      });
    }
    unawaited(
      widget.smsAutofill != null
          ? _smsAutofill.startListening()
          : _smsAutofill.ensureListening(),
    );
    // Focus straight away so iOS shows the "From Messages" code suggestion.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _otpFocus.requestFocus();
    });
  }

  void _handleAutoCode(String code) {
    if (!mounted) return;
    _smsAutofill.clearPendingOtp();
    _otpController.text = code;
    final status = context.read<AuthCubit>().state.status;
    if (code.length == _otpLength &&
        status != AuthStatus.loading &&
        status != AuthStatus.authenticated) {
      unawaited(_verify());
    }
  }

  void _changeNumber() {
    context.read<AuthCubit>().resetStatus();
    if (context.canPop()) {
      context.pop();
    } else {
      context.go(AppRoutes.login);
    }
  }

  Future<void> _resendOtp() async {
    final cubit = context.read<AuthCubit>();
    if (cubit.state.status == AuthStatus.loading) return;
    _otpController.clear();
    await cubit.requestOtp(widget.phone);
    if (!mounted) return;
    if (cubit.state.status == AuthStatus.otpSent) {
      unawaited(_smsAutofill.ensureListening());
      _otpFocus.requestFocus();
      TLoaders.customToast(context: context, message: 'OTP sent again');
    }
  }

  Future<void> _verify() async {
    final otp = _otpController.text;
    if (otp.length != _otpLength) {
      TLoaders.errorSnackBar(
        context: context,
        title: 'Incomplete OTP',
        message: 'Enter the $_otpLength-digit OTP.',
      );
      return;
    }
    FocusScope.of(context).unfocus();

    final cubit = context.read<AuthCubit>();
    await cubit.verifyOtp(phone: widget.phone, otp: otp);
  }

  @override
  void dispose() {
    _autoCodeSub?.cancel();
    _smsConsentSub?.cancel();
    if (widget.smsAutofill == null) {
      unawaited(_smsAutofill.dispose());
    } else {
      unawaited(_smsAutofill.stopListening());
    }
    _otpController.dispose();
    _otpFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final loading = context.select<AuthCubit, bool>(
      (c) => c.state.status == AuthStatus.loading,
    );

    return BlocListener<AuthCubit, AuthState>(
      listenWhen: (prev, curr) =>
          (curr.status == AuthStatus.error ||
              curr.status == AuthStatus.blocked) &&
          prev.status != curr.status,
      listener: (context, state) {
        if (state.status == AuthStatus.blocked) {
          context.go(LoginSupportPage.routeFor(state.blockReason));
          return;
        }
        TLoaders.errorSnackBar(
          context: context,
          title: 'Verification failed',
          message: state.errorMessage ?? '',
        );
      },
      child: Scaffold(
        body: AuthFormLayout(
          form: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _SentToLine(phone: widget.phone, onEdit: _changeNumber),
              const SizedBox(height: 18),
              _OtpBoxes(
                controller: _otpController,
                focusNode: _otpFocus,
                length: _otpLength,
              ),
              const SizedBox(height: 14),
              TextButton(
                onPressed: loading ? null : _resendOtp,
                style: TextButton.styleFrom(
                  foregroundColor: TColors.pureBlack,
                  minimumSize: Size.zero,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text(
                  'Resend OTP?',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w400),
                ),
              ),
            ],
          ),
          button: AuthPrimaryButton(
            label: 'Verify',
            loading: loading,
            onPressed: _verify,
          ),
        ),
      ),
    );
  }
}

class _SentToLine extends StatelessWidget {
  final String phone;
  final VoidCallback onEdit;

  const _SentToLine({required this.phone, required this.onEdit});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text.rich(
            TextSpan(
              text: 'Enter Your OTP sent to ',
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Color(0xFF555555),
              ),
              children: [
                TextSpan(
                  text: '+91 $phone',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    color: TColors.pureBlack,
                  ),
                ),
              ],
            ),
            textAlign: TextAlign.center,
          ),
        ),
        const SizedBox(width: 6),
        InkResponse(
          onTap: onEdit,
          radius: 18,
          child: const Icon(Iconsax.edit, size: 18, color: TColors.vividRed),
        ),
      ],
    );
  }
}

/// Underlined digit slots backed by one editable text field for paste and
/// one-time-code autofill. The slot being typed in shows a
/// blinking text cursor. Filling every slot does not verify; the user taps
/// Verify.
class _OtpBoxes extends StatefulWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final int length;

  const _OtpBoxes({
    required this.controller,
    required this.focusNode,
    required this.length,
  });

  @override
  State<_OtpBoxes> createState() => _OtpBoxesState();
}

class _OtpBoxesState extends State<_OtpBoxes>
    with SingleTickerProviderStateMixin {
  // Blinks like the system text cursor (~0.5s on, 0.5s off).
  late final AnimationController _blink = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1000),
  )..repeat();

  @override
  void dispose() {
    _blink.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = widget.controller.text;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.focusNode.requestFocus,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // Rebuilds on focus change so the cursor shows only while typing.
          ListenableBuilder(
            listenable: widget.focusNode,
            builder: (context, _) => Row(
              mainAxisSize: MainAxisSize.min,
              children: List.generate(widget.length, (i) {
                final active = widget.focusNode.hasFocus && i == text.length;
                final filled = i < text.length;
                return Container(
                  width: 38,
                  height: 46,
                  margin: const EdgeInsets.symmetric(horizontal: 5),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(
                        color: filled
                            ? TColors.pureBlack
                            : const Color(0xFF9E9E9E),
                        width: 1.5,
                      ),
                    ),
                  ),
                  child: active
                      ? FadeTransition(
                          opacity: _blink.drive(
                            TweenSequence([
                              TweenSequenceItem(
                                tween: ConstantTween(1.0),
                                weight: 1,
                              ),
                              TweenSequenceItem(
                                tween: ConstantTween(0.0),
                                weight: 1,
                              ),
                            ]),
                          ),
                          child: Container(
                            width: 2,
                            height: 26,
                            color: TColors.pureBlack,
                          ),
                        )
                      : Text(
                          filled ? text[i] : '',
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                            color: TColors.pureBlack,
                          ),
                        ),
                );
              }),
            ),
          ),
          Positioned.fill(
            child: AutofillGroup(
              child: TextField(
                controller: widget.controller,
                focusNode: widget.focusNode,
                keyboardType: TextInputType.number,
                autofillHints: const [AutofillHints.oneTimeCode],
                style: const TextStyle(color: Colors.transparent),
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(widget.length),
                ],
                showCursor: false,
                enableInteractiveSelection: false,
                scrollPadding: const EdgeInsets.only(bottom: 160),
                decoration: const InputDecoration(
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  filled: false,
                  counterText: '',
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
