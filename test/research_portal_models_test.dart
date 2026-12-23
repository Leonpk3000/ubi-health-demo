import 'package:flutter_test/flutter_test.dart';
import 'package:ubi_health_lt/research_portal_models.dart';

void main() {
  test('study membership and publishing policy are parsed', () {
    final study = ResearchStudy.fromMap('study-1', {
      'name': 'ADL Pilot',
      'description': 'Pilot study',
      'owner_uid': 'owner-1',
      'member_uids': ['owner-1', 'editor-1'],
      'member_roles': {'owner-1': 'owner', 'editor-1': 'editor'},
      'publish_policy': 'review_required',
    });

    expect(study.id, 'study-1');
    expect(study.reviewRequired, isTrue);
    expect(study.memberRoles['editor-1'], 'editor');
  });

  test('end-of-day draft defaults remain safe', () {
    const survey = EndOfDaySurvey.empty();

    expect(survey.draftQuestionIds, isEmpty);
    expect(survey.draftStatus, 'draft');
    expect(survey.activeVersionId, isNull);
  });
}
