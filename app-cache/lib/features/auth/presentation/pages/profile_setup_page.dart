import 'dart:async';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:century_ai/core/constants/colors.dart';
import 'package:century_ai/data/models/user_profile.dart';
import 'package:century_ai/data/services/profile_cloud_sync.dart';
import 'package:century_ai/cubit/auth/auth_cubit.dart';
import 'package:century_ai/data/repositories/user_profile_repository.dart';
import 'package:century_ai/data/services/sms_autofill_service.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:century_ai/db/repositories/local_user_profile_repository.dart';
import 'package:century_ai/features/auth/presentation/widgets/auth_widgets.dart';
import 'package:century_ai/router/app_routes.dart';
import 'package:century_ai/utils/popups/loaders.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:image_picker/image_picker.dart';

typedef _DeleteCodeSender =
    Future<({String? verificationId, PhoneAuthCredential? credential})>
    Function(String phone);

String _normalizeIndianPhone(String value) {
  final digits = value.replaceAll(RegExp(r'\D'), '');
  return digits.startsWith('91') && digits.length == 12
      ? digits.substring(2)
      : digits;
}

/// Mandatory onboarding and editing for the current backend profile.
class ProfileSetupPage extends StatefulWidget {
  final bool viewMode;

  const ProfileSetupPage({super.key, this.viewMode = false});

  static const motherTongues = ['Bangla', 'English', 'Hindi'];
  static const occupations = ['Contractor', 'Woodmaker'];

  @override
  State<ProfileSetupPage> createState() => _ProfileSetupPageState();
}

class _ProfileSetupPageState extends State<ProfileSetupPage> {
  final _formKey = GlobalKey<FormState>();
  final _firstName = TextEditingController();
  final _lastName = TextEditingController();
  final _email = TextEditingController();
  final _phone = TextEditingController();
  final _address = TextEditingController();

  String? _motherTongue;
  String? _occupation;

  /// Photo already saved for this user (file name in app documents).
  String? _savedPhotoFileName;
  File? _savedPhoto;
  String? _savedPhotoUrl;

  /// Photo picked on this screen, not saved yet.
  File? _pickedPhoto;

  bool _saving = false;
  bool _loading = true;
  bool _loadFailed = false;
  String? _loadError;
  UserProfile? _loadedProfile;
  final _fieldErrors = <String, String>{};
  String? _submitError;
  bool _deletingAccount = false;
  bool _deleteProcessing = false;

  /// Fields are editable; always true during first-time setup.
  late bool _editing = !widget.viewMode;

  User? get _user => FirebaseAuth.instance.currentUser;

  Future<void> _deleteAccount() async {
    final user = _user;
    final phone = user?.phoneNumber;
    if (user == null || phone == null || phone.isEmpty) {
      _showDeleteError('This account does not have a phone number to verify.');
      return;
    }

    final auth = context.read<AuthCubit>();
    final profileRepo = context.read<UserProfileRepository>();
    setState(() => _deletingAccount = true);
    var stage = 'phone verification';
    var deletionSucceeded = false;
    try {
      final credential = await _showDeleteVerificationSheet(phone);
      if (!mounted || credential == null) return;
      setState(() => _deleteProcessing = true);
      stage = 'phone reauthentication';
      await user.reauthenticateWithCredential(credential);
      final currentUser = FirebaseAuth.instance.currentUser;
      if (currentUser?.uid != user.uid ||
          _normalizeIndianPhone(currentUser?.phoneNumber ?? '') !=
              _normalizeIndianPhone(phone)) {
        throw FirebaseAuthException(
          code: 'user-mismatch',
          message:
              'The verified phone does not belong to the signed-in account.',
        );
      }

      stage = 'profile deletion';
      final profile = await LocalUserProfileRepository.getProfile(user.uid);
      await profileRepo.deleteAccountSequence(
        cleanupBeforeBackendDelete: () => ProfileCloudSync.delete(user.uid),
        deleteFirebaseUser: () async {
          stage = 'Firebase Auth account deletion';
          await user.delete();
        },
        clearSessionAndSignOut: auth.logout,
        cleanupLocalAfterDelete: () async {
          LocalUserProfileRepository.clearCurrent();
          await LocalUserProfileRepository.deleteProfile(
            user.uid,
            photoFileName: profile?.photoFileName,
          );
        },
      );
      deletionSucceeded = true;
      if (mounted) context.go(AppRoutes.login);
    } on ProfileApiException catch (error) {
      debugPrint('[Account deletion] $stage failed: ${error.message}');
      _showDeleteError(error.message);
    } on FirebaseAuthException catch (error) {
      debugPrint(
        '[Account deletion] $stage failed (Firebase Auth ${error.code})',
      );
      _showDeleteError(_deleteErrorMessage(error));
    } on FirebaseException catch (error) {
      debugPrint(
        '[Account deletion] $stage failed (Firebase ${error.code}): ${error.message}',
      );
      _showDeleteError(
        'Could not complete $stage (Firebase ${error.code}). '
        '${error.message ?? 'Please try again.'}',
      );
    } catch (_) {
      debugPrint('[Account deletion] $stage failed with an unexpected error.');
      _showDeleteError('Could not delete the account. Please try again.');
    } finally {
      if (mounted && !deletionSucceeded) {
        setState(() {
          _deletingAccount = false;
          _deleteProcessing = false;
        });
      }
    }
  }

  Future<PhoneAuthCredential?> _showDeleteVerificationSheet(
    String registeredPhone,
  ) async {
    return showModalBottomSheet<PhoneAuthCredential>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: TColors.pureWhite,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => _DeleteAccountVerificationSheet(
        registeredPhone: registeredPhone,
        sendCode: _sendDeleteVerificationCode,
        authErrorMessage: _deleteErrorMessage,
      ),
    );
  }

  Future<({String? verificationId, PhoneAuthCredential? credential})>
  _sendDeleteVerificationCode(String phone) async {
    final completer =
        Completer<
          ({String? verificationId, PhoneAuthCredential? credential})
        >();
    await FirebaseAuth.instance.verifyPhoneNumber(
      phoneNumber: phone,
      timeout: defaultTargetPlatform == TargetPlatform.android
          ? Duration.zero
          : const Duration(seconds: 60),
      verificationCompleted: (credential) {
        if (!completer.isCompleted) {
          completer.complete((verificationId: null, credential: credential));
        }
      },
      verificationFailed: (error) {
        if (!completer.isCompleted) completer.completeError(error);
      },
      codeSent: (verificationId, _) {
        if (!completer.isCompleted) {
          completer.complete((
            verificationId: verificationId,
            credential: null,
          ));
        }
      },
      codeAutoRetrievalTimeout: (verificationId) {
        if (!completer.isCompleted) {
          completer.complete((
            verificationId: verificationId,
            credential: null,
          ));
        }
      },
    );
    return completer.future;
  }

  void _showDeleteError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  String _deleteErrorMessage(FirebaseAuthException error) =>
      switch (error.code) {
        'invalid-verification-code' => 'That verification code is incorrect.',
        'session-expired' => 'That code expired. Please request a new one.',
        'requires-recent-login' =>
          'Please sign in again and retry account deletion.',
        'user-mismatch' =>
          'The verified phone number does not match the signed-in account.',
        _ =>
          error.message ?? 'Could not verify your phone or delete the account.',
      };

  @override
  void initState() {
    super.initState();
    _load();
  }

  String? _nonEmptyOrNull(String? value) {
    final trimmed = value?.trim() ?? '';
    return trimmed.isEmpty ? null : trimmed;
  }

  Future<void> _load() async {
    final repository = context.read<UserProfileRepository>();
    setState(() {
      _loading = true;
      _loadFailed = false;
      _loadError = null;
    });
    try {
      final remote = await repository.fetchProfile();
      final uid = repository.current?['firebaseUid'] as String?;
      var local = uid != null && uid.isNotEmpty
          ? await LocalUserProfileRepository.getProfile(uid)
          : null;
      var photo = await LocalUserProfileRepository.photoFile(
        local?.photoFileName,
      );
      final firebasePhotoUrl = ProfileCloudSync.firebasePhotoUrl(uid);
      if (photo == null && uid != null && uid.isNotEmpty) {
        photo = await LocalUserProfileRepository.restorePhotoFromFirebase(uid);
        local = await LocalUserProfileRepository.getProfile(uid) ?? local;
      }
      if (!mounted) return;
      setState(() {
        _loadedProfile = remote;
        _firstName.text = _nonEmptyOrNull(remote.firstName) ??
            local?.firstName ??
            '';
        _lastName.text = _nonEmptyOrNull(remote.lastName) ??
            local?.lastName ??
            '';
        _email.text = _nonEmptyOrNull(remote.email) ?? local?.email ?? '';
        _address.text = _nonEmptyOrNull(remote.address) ??
            local?.address ??
            '';
        _phone.text = _nonEmptyOrNull(remote.phoneNumber) ??
            (repository.current?['phoneNumber'] as String? ?? '')
                .trim();
        _motherTongue =
            _nonEmptyOrNull(remote.motherTongue) ??
            _nonEmptyOrNull(local?.motherTongue);
        _occupation =
            _nonEmptyOrNull(remote.occupation) ??
            _nonEmptyOrNull(local?.occupation);
        _savedPhotoFileName = local?.photoFileName;
        _savedPhoto = photo;
        _savedPhotoUrl = firebasePhotoUrl;
        _loading = false;
      });
    } on ProfileApiException catch (error) {
      if (mounted) {
        setState(() {
          _loading = false;
          _loadFailed = true;
          _loadError = error.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _loadFailed = true;
          _loadError = 'Could not load profile. Please try again.';
        });
      }
    }
  }

  Future<void> _pickPhoto() async {
    if (!_editing) return;
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      backgroundColor: TColors.pureWhite,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Iconsax.camera),
              title: const Text('Take Photo'),
              onTap: () => Navigator.pop(sheetContext, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Iconsax.gallery),
              title: const Text('Choose from Gallery'),
              onTap: () => Navigator.pop(sheetContext, ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (source == null) return;

    try {
      final picked = await ImagePicker().pickImage(
        source: source,
        maxWidth: 800,
        maxHeight: 800,
        imageQuality: 85,
      );
      if (picked != null && mounted) {
        setState(() => _pickedPhoto = File(picked.path));
      }
    } catch (e) {
      if (!mounted) return;
      TLoaders.errorSnackBar(
        context: context,
        title: 'Could not open photo',
        message: 'Please allow camera and photo access in Settings.',
      );
    }
  }

  void _clearFieldError(String name) {
    if (_fieldErrors.containsKey(name)) {
      setState(() => _fieldErrors.remove(name));
    }
  }

  Future<void> _submit() async {
    if (_saving) return;
    FocusScope.of(context).unfocus();
    final hadServerErrors = _fieldErrors.isNotEmpty;
    setState(() {
      _fieldErrors.clear();
      _submitError = null;
    });
    if (hadServerErrors) {
      // Let FormFields rebuild with cleared forceErrorText before validating.
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
    }
    if (!_formKey.currentState!.validate()) return;

    final repository = context.read<UserProfileRepository>();
    final uid = repository.current?['firebaseUid'] as String?;
    final draft = UserProfile(
      firstName: _firstName.text.trim(),
      lastName: _lastName.text.trim(),
      email: _email.text.trim(),
      address: _address.text.trim(),
      motherTongue: (_motherTongue ?? '').trim(),
      occupation: (_occupation ?? '').trim(),
      phoneNumber: _phone.text.trim(),
    );
    final photo = _pickedPhoto;
    final oldFile = _savedPhotoFileName;
    String? newFile;
    setState(() => _saving = true);
    try {
      if (photo != null && uid != null && uid.isNotEmpty) {
        newFile = await LocalUserProfileRepository.storePhoto(uid, photo);
      }
      if (!mounted) return;
      if (uid != null &&
          uid.isNotEmpty &&
          repository.current?['firebaseUid'] != uid) {
        return;
      }
      final saved = await repository.saveProfile(
        draft,
        previous: (_loadedProfile?.isComplete ?? false)
            ? _loadedProfile
            : null,
        photoFileName: newFile ?? oldFile,
        photoChanged: newFile != null,
      );
      if (newFile != null) {
        await LocalUserProfileRepository.deletePhoto(oldFile);
      }
      if (!mounted) return;
      final resolvedPhotoName = newFile ?? oldFile;
      setState(() {
        _loadedProfile = saved;
        _firstName.text = saved.firstName;
        _lastName.text = saved.lastName;
        _email.text = saved.email;
        _address.text = saved.address;
        if (saved.phoneNumber.isNotEmpty) {
          _phone.text = saved.phoneNumber;
        }
        _motherTongue = _nonEmptyOrNull(saved.motherTongue);
        _occupation = _nonEmptyOrNull(saved.occupation);
        _editing = false;
        _savedPhotoFileName = resolvedPhotoName;
        _savedPhoto = LocalUserProfileRepository.photoFileSync(
          resolvedPhotoName,
        );
        _savedPhotoUrl = ProfileCloudSync.firebasePhotoUrl(uid);
        _pickedPhoto = null;
      });
      if (widget.viewMode) {
        TLoaders.customToast(context: context, message: 'Profile updated');
      }
    } on ProfileApiException catch (error) {
      if (newFile != null) {
        await LocalUserProfileRepository.deletePhoto(newFile);
      }
      if (!mounted) return;
      setState(() {
        _fieldErrors.addAll(error.fieldErrors);
        _submitError = error.message;
      });
    } catch (_) {
      if (newFile != null) {
        await LocalUserProfileRepository.deletePhoto(newFile);
      }
      if (mounted) {
        setState(
          () => _submitError = 'Could not save your profile. Please try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    _firstName.dispose();
    _lastName.dispose();
    _email.dispose();
    _phone.dispose();
    _address.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hasGoRouter = GoRouter.maybeOf(context) != null;
    final canPop = hasGoRouter ? context.canPop() : Navigator.canPop(context);
    final photo = _pickedPhoto ?? _savedPhoto;

    return Scaffold(
      backgroundColor: TColors.pureWhite,
      appBar: AppBar(
        backgroundColor: TColors.pureWhite,
        surfaceTintColor: TColors.pureWhite,
        elevation: 0,
        automaticallyImplyLeading: false,
        titleSpacing: canPop ? 0 : 24,
        leading: canPop
            ? IconButton(
                icon: const Icon(Icons.arrow_back, color: TColors.pureBlack),
                onPressed: () => hasGoRouter
                    ? context.pop()
                    : Navigator.maybePop(context),
              )
            : null,
        title: const Text(
          'Profile',
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            color: TColors.pureBlack,
          ),
        ),
        actions: [
          if (!widget.viewMode)
            TextButton(
              onPressed: _saving
                  ? null
                  : () => context.read<AuthCubit>().logout(),
              child: const Text('Sign out'),
            ),
          Padding(
            padding: const EdgeInsets.only(right: 20),
            child: Image.asset(AuthAssets.starLogo, width: 30),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _loadFailed
          ? Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _loadError ?? 'Could not load profile.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Color(0xFF555555)),
                    ),
                    const SizedBox(height: 12),
                    TextButton(
                      onPressed: _load,
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            )
          : Stack(
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: () => FocusScope.of(context).unfocus(),
                  child: SafeArea(
                    top: false,
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
                      child: Form(
                        key: _formKey,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Center(
                              child: _ProfilePhoto(
                                photo: photo,
                                photoUrl: _pickedPhoto == null
                                    ? _savedPhotoUrl
                                    : null,
                                onTap: _pickPhoto,
                              ),
                            ),
                            const SizedBox(height: 14),
                            if (_editing)
                              Center(
                                child: GestureDetector(
                                  onTap: _pickPhoto,
                                  child: const Text(
                                    'Edit',
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                      color: Color(0xFF555555),
                                    ),
                                  ),
                                ),
                              )
                            else
                              _NameHeader(
                                name: '${_firstName.text} ${_lastName.text}'
                                    .trim(),
                                phone: _phone.text,
                              ),
                            const SizedBox(height: 14),
                            _UnderlinedField(
                              label: 'First Name*',
                              controller: _firstName,
                              readOnly: !_editing,
                              textCapitalization: TextCapitalization.words,
                              autofillHints: const [AutofillHints.givenName],
                              validator: ProfileValidator.validateFirstName,
                              errorText: _fieldErrors['firstName'],
                              onChanged: (_) => _clearFieldError('firstName'),
                            ),
                            const SizedBox(height: 14),
                            _UnderlinedField(
                              label: 'Last Name*',
                              controller: _lastName,
                              readOnly: !_editing,
                              textCapitalization: TextCapitalization.words,
                              autofillHints: const [AutofillHints.familyName],
                              validator: ProfileValidator.validateLastName,
                              errorText: _fieldErrors['lastName'],
                              onChanged: (_) => _clearFieldError('lastName'),
                            ),
                            const SizedBox(height: 14),
                            _UnderlinedField(
                              label: 'E-mail*',
                              errorText: _fieldErrors['email'],
                              onChanged: (_) => _clearFieldError('email'),
                              controller: _email,
                              readOnly: !_editing,
                              keyboardType: TextInputType.emailAddress,
                              autofillHints: const [AutofillHints.email],
                              textInputAction: TextInputAction.next,
                              validator: ProfileValidator.validateEmail,
                            ),
                            const SizedBox(height: 14),
                            _UnderlinedField(
                              label: 'Mobile Number',
                              controller: _phone,
                              readOnly: true,
                              validator: (_) => null,
                            ),
                            const SizedBox(height: 14),
                            _UnderlinedField(
                              label: 'Address*',
                              errorText: _fieldErrors['address'],
                              onChanged: (_) => _clearFieldError('address'),
                              controller: _address,
                              readOnly: !_editing,
                              textCapitalization: TextCapitalization.words,
                              keyboardType: TextInputType.streetAddress,
                              autofillHints: const [
                                AutofillHints.fullStreetAddress,
                              ],
                              textInputAction: TextInputAction.done,
                              validator: ProfileValidator.validateAddress,
                            ),
                            const SizedBox(height: 14),
                            _OptionDropdown(
                              hint: 'Select Your Mother Tongue',
                              value: _motherTongue,
                              options: {
                                ...ProfileSetupPage.motherTongues,
                                ?_motherTongue,
                              }.toList(),
                              validator: ProfileValidator.validateMotherTongue,
                              errorText: _fieldErrors['motherTongue'],
                              enabled: _editing,
                              onChanged: (value) => setState(() {
                                _motherTongue = value;
                                _fieldErrors.remove('motherTongue');
                              }),
                            ),
                            const SizedBox(height: 10),
                            _OptionDropdown(
                              hint: 'Select Your Occupation',
                              value: _occupation,
                              options: {
                                ...ProfileSetupPage.occupations,
                                ?_occupation,
                              }.toList(),
                              validator: ProfileValidator.validateOccupation,
                              errorText: _fieldErrors['occupation'],
                              enabled: _editing,
                              onChanged: (value) => setState(() {
                                _occupation = value;
                                _fieldErrors.remove('occupation');
                              }),
                            ),
                            const SizedBox(height: 24),
                            if (_submitError case final message?)
                              Text(
                                message,
                                style: const TextStyle(color: TColors.vividRed),
                              ),
                            Center(
                              child: _editing
                                  ? AuthPrimaryButton(
                                      label: widget.viewMode
                                          ? 'Update'
                                          : 'Submit',
                                      loading: _saving,
                                      onPressed: _submit,
                                    )
                                  : AuthPrimaryButton(
                                      label: 'Edit',
                                      onPressed: () =>
                                          setState(() => _editing = true),
                                    ),
                            ),
                            if (widget.viewMode && !_editing) ...[
                              const SizedBox(height: 16),
                              TextButton(
                                onPressed: _deletingAccount
                                    ? null
                                    : _deleteAccount,
                                child: Text(
                                  _deletingAccount
                                      ? 'Deleting account…'
                                      : 'Delete account',
                                  style: const TextStyle(
                                    color: Color(0xFF777777),
                                    fontSize: 14,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                if (_deleteProcessing)
                  Positioned.fill(
                    child: AbsorbPointer(
                      child: ColoredBox(
                        color: const Color(0x66000000),
                        child: Center(
                          child: Material(
                            color: TColors.pureWhite,
                            borderRadius: BorderRadius.circular(16),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 24,
                                vertical: 20,
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const CircularProgressIndicator(
                                    color: TColors.vividRed,
                                  ),
                                  const SizedBox(height: 16),
                                  Text(
                                    'Verifying phone and deleting account…',
                                    style: Theme.of(
                                      context,
                                    ).textTheme.bodyMedium,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}

class _DeleteAccountVerificationSheet extends StatefulWidget {
  final String registeredPhone;
  final _DeleteCodeSender sendCode;
  final String Function(FirebaseAuthException) authErrorMessage;

  const _DeleteAccountVerificationSheet({
    required this.registeredPhone,
    required this.sendCode,
    required this.authErrorMessage,
  });

  @override
  State<_DeleteAccountVerificationSheet> createState() =>
      _DeleteAccountVerificationSheetState();
}

class _DeleteAccountVerificationSheetState
    extends State<_DeleteAccountVerificationSheet> {
  final _phoneController = TextEditingController();
  final _codeController = TextEditingController();
  final SmsAutofillService _smsAutofill = SmsAutofillService.shared;
  StreamSubscription<String>? _smsConsentSub;
  var _otpStep = false;
  var _sendingCode = false;
  String? _verificationId;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _smsConsentSub = _smsAutofill.otpStream.listen(_handleAutoCode);
  }

  void _handleAutoCode(String code) {
    if (!mounted || !_otpStep) return;
    _smsAutofill.clearPendingOtp();
    _codeController.text = code;
    if (code.length == 6 && _verificationId != null) {
      _submitCode();
    }
  }

  String _normalize(String value) {
    return _normalizeIndianPhone(value);
  }

  Future<void> _requestCode() async {
    final enteredPhone = _normalize(_phoneController.text.trim());
    if (enteredPhone.length != 10 ||
        enteredPhone != _normalize(widget.registeredPhone)) {
      setState(() {
        _errorMessage = 'Enter the mobile number registered to this account.';
      });
      return;
    }

    setState(() {
      _sendingCode = true;
      _errorMessage = null;
    });
    try {
      _smsAutofill.clearPendingOtp();
      await _smsAutofill.startListening();
      final challenge = await widget.sendCode('+91$enteredPhone');
      if (!mounted) return;
      if (challenge.credential case final credential?) {
        unawaited(_smsAutofill.stopListening());
        Navigator.pop(context, credential);
        return;
      }
      setState(() {
        _verificationId = challenge.verificationId;
        _otpStep = true;
        _sendingCode = false;
      });
      if (_smsAutofill.consumePendingOtp() case final pendingCode?) {
        _handleAutoCode(pendingCode);
      } else {
        unawaited(_smsAutofill.ensureListening());
      }
    } on FirebaseAuthException catch (error) {
      unawaited(_smsAutofill.stopListening());
      if (!mounted) return;
      setState(() {
        _sendingCode = false;
        _errorMessage = widget.authErrorMessage(error);
      });
    } catch (_) {
      unawaited(_smsAutofill.stopListening());
      if (!mounted) return;
      setState(() {
        _sendingCode = false;
        _errorMessage = 'Could not send the code. Please try again.';
      });
    }
  }

  void _submitCode() {
    final code = _codeController.text.trim();
    if (code.length != 6 || _verificationId == null) {
      setState(() => _errorMessage = 'Enter the 6-digit SMS code.');
      return;
    }
    Navigator.pop(
      context,
      PhoneAuthProvider.credential(
        verificationId: _verificationId!,
        smsCode: code,
      ),
    );
  }

  @override
  void dispose() {
    _smsConsentSub?.cancel();
    unawaited(_smsAutofill.dispose());
    _phoneController.dispose();
    _codeController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return SingleChildScrollView(
      child: Padding(
        padding: EdgeInsets.fromLTRB(24, 12, 24, 24 + bottomInset),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Align(
              alignment: Alignment.centerRight,
              child: IconButton(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close),
              ),
            ),
            Text(
              _otpStep
                  ? 'Verify your phone number'
                  : 'Are you sure you want to delete your account?',
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: TColors.pureBlack,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              _otpStep
                  ? 'Enter the OTP sent to +91 ${_normalize(widget.registeredPhone)}.'
                  : 'Your Firebase sign-in and local profile data will be deleted. '
                        'Enter your registered mobile number to proceed.',
              style: const TextStyle(
                fontSize: 13,
                height: 1.4,
                color: Color(0xFF777777),
              ),
            ),
            const SizedBox(height: 20),
            if (_otpStep)
              TextField(
                controller: _codeController,
                autofocus: true,
                keyboardType: TextInputType.number,
                autofillHints: const [AutofillHints.oneTimeCode],
                maxLength: 6,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(
                  labelText: 'Enter OTP',
                  labelStyle: TextStyle(fontSize: 13),
                  border: UnderlineInputBorder(),
                ),
              )
            else
              TextField(
                controller: _phoneController,
                autofocus: true,
                keyboardType: TextInputType.phone,
                maxLength: 10,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(
                  prefixText: '+91  ',
                  labelText: 'Registered mobile number',
                  labelStyle: TextStyle(fontSize: 13),
                  border: UnderlineInputBorder(),
                ),
              ),
            if (_errorMessage != null) ...[
              const SizedBox(height: 8),
              Text(
                _errorMessage!,
                style: const TextStyle(color: TColors.vividRed, fontSize: 12),
              ),
            ],
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _sendingCode
                  ? null
                  : _otpStep
                  ? _submitCode
                  : _requestCode,
              style: FilledButton.styleFrom(
                backgroundColor: TColors.vividRed,
                padding: const EdgeInsets.symmetric(vertical: 12),
              ),
              child: _sendingCode
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: TColors.pureWhite,
                      ),
                    )
                  : Text(
                      _otpStep ? 'Verify and delete' : 'Continue',
                      style: const TextStyle(fontSize: 14),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ProfilePhoto extends StatelessWidget {
  final File? photo;
  final String? photoUrl;
  final VoidCallback onTap;

  const _ProfilePhoto({
    required this.photo,
    this.photoUrl,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 140,
        height: 140,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: const Color(0xFFF5F5F5),
          border: Border.all(color: const Color(0xFFEDEDED), width: 2),
          boxShadow: const [
            BoxShadow(
              color: Color(0x14000000),
              blurRadius: 12,
              offset: Offset(0, 4),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: photo != null
            ? Image.file(photo!, fit: BoxFit.cover)
            : (photoUrl != null && photoUrl!.isNotEmpty
                  ? CachedNetworkImage(
                      imageUrl: photoUrl!,
                      fit: BoxFit.cover,
                      placeholder: (_, _) => const Center(
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Color(0xFFD0232A),
                        ),
                      ),
                      errorWidget: (_, _, _) => const Icon(
                        Iconsax.user,
                        size: 56,
                        color: Color(0xFF9E9E9E),
                      ),
                    )
                  : const Icon(
                      Iconsax.user,
                      size: 56,
                      color: Color(0xFF9E9E9E),
                    )),
      ),
    );
  }
}

class _UnderlinedField extends StatelessWidget {
  final String label;
  final TextEditingController controller;
  final String? Function(String?) validator;
  final String? errorText;
  final ValueChanged<String>? onChanged;
  final TextInputType? keyboardType;
  final TextCapitalization textCapitalization;
  final Iterable<String>? autofillHints;
  final TextInputAction textInputAction;
  final bool readOnly;

  const _UnderlinedField({
    required this.label,
    required this.controller,
    required this.validator,
    this.errorText,
    this.onChanged,
    this.readOnly = false,
    this.keyboardType,
    this.textCapitalization = TextCapitalization.none,
    this.autofillHints,
    this.textInputAction = TextInputAction.next,
  });

  static const _line = UnderlineInputBorder(
    borderSide: BorderSide(color: Color(0xFF555555)),
  );

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: Color(0xFF555555),
          ),
        ),
        TextFormField(
          controller: controller,
          onChanged: onChanged,
          validator: validator,
          readOnly: readOnly,
          enableInteractiveSelection: !readOnly,
          keyboardType: keyboardType,
          textCapitalization: textCapitalization,
          autofillHints: autofillHints,
          textInputAction: textInputAction,
          style: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: TColors.pureBlack,
          ),
          forceErrorText: errorText,
          decoration: const InputDecoration(
            isDense: true,
            filled: false,
            contentPadding: EdgeInsets.fromLTRB(0, 6, 0, 6),
            border: _line,
            enabledBorder: _line,
            focusedBorder: UnderlineInputBorder(
              borderSide: BorderSide(color: TColors.pureBlack, width: 1.5),
            ),
            errorBorder: UnderlineInputBorder(
              borderSide: BorderSide(color: TColors.vividRed),
            ),
            focusedErrorBorder: UnderlineInputBorder(
              borderSide: BorderSide(color: TColors.vividRed, width: 1.5),
            ),
          ),
        ),
      ],
    );
  }
}

class _OptionDropdown extends StatelessWidget {
  final String hint;
  final String? value;
  final List<String> options;
  final ValueChanged<String?> onChanged;
  final bool enabled;
  final String? Function(String?) validator;
  final String? errorText;

  const _OptionDropdown({
    required this.hint,
    required this.value,
    required this.options,
    required this.onChanged,
    this.enabled = true,
    required this.validator,
    this.errorText,
  });

  static final _box = OutlineInputBorder(
    borderRadius: BorderRadius.circular(10),
    borderSide: const BorderSide(color: Color(0xFFE3E3E3)),
  );

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      ignoring: !enabled,
      child: DropdownButtonFormField<String>(
        // initialValue is only read once; the key rebuilds it when the saved
        // profile loads or the value changes.
        key: ValueKey(value),
        initialValue: value,
        validator: validator,
        forceErrorText: errorText,
        isExpanded: true,
        isDense: true,
        icon: enabled
            ? const Icon(Icons.keyboard_arrow_down_rounded, size: 22)
            : const SizedBox.shrink(),
        dropdownColor: TColors.pureWhite,
        borderRadius: BorderRadius.circular(10),
        hint: Text(
          hint,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: Color(0xFF333333),
          ),
        ),
        style: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: TColors.pureBlack,
        ),
        decoration: InputDecoration(
          isDense: true,
          filled: true,
          fillColor: const Color(0xFFFCFCFC),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 9,
          ),
          border: _box,
          enabledBorder: _box,
          focusedBorder: _box,
        ),
        items: options
            .map((o) => DropdownMenuItem(value: o, child: Text(o)))
            .toList(),
        onChanged: onChanged,
      ),
    );
  }
}

/// Name and mobile number under the photo on the read-only profile.
class _NameHeader extends StatelessWidget {
  final String name;
  final String? phone;

  const _NameHeader({required this.name, required this.phone});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(
          name.isEmpty ? 'Your Name' : name,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: TColors.pureBlack,
          ),
        ),
        if (phone != null && phone!.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(
            phone!,
            style: const TextStyle(fontSize: 13, color: Color(0xFF555555)),
          ),
        ],
      ],
    );
  }
}
