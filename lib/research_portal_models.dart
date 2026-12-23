import 'adl_question_template.dart';

class ResearchStudy {
  const ResearchStudy({
    required this.id,
    required this.name,
    required this.description,
    required this.ownerUid,
    required this.memberUids,
    required this.memberRoles,
    required this.publishPolicy,
  });

  final String id;
  final String name;
  final String description;
  final String ownerUid;
  final List<String> memberUids;
  final Map<String, String> memberRoles;
  final String publishPolicy;

  bool get reviewRequired => publishPolicy == 'review_required';

  factory ResearchStudy.fromMap(String id, Map<String, dynamic> data) {
    final rawMembers = data['member_uids'];
    final rawRoles = data['member_roles'];
    return ResearchStudy(
      id: id,
      name: (data['name'] as String? ?? '').trim(),
      description: (data['description'] as String? ?? '').trim(),
      ownerUid: data['owner_uid'] as String? ?? '',
      memberUids: rawMembers is List
          ? rawMembers.whereType<String>().toList(growable: false)
          : const [],
      memberRoles: rawRoles is Map
          ? rawRoles.map(
              (key, value) => MapEntry(key.toString(), value.toString()),
            )
          : const {},
      publishPolicy: data['publish_policy'] as String? ?? 'review_required',
    );
  }
}

class StudyMember {
  const StudyMember({
    required this.uid,
    required this.email,
    required this.role,
  });

  final String uid;
  final String email;
  final String role;

  factory StudyMember.fromMap(String uid, Map<String, dynamic> data) =>
      StudyMember(
        uid: uid,
        email: data['email'] as String? ?? '',
        role: data['role'] as String? ?? 'editor',
      );
}

class AdlQuestion {
  const AdlQuestion({
    required this.id,
    required this.variableName,
    required this.activityCode,
    required this.prompt,
    required this.responseType,
    required this.active,
    this.topic = '',
    this.template,
  });

  final String id;
  final String variableName;
  final String activityCode;
  final String prompt;
  final String responseType;
  final bool active;
  final String topic;
  final AdlQuestionTemplate? template;

  String get displayTopic => topic.isEmpty
      ? (activityCode.isEmpty ? variableName : activityCode).replaceAll(
          '_',
          ' ',
        )
      : topic;

  factory AdlQuestion.fromMap(String id, Map<String, dynamic> data) =>
      AdlQuestion(
        id: id,
        variableName: data['variable_name'] as String? ?? '',
        activityCode: data['activity_code'] as String? ?? '',
        prompt: data['prompt'] as String? ?? '',
        responseType: data['response_type'] as String? ?? 'time',
        active: data['active'] as bool? ?? true,
        topic: data['topic'] as String? ?? '',
        template: AdlQuestionTemplate.fromMap(data['template']),
      );
}

class EndOfDaySurvey {
  const EndOfDaySurvey({
    required this.draftQuestionIds,
    required this.draftStatus,
    required this.draftRevision,
    this.activeVersionId,
  });

  const EndOfDaySurvey.empty()
    : draftQuestionIds = const [],
      draftStatus = 'draft',
      draftRevision = 0,
      activeVersionId = null;

  final List<String> draftQuestionIds;
  final String draftStatus;
  final int draftRevision;
  final String? activeVersionId;

  factory EndOfDaySurvey.fromMap(Map<String, dynamic> data) {
    final rawIds = data['draft_question_ids'];
    return EndOfDaySurvey(
      draftQuestionIds: rawIds is List
          ? rawIds.whereType<String>().toList(growable: false)
          : const [],
      draftStatus: data['draft_status'] as String? ?? 'draft',
      draftRevision: (data['draft_revision'] as num?)?.toInt() ?? 0,
      activeVersionId: data['active_version_id'] as String?,
    );
  }
}

class StudyParticipant {
  const StudyParticipant({
    required this.uid,
    required this.participantCode,
    required this.displayName,
    required this.active,
  });

  final String uid;
  final String participantCode;
  final String displayName;
  final bool active;

  factory StudyParticipant.fromMap(String uid, Map<String, dynamic> data) =>
      StudyParticipant(
        uid: uid,
        participantCode: data['participant_code'] as String? ?? '',
        displayName: data['display_name'] as String? ?? '',
        active: data['active'] as bool? ?? true,
      );
}

class PublishedSurveyVersion {
  const PublishedSurveyVersion({
    required this.id,
    required this.questions,
    this.publishedAt,
  });

  final String id;
  final List<Map<String, dynamic>> questions;
  final DateTime? publishedAt;

  bool get usesEvents => questions.any(
    (question) =>
        AdlQuestionTemplate.fromMap(question['template'])?.usesEvents == true,
  );

  factory PublishedSurveyVersion.fromMap(String id, Map<String, dynamic> data) {
    final rawQuestions = data['question_snapshots'];
    return PublishedSurveyVersion(
      id: id,
      questions: rawQuestions is List
          ? rawQuestions
                .whereType<Map>()
                .map((item) => Map<String, dynamic>.from(item))
                .toList(growable: false)
          : const [],
      publishedAt: _parseDate(data['published_at']),
    );
  }

  static DateTime? _parseDate(Object? value) {
    if (value == null) return null;
    if (value is DateTime) return value;
    try {
      return (value as dynamic).toDate() as DateTime;
    } catch (_) {
      return null;
    }
  }
}
