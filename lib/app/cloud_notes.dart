import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// A copy of the long-term notes in the person's own iCloud (the app's
/// key-value store), so that they survive a new phone or a reinstall.
/// Every failure is quiet: the copy on the phone is the one that counts.
class CloudNotes {
  static const _channel = MethodChannel('jarvis/cloud');

  /// The notes in iCloud and when they were written; null when there are
  /// none or iCloud cannot be reached.
  Future<(String, DateTime?)?> read() async {
    try {
      final data = await _channel.invokeMapMethod<String, dynamic>('get');
      final notes = data?['notes'] as String?;
      if (notes == null) return null;
      return (notes, DateTime.tryParse((data?['at'] as String?) ?? ''));
    } catch (e) {
      debugPrint('cloud notes: could not read: $e');
      return null;
    }
  }

  Future<void> write(String notes, DateTime at) async {
    try {
      await _channel.invokeMethod<void>('set', {
        'notes': notes,
        'at': at.toUtc().toIso8601String(),
      });
    } catch (e) {
      debugPrint('cloud notes: could not write: $e');
    }
  }
}
