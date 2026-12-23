import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'firebase_config.dart';

enum SensorConfirmationAnswer { confirmed, rejected, unsure }

/// One model inference selected by the research backend for participant review.
///
/// The backend, not the phone, decides which inferences are uncertain enough to
/// ask about. Keeping that decision server-side makes the threshold versioned
/// and auditable while the app remains a small confirmation interface.
class SensorInferencePrompt {
  const SensorInferencePrompt({
    required this.id,
    required this.activityCode,
    required this.activityLabel,
    required this.confidence,
    required this.detectedAt,
    required this.createdAt,
    required this.modelVersion,
    this.expiresAt,
    this.demo = false,
    this.selectedForQuestion = true,
    this.selectionReason = 'uncertain_confidence',
  });

  final String id;
  final String activityCode;
  final String activityLabel;
  final double confidence;
  final DateTime detectedAt;
  final DateTime createdAt;
  final DateTime? expiresAt;
  final String modelVersion;
  final bool demo;
  final bool selectedForQuestion;
  final String selectionReason;

  SensorInferencePrompt copyWith({
    bool? selectedForQuestion,
    String? selectionReason,
  }) => SensorInferencePrompt(
    id: id,
    activityCode: activityCode,
    activityLabel: activityLabel,
    confidence: confidence,
    detectedAt: detectedAt,
    createdAt: createdAt,
    modelVersion: modelVersion,
    expiresAt: expiresAt,
    demo: demo,
    selectedForQuestion: selectedForQuestion ?? this.selectedForQuestion,
    selectionReason: selectionReason ?? this.selectionReason,
  );

  bool isExpiredAt(DateTime time) =>
      expiresAt != null && !time.isBefore(expiresAt!);

  factory SensorInferencePrompt.fromFirestore(
    String id,
    Map<String, dynamic> data,
  ) {
    final activityCode = data['activity_code'];
    final activityLabel = data['activity_label'];
    final confidence = data['confidence'];
    final detectedAt = _date(data['detected_at']);
    final createdAt = _date(data['created_at']);
    final modelVersion = data['model_version'];
    if (activityCode is! String ||
        activityCode.trim().isEmpty ||
        activityLabel is! String ||
        activityLabel.trim().isEmpty ||
        confidence is! num ||
        confidence < 0 ||
        confidence > 1 ||
        detectedAt == null ||
        createdAt == null ||
        modelVersion is! String ||
        modelVersion.trim().isEmpty) {
      throw const FormatException('Invalid sensor prompt document.');
    }
    return SensorInferencePrompt(
      id: id,
      activityCode: activityCode.trim(),
      activityLabel: activityLabel.trim(),
      confidence: confidence.toDouble(),
      detectedAt: detectedAt.toLocal(),
      createdAt: createdAt.toLocal(),
      expiresAt: _date(data['expires_at'])?.toLocal(),
      modelVersion: modelVersion.trim(),
      demo: data['demo'] as bool? ?? false,
      selectedForQuestion: data['selected_for_question'] as bool? ?? true,
      selectionReason:
          data['selection_reason'] as String? ?? 'uncertain_confidence',
    );
  }

  Map<String, dynamic> toLocalJson() => {
    'id': id,
    'activity_code': activityCode,
    'activity_label': activityLabel,
    'confidence': confidence,
    'detected_at': detectedAt.toUtc().toIso8601String(),
    'created_at': createdAt.toUtc().toIso8601String(),
    'expires_at': expiresAt?.toUtc().toIso8601String(),
    'model_version': modelVersion,
    'demo': demo,
    'selected_for_question': selectedForQuestion,
    'selection_reason': selectionReason,
  };

  factory SensorInferencePrompt.fromLocalJson(Map<String, dynamic> data) {
    final id = data['id'];
    if (id is! String || id.isEmpty) {
      throw const FormatException('Invalid saved sensor inference.');
    }
    return SensorInferencePrompt.fromFirestore(id, data);
  }

  static DateTime? _date(Object? value) {
    if (value == null) return null;
    if (value is DateTime) return value;
    if (value is Timestamp) return value.toDate();
    if (value is String) return DateTime.tryParse(value);
    return null;
  }
}

class SensorConfirmation {
  const SensorConfirmation({
    required this.promptId,
    required this.activityCode,
    required this.activityLabel,
    required this.modelConfidence,
    required this.modelDetectedAt,
    required this.modelVersion,
    required this.answer,
    required this.answeredAt,
    required this.responseSeconds,
    required this.utcOffsetMinutes,
    required this.demo,
    required this.synced,
    this.reportedActivityAt,
  });

  final String promptId;
  final String activityCode;
  final String activityLabel;
  final double modelConfidence;
  final DateTime modelDetectedAt;
  final String modelVersion;
  final SensorConfirmationAnswer answer;
  final DateTime? reportedActivityAt;
  final DateTime answeredAt;
  final int responseSeconds;
  final int utcOffsetMinutes;
  final bool demo;
  final bool synced;

  SensorConfirmation copyWith({bool? synced}) => SensorConfirmation(
    promptId: promptId,
    activityCode: activityCode,
    activityLabel: activityLabel,
    modelConfidence: modelConfidence,
    modelDetectedAt: modelDetectedAt,
    modelVersion: modelVersion,
    answer: answer,
    reportedActivityAt: reportedActivityAt,
    answeredAt: answeredAt,
    responseSeconds: responseSeconds,
    utcOffsetMinutes: utcOffsetMinutes,
    demo: demo,
    synced: synced ?? this.synced,
  );

  Map<String, dynamic> toLocalJson() => {
    'prompt_id': promptId,
    'activity_code': activityCode,
    'activity_label': activityLabel,
    'model_confidence': modelConfidence,
    'model_detected_at': modelDetectedAt.toUtc().toIso8601String(),
    'model_version': modelVersion,
    'answer': answer.name,
    'reported_activity_at': reportedActivityAt?.toUtc().toIso8601String(),
    'answered_at': answeredAt.toUtc().toIso8601String(),
    'response_seconds': responseSeconds,
    'utc_offset_minutes': utcOffsetMinutes,
    'demo': demo,
    'synced': synced,
  };

  Map<String, dynamic> toFirestoreResponse() => {
    'answer': answer.name,
    'reported_activity_at': reportedActivityAt == null
        ? null
        : Timestamp.fromDate(reportedActivityAt!.toUtc()),
    'answered_at': FieldValue.serverTimestamp(),
    'client_answered_at': Timestamp.fromDate(answeredAt.toUtc()),
    'response_seconds': responseSeconds,
    'utc_offset_minutes': utcOffsetMinutes,
  };

  factory SensorConfirmation.fromLocalJson(Map<String, dynamic> data) {
    return SensorConfirmation(
      promptId: data['prompt_id'] as String,
      activityCode: data['activity_code'] as String,
      activityLabel: data['activity_label'] as String,
      modelConfidence: (data['model_confidence'] as num).toDouble(),
      modelDetectedAt: DateTime.parse(data['model_detected_at'] as String)
          .toLocal(),
      modelVersion: data['model_version'] as String,
      answer: SensorConfirmationAnswer.values.byName(data['answer'] as String),
      reportedActivityAt: data['reported_activity_at'] == null
          ? null
          : DateTime.parse(data['reported_activity_at'] as String).toLocal(),
      answeredAt: DateTime.parse(data['answered_at'] as String).toLocal(),
      responseSeconds: data['response_seconds'] as int,
      utcOffsetMinutes: data['utc_offset_minutes'] as int,
      demo: data['demo'] as bool? ?? false,
      synced: data['synced'] as bool? ?? false,
    );
  }
}

abstract class SensorPromptRepository {
  Stream<List<SensorInferencePrompt>> watchPending();
  Future<void> submit(SensorConfirmation confirmation);

  /// Optional model-decision audit. Production backends may retain this in a
  /// protected researcher collection rather than the participant inbox.
  Future<List<SensorInferencePrompt>> fetchAudit() async => const [];
}

/// Participant-owned Firestore inbox.
///
/// Trusted sensor/AI services create documents at
/// `sensor_prompt_inbox/{firebaseUid}/prompts/{eventId}`. The participant can
/// read only their own inbox and can write only the response fields allowed by
/// Firestore Security Rules.
class FirestoreSensorPromptRepository implements SensorPromptRepository {
  FirebaseFirestore? _firestore;
  FirebaseAuth? _auth;

  Future<String> _initialize() async {
    await FirebaseConfig.ensureInitialized();
    _firestore ??= FirebaseFirestore.instance;
    _auth ??= FirebaseAuth.instance;

    if (_auth!.currentUser == null) {
      await _auth!.signInAnonymously();
    }

    final uid = _auth!.currentUser!.uid;
    debugPrint('CURRENT FIREBASE PARTICIPANT UID: $uid');
    return uid;
  }

  Future<CollectionReference<Map<String, dynamic>>> _prompts() async {
    final uid = await _initialize();
    return _firestore!
        .collection('sensor_prompt_inbox')
        .doc(uid)
        .collection('prompts');
  }

  @override
  Stream<List<SensorInferencePrompt>> watchPending() async* {
    final prompts = await _prompts();
    yield* prompts.where('status', isEqualTo: 'pending').snapshots().map((
      snapshot,
    ) {
      final parsed = <SensorInferencePrompt>[];
      for (final document in snapshot.docs) {
        try {
          parsed.add(
            SensorInferencePrompt.fromFirestore(document.id, document.data()),
          );
        } on FormatException {
          // Ignore malformed server documents; do not block valid prompts.
        }
      }
      parsed.sort((a, b) => a.detectedAt.compareTo(b.detectedAt));
      return parsed;
    });
  }

  @override
  Future<void> submit(SensorConfirmation confirmation) async {
    final prompts = await _prompts();
    await prompts.doc(confirmation.promptId).update({
      'status': 'answered',
      'response': confirmation.toFirestoreResponse(),
    });
  }

  @override
  Future<List<SensorInferencePrompt>> fetchAudit() async => const [];
}

/// Polling repository used by the local fake-sensor test service.
///
/// Start the Python service in [FAKE_SENSOR_TESTING.md], then launch Flutter
/// with `--dart-define=FAKE_SENSOR_FEED_URL=http://127.0.0.1:8765`. No Firebase
/// credentials or physical sensor are needed for this research-flow test.
class HttpSensorPromptRepository implements SensorPromptRepository {
  HttpSensorPromptRepository({
    required String baseUrl,
    this.pollInterval = const Duration(seconds: 2),
    http.Client? client,
  }) : baseUrl = baseUrl.replaceFirst(RegExp(r'/$'), ''),
       _client = client ?? http.Client();

  final String baseUrl;
  final Duration pollInterval;
  final http.Client _client;

  @override
  Stream<List<SensorInferencePrompt>> watchPending() async* {
    while (true) {
      final response = await _client.get(Uri.parse('$baseUrl/prompts'));
      if (response.statusCode != 200) {
        throw StateError(
          'Fake sensor service returned HTTP ${response.statusCode}.',
        );
      }
      final body = jsonDecode(response.body);
      if (body is! Map || body['prompts'] is! List) {
        throw const FormatException('Invalid fake sensor response.');
      }
      final prompts = <SensorInferencePrompt>[];
      for (final item in body['prompts'] as List) {
        if (item is! Map) continue;
        final data = Map<String, dynamic>.from(item);
        final id = data['id'];
        if (id is! String || id.trim().isEmpty) continue;
        try {
          prompts.add(SensorInferencePrompt.fromFirestore(id, data));
        } on FormatException {
          // Ignore one malformed generated event without hiding valid events.
        }
      }
      prompts.sort((a, b) => a.detectedAt.compareTo(b.detectedAt));
      yield prompts;
      await Future<void>.delayed(pollInterval);
    }
  }

  @override
  Future<void> submit(SensorConfirmation confirmation) async {
    final response = await _client.post(
      Uri.parse(
        '$baseUrl/responses/${Uri.encodeComponent(confirmation.promptId)}',
      ),
      headers: const {'content-type': 'application/json'},
      body: jsonEncode(confirmation.toLocalJson()),
    );
    if (response.statusCode != 200) {
      throw StateError(
        'Fake sensor service rejected the response with HTTP ${response.statusCode}.',
      );
    }
  }

  @override
  Future<List<SensorInferencePrompt>> fetchAudit() async {
    final response = await _client.get(Uri.parse('$baseUrl/audit'));
    if (response.statusCode != 200) return const [];
    final body = jsonDecode(response.body);
    if (body is! Map || body['all_model_outputs'] is! List) return const [];
    final results = <SensorInferencePrompt>[];
    for (final item in body['all_model_outputs'] as List) {
      if (item is! Map) continue;
      final data = Map<String, dynamic>.from(item);
      final id = data['id'];
      if (id is! String || id.isEmpty) continue;
      try {
        results.add(SensorInferencePrompt.fromFirestore(id, data));
      } on FormatException {
        // Keep the remaining valid model decisions.
      }
    }
    return results;
  }
}
