import 'dart:async';

/// What a tip purchase came to. This fork has no billing: nothing is ever bought.
enum TipResult { thanks, pending, failed }

/// Settings › Support: tips were a Google Play Billing purchase in the original app. Removed
/// here: no billing library, no Play call, nothing to buy.
class Tips {
  Tips._();
  static final instance = Tips._();

  final results = StreamController<TipResult>.broadcast();

  Future<void> start() async {}

  Future<void> resumePending() async {}

  Future<List<Never>> load() async => const [];

  Future<void> buy(Object product) async {}
}
