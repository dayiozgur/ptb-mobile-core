import '../localization/translate_or.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Authentication sonuç durumları
enum AuthStatus {
  /// Kimlik doğrulaması başarılı
  authenticated,

  /// Kimlik doğrulaması başarısız
  unauthenticated,

  /// Oturum süresi dolmuş
  sessionExpired,

  /// Email doğrulaması bekliyor
  emailVerificationPending,

  /// İlk giriş - şifre değişikliği gerekli
  passwordChangeRequired,

  /// Hesap kilitli
  accountLocked,

  /// Bilinmeyen hata
  error,
}

/// Authentication sonucu
///
/// Kimlik doğrulama işlemlerinin sonucunu temsil eder.
///
/// Örnek kullanım:
/// ```dart
/// final result = await authService.signIn(email, password);
/// result.when(
///   success: (user) => navigateToHome(),
///   failure: (error) => showError(error.message),
/// );
/// ```
class AuthResult {
  /// Başarı durumu
  final bool isSuccess;

  /// Auth durumu
  final AuthStatus status;

  /// Kullanıcı (başarılı ise)
  final User? user;

  /// Session (başarılı ise)
  final Session? session;

  /// Hata (başarısız ise)
  final AuthError? error;

  const AuthResult._({
    required this.isSuccess,
    required this.status,
    this.user,
    this.session,
    this.error,
  });

  /// Başarılı authentication
  factory AuthResult.success({
    required User user,
    required Session session,
  }) {
    return AuthResult._(
      isSuccess: true,
      status: AuthStatus.authenticated,
      user: user,
      session: session,
    );
  }

  /// Başarısız authentication
  factory AuthResult.failure(AuthError error) {
    return AuthResult._(
      isSuccess: false,
      status: error.status,
      error: error,
    );
  }

  /// Email doğrulaması bekliyor
  factory AuthResult.emailVerificationPending() {
    return const AuthResult._(
      isSuccess: false,
      status: AuthStatus.emailVerificationPending,
    );
  }

  /// Şifre değişikliği gerekli
  factory AuthResult.passwordChangeRequired(User user) {
    return AuthResult._(
      isSuccess: false,
      status: AuthStatus.passwordChangeRequired,
      user: user,
    );
  }

  /// Pattern matching
  T when<T>({
    required T Function(User user, Session session) success,
    required T Function(AuthError? error) failure,
  }) {
    if (isSuccess && user != null && session != null) {
      return success(user!, session!);
    }
    return failure(error);
  }

  /// Optional pattern matching
  T? whenOrNull<T>({
    T Function(User user, Session session)? success,
    T Function(AuthError? error)? failure,
  }) {
    if (isSuccess && user != null && session != null) {
      return success?.call(user!, session!);
    }
    return failure?.call(error);
  }

  /// Map success
  AuthResult mapSuccess(User Function(User user) mapper) {
    if (isSuccess && user != null && session != null) {
      return AuthResult._(
        isSuccess: true,
        status: status,
        user: mapper(user!),
        session: session,
      );
    }
    return this;
  }
}

/// Authentication hata türleri
enum AuthErrorType {
  /// Geçersiz credentials
  invalidCredentials,

  /// Kullanıcı bulunamadı
  userNotFound,

  /// Email zaten kayıtlı
  emailAlreadyInUse,

  /// Zayıf şifre
  weakPassword,

  /// Geçersiz email
  invalidEmail,

  /// Geçersiz token
  invalidToken,

  /// Token süresi dolmuş
  tokenExpired,

  /// Çok fazla deneme
  tooManyRequests,

  /// Network hatası
  networkError,

  /// Sunucu hatası
  serverError,

  /// Bilinmeyen hata
  unknown,
}

/// Authentication hatası
class AuthError {
  /// Hata türü
  final AuthErrorType type;

  /// Auth durumu
  final AuthStatus status;

  /// Hata mesajı
  final String message;

  /// Orijinal hata
  final dynamic originalError;

  const AuthError({
    required this.type,
    this.status = AuthStatus.error,
    required this.message,
    this.originalError,
  });

  /// Supabase AuthException'dan oluştur
  factory AuthError.fromSupabase(AuthException exception) {
    final type = _mapSupabaseError(exception.message);
    return AuthError(
      type: type,
      status: _mapTypeToStatus(type),
      message: _getLocalizedMessage(type, exception.message),
      originalError: exception,
    );
  }

  /// Generic exception'dan oluştur
  factory AuthError.fromException(dynamic exception) {
    return AuthError(
      type: AuthErrorType.unknown,
      status: AuthStatus.error,
      message: exception.toString(),
      originalError: exception,
    );
  }

  /// Network hatası
  factory AuthError.network() {
    return AuthError(
      type: AuthErrorType.networkError,
      status: AuthStatus.error,
      message: tOr('mobile.auth.error.network', 'No internet connection'),
    );
  }

  static AuthErrorType _mapSupabaseError(String message) {
    final lowerMessage = message.toLowerCase();

    if (lowerMessage.contains('invalid login credentials') ||
        lowerMessage.contains('invalid password') ||
        lowerMessage.contains('wrong password')) {
      return AuthErrorType.invalidCredentials;
    }

    if (lowerMessage.contains('user not found') ||
        lowerMessage.contains('no user found')) {
      return AuthErrorType.userNotFound;
    }

    if (lowerMessage.contains('email already') ||
        lowerMessage.contains('user already registered')) {
      return AuthErrorType.emailAlreadyInUse;
    }

    if (lowerMessage.contains('weak password') ||
        lowerMessage.contains('password should be')) {
      return AuthErrorType.weakPassword;
    }

    if (lowerMessage.contains('invalid email')) {
      return AuthErrorType.invalidEmail;
    }

    if (lowerMessage.contains('token') && lowerMessage.contains('invalid')) {
      return AuthErrorType.invalidToken;
    }

    if (lowerMessage.contains('token') && lowerMessage.contains('expired')) {
      return AuthErrorType.tokenExpired;
    }

    if (lowerMessage.contains('too many requests') ||
        lowerMessage.contains('rate limit')) {
      return AuthErrorType.tooManyRequests;
    }

    return AuthErrorType.unknown;
  }

  static AuthStatus _mapTypeToStatus(AuthErrorType type) {
    switch (type) {
      case AuthErrorType.tokenExpired:
        return AuthStatus.sessionExpired;
      case AuthErrorType.invalidCredentials:
      case AuthErrorType.userNotFound:
        return AuthStatus.unauthenticated;
      default:
        return AuthStatus.error;
    }
  }

  static String _getLocalizedMessage(AuthErrorType type, String original) {
    switch (type) {
      case AuthErrorType.invalidCredentials:
        return tOr('mobile.auth.error.invalid_credentials',
            'Incorrect email or password');
      case AuthErrorType.userNotFound:
        return tOr('mobile.auth.error.user_not_found', 'User not found');
      case AuthErrorType.emailAlreadyInUse:
        return tOr('mobile.auth.error.email_in_use',
            'This email address is already registered');
      case AuthErrorType.weakPassword:
        return tOr('mobile.auth.error.weak_password',
            'Password is too weak. Use at least 8 characters with upper- and lowercase letters and a digit');
      case AuthErrorType.invalidEmail:
        return tOr('mobile.auth.error.invalid_email', 'Invalid email address');
      case AuthErrorType.invalidToken:
        return tOr('mobile.auth.error.invalid_token', 'Invalid token');
      case AuthErrorType.tokenExpired:
        return tOr('mobile.auth.error.token_expired',
            'Your session has expired. Please sign in again');
      case AuthErrorType.tooManyRequests:
        return tOr('mobile.auth.error.too_many_requests',
            'Too many attempts. Please wait a moment');
      case AuthErrorType.networkError:
        return tOr('mobile.auth.error.network', 'No internet connection');
      case AuthErrorType.serverError:
        return tOr('mobile.auth.error.server', 'A server error occurred');
      case AuthErrorType.unknown:
        return original;
    }
  }

  @override
  String toString() => 'AuthError($type): $message';
}

/// Password reset sonucu
class PasswordResetResult {
  final bool isSuccess;
  final String? message;
  final AuthError? error;

  const PasswordResetResult._({
    required this.isSuccess,
    this.message,
    this.error,
  });

  factory PasswordResetResult.success({String? message}) {
    return PasswordResetResult._(
      isSuccess: true,
      message: message ??
          tOr('mobile.auth.reset_link_sent',
              'A password reset link has been sent to your email address'),
    );
  }

  factory PasswordResetResult.failure(AuthError error) {
    return PasswordResetResult._(
      isSuccess: false,
      error: error,
    );
  }
}

/// Sign out sonucu
class SignOutResult {
  final bool isSuccess;
  final AuthError? error;

  const SignOutResult._({
    required this.isSuccess,
    this.error,
  });

  factory SignOutResult.success() {
    return const SignOutResult._(isSuccess: true);
  }

  factory SignOutResult.failure(AuthError error) {
    return SignOutResult._(
      isSuccess: false,
      error: error,
    );
  }
}
