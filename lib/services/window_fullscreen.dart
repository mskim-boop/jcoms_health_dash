import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const _channel = MethodChannel('jcomscare/window');

Future<void> setWindowFullscreen(bool fullscreen) async {
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) {
    await _channel.invokeMethod<void>('setFullscreen', fullscreen);
  }
}
