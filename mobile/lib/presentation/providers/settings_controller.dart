import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/models/settings_model.dart';
import '../../data/repositories/settings_repository.dart';

class SettingsController extends StateNotifier<UserSettings> {
  SettingsController(this._repository) : super(const UserSettings());

  final SettingsRepository _repository;

  Future<void> load() async {
    state = await _repository.load();
  }

  Future<void> update(UserSettings Function(UserSettings current) updater) async {
    final next = updater(state);
    state = next;
    await _repository.save(next);
  }
}

