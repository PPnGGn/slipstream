import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slipstream/features/language/cubit/language_cubit.dart';
import 'package:slipstream/features/language/data/app_language.dart';
import 'package:slipstream/features/language/data/current_l10n.dart';
import 'package:slipstream/features/language/data/language_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<LanguageCubit> cubitWith(Map<String, Object> values) async {
    SharedPreferences.setMockInitialValues(values);
    return LanguageCubit(
      store: LanguageStore(await SharedPreferences.getInstance()),
    );
  }

  test('a language the user chose wins over the system', () async {
    final l10n = CurrentL10n.withLocales(
      await cubitWith({'app_language': 'ru'}),
      () => const [Locale('zh')],
    );
    expect(l10n.value.localeName, 'ru');
  });

  test('the system language is the first one the app has', () async {
    final l10n = CurrentL10n.withLocales(
      await cubitWith({}),
      () => const [Locale('de'), Locale('fa')],
    );
    expect(l10n.value.localeName, 'fa');
  });

  test('nothing the app speaks falls back to English', () async {
    final l10n = CurrentL10n.withLocales(
      await cubitWith({}),
      () => const [Locale('de')],
    );
    expect(l10n.value.localeName, 'en');
  });

  test('follows a change of the language at once', () async {
    final cubit = await cubitWith({});
    final l10n = CurrentL10n.withLocales(cubit, () => const [Locale('en')]);
    expect(l10n.value.localeName, 'en');
    await cubit.setLanguage(AppLanguage.zh);
    expect(l10n.value.localeName, 'zh');
  });
}
