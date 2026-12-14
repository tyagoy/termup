import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

typedef _SetLocaleNative = Pointer<Utf8> Function(Int32, Pointer<Utf8>);
typedef _SetLocaleDart = Pointer<Utf8> Function(int, Pointer<Utf8>);

bool _configured = false;

/// libmpv rejects creation when `LC_NUMERIC` is not `"C"` (for example after
/// GTK/Flutter applies the OS locale such as `pt_BR.UTF-8`). Resetting only
/// `LC_NUMERIC` keeps number parsing in C format without changing the user's
/// language/formatting elsewhere.
void ensureMpvLocale() {
  if (_configured) return;
  _configured = true;
  try {
    if (Platform.isWindows) {
      for (final name in ['ucrtbase.dll', 'msvcrt.dll']) {
        try {
          _setCLocale(DynamicLibrary.open(name), 4);
        } catch (_) {
          // Try the other CRT; best effort.
        }
      }
      return;
    }
    if (Platform.isLinux || Platform.isAndroid) {
      _setCLocale(DynamicLibrary.process(), 1);
      return;
    }
    if (Platform.isMacOS || Platform.isIOS) {
      _setCLocale(DynamicLibrary.process(), 4);
    }
  } catch (_) {
    // If libc is unavailable, libmpv may still work when the process is in C.
  }
}

void _setCLocale(DynamicLibrary library, int category) {
  final setLocale = library.lookupFunction<_SetLocaleNative, _SetLocaleDart>(
    'setlocale',
  );
  final locale = 'C'.toNativeUtf8();
  try {
    setLocale(category, locale);
  } finally {
    malloc.free(locale);
  }
}
