import 'package:flutter/services.dart';

import 'command_catalog.dart';

class CommandHistoryEntry {
  const CommandHistoryEntry(this.id, this.timestamp);

  final String id;
  final int timestamp;

  Map<String, Object> toMap() => {'id': id, 'timestamp': timestamp};
}

/// Persists only built-in template IDs and timestamps through the Android store.
class CommandLibrary {
  CommandLibrary({required this.onSaveFailure});

  final void Function() onSaveFailure;
  static const _channel = MethodChannel(
    'dev.pocketops.candidate/command_library',
  );
  static const _historyLimit = 50;
  final favorites = <String>{};
  final history = <CommandHistoryEntry>[];
  bool persistent = false;

  Future<void> load() async {
    try {
      final data = await _channel.invokeMapMethod<String, Object?>('load');
      final savedFavorites = data?['favorites'];
      if (savedFavorites is List) {
        favorites.addAll(
          savedFavorites.whereType<String>().where(templatesById.containsKey),
        );
      }
      final savedHistory = data?['history'];
      if (savedHistory is List) {
        for (final row in savedHistory.take(_historyLimit)) {
          if (row is Map &&
              row['id'] is String &&
              row['timestamp'] is int &&
              (row['timestamp'] as int) >= 0 &&
              (row['timestamp'] as int) <= 8640000000000000 &&
              templatesById.containsKey(row['id'])) {
            history.add(
              CommandHistoryEntry(row['id'] as String, row['timestamp'] as int),
            );
          }
        }
      }
      persistent = true;
    } on MissingPluginException {
      persistent = false;
    } on PlatformException {
      persistent = false;
    }
  }

  void toggle(String id) {
    if (!templatesById.containsKey(id)) return;
    if (!favorites.add(id)) favorites.remove(id);
    _save();
  }

  void record(String id) {
    if (!templatesById.containsKey(id)) return;
    history.insert(
      0,
      CommandHistoryEntry(id, DateTime.now().millisecondsSinceEpoch),
    );
    if (history.length > _historyLimit)
      history.removeRange(_historyLimit, history.length);
    _save();
  }

  Future<void> _save() async {
    if (!persistent) return;
    try {
      await _channel.invokeMethod<void>('save', {
        'favorites': favorites.toList(),
        'history': history.map((item) => item.toMap()).toList(),
      });
      return;
    } on MissingPluginException {
      persistent = false;
    } on PlatformException {
      persistent = false;
    }
    onSaveFailure();
  }
}
