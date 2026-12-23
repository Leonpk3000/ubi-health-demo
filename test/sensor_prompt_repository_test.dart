import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ubi_health_lt/sensor_prompt.dart';

void main() {
  test('HTTP repository parses a generated fake survey batch', () async {
    final client = MockClient((request) async {
      expect(request.url.path, '/prompts');
      return http.Response(
        jsonEncode({
          'prompts': [
            {
              'id': 'fake-1',
              'activity_code': 'eating',
              'activity_label': 'eating a meal or snack',
              'confidence': .61,
              'detected_at': '2026-10-18T12:00:00-05:00',
              'created_at': '2026-10-18T20:00:00-05:00',
              'expires_at': '2026-10-19T20:00:00-05:00',
              'model_version': 'FAKE-ADL-MODEL-1',
              'status': 'pending',
            },
            {
              'id': 'fake-2',
              'activity_code': 'bathing',
              'activity_label': 'bathing or showering',
              'confidence': .72,
              'detected_at': '2026-10-18T16:00:00-05:00',
              'created_at': '2026-10-18T20:00:00-05:00',
              'expires_at': '2026-10-19T20:00:00-05:00',
              'model_version': 'FAKE-ADL-MODEL-1',
              'status': 'pending',
            },
          ],
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    final repository = HttpSensorPromptRepository(
      baseUrl: 'http://127.0.0.1:8765/',
      pollInterval: const Duration(days: 1),
      client: client,
    );

    final prompts = await repository.watchPending().first;

    expect(prompts.map((item) => item.id), ['fake-1', 'fake-2']);
    expect(prompts.first.activityLabel, 'eating a meal or snack');
    expect(prompts.first.confidence, .61);
  });

  test('HTTP repository posts the participant response', () async {
    late Map<String, dynamic> posted;
    final client = MockClient((request) async {
      expect(request.method, 'POST');
      expect(request.url.path, '/responses/fake-1');
      posted = Map<String, dynamic>.from(jsonDecode(request.body) as Map);
      return http.Response('{"status":"answered"}', 200);
    });
    final repository = HttpSensorPromptRepository(
      baseUrl: 'http://127.0.0.1:8765',
      client: client,
    );
    final reportedAt = DateTime(2026, 10, 18, 12, 30);

    await repository.submit(
      SensorConfirmation(
        promptId: 'fake-1',
        activityCode: 'eating',
        activityLabel: 'eating a meal or snack',
        modelConfidence: .61,
        modelDetectedAt: DateTime(2026, 10, 18, 12),
        modelVersion: 'FAKE-ADL-MODEL-1',
        answer: SensorConfirmationAnswer.confirmed,
        reportedActivityAt: reportedAt,
        answeredAt: DateTime(2026, 10, 18, 20),
        responseSeconds: 12,
        utcOffsetMinutes: -300,
        demo: false,
        synced: false,
      ),
    );

    expect(posted['answer'], 'confirmed');
    expect(
      posted['reported_activity_at'],
      reportedAt.toUtc().toIso8601String(),
    );
    expect(posted['model_confidence'], .61);
  });

  test(
    'HTTP repository retains selected and unasked model decisions',
    () async {
      final client = MockClient((request) async {
        expect(request.url.path, '/audit');
        return http.Response(
          jsonEncode({
            'all_model_outputs': [
              {
                'id': 'eat-breakfast',
                'activity_code': 'eating',
                'activity_label': 'eating a meal or snack',
                'confidence': .58,
                'detected_at': '2026-10-18T08:10:00-05:00',
                'created_at': '2026-10-18T20:00:00-05:00',
                'model_version': 'FAKE-ADL-MODEL-1',
                'selected_for_question': true,
                'selection_reason': 'uncertain_confidence',
              },
              {
                'id': 'door-high-confidence',
                'activity_code': 'opening_door',
                'activity_label': 'opening or passing through a door',
                'confidence': .94,
                'detected_at': '2026-10-18T09:00:00-05:00',
                'created_at': '2026-10-18T20:00:00-05:00',
                'model_version': 'FAKE-ADL-MODEL-1',
                'selected_for_question': false,
                'selection_reason': 'above_confidence_band',
              },
            ],
          }),
          200,
        );
      });
      final repository = HttpSensorPromptRepository(
        baseUrl: 'http://127.0.0.1:8765',
        client: client,
      );

      final audit = await repository.fetchAudit();

      expect(audit, hasLength(2));
      expect(audit.first.confidence, .58);
      expect(audit.first.selectedForQuestion, isTrue);
      expect(audit.last.selectedForQuestion, isFalse);
      expect(audit.last.selectionReason, 'above_confidence_band');
    },
  );
}
