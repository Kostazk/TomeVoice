// The voice goes before the article models. Both keep several of the phone's
// processors busy, the models for minutes at a time: a summary written while
// an article was read aloud left the voice too little to keep ahead, and it
// stopped to load. While speech is made for someone listening, the model's
// process stands still, and it goes on in between.

import 'dart:ffi';
import 'dart:io';

import 'package:flutter/foundation.dart';

abstract final class VoiceFirst {
  static final _making = ValueNotifier<bool>(false);
  static var _count = 0;

  /// Whether speech is being made now, for someone listening.
  static ValueListenable<bool> get making => _making;

  /// Speech is being made, until what is returned is called.
  static VoidCallback begin() {
    _count++;
    _making.value = true;
    var over = false;
    return () {
      if (over) return;
      over = true;
      _count--;
      _making.value = _count > 0;
    };
  }
}

/// Process [pid], one of this app's own, put behind everything else the
/// phone does: its threads, and those they start from now on. Started from
/// the screen's thread it had the screen's priority, above the one speech is
/// made ahead at.
void putBehind(int pid) {
  if (!Platform.isAndroid) return;
  try {
    for (final thread in Directory('/proc/$pid/task').listSync()) {
      final id = int.tryParse(thread.uri.pathSegments.lastWhere((s) => s.isNotEmpty));
      if (id != null) _setpriority(0 /* PRIO_PROCESS: one thread */, id, 15);
    }
  } on Object {
    // As it was.
  }
}

final _setpriority = DynamicLibrary.open('libc.so')
    .lookupFunction<Int32 Function(Int32, Uint32, Int32), int Function(int, int, int)>('setpriority');
