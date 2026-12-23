import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

String two(int value) => value.toString().padLeft(2, '0');
String clockTime(DateTime date) => '${two(date.hour)}:${two(date.minute)}';
String minuteLabel(int minute) => '${two(minute ~/ 60)}:${two(minute % 60)}';
String dayKey(DateTime date) =>
    '${date.year}-${two(date.month)}-${two(date.day)}';
bool sameDay(DateTime a, DateTime b) => dayKey(a) == dayKey(b);

class Reminder {
  const Reminder(this.minute, {this.enabled = true, this.managed = false});
  final int minute;
  final bool enabled;
  final bool managed;

  DateTime onDay(DateTime day) =>
      DateTime(day.year, day.month, day.day, minute ~/ 60, minute % 60);

  DateTime nextAfter(DateTime now) {
    final today = onDay(now);
    return today.isAfter(now)
        ? today
        : onDay(DateTime(now.year, now.month, now.day + 1));
  }

  Map<String, dynamic> toJson() => {
    'minute': minute,
    'enabled': enabled,
    'managed': managed,
  };
  factory Reminder.fromJson(Map<String, dynamic> json) => Reminder(
    json['minute'] as int,
    enabled: json['enabled'] as bool,
    managed: json['managed'] as bool? ?? false,
  );
}

class EmaPrompt {
  EmaPrompt({
    required this.id,
    required this.source,
    required this.openedAt,
    this.activityAt,
    this.scheduledAt,
    this.reminderMinute,
    this.requiredByStudy = false,
  });
  final String id;
  final String source;
  final DateTime openedAt;
  final DateTime? activityAt;
  final DateTime? scheduledAt;
  final int? reminderMinute;
  final bool requiredByStudy;
}

class EmaEntry {
  EmaEntry({
    required this.id,
    required this.activity,
    required this.other,
    required this.promptedAt,
    required this.submittedAt,
    required this.source,
    required this.utcOffsetMinutes,
    this.protocolVersion,
    this.activityAt,
    this.scheduledAt,
    this.reminderMinute,
    this.requiredByStudy = false,
  });
  final String id;
  final String activity;
  final String other;
  final DateTime promptedAt;
  final DateTime submittedAt;
  final DateTime? activityAt;
  final DateTime? scheduledAt;
  final int? reminderMinute;
  final String source;
  final int utcOffsetMinutes;
  final String? protocolVersion;
  final bool requiredByStudy;

  String get label =>
      activity == 'other' ? other : activityLabels[activity] ?? activity;
  bool get isDemo => source == 'demo';
  String get sourceLabel => switch (source) {
    'scheduled' =>
      requiredByStudy ? 'Required study prompt' : 'Personal reminder',
    'notification' =>
      requiredByStudy ? 'Required study notification' : 'Personal notification',
    'demo' => 'Demo check-in',
    'self_report' => 'Participant-added report',
    _ => 'Manual check-in',
  };

  Map<String, dynamic> toJson() => {
    'id': id,
    'participant_id': 'P001',
    'activity': activity,
    'other': other,
    'prompted_at': promptedAt.toUtc().toIso8601String(),
    'submitted_at': submittedAt.toUtc().toIso8601String(),
    'activity_at': activityAt?.toUtc().toIso8601String(),
    'scheduled_at': scheduledAt?.toUtc().toIso8601String(),
    'reminder_minute': reminderMinute,
    'source': source,
    'utc_offset_minutes': utcOffsetMinutes,
    'response_seconds': submittedAt.difference(promptedAt).inSeconds,
    'protocol_version': protocolVersion,
    'required_by_study': requiredByStudy,
  };

  factory EmaEntry.fromJson(Map<String, dynamic> json) => EmaEntry(
    id: json['id'],
    activity: json['activity'],
    other: json['other'],
    promptedAt: DateTime.parse(json['prompted_at']).toLocal(),
    submittedAt: DateTime.parse(json['submitted_at']).toLocal(),
    activityAt: json['activity_at'] == null
        ? null
        : DateTime.parse(json['activity_at']).toLocal(),
    scheduledAt: json['scheduled_at'] == null
        ? null
        : DateTime.parse(json['scheduled_at']).toLocal(),
    reminderMinute: json['reminder_minute'],
    source: json['source'],
    utcOffsetMinutes: json['utc_offset_minutes'],
    protocolVersion: json['protocol_version'] as String?,
    requiredByStudy: json['required_by_study'] as bool? ?? false,
  );
}

const activityLabels = {
  'sitting': 'Sitting',
  'standing': 'Standing',
  'walking': 'Walking',
  'exercise': 'Exercising',
  'eating': 'Eating',
  'working': 'Working / Studying',
  'resting': 'Resting',
  'other': 'Other',
};

abstract class EmaStore {
  Future<Map<String, dynamic>?> read();
  Future<void> write(Map<String, dynamic> data);
}

/// Demo storage only: not encrypted and not intended for research deployment.
class LocalEmaStore implements EmaStore {
  final SharedPreferencesAsync _preferences = SharedPreferencesAsync();
  Future<void> _queue = Future.value();
  static const key = 'ubi_ema_demo_v1';

  @override
  Future<Map<String, dynamic>?> read() async {
    final value = await _preferences.getString(key);
    return value == null ? null : jsonDecode(value) as Map<String, dynamic>;
  }

  @override
  Future<void> write(Map<String, dynamic> data) {
    final encoded = jsonEncode(data);
    final operation = _queue.then((_) => _preferences.setString(key, encoded));
    _queue = operation.catchError((Object _) {});
    return operation;
  }
}

String entriesCsv(List<EmaEntry> entries) {
  String cell(Object? value) {
    var text = value?.toString() ?? '';
    // Prevent user-provided text from being treated as spreadsheet formulas.
    if (RegExp(r'^\s*[=+@-]').hasMatch(text)) text = "'$text";
    return '"${text.replaceAll('"', '""')}"';
  }

  const headers = [
    'id',
    'participant_id',
    'activity',
    'other',
    'prompted_at',
    'submitted_at',
    'activity_at',
    'scheduled_at',
    'reminder_minute',
    'source',
    'utc_offset_minutes',
    'response_seconds',
    'protocol_version',
    'required_by_study',
  ];
  return [
    headers.join(','),
    ...entries.map((entry) {
      final row = entry.toJson();
      return headers.map((key) => cell(row[key])).join(',');
    }),
  ].join('\r\n');
}
