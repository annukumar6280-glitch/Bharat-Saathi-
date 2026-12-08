import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unity_ads_plugin/unity_ads_plugin.dart';

/// Unity Ads configuration for Bharat Saathi Android.
bool bannerAdsEnabled = true;

class UnityAdsService {
  UnityAdsService._();

  static const String gameId = '800490681';
  static const String bannerPlacementId = 'BP_Banner_Android';
  static const String interstitialPlacementId = 'BP_Interstitial_Android';
  static const String rewardedPlacementId = 'BP_Rewarded_Android';

  // Prevent repeated full-screen interstitials from interrupting normal use.
  static const Duration _interstitialCooldown = Duration(minutes: 10);
  static DateTime? _lastInterstitialShownAt;

  static bool _initialized = false;
  static bool _initializing = false;
  static bool _fullScreenBusy = false;
  static bool get isSupported => !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
       defaultTargetPlatform == TargetPlatform.iOS);

  static Future<void> initialize() async {
    if (!isSupported || _initialized || _initializing) return;
    _initializing = true;
    final completer = Completer<void>();
    try {
      UnityAds.init(
        gameId: gameId,
        testMode: false,
        onComplete: () {
          _initialized = true;
          if (!completer.isCompleted) completer.complete();
        },
        onFailed: (error, message) {
          debugPrint('Unity Ads init failed: $error $message');
          if (!completer.isCompleted) {
            completer.completeError(Exception('Unity Ads initialization failed: $message'));
          }
        },
      );
      await completer.future.timeout(const Duration(seconds: 20));
    } catch (error) {
      debugPrint('Unity Ads initialization error: $error');
    } finally {
      _initializing = false;
    }
  }

  static Future<bool> showInterstitial() async {
    if (!_initialized || _fullScreenBusy) return false;
    final now = DateTime.now();
    final lastShown = _lastInterstitialShownAt;
    if (lastShown != null && now.difference(lastShown) < _interstitialCooldown) {
      debugPrint('Unity interstitial skipped: cooldown active');
      return false;
    }

    _fullScreenBusy = true;
    var requestActive = true;
    final completer = Completer<bool>();
    try {
      UnityAds.load(
        placementId: interstitialPlacementId,
        onComplete: (placementId) {
          if (!requestActive || completer.isCompleted) return;
          _lastInterstitialShownAt = DateTime.now();
          UnityAds.showVideoAd(
            placementId: interstitialPlacementId,
            onComplete: (_) {
              if (!completer.isCompleted) completer.complete(true);
            },
            onSkipped: (_) {
              if (!completer.isCompleted) completer.complete(false);
            },
            onFailed: (_, error, message) {
              debugPrint('Unity interstitial show failed: $error $message');
              if (!completer.isCompleted) completer.complete(false);
            },
          );
        },
        onFailed: (_, error, message) {
          debugPrint('Unity interstitial load failed: $error $message');
          if (!completer.isCompleted) completer.complete(false);
        },
      );
      return await completer.future.timeout(
        const Duration(seconds: 45),
        onTimeout: () => false,
      );
    } catch (error) {
      debugPrint('Unity interstitial error: $error');
      return false;
    } finally {
      requestActive = false;
      _fullScreenBusy = false;
    }
  }

  /// Returns true only when Unity reports that the rewarded video completed.
  static Future<bool> showRewarded({String? serverId}) async {
    if (!_initialized || _fullScreenBusy) return false;
    _fullScreenBusy = true;
    final completer = Completer<bool>();
    try {
      UnityAds.load(
        placementId: rewardedPlacementId,
        onComplete: (placementId) {
          UnityAds.showVideoAd(
            placementId: rewardedPlacementId,
            serverId: serverId,
            onComplete: (_) {
              if (!completer.isCompleted) completer.complete(true);
            },
            onSkipped: (_) {
              if (!completer.isCompleted) completer.complete(false);
            },
            onFailed: (_, error, message) {
              debugPrint('Unity rewarded show failed: $error $message');
              if (!completer.isCompleted) completer.complete(false);
            },
          );
        },
        onFailed: (_, error, message) {
          debugPrint('Unity rewarded load failed: $error $message');
          if (!completer.isCompleted) completer.complete(false);
        },
      );
      return await completer.future.timeout(const Duration(seconds: 90), onTimeout: () => false);
    } catch (error) {
      debugPrint('Unity rewarded error: $error');
      return false;
    } finally {
      _fullScreenBusy = false;
    }
  }
}

class BannerAdSlot extends StatelessWidget {
  const BannerAdSlot({super.key});

  @override
  Widget build(BuildContext context) {
    if (!bannerAdsEnabled || !UnityAdsService.isSupported || !UnityAdsService._initialized) {
      return const SizedBox.shrink();
    }
    return SizedBox(
      width: double.infinity,
      height: 50,
      child: Center(
        child: UnityBannerAd(
          placementId: UnityAdsService.bannerPlacementId,
          onLoad: (placementId) => debugPrint('Unity banner loaded: $placementId'),
          onClick: (placementId) => debugPrint('Unity banner clicked: $placementId'),
          onShown: (placementId) => debugPrint('Unity banner shown: $placementId'),
          onFailed: (placementId, error, message) =>
              debugPrint('Unity banner failed: $placementId $error $message'),
        ),
      ),
    );
  }
}
