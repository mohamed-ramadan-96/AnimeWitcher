import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Why a voice search could not produce a query.
enum VoiceSearchFailure {
  /// No activity on the device handles speech recognition (or this is not
  /// Android at all). The mic button hides itself on this failure.
  unavailable,

  /// The recognizer ran but returned no usable text.
  noMatch,

  /// A recognition session is already in flight.
  alreadyRunning,

  /// Anything else the platform reported.
  unknown,
}

class VoiceSearchException implements Exception {
  const VoiceSearchException(this.failure);

  final VoiceSearchFailure failure;

  @override
  String toString() => 'VoiceSearchException($failure)';
}

/// Android speech recognition through the system recognizer activity
/// (`RecognizerIntent.ACTION_RECOGNIZE_SPEECH`), bridged by a small
/// MethodChannel in MainActivity. No plugin dependency and no
/// RECORD_AUDIO permission: the recognizer activity owns the microphone,
/// this app only receives the recognized text.
class VoiceSearch {
  VoiceSearch._();

  static const MethodChannel _channel = MethodChannel(
    'com.animewitcher.app/voice_search',
  );

  static bool get _supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Whether some activity on this device can handle the recognition
  /// intent. False on every non-Android platform and on Android builds
  /// without a recognizer (some TV boxes ship none).
  static Future<bool> isAvailable() async {
    if (!_supported) return false;
    try {
      return await _channel.invokeMethod<bool>('isAvailable') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Opens the system recognizer UI and resolves with the recognized
  /// query, or null when the user backed out of it. Throws
  /// [VoiceSearchException] when recognition cannot run or hears nothing.
  static Future<String?> recognize({required String prompt}) async {
    if (!_supported) {
      throw const VoiceSearchException(VoiceSearchFailure.unavailable);
    }
    try {
      final text = await _channel.invokeMethod<String>('recognize', {
        'prompt': prompt,
      });
      final trimmed = text?.trim();
      return trimmed == null || trimmed.isEmpty ? null : trimmed;
    } on PlatformException catch (error) {
      throw VoiceSearchException(switch (error.code) {
        'UNAVAILABLE' => VoiceSearchFailure.unavailable,
        'NO_MATCH' => VoiceSearchFailure.noMatch,
        'ALREADY_RUNNING' => VoiceSearchFailure.alreadyRunning,
        _ => VoiceSearchFailure.unknown,
      });
    } on MissingPluginException {
      throw const VoiceSearchException(VoiceSearchFailure.unavailable);
    }
  }
}
