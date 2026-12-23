enum AdlQuestionKind {
  sensor('Sensor event', 'sensor_event'),
  confidence('Model confidence', 'model_confidence'),
  fixedTime('Fixed time', 'fixed_time');

  const AdlQuestionKind(this.label, this.code);

  final String label;
  final String code;
}

class AdlQuestionTemplate {
  const AdlQuestionTemplate({
    required this.kind,
    required this.phrase,
    this.sensorTopic,
    this.sensorEvent,
    this.modelVersion,
    this.predictionCode,
    this.confidenceBelow,
    this.timeOfDay,
  });

  final AdlQuestionKind kind;
  final String phrase;
  final String? sensorTopic;
  final String? sensorEvent;
  final String? modelVersion;
  final String? predictionCode;
  final int? confidenceBelow;
  final String? timeOfDay;

  bool get usesEvents => kind != AdlQuestionKind.fixedTime;

  static AdlQuestionTemplate? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final kind = AdlQuestionKind.values
        .where((kind) => kind.code == raw['kind'])
        .firstOrNull;
    if (kind == null || raw['phrase'] is! String) return null;
    return AdlQuestionTemplate(
      kind: kind,
      phrase: raw['phrase'] as String,
      sensorTopic: raw['sensor_topic'] as String?,
      sensorEvent: raw['sensor_event'] as String?,
      modelVersion: raw['model_version'] as String?,
      predictionCode: raw['prediction_code'] as String?,
      confidenceBelow: raw['confidence_below_percent'] as int?,
      timeOfDay: raw['time_of_day'] as String?,
    );
  }

  Map<String, Object?> toMap() => {
    'kind': kind.code,
    'phrase': phrase,
    if (kind == AdlQuestionKind.sensor) ...{
      'sensor_topic': sensorTopic,
      'sensor_event': sensorEvent,
    },
    if (kind == AdlQuestionKind.confidence) ...{
      'model_version': modelVersion,
      'prediction_code': predictionCode,
      'confidence_below_percent': confidenceBelow,
    },
    if (kind == AdlQuestionKind.fixedTime) 'time_of_day': timeOfDay,
  };

  String prompt(String responseType) {
    final activity = phrase.trim().replaceFirst(RegExp(r'[?!.]+$'), '');
    final activityAtTime = kind == AdlQuestionKind.fixedTime
        ? '$activity around $timeOfDay today'
        : '$activity today';
    return switch (responseType) {
      'short_text' => '$activity at $timeOfDay today?',
      'yes_no_time' => 'Did you $activityAtTime? If yes, about what time?',
      'multiple_times' => 'About what times did you $activityAtTime?',
      _ => 'About what time did you $activityAtTime?',
    };
  }

  bool includesFor(Iterable<Map<String, dynamic>> events) => switch (kind) {
    AdlQuestionKind.fixedTime => true,
    AdlQuestionKind.sensor => events.any(
      (event) =>
          event['source'] == 'real_zigbee_pir' &&
          event['mqtt_topic'] == sensorTopic &&
          (event['event_code'] == sensorEvent ||
              (sensorEvent == 'motion_detected' &&
                  event['raw_payload'] is Map &&
                  event['raw_payload']['occupancy'] == true)),
    ),
    AdlQuestionKind.confidence => events.any((event) {
      final confidence = event['confidence'];
      return event['model_version'] == modelVersion &&
          event['activity_code'] == predictionCode &&
          event['source'] != 'real_zigbee_pir' &&
          confidence is num &&
          confidence >= 0 &&
          confidence <= 1 &&
          confidenceBelow != null &&
          confidence < confidenceBelow! / 100;
    }),
  };
}

String adlTopicCode(String topic) {
  final normalized = topic.trim().toLowerCase();
  var code = normalized
      .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
      .replaceAll(RegExp(r'^_+|_+$'), '');
  if (code.isEmpty) {
    code = normalized.runes.map((rune) => rune.toRadixString(16)).join('_');
  }
  if (code.length < 2 || !RegExp(r'^[a-z]').hasMatch(code)) {
    code = 'topic_$code';
  }
  return code.length > 64 ? code.substring(0, 64) : code;
}
