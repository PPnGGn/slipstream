import 'dart:ui';

import 'package:injectable/injectable.dart';
import 'package:slipstream/features/language/cubit/language_cubit.dart';
import 'package:slipstream/features/language/data/resolve_app_locale.dart';
import 'package:slipstream/l10n/gen/app_localizations.dart';

/// The texts in the language the app shows right now, for code that has no
/// `BuildContext` (the Windows connection words its errors with it). Follows
/// the choice on the Appearance page the same way the window does.
@lazySingleton
class CurrentL10n {
  @factoryMethod
  CurrentL10n(LanguageCubit language) : this.withLocales(language, null);

  /// [deviceLocales] is the list of languages of the system, best first; only
  /// the tests pass their own.
  CurrentL10n.withLocales(
    this._language,
    List<Locale> Function()? deviceLocales,
  ) : _deviceLocales = deviceLocales ?? _systemLocales;

  final LanguageCubit _language;
  final List<Locale> Function() _deviceLocales;

  AppLocalizations get value => lookupAppLocalizations(
    resolveAppLocale(_language.state, _deviceLocales()),
  );

  static List<Locale> _systemLocales() => PlatformDispatcher.instance.locales;
}
