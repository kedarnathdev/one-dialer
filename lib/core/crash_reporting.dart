import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

final _started = Completer<void>()..complete();

/// Completes at once: this fork sends no crash reports anywhere.
Future<void> get crashReportingStarted => _started.future;

/// No telemetry. Kept so the call sites that used to feed Crashlytics still compile; every
/// function here is local only and sends nothing off the device.
Future<void> initCrashReporting({String engine = 'main'}) async {
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    debugPrint('Uncaught: $error\n$stack');
    return true;
  };
}

/// Sees every report as it's made; nothing leaves the process.
@visibleForTesting
void Function(String report)? onReport;

void reportStep(String step) => onReport?.call(step);

@visibleForTesting
void reportChoices() {}

void reportOnce(String key, Object error, StackTrace stack) => onReport?.call('$key: $error');

/// Kept for the screens that mask numbers before showing an error.
Object scrubForReport(Object error) => error is PlatformException
    ? PlatformException(
        code: error.code,
        message: scrubText(error.message),
        details: error.details is String ? scrubText(error.details as String) : null,
        stacktrace: error.stacktrace,
      )
    : error;

final _link = RegExp(r'\b(tel|sms|smsto|mailto|geo|content|https?|url):[^\s)}\]]+', caseSensitive: false);
final _digits = RegExp(r'\+?\d[\d \-]{5,}\d');

@visibleForTesting
String? scrubText(String? text) => text?.replaceAllMapped(_link, (m) => '${m[1]}:…').replaceAll(_digits, '#');
