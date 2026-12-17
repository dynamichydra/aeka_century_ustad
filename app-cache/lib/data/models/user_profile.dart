import 'dart:io';

import 'package:century_ai/db/models/user_profile_data.dart';
import 'package:dio/dio.dart';

/// User profile returned by `GET /profile` and `PUT /profile`.
class UserProfile {
  final String firstName;
  final String lastName;
  final String email;
  final String address;
  final String motherTongue;
  final String occupation;
  final String phoneNumber;

  const UserProfile({
    this.firstName = '',
    this.lastName = '',
    this.email = '',
    this.address = '',
    this.motherTongue = '',
    this.occupation = '',
    this.phoneNumber = '',
  });

  static const editableKeys = <String>[
    'firstName',
    'lastName',
    'email',
    'address',
    'motherTongue',
    'occupation',
  ];

  /// Parses either the `{ "SUCCESS": true, "MESSAGE": { ... } }` envelope or
  /// the inner `MESSAGE` object directly.
  factory UserProfile.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> data;
    if (json.containsKey('MESSAGE') || json.containsKey('SUCCESS')) {
      if (json['SUCCESS'] != true || json['MESSAGE'] is! Map) {
        throw const FormatException('Invalid profile response envelope.');
      }
      data = Map<String, dynamic>.from(json['MESSAGE'] as Map);
    } else {
      data = json;
    }

    String readString(String key) {
      final raw = data[key];
      if (raw == null) return '';
      return raw.toString().trim();
    }

    return UserProfile(
      firstName: readString('firstName'),
      lastName: readString('lastName'),
      email: readString('email'),
      address: readString('address'),
      motherTongue: readString('motherTongue'),
      occupation: readString('occupation'),
      phoneNumber: readString('phoneNumber'),
    );
  }

  /// True when all 6 editable profile fields are non-empty.
  bool get isComplete =>
      firstName.trim().isNotEmpty &&
      lastName.trim().isNotEmpty &&
      email.trim().isNotEmpty &&
      address.trim().isNotEmpty &&
      motherTongue.trim().isNotEmpty &&
      occupation.trim().isNotEmpty;

  /// Builds a strict `PUT /profile` payload.
  ///
  /// Never includes `phoneNumber` or empty/whitespace-only values. When
  /// [previous] is supplied, only fields whose trimmed value changed are
  /// included (partial update).
  Map<String, dynamic> toUpdateJson({UserProfile? previous}) {
    final payload = <String, dynamic>{};

    void addIfEligible(String key, String value, String? priorValue) {
      final trimmed = value.trim();
      if (trimmed.isEmpty) return;
      if (previous != null && trimmed == (priorValue ?? '').trim()) return;
      payload[key] = trimmed;
    }

    addIfEligible('firstName', firstName, previous?.firstName);
    addIfEligible('lastName', lastName, previous?.lastName);
    addIfEligible('email', email, previous?.email);
    addIfEligible('address', address, previous?.address);
    addIfEligible('motherTongue', motherTongue, previous?.motherTongue);
    addIfEligible('occupation', occupation, previous?.occupation);

    return payload;
  }

  UserProfileData toUserProfileData({
    required String uid,
    String? photoFileName,
    DateTime? updatedAt,
  }) {
    String? nonEmpty(String value) {
      final trimmed = value.trim();
      return trimmed.isEmpty ? null : trimmed;
    }

    return UserProfileData(
      uid: uid,
      phoneNumber: nonEmpty(phoneNumber),
      firstName: firstName.trim(),
      lastName: lastName.trim(),
      email: email.trim(),
      address: nonEmpty(address),
      motherTongue: nonEmpty(motherTongue),
      occupation: nonEmpty(occupation),
      photoFileName: photoFileName,
      updatedAt: updatedAt ?? DateTime.now(),
    );
  }

  UserProfile copyWith({
    String? firstName,
    String? lastName,
    String? email,
    String? address,
    String? motherTongue,
    String? occupation,
    String? phoneNumber,
  }) {
    return UserProfile(
      firstName: firstName ?? this.firstName,
      lastName: lastName ?? this.lastName,
      email: email ?? this.email,
      address: address ?? this.address,
      motherTongue: motherTongue ?? this.motherTongue,
      occupation: occupation ?? this.occupation,
      phoneNumber: phoneNumber ?? this.phoneNumber,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is UserProfile &&
          runtimeType == other.runtimeType &&
          firstName == other.firstName &&
          lastName == other.lastName &&
          email == other.email &&
          address == other.address &&
          motherTongue == other.motherTongue &&
          occupation == other.occupation &&
          phoneNumber == other.phoneNumber;

  @override
  int get hashCode => Object.hash(
    firstName,
    lastName,
    email,
    address,
    motherTongue,
    occupation,
    phoneNumber,
  );
}

/// Client-side validators matching the live `/profile` backend constraints.
abstract final class ProfileValidator {
  static const int maxFirstNameLength = 100;
  static const int maxLastNameLength = 100;
  static const int minEmailLength = 3;
  static const int maxEmailLength = 254;
  static const int maxAddressLength = 500;
  static const int maxMotherTongueLength = 100;
  static const int maxOccupationLength = 120;

  static final RegExp _emailPattern = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');

  static String? validateRequiredText(
    String? input, {
    required int maxLength,
  }) {
    final value = input?.trim() ?? '';
    if (value.isEmpty) return 'This field is required';
    if (value.runes.length > maxLength) {
      return 'Use $maxLength characters or fewer';
    }
    return null;
  }

  static String? validateFirstName(String? input) =>
      validateRequiredText(input, maxLength: maxFirstNameLength);

  static String? validateLastName(String? input) =>
      validateRequiredText(input, maxLength: maxLastNameLength);

  static String? validateEmail(String? input) {
    final value = input?.trim() ?? '';
    if (value.isEmpty) return 'This field is required';
    if (value.runes.length > maxEmailLength) {
      return 'Use $maxEmailLength characters or fewer';
    }
    if (value.runes.length < minEmailLength || !_emailPattern.hasMatch(value)) {
      return 'Please enter a valid email';
    }
    return null;
  }

  static String? validateAddress(String? input) =>
      validateRequiredText(input, maxLength: maxAddressLength);

  static String? validateMotherTongue(String? input) =>
      validateRequiredText(input, maxLength: maxMotherTongueLength);

  static String? validateOccupation(String? input) =>
      validateRequiredText(input, maxLength: maxOccupationLength);

  /// Validates every key present in a `PUT /profile` payload.
  static Map<String, String> validatePayload(Map<String, dynamic> payload) {
    final errors = <String, String>{};
    for (final entry in payload.entries) {
      final raw = entry.value?.toString();
      final error = switch (entry.key) {
        'firstName' => validateFirstName(raw),
        'lastName' => validateLastName(raw),
        'email' => validateEmail(raw),
        'address' => validateAddress(raw),
        'motherTongue' => validateMotherTongue(raw),
        'occupation' => validateOccupation(raw),
        _ => 'Unexpected field "${entry.key}" is not allowed.',
      };
      if (error != null) errors[entry.key] = error;
    }
    return errors;
  }
}

/// Typed exception for `/profile` API failures (`401`, `422`, network, format).
class ProfileApiException implements Exception {
  final String message;
  final int? statusCode;
  final String? code;
  final bool isUnauthorized;
  final bool isNetworkError;
  final Map<String, String> fieldErrors;

  const ProfileApiException({
    required this.message,
    this.statusCode,
    this.code,
    this.isUnauthorized = false,
    this.isNetworkError = false,
    this.fieldErrors = const {},
  });

  factory ProfileApiException.fromDioException(
    DioException error, {
    required String fallbackMessage,
  }) {
    final statusCode = error.response?.statusCode;
    if (statusCode == 401 ||
        (error.response == null &&
            error.message == 'Could not verify the signed-in account.')) {
      return const ProfileApiException(
        message: 'Your session expired. Please sign in again.',
        statusCode: 401,
        isUnauthorized: true,
      );
    }

    if (statusCode == 403) {
      final body = error.response?.data;
      final detail = body is Map ? body['detail']?.toString().trim() : null;
      final code = body is Map
          ? (body['code'] ?? body['reason'])?.toString().trim()
          : null;
      return ProfileApiException(
        message: (detail != null && detail.isNotEmpty)
            ? detail
            : 'Access denied.',
        statusCode: 403,
        code: (code != null && code.isNotEmpty) ? code : null,
      );
    }

    if (statusCode == 422) {
      return ProfileApiException._from422(error.response?.data);
    }

    final isNetwork =
        error.type == DioExceptionType.connectionTimeout ||
        error.type == DioExceptionType.sendTimeout ||
        error.type == DioExceptionType.receiveTimeout ||
        error.type == DioExceptionType.connectionError ||
        error.error is SocketException;

    if (isNetwork) {
      return const ProfileApiException(
        message: 'Network error. Please check your internet connection.',
        isNetworkError: true,
      );
    }

    return ProfileApiException(
      message: fallbackMessage,
      statusCode: statusCode,
    );
  }

  factory ProfileApiException._from422(dynamic body) {
    final fieldErrors = <String, String>{};
    String? summary;

    if (body is Map) {
      final detail = body['detail'];
      if (detail is List) {
        final messages = <String>[];
        for (final item in detail) {
          if (item is! Map) continue;
          final rawMsg = item['msg']?.toString().trim();
          if (rawMsg == null || rawMsg.isEmpty) continue;
          final friendly = _friendlyValidationMessage(rawMsg);
          final loc = item['loc'];
          String? field;
          if (loc is List && loc.isNotEmpty) {
            final last = loc.last.toString();
            if (last != 'body') field = last;
          }
          if (field != null && UserProfile.editableKeys.contains(field)) {
            fieldErrors[field] = friendly;
          }
          if (!messages.contains(friendly)) {
            messages.add(friendly);
          }
        }
        if (messages.isNotEmpty) {
          summary = messages.length == 1
              ? messages.first
              : 'Check the profile fields and try again.';
        }
      } else if (detail is String && detail.trim().isNotEmpty) {
        summary = _friendlyValidationMessage(detail.trim());
      } else if (body['MESSAGE'] is String &&
          (body['MESSAGE'] as String).trim().isNotEmpty) {
        summary = (body['MESSAGE'] as String).trim();
      }
    }

    return ProfileApiException(
      message: summary ?? 'Check the profile fields and try again.',
      statusCode: 422,
      fieldErrors: Map.unmodifiable(fieldErrors),
    );
  }

  static String _friendlyValidationMessage(String raw) {
    var cleaned = raw.replaceFirst(RegExp(r'^Value error,\s*'), '').trim();
    final lower = cleaned.toLowerCase();
    if (lower.contains('at least 1 character')) {
      return 'This field is required';
    }
    if (lower.contains('valid email') || lower.contains('email address')) {
      return 'Please enter a valid email';
    }
    if (lower.contains('extra inputs are not permitted')) {
      return 'Unsupported profile field submitted.';
    }
    return cleaned;
  }

  @override
  String toString() => message;
}
