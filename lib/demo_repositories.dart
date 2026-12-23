import 'dart:async';

import 'adl_question_template.dart';
import 'directed_survey.dart';
import 'ema_data.dart';
import 'research_portal_models.dart';
import 'research_portal_repository.dart';
import 'study_protocol.dart';
import 'study_protocol_repository.dart';

/// Synthetic records for the public portfolio. No Firebase SDK calls are made
/// by these repositories. The same widgets and question predicates are reused.
class DemoWorkspace {
  static const owner = 'demo-researcher';
  static const participantA = 'demo-participant-a';
  static const participantB = 'demo-participant-b';

  final _changes = StreamController<void>.broadcast();
  final studies = <String, ResearchStudy>{};
  final questions = <String, List<AdlQuestion>>{};
  final surveys = <String, EndOfDaySurvey>{};
  final versions = <String, List<PublishedSurveyVersion>>{};
  final participants = <String, List<StudyParticipant>>{};
  final members = <String, List<StudyMember>>{};
  final inboxes = <String, Map<String, Map<String, dynamic>>>{};
  int _nextId = 0;

  String nextId(String prefix) => '${prefix}_${++_nextId}';

  Stream<T> watch<T>(T Function() read) => Stream.multi((controller) {
    final subscription = _changes.stream.listen((_) => controller.add(read()));
    controller.add(read());
    controller.onCancel = subscription.cancel;
  });

  void changed() => _changes.add(null);
  Future<void> dispose() => _changes.close();

  List<Map<String, dynamic>> eventsFor(String uid) => [
    if (uid == participantA)
      {
        'source': 'real_zigbee_pir',
        'mqtt_topic': 'zigbee2mqtt/kitchen_motion_01',
        'event_code': 'motion_detected',
        'raw_payload': {'occupancy': true},
      },
    {
      'source': 'fake_sensor_model',
      'model_version': 'VIBRATION-FAKE-1',
      'activity_code': 'eating',
      'confidence': uid == participantB ? 0.62 : 0.91,
    },
  ];
}

class DemoResearcherRepository extends ResearchPortalRepository {
  DemoResearcherRepository(this.workspace);
  final DemoWorkspace workspace;

  @override
  String get researcherUid => DemoWorkspace.owner;

  @override
  String get researcherEmail => 'researcher@example.test';

  @override
  Future<void> initialize() async {}

  Future<void> seed() async {
    final studyId = await createStudy(
      name: 'Daily Activity Demo',
      description: 'A synthetic study with two demonstration participants.',
      publishPolicy: 'direct_publish',
      ownerEmail: researcherEmail,
    );
    await addMember(
      studyId: studyId,
      memberUid: 'demo-editor',
      email: 'editor@example.test',
      role: 'editor',
    );
    await addParticipant(
      studyId: studyId,
      participantUid: DemoWorkspace.participantA,
      participantCode: 'P001',
      displayName: 'Demo participant A',
    );
    await addParticipant(
      studyId: studyId,
      participantUid: DemoWorkspace.participantB,
      participantCode: 'P002',
      displayName: 'Demo participant B',
    );
    const templates = [
      (
        'Kitchen use',
        'yes_no_time',
        AdlQuestionTemplate(
          kind: AdlQuestionKind.sensor,
          phrase: 'use the kitchen',
          sensorTopic: 'zigbee2mqtt/kitchen_motion_01',
          sensorEvent: 'motion_detected',
        ),
      ),
      (
        'Eating',
        'yes_no_time',
        AdlQuestionTemplate(
          kind: AdlQuestionKind.confidence,
          phrase: 'eat dinner',
          modelVersion: 'VIBRATION-FAKE-1',
          predictionCode: 'eating',
          confidenceBelow: 80,
        ),
      ),
      (
        'Morning mood',
        'short_text',
        AdlQuestionTemplate(
          kind: AdlQuestionKind.fixedTime,
          phrase: 'How did you feel',
          timeOfDay: '08:00',
        ),
      ),
    ];
    for (final (topic, responseType, template) in templates) {
      await saveQuestion(
        studyId: studyId,
        topic: topic,
        prompt: template.prompt(responseType),
        responseType: responseType,
        active: true,
        template: template,
      );
    }
    await saveDraft(
      studyId,
      workspace.questions[studyId]!.map((q) => q.id).toList(),
    );
    await publishEndOfDaySurvey(studyId);
    final now = DateTime.now();
    await assignSurvey(
      study: workspace.studies[studyId]!,
      version: workspace.versions[studyId]!.first,
      participants: workspace.participants[studyId]!,
      dueAt: DateTime(now.year, now.month, now.day, 23, 59, 59),
    );
  }

  @override
  Stream<List<ResearchStudy>> watchStudies() =>
      workspace.watch(() => workspace.studies.values.toList());

  @override
  Future<String> createStudy({
    required String name,
    required String description,
    required String publishPolicy,
    required String ownerEmail,
  }) async {
    final id = workspace.nextId('study');
    workspace.studies[id] = ResearchStudy(
      id: id,
      name: name,
      description: description,
      ownerUid: researcherUid,
      memberUids: [researcherUid],
      memberRoles: {researcherUid: 'owner'},
      publishPolicy: publishPolicy,
    );
    workspace.questions[id] = [];
    workspace.participants[id] = [];
    workspace.versions[id] = [];
    workspace.surveys[id] = const EndOfDaySurvey.empty();
    workspace.members[id] = [
      StudyMember(uid: researcherUid, email: ownerEmail, role: 'owner'),
    ];
    workspace.changed();
    return id;
  }

  @override
  Stream<List<StudyMember>> watchMembers(String studyId) =>
      workspace.watch(() => List.of(workspace.members[studyId]!));

  @override
  Future<void> addMember({
    required String studyId,
    required String memberUid,
    required String email,
    required String role,
  }) async {
    final members = workspace.members[studyId]!;
    members.removeWhere((member) => member.uid == memberUid);
    members.add(StudyMember(uid: memberUid, email: email, role: role));
    final study = workspace.studies[studyId]!;
    workspace.studies[studyId] = ResearchStudy(
      id: study.id,
      name: study.name,
      description: study.description,
      ownerUid: study.ownerUid,
      publishPolicy: study.publishPolicy,
      memberUids: members.map((member) => member.uid).toList(),
      memberRoles: {for (final member in members) member.uid: member.role},
    );
    workspace.changed();
  }

  @override
  Stream<List<AdlQuestion>> watchQuestions(String studyId) =>
      workspace.watch(() => List.of(workspace.questions[studyId]!));

  @override
  Future<void> saveQuestion({
    required String studyId,
    AdlQuestion? existing,
    required String topic,
    required String prompt,
    required String responseType,
    required bool active,
    AdlQuestionTemplate? template,
  }) async {
    final questions = workspace.questions[studyId]!;
    final code = adlTopicCode(topic);
    final id =
        existing?.id ??
        (questions.any((question) => question.id == code)
            ? workspace.nextId(code)
            : code);
    final question = AdlQuestion(
      id: id,
      variableName: existing?.variableName ?? id,
      activityCode: code,
      topic: topic,
      prompt: prompt,
      responseType: responseType,
      active: active,
      template: template,
    );
    final index = questions.indexWhere((item) => item.id == id);
    if (index < 0) {
      questions.add(question);
    } else {
      questions[index] = question;
    }
    workspace.changed();
  }

  @override
  Stream<EndOfDaySurvey> watchEndOfDaySurvey(String studyId) =>
      workspace.watch(() => workspace.surveys[studyId]!);

  @override
  Future<void> saveDraft(String studyId, List<String> questionIds) async {
    final current = workspace.surveys[studyId]!;
    workspace.surveys[studyId] = EndOfDaySurvey(
      draftQuestionIds: List.of(questionIds),
      draftStatus: 'draft',
      draftRevision: current.draftRevision + 1,
      activeVersionId: current.activeVersionId,
    );
    workspace.changed();
  }

  void _setStatus(String studyId, String status, {String? versionId}) {
    final current = workspace.surveys[studyId]!;
    workspace.surveys[studyId] = EndOfDaySurvey(
      draftQuestionIds: current.draftQuestionIds,
      draftStatus: status,
      draftRevision: current.draftRevision,
      activeVersionId: versionId ?? current.activeVersionId,
    );
    workspace.changed();
  }

  @override
  Future<void> submitForReview(String studyId) async =>
      _setStatus(studyId, 'in_review');

  @override
  Future<void> returnToDraft(String studyId) async =>
      _setStatus(studyId, 'draft');

  @override
  Future<String> publishEndOfDaySurvey(String studyId) async {
    final survey = workspace.surveys[studyId]!;
    final study = workspace.studies[studyId]!;
    if (study.reviewRequired && survey.draftStatus != 'in_review') {
      throw StateError('Submit the draft for review before publishing.');
    }
    if (survey.draftQuestionIds.isEmpty) {
      throw StateError('Save a draft containing at least one question.');
    }
    final questions = workspace.questions[studyId]!;
    final snapshots = <Map<String, dynamic>>[];
    for (final id in survey.draftQuestionIds) {
      final question = questions.firstWhere((item) => item.id == id);
      if (!question.active) throw StateError('Inactive question: $id');
      snapshots.add({
        'question_id': question.id,
        'variable_name': question.variableName,
        'activity_code': question.activityCode,
        'topic': question.displayTopic,
        'prompt': question.prompt,
        'response_type': question.responseType,
        if (question.template != null) 'template': question.template!.toMap(),
        'display_order': snapshots.length,
      });
    }
    final versionId = workspace.nextId('version');
    workspace.versions[studyId]!.insert(
      0,
      PublishedSurveyVersion(
        id: versionId,
        questions: List.unmodifiable(snapshots),
        publishedAt: DateTime.now(),
      ),
    );
    _setStatus(studyId, 'published', versionId: versionId);
    return versionId;
  }

  @override
  Stream<List<StudyParticipant>> watchParticipants(String studyId) =>
      workspace.watch(() => List.of(workspace.participants[studyId]!));

  @override
  Future<void> addParticipant({
    required String studyId,
    required String participantUid,
    required String participantCode,
    required String displayName,
  }) async {
    final participants = workspace.participants[studyId]!;
    participants.removeWhere((p) => p.uid == participantUid);
    participants.add(
      StudyParticipant(
        uid: participantUid,
        participantCode: participantCode,
        displayName: displayName,
        active: true,
      ),
    );
    workspace.changed();
  }

  @override
  Stream<List<PublishedSurveyVersion>> watchPublishedVersions(String studyId) =>
      workspace.watch(() => List.of(workspace.versions[studyId]!));

  @override
  Future<int> assignSurvey({
    required ResearchStudy study,
    required PublishedSurveyVersion version,
    required List<StudyParticipant> participants,
    required DateTime dueAt,
  }) async {
    final now = DateTime.now();
    if (version.usesEvents && !sameDay(now, dueAt)) {
      throw StateError('Choose today for event-based questions.');
    }
    int count = 0;
    for (final participant in participants.where((p) => p.active)) {
      final selected = version.questions.where((question) {
        final template = AdlQuestionTemplate.fromMap(question['template']);
        return template?.includesFor(workspace.eventsFor(participant.uid)) ??
            true;
      }).toList();
      if (selected.isEmpty) continue;
      final inbox = workspace.inboxes.putIfAbsent(participant.uid, () => {});
      final id =
          '${study.id}_${version.id}_${dueAt.year}${two(dueAt.month)}${two(dueAt.day)}';
      if (inbox[id]?['status'] == 'completed') continue;
      inbox[id] = {
        'study_id': study.id,
        'study_name': study.name,
        'survey_id': 'end_of_day',
        'survey_version_id': version.id,
        'survey_name': 'End of Day Survey',
        'question_snapshots': selected,
        'assigned_at': now,
        'due_at': dueAt,
        'status': 'pending',
      };
      count++;
    }
    workspace.changed();
    return count;
  }
}

class DemoParticipantRepository extends DirectedSurveyRepository {
  DemoParticipantRepository(this.workspace, this.participantUid);
  final DemoWorkspace workspace;
  @override
  final String participantUid;

  Map<String, Map<String, dynamic>> get _inbox =>
      workspace.inboxes.putIfAbsent(participantUid, () => {});

  @override
  Future<void> initialize() async {}

  @override
  Stream<List<DirectedSurveyAssignment>> watchAssignments() => workspace.watch(
    () => _inbox.entries
        .map(
          (entry) => DirectedSurveyAssignment.fromMap(entry.key, entry.value),
        )
        .toList(),
  );

  @override
  Future<void> submit({
    required DirectedSurveyAssignment assignment,
    required DateTime startedAt,
    required List<DirectedSurveyAnswer> answers,
  }) async {
    final record = _inbox[assignment.id];
    if (record == null || record['status'] != 'pending') {
      throw StateError(
        'This assignment has already been completed or removed.',
      );
    }
    record['status'] = 'completed';
    record['response'] = {
      'answers': answers.map((answer) => answer.toFirestore()).toList(),
      'started_at': startedAt,
      'submitted_at': DateTime.now(),
    };
    workspace.changed();
  }
}

class DemoProtocolRepository implements StudyProtocolRepository {
  StudyProtocol protocol = const StudyProtocol(
    requiredTimes: [9 * 60, 13 * 60, 19 * 60],
    responseWindowMinutes: 30,
    protocolVersion: 'DEMO-1',
    enabled: true,
    updatedAt: null,
  );

  @override
  Future<StudyProtocol?> loadCached({required DateTime now}) async => protocol;

  @override
  Future<StudyProtocol?> fetchRemote() async => protocol;

  @override
  Future<void> saveCurrent(StudyProtocol value) async => protocol = value;

  @override
  Future<ProtocolSyncResult> sync({
    required StudyProtocol? current,
    required DateTime now,
  }) async => ProtocolSyncResult(
    protocol: protocol.isEffectiveAt(now) ? protocol : current,
    changed:
        protocol.isEffectiveAt(now) &&
        current?.protocolVersion != protocol.protocolVersion,
    fromRemote: false,
    pendingProtocol: protocol.isEffectiveAt(now) ? null : protocol,
  );
}

class DemoEmaStore implements EmaStore {
  Map<String, dynamic>? _data;

  @override
  Future<Map<String, dynamic>?> read() async => _data;

  @override
  Future<void> write(Map<String, dynamic> data) async => _data = data;
}
