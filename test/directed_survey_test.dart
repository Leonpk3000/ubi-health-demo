import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ubi_health_lt/directed_survey.dart';

void main() {
  test('assigned survey questions retain published order', () {
    final assignment = DirectedSurveyAssignment.fromMap('assignment-1', {
      'study_id': 'study-1',
      'study_name': 'ADL Pilot',
      'survey_id': 'end_of_day',
      'survey_version_id': 'version-1',
      'survey_name': 'End of Day Survey',
      'question_snapshots': [
        {
          'question_id': 'eating_times',
          'variable_name': 'eating_times',
          'activity_code': 'eating',
          'prompt': 'When did you eat?',
          'response_type': 'multiple_times',
          'display_order': 1,
        },
        {
          'question_id': 'bathing_time',
          'variable_name': 'bathing_time',
          'activity_code': 'bathing',
          'prompt': 'When did you bathe?',
          'response_type': 'time',
          'display_order': 0,
        },
      ],
      'assigned_at': Timestamp.fromDate(DateTime(2026, 11, 15, 17)),
      'due_at': Timestamp.fromDate(DateTime(2026, 11, 15, 23, 59)),
      'status': 'pending',
    });

    expect(assignment.questions.map((item) => item.id), [
      'bathing_time',
      'eating_times',
    ]);
    expect(assignment.questions.last.responseType, 'multiple_times');
  });

  test('answer serializes stable analysis identifiers and times', () {
    final answer = DirectedSurveyAnswer(
      questionId: 'eating_times',
      variableName: 'eating_times',
      responseType: 'multiple_times',
      occurred: null,
      reportedTimes: [
        DateTime(2026, 11, 15, 8),
        DateTime(2026, 11, 15, 12, 30),
      ],
    ).toFirestore();

    expect(answer['variable_name'], 'eating_times');
    expect(answer['reported_times'], hasLength(2));
  });
}
