import 'dart:async';

import 'dart:collection';

/// A queue that consumers can wait asynchronously for items to be added.
class AsyncQueue<T> {
  final _completers = Queue<Completer<T>>();

  /// The length of the queue.
  int get length => _completers.length;

  /// Return true if the queue has consumers waiting for items.
  bool get hasWaiters => _completers.isNotEmpty;

  /// Registers a consumer for a later protocol reply.
  Future<T> get next {
    final completer = Completer<T>();
    _completers.add(completer);
    return completer.future;
  }

  /// Delivers a reply only when its request has a waiter.
  bool add(T value) {
    if (_completers.isEmpty) return false;
    _completers.removeFirst().complete(value);
    return true;
  }

  /// Fails all pending waiters with the given error.
  void failAll(Object error, [StackTrace? stackTrace]) {
    for (final completer in _completers) {
      if (!completer.isCompleted) {
        completer.completeError(error, stackTrace ?? StackTrace.current);
      }
    }
    _completers.clear();
  }
}
