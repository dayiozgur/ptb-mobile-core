import '../localization/translate_or.dart';

/// Form doğrulama yardımcıları
///
/// Form alanları için standart doğrulama fonksiyonları.
/// TextFormField validator parametresiyle kullanılabilir.
class Validators {
  Validators._();

  // ============================================
  // EMAIL
  // ============================================

  /// Email doğrulama (doğrudan validator olarak kullanılabilir)
  static String? emailValidator(String? value) {
    if (value == null || value.isEmpty) {
      return tOr(
          'mobile.validation.email_required', 'Email address is required');
    }

    final emailRegex = RegExp(
      r'^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$',
    );

    if (!emailRegex.hasMatch(value)) {
      return tOr(
          'mobile.validation.email_invalid', 'Enter a valid email address');
    }

    return null;
  }

  /// Email doğrulama (factory - özel mesaj ile)
  static String? Function(String?) email([String? errorMessage]) {
    return (String? value) {
      if (value == null || value.isEmpty) {
        return errorMessage ??
            tOr('mobile.validation.email_required',
                'Email address is required');
      }

      final emailRegex = RegExp(
        r'^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$',
      );

      if (!emailRegex.hasMatch(value)) {
        return errorMessage ??
            tOr('mobile.validation.email_invalid',
                'Enter a valid email address');
      }

      return null;
    };
  }

  // ============================================
  // PASSWORD
  // ============================================

  /// Şifre doğrulama (factory - validator fonksiyonu döndürür)
  ///
  /// [minLength] - Minimum karakter sayısı (varsayılan: 8)
  /// [requireNumber] - Rakam gerekli mi (varsayılan: true)
  /// [requireSpecialChar] - Özel karakter gerekli mi (varsayılan: true)
  /// [requireUppercase] - Büyük harf gerekli mi (varsayılan: true)
  /// [requireLowercase] - Küçük harf gerekli mi (varsayılan: true)
  static String? Function(String?) password({
    int minLength = 8,
    bool requireNumber = true,
    bool requireSpecialChar = true,
    bool requireUppercase = true,
    bool requireLowercase = true,
  }) {
    return (String? value) {
      if (value == null || value.isEmpty) {
        return tOr(
            'mobile.validation.password_required', 'Password is required');
      }

      if (value.length < minLength) {
        return tOr('mobile.validation.password_min_length',
            'Password must be at least {{n}} characters',
            params: {'n': minLength});
      }

      if (requireNumber && !RegExp(r'[0-9]').hasMatch(value)) {
        return tOr('mobile.validation.password_digit',
            'Password must contain at least one digit');
      }

      if (requireSpecialChar &&
          !RegExp(r'[!@#$%^&*(),.?":{}|<>]').hasMatch(value)) {
        return tOr('mobile.validation.password_special',
            'Password must contain at least one special character');
      }

      if (requireUppercase && !RegExp(r'[A-Z]').hasMatch(value)) {
        return tOr('mobile.validation.password_upper',
            'Password must contain at least one uppercase letter');
      }

      if (requireLowercase && !RegExp(r'[a-z]').hasMatch(value)) {
        return tOr('mobile.validation.password_lower',
            'Password must contain at least one lowercase letter');
      }

      return null;
    };
  }

  /// Basit şifre doğrulama (sadece minimum uzunluk)
  static String? Function(String?) passwordSimple({int minLength = 6}) {
    return (String? value) {
      if (value == null || value.isEmpty) {
        return tOr(
            'mobile.validation.password_required', 'Password is required');
      }

      if (value.length < minLength) {
        return tOr('mobile.validation.password_min_length',
            'Password must be at least {{n}} characters',
            params: {'n': minLength});
      }

      return null;
    };
  }

  /// Şifre eşleştirme doğrulama
  static String? Function(String?) passwordMatch(String password) {
    return (String? value) {
      if (value == null || value.isEmpty) {
        return tOr('mobile.validation.password_confirm_required',
            'Please repeat the password');
      }

      if (value != password) {
        return tOr(
            'mobile.validation.password_mismatch', 'Passwords do not match');
      }

      return null;
    };
  }

  // ============================================
  // REQUIRED
  // ============================================

  /// Zorunlu alan doğrulama (factory - validator fonksiyonu döndürür)
  static String? Function(String?) required([String? errorMessage]) {
    return (String? value) {
      if (value == null || value.trim().isEmpty) {
        return errorMessage ??
            tOr('mobile.validation.field_required', 'This field is required');
      }
      return null;
    };
  }

  /// Zorunlu alan doğrulama (doğrudan kullanım)
  static String? requiredField(String? value, {String? fieldName}) {
    if (value == null || value.trim().isEmpty) {
      return fieldName != null
          ? tOr('mobile.validation.named_required', '{{name}} is required',
              params: {'name': fieldName})
          : tOr('mobile.validation.field_required', 'This field is required');
    }
    return null;
  }

  // ============================================
  // LENGTH
  // ============================================

  /// Minimum uzunluk doğrulama
  static String? Function(String?) minLength(int length, {String? fieldName}) {
    return (String? value) {
      if (value == null || value.isEmpty) {
        return null; // required ile birlikte kullanılmalı
      }

      if (value.length < length) {
        final name =
            fieldName ?? tOr('mobile.validation.this_field', 'This field');
        return tOr('mobile.validation.named_min_length',
            '{{name}} must be at least {{n}} characters',
            params: {'name': name, 'n': length});
      }

      return null;
    };
  }

  /// Maksimum uzunluk doğrulama
  static String? Function(String?) maxLength(int length, {String? fieldName}) {
    return (String? value) {
      if (value == null || value.isEmpty) {
        return null;
      }

      if (value.length > length) {
        final name =
            fieldName ?? tOr('mobile.validation.this_field', 'This field');
        return tOr('mobile.validation.named_max_length',
            '{{name}} can be at most {{n}} characters',
            params: {'name': name, 'n': length});
      }

      return null;
    };
  }

  /// Uzunluk aralığı doğrulama
  static String? Function(String?) lengthRange(
    int min,
    int max, {
    String? fieldName,
  }) {
    return (String? value) {
      if (value == null || value.isEmpty) {
        return null;
      }

      final name =
          fieldName ?? tOr('mobile.validation.this_field', 'This field');

      if (value.length < min) {
        return tOr('mobile.validation.named_min_length',
            '{{name}} must be at least {{n}} characters',
            params: {'name': name, 'n': min});
      }

      if (value.length > max) {
        return '$name en fazla $max karakter olabilir';
      }

      return null;
    };
  }

  // ============================================
  // PHONE
  // ============================================

  /// Telefon numarası doğrulama (Türkiye formatı)
  static String? phone(String? value) {
    if (value == null || value.isEmpty) {
      return tOr(
          'mobile.validation.phone_required', 'Phone number is required');
    }

    // Sadece rakamları al
    final digits = value.replaceAll(RegExp(r'[^0-9]'), '');

    // Türkiye telefon numarası: 10 veya 11 haneli
    if (digits.length < 10 || digits.length > 11) {
      return tOr(
          'mobile.validation.phone_invalid', 'Enter a valid phone number');
    }

    return null;
  }

  /// Uluslararası telefon numarası doğrulama
  static String? phoneInternational(String? value) {
    if (value == null || value.isEmpty) {
      return tOr(
          'mobile.validation.phone_required', 'Phone number is required');
    }

    final phoneRegex = RegExp(r'^\+?[1-9]\d{6,14}$');
    final digits = value.replaceAll(RegExp(r'[^0-9+]'), '');

    if (!phoneRegex.hasMatch(digits)) {
      return tOr(
          'mobile.validation.phone_invalid', 'Enter a valid phone number');
    }

    return null;
  }

  // ============================================
  // URL
  // ============================================

  /// URL doğrulama
  static String? url(String? value) {
    if (value == null || value.isEmpty) {
      return tOr('mobile.validation.url_required', 'URL is required');
    }

    final urlRegex = RegExp(
      r'^https?:\/\/(www\.)?[-a-zA-Z0-9@:%._\+~#=]{1,256}\.[a-zA-Z0-9()]{1,6}\b([-a-zA-Z0-9()@:%_\+.~#?&//=]*)$',
    );

    if (!urlRegex.hasMatch(value)) {
      return tOr('mobile.validation.url_invalid', 'Enter a valid URL');
    }

    return null;
  }

  // ============================================
  // NUMERIC
  // ============================================

  /// Sayı doğrulama
  static String? numeric(String? value, {String? fieldName}) {
    if (value == null || value.isEmpty) {
      return null;
    }

    if (double.tryParse(value) == null) {
      final name =
          fieldName ?? tOr('mobile.validation.this_field', 'This field');
      return tOr('mobile.validation.named_number', '{{name}} must be a number',
          params: {'name': name});
    }

    return null;
  }

  /// Tam sayı doğrulama
  static String? integer(String? value, {String? fieldName}) {
    if (value == null || value.isEmpty) {
      return null;
    }

    if (int.tryParse(value) == null) {
      final name =
          fieldName ?? tOr('mobile.validation.this_field', 'This field');
      return tOr(
          'mobile.validation.named_integer', '{{name}} must be a whole number',
          params: {'name': name});
    }

    return null;
  }

  /// Minimum değer doğrulama
  static String? Function(String?) minValue(num min, {String? fieldName}) {
    return (String? value) {
      if (value == null || value.isEmpty) {
        return null;
      }

      final number = num.tryParse(value);
      if (number == null) {
        return tOr('mobile.validation.number_invalid', 'Enter a valid number');
      }

      if (number < min) {
        final name = fieldName ?? tOr('mobile.validation.value', 'Value');
        return tOr('mobile.validation.named_min_value',
            '{{name}} must be at least {{n}}',
            params: {'name': name, 'n': min});
      }

      return null;
    };
  }

  /// Maksimum değer doğrulama
  static String? Function(String?) maxValue(num max, {String? fieldName}) {
    return (String? value) {
      if (value == null || value.isEmpty) {
        return null;
      }

      final number = num.tryParse(value);
      if (number == null) {
        return tOr('mobile.validation.number_invalid', 'Enter a valid number');
      }

      if (number > max) {
        final name = fieldName ?? tOr('mobile.validation.value', 'Value');
        return tOr('mobile.validation.named_max_value',
            '{{name}} can be at most {{n}}',
            params: {'name': name, 'n': max});
      }

      return null;
    };
  }

  // ============================================
  // CUSTOM
  // ============================================

  /// Regex ile özel doğrulama
  static String? Function(String?) regex(
    String pattern, {
    String? errorMessage,
  }) {
    return (String? value) {
      if (value == null || value.isEmpty) {
        return null;
      }

      if (!RegExp(pattern).hasMatch(value)) {
        return errorMessage ??
            tOr('mobile.validation.format_invalid', 'Invalid format');
      }

      return null;
    };
  }

  /// Birden fazla validator birleştirme
  static String? Function(String?) combine(
    List<String? Function(String?)> validators,
  ) {
    return (String? value) {
      for (final validator in validators) {
        final error = validator(value);
        if (error != null) {
          return error;
        }
      }
      return null;
    };
  }
}
