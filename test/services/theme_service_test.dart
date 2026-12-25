import 'package:flutter/material.dart' hide ThemeMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

class MockSecureStorage extends Mock implements SecureStorage {}

void main() {
  late ThemeService themeService;
  late MockSecureStorage mockStorage;

  setUp(() {
    mockStorage = MockSecureStorage();
    themeService = ThemeService(storage: mockStorage);
  });

  tearDown(() {
    themeService.dispose();
  });

  group('AppThemeMode', () {
    test('has correct values', () {
      expect(AppThemeMode.system.value, 'system');
      expect(AppThemeMode.light.value, 'light');
      expect(AppThemeMode.dark.value, 'dark');
    });

    test('has correct labels', () {
      expect(AppThemeMode.system.label, 'System');
      expect(AppThemeMode.light.label, 'Light');
      expect(AppThemeMode.dark.label, 'Dark');
    });

    // API drift: AppThemeMode.fromValue(...) was renamed to fromString(...)
    test('fromString returns correct mode', () {
      expect(AppThemeMode.fromString('system'), AppThemeMode.system);
      expect(AppThemeMode.fromString('light'), AppThemeMode.light);
      expect(AppThemeMode.fromString('dark'), AppThemeMode.dark);
    });

    test('fromString returns system for invalid value', () {
      expect(AppThemeMode.fromString('invalid'), AppThemeMode.system);
      expect(AppThemeMode.fromString(null), AppThemeMode.system);
      expect(AppThemeMode.fromString(''), AppThemeMode.system);
    });
  });

  group('ThemeService - Initialization', () {
    test('initializes with default settings when no saved preference', () async {
      when(() => mockStorage.read(any())).thenAnswer((_) async => null);

      await themeService.initialize();

      expect(themeService.isInitialized, true);
      expect(themeService.themeMode, AppThemeMode.system);
    });

    test('initializes with saved theme preference', () async {
      // API drift: persisted key is 'mode' (was 'themeMode')
      when(() => mockStorage.read(any())).thenAnswer((_) async => '{"mode":"dark"}');

      await themeService.initialize();

      expect(themeService.isInitialized, true);
      expect(themeService.themeMode, AppThemeMode.dark);
    });

    test('initialize is idempotent', () async {
      when(() => mockStorage.read(any())).thenAnswer((_) async => null);

      await themeService.initialize();
      await themeService.initialize();

      verify(() => mockStorage.read(any())).called(1);
    });
  });

  group('ThemeService - Theme Mode Management', () {
    setUp(() async {
      when(() => mockStorage.read(any())).thenAnswer((_) async => null);
      when(() => mockStorage.write(key: any(named: 'key'), value: any(named: 'value')))
          .thenAnswer((_) async {});
      await themeService.initialize();
    });

    test('setThemeMode changes current mode', () async {
      await themeService.setThemeMode(AppThemeMode.dark);

      expect(themeService.themeMode, AppThemeMode.dark);
      verify(() => mockStorage.write(
            key: any(named: 'key'),
            value: any(named: 'value'),
          )).called(1);
    });

    test('setThemeMode does not save if same mode', () async {
      // Default is system
      await themeService.setThemeMode(AppThemeMode.system);

      verifyNever(() => mockStorage.write(
            key: any(named: 'key'),
            value: any(named: 'value'),
          ));
    });

    test('toggleTheme cycles through modes', () async {
      expect(themeService.themeMode, AppThemeMode.system);

      await themeService.toggleTheme();
      expect(themeService.themeMode, AppThemeMode.light);

      await themeService.toggleTheme();
      expect(themeService.themeMode, AppThemeMode.dark);

      await themeService.toggleTheme();
      expect(themeService.themeMode, AppThemeMode.system);
    });
  });

  group('ThemeService - Theme Data', () {
    setUp(() async {
      when(() => mockStorage.read(any())).thenAnswer((_) async => null);
      when(() => mockStorage.write(key: any(named: 'key'), value: any(named: 'value')))
          .thenAnswer((_) async {});
      await themeService.initialize();
    });

    test('lightTheme returns valid ThemeData', () {
      final theme = themeService.lightTheme;

      expect(theme, isA<ThemeData>());
      expect(theme.brightness, Brightness.light);
    });

    test('darkTheme returns valid ThemeData', () {
      final theme = themeService.darkTheme;

      expect(theme, isA<ThemeData>());
      expect(theme.brightness, Brightness.dark);
    });

    test('currentTheme returns correct theme based on mode', () async {
      await themeService.setThemeMode(AppThemeMode.light);
      expect(themeService.currentTheme.brightness, Brightness.light);

      await themeService.setThemeMode(AppThemeMode.dark);
      expect(themeService.currentTheme.brightness, Brightness.dark);
    });
  });

  group('ThemeService - Brightness', () {
    setUp(() async {
      when(() => mockStorage.read(any())).thenAnswer((_) async => null);
      when(() => mockStorage.write(key: any(named: 'key'), value: any(named: 'value')))
          .thenAnswer((_) async {});
      await themeService.initialize();
    });

    test('isDarkMode returns correct value', () async {
      await themeService.setThemeMode(AppThemeMode.dark);
      expect(themeService.isDarkMode, true);

      await themeService.setThemeMode(AppThemeMode.light);
      expect(themeService.isDarkMode, false);
    });

    test('isLightMode returns correct value', () async {
      await themeService.setThemeMode(AppThemeMode.light);
      expect(themeService.isLightMode, true);

      await themeService.setThemeMode(AppThemeMode.dark);
      expect(themeService.isLightMode, false);
    });

    // API drift: dedicated `isSystemMode` getter was removed; system mode is
    // now detected via the `themeMode` getter directly.
    test('system mode is reflected by themeMode', () async {
      expect(themeService.themeMode, AppThemeMode.system);

      await themeService.setThemeMode(AppThemeMode.light);
      expect(themeService.themeMode == AppThemeMode.system, false);

      await themeService.setThemeMode(AppThemeMode.system);
      expect(themeService.themeMode, AppThemeMode.system);
    });
  });

  group('ThemeService - Stream', () {
    setUp(() async {
      when(() => mockStorage.read(any())).thenAnswer((_) async => null);
      when(() => mockStorage.write(key: any(named: 'key'), value: any(named: 'value')))
          .thenAnswer((_) async {});
      await themeService.initialize();
    });

    // API drift: `themeModeStream` (Stream<AppThemeMode>) was replaced by
    // `settingsStream` (Stream<ThemeSettings>). Intent preserved by reading the
    // emitted settings' `mode`.
    test('settingsStream emits on mode change', () async {
      final emissions = <AppThemeMode>[];
      final subscription =
          themeService.settingsStream.listen((s) => emissions.add(s.mode));

      await themeService.setThemeMode(AppThemeMode.light);
      await themeService.setThemeMode(AppThemeMode.dark);

      await Future.delayed(const Duration(milliseconds: 50));

      expect(emissions, [AppThemeMode.light, AppThemeMode.dark]);

      await subscription.cancel();
    });
  });

  group('ThemeSettings', () {
    // API drift: field/param/JSON-key renamed from `themeMode` to `mode`.
    test('toJson serializes correctly', () {
      const settings = ThemeSettings(mode: AppThemeMode.dark);
      final json = settings.toJson();

      expect(json['mode'], 'dark');
    });

    test('fromJson deserializes correctly', () {
      final json = {'mode': 'dark'};
      final settings = ThemeSettings.fromJson(json);

      expect(settings.mode, AppThemeMode.dark);
    });

    test('copyWith creates correct copy', () {
      const settings = ThemeSettings(mode: AppThemeMode.light);
      final copy = settings.copyWith(mode: AppThemeMode.dark);

      expect(copy.mode, AppThemeMode.dark);
    });

    // API drift: `ThemeSettings.defaultSettings()` factory removed; the default
    // const constructor now yields system mode.
    test('default settings uses system mode', () {
      const settings = ThemeSettings();

      expect(settings.mode, AppThemeMode.system);
    });
  });

  group('brand of the platform', () {
    const own = Color(0xFF0D6EFD);
    tearDown(AppColors.resetBrand);

    test('a colour in the database wins', () {
      themeService.applyBranding(const BrandingConfig(primaryColor: '#198754'),
          fallbackPrimary: own);
      expect(themeService.settings.customPrimaryColor, const Color(0xFF198754));
      expect(AppColors.primary, const Color(0xFF198754));
    });

    test("without one: the app's own colour, also as the accent", () {
      themeService.applyBranding(BrandingConfig.empty, fallbackPrimary: own);
      expect(themeService.settings.customPrimaryColor, own);
      expect(themeService.settings.customAccentColor, own);
      expect(AppColors.primary, own);
    });

    test('without either: nothing changes', () {
      final before = AppColors.primary;
      themeService.applyBranding(BrandingConfig.empty);
      expect(themeService.settings.customPrimaryColor, isNull);
      expect(AppColors.primary, before);
    });
  });
}
