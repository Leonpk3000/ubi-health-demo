import 'ema_data.dart';

/// A versioned study schedule supplied by the researcher configuration service.
///
/// Required times are represented as minutes after local midnight. Firestore
/// stores them as `HH:mm` strings so the admin document remains easy to inspect.
class StudyProtocol {
  const StudyProtocol({
    required this.requiredTimes,
    required this.responseWindowMinutes,
    required this.protocolVersion,
    required this.enabled,
    required this.updatedAt,
    this.effectiveFrom,
  });

  const StudyProtocol.unavailable()
    : requiredTimes = const [],
      responseWindowMinutes = 30,
      protocolVersion = 'Unavailable',
      enabled = false,
      updatedAt = null,
      effectiveFrom = null;

  final List<int> requiredTimes;
  final int responseWindowMinutes;
  final String protocolVersion;
  final bool enabled;
  final DateTime? updatedAt;
  final DateTime? effectiveFrom;

  Duration get responseWindow => Duration(minutes: responseWindowMinutes);

  bool isEffectiveAt(DateTime time) =>
      effectiveFrom == null || !time.isBefore(effectiveFrom!.toLocal());

  List<Reminder> get reminders => enabled
      ? List.unmodifiable(
          requiredTimes.map((minute) => Reminder(minute, managed: true)),
        )
      : const [];

  List<ManagedStudyPrompt> get prompts => List.unmodifiable([
    for (final item in requiredTimes.indexed)
      ManagedStudyPrompt(
        minute: item.$2,
        name: 'Required check-in ${item.$1 + 1}',
        purpose: 'A required activity report scheduled by the study team.',
      ),
  ]);

  ManagedStudyPrompt? forMinute(int minute) {
    for (final prompt in prompts) {
      if (prompt.minute == minute) return prompt;
    }
    return null;
  }

  Map<String, dynamic> toCacheJson() => {
    'required_times': requiredTimes.map(minuteLabel).toList(),
    'response_window_minutes': responseWindowMinutes,
    'protocol_version': protocolVersion,
    'enabled': enabled,
    'updated_at': updatedAt?.toUtc().toIso8601String(),
    'effective_from': effectiveFrom?.toUtc().toIso8601String(),
  };

  factory StudyProtocol.fromMap(Map<String, dynamic> data) {
    final rawTimes = data['required_times'];
    if (rawTimes is! List) {
      throw const FormatException('required_times must be a list.');
    }
    final times = rawTimes.map(_parseTime).toList()..sort();
    if (times.isEmpty || times.toSet().length != times.length) {
      throw const FormatException(
        'required_times must contain unique time values.',
      );
    }
    final window = data['response_window_minutes'];
    final version = data['protocol_version'];
    final enabled = data['enabled'];
    if (window is! num || window < 1 || window > 1440) {
      throw const FormatException(
        'response_window_minutes must be between 1 and 1440.',
      );
    }
    if (version is! String || version.trim().isEmpty || enabled is! bool) {
      throw const FormatException('Protocol metadata is invalid.');
    }
    return StudyProtocol(
      requiredTimes: List.unmodifiable(times),
      responseWindowMinutes: window.toInt(),
      protocolVersion: version.trim(),
      enabled: enabled,
      updatedAt: _parseDate(data['updated_at']),
      effectiveFrom: _parseDate(data['effective_from']),
    );
  }

  static int _parseTime(Object? value) {
    if (value is num) {
      final minute = value.toInt();
      if (minute >= 0 && minute < 1440) return minute;
    }
    if (value is String) {
      final match = RegExp(r'^(\d{2}):(\d{2})$').firstMatch(value);
      if (match != null) {
        final hour = int.parse(match.group(1)!);
        final minute = int.parse(match.group(2)!);
        if (hour < 24 && minute < 60) return hour * 60 + minute;
      }
    }
    throw FormatException('Invalid required time: $value');
  }

  static DateTime? _parseDate(Object? value) {
    if (value == null) return null;
    if (value is DateTime) return value;
    if (value is String) return DateTime.tryParse(value);
    // Cloud Firestore Timestamp exposes toDate(), but keeping that dependency
    // out of this model makes protocol parsing easy to test and reuse.
    try {
      return (value as dynamic).toDate() as DateTime;
    } catch (_) {
      throw const FormatException('Invalid protocol timestamp.');
    }
  }
}

class ManagedStudyPrompt {
  const ManagedStudyPrompt({
    required this.minute,
    required this.name,
    required this.purpose,
  });

  final int minute;
  final String name;
  final String purpose;
}
