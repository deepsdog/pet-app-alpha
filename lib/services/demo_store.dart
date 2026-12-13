import 'package:flutter/foundation.dart';

import '../models/pet.dart';
import '../data/demo_data.dart';
import '../l10n/language.dart';

class DemoStore extends ChangeNotifier {
  String owner = 'Alex';
  bool onboarded = false;
  VisibilityMode visibility =
      VisibilityMode.invisible; // default invisible (audit D16)
  DateTime? liveUntil;
  final List<Pet> myPets = [];
  final Set<String> requests = {}, blocked = {};
  final Map<String, List<String>> messages = {};
  final List<String> posts = [];

  /// Follows the app-wide language choice (see lib/l10n/language.dart).
  bool get english => AppLanguage.instance.isEnglish;
  String tr(String id, String en) => english ? en : id;
  void language() {
    AppLanguage.instance.set(english ? AppLang.id : AppLang.en);
    notifyListeners();
  }

  void onboard(String name) {
    owner = name.trim();
    onboarded = true;
    notifyListeners();
  }

  List<Pet> nearby(String filter, double radius) => demoPets
      .where(
        (p) =>
            !blocked.contains(p.id) &&
            (filter == 'All' || p.species == filter) &&
            p.distance <= radius,
      )
      .toList();
  void connect(String id) {
    if (!blocked.contains(id)) {
      requests.add(id);
      notifyListeners();
    }
  }

  void block(String id) {
    blocked.add(id);
    requests.remove(id);
    messages.remove(id);
    notifyListeners();
  }

  void send(String id, String text) {
    if (!blocked.contains(id) && text.trim().isNotEmpty) {
      (messages[id] ??= []).add(text.trim());
      notifyListeners();
    }
  }

  void addPet(String name, String type, String breed, int age) {
    myPets.add(
      Pet(
        'local-${myPets.length}',
        name.trim(),
        owner,
        type,
        breed.trim(),
        age,
        0,
        0,
        0,
      ),
    );
    notifyListeners();
  }

  void setVisibility(VisibilityMode mode) {
    visibility = mode;
    if (mode == VisibilityMode.invisible) liveUntil = null;
    notifyListeners();
  }

  bool get live => liveUntil?.isAfter(DateTime.now()) ?? false;
  void startLive(int minutes) {
    if (visibility == VisibilityMode.friends &&
        [15, 30, 60].contains(minutes)) {
      liveUntil = DateTime.now().add(Duration(minutes: minutes));
      notifyListeners();
    }
  }

  void stopLive() {
    liveUntil = null;
    notifyListeners();
  }

  void addPost(String text) {
    if (text.trim().isNotEmpty) {
      posts.insert(0, text.trim());
      notifyListeners();
    }
  }
}
