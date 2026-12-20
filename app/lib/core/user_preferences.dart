import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum Preference {
  motionSound(true),
  motionAutoplay(false),
  videoSound(false),
  videoAutoplay(true),
  haptics(true),
  fullCard(true),
  swipeHints(true);

  const Preference(this.initial);
  final bool initial;

  bool enabled(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<PreferenceScope>()
          ?.notifier
          ?.get(this) ??
      initial;

  bool read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<PreferenceScope>()?.notifier?.get(
        this,
      ) ??
      initial;
}

class UserPreferences extends ChangeNotifier {
  UserPreferences(this.store);
  final SharedPreferences store;

  bool get(Preference option) =>
      store.getBool('option.${option.name}') ?? option.initial;

  Future<void> set(Preference option, bool value) async {
    if (get(option) == value) return;
    final saved = store.setBool('option.${option.name}', value);
    notifyListeners();
    await saved;
  }
}

class PreferenceScope extends InheritedNotifier<UserPreferences> {
  const PreferenceScope({
    super.key,
    required super.notifier,
    required super.child,
  });
}
