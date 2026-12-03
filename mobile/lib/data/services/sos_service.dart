import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'earcon_haptic_service.dart';

class SosDispatchResult {
  const SosDispatchResult({
    required this.dispatched,
    required this.method,
    required this.message,
  });

  final bool dispatched;
  final String method; // 'direct_sms' | 'sms_intent' | 'dialer' | 'failed'
  final String message;
}

/// Dispatches emergency SOS with live GPS coordinates to a saved contact.
///
/// Prefers direct Android SmsManager (hands-free when `SEND_SMS` is granted),
/// automatically falling back to the system SMS composer or phone dialer.
class SosService {
  SosService({required this.earconHaptic});

  static const _sosChannel = MethodChannel('guidesight/sos');
  final EarconHapticService earconHaptic;

  Future<SosDispatchResult> triggerSos({
    required String contactPhone,
    required String contactName,
    double? lat,
    double? lng,
    double? accuracyM,
    bool callFallback = false,
  }) async {
    await earconHaptic.triggerSosVibration();

    final cleanPhone = contactPhone.trim();
    final locationPart = (lat != null && lng != null)
        ? 'Location: https://www.openstreetmap.org/?mlat=${lat.toStringAsFixed(6)}&mlon=${lng.toStringAsFixed(6)}#map=18/${lat.toStringAsFixed(6)}/${lng.toStringAsFixed(6)} '
            '(±${(accuracyM ?? 10).round()}m).'
        : 'GPS location currently unavailable.';
    final body = 'EMERGENCY SOS from GuideSight user. Please assist immediately. $locationPart';

    if (cleanPhone.isEmpty) {
      // Open emergency dialer if no contact saved
      final dialUri = Uri(scheme: 'tel', path: '911');
      final launched = await _tryLaunch(dialUri);
      return SosDispatchResult(
        dispatched: launched,
        method: launched ? 'dialer' : 'failed',
        message: 'No emergency contact saved; opened dialer.',
      );
    }

    // 1. Try direct SMS via native Android SmsManager (requires SEND_SMS permission)
    try {
      final sent = await _sosChannel.invokeMethod<bool>('sendDirectSms', {
        'phone': cleanPhone,
        'message': body,
      });
      if (sent == true) {
        return SosDispatchResult(
          dispatched: true,
          method: 'direct_sms',
          message: 'Emergency SMS sent to ${contactName.isNotEmpty ? contactName : cleanPhone}.',
        );
      }
    } catch (_) {}

    // 2. Fallback to SMS intent URI
    final smsUri = Uri(
      scheme: 'sms',
      path: cleanPhone,
      queryParameters: {'body': body},
    );
    if (await _tryLaunch(smsUri)) {
      return SosDispatchResult(
        dispatched: true,
        method: 'sms_intent',
        message: 'Opened emergency SMS to ${contactName.isNotEmpty ? contactName : cleanPhone}.',
      );
    }

    // 3. Final fallback: voice call
    if (callFallback) {
      final telUri = Uri(scheme: 'tel', path: cleanPhone);
      if (await _tryLaunch(telUri)) {
        return SosDispatchResult(
          dispatched: true,
          method: 'dialer',
          message: 'Calling emergency contact $cleanPhone.',
        );
      }
    }

    return const SosDispatchResult(
      dispatched: false,
      method: 'failed',
      message: 'Could not launch SMS or phone dialer on this device.',
    );
  }

  Future<bool> _tryLaunch(Uri uri) async {
    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }
}

