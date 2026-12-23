import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import 'adl_question_template.dart';
import 'firebase_config.dart';
import 'research_portal_models.dart';

class ResearchPortalRepository {
  ResearchPortalRepository({FirebaseFirestore? firestore, FirebaseAuth? auth})
    : this._(firestore, auth);

  ResearchPortalRepository._(this._firestore, this._auth);

  FirebaseFirestore? _firestore;
  FirebaseAuth? _auth;

  Future<void> initialize() async {
    await FirebaseConfig.ensureInitialized();
    _firestore ??= FirebaseFirestore.instance;
    _auth ??= FirebaseAuth.instance;
  }

  String get _uid {
    final uid = _auth?.currentUser?.uid;
    if (uid == null) throw StateError('A researcher account is required.');
    return uid;
  }

  String get researcherUid => _uid;
  String get researcherEmail => _auth?.currentUser?.email ?? '';

  CollectionReference<Map<String, dynamic>> get _studies =>
      _firestore!.collection('studies');

  Stream<List<ResearchStudy>> watchStudies() {
    final uid = _uid;
    return _studies.where('member_uids', arrayContains: uid).snapshots().map((
      snapshot,
    ) {
      final studies = snapshot.docs
          .map((doc) => ResearchStudy.fromMap(doc.id, doc.data()))
          .toList();
      studies.sort((a, b) => a.name.compareTo(b.name));
      return studies;
    });
  }

  Future<String> createStudy({
    required String name,
    required String description,
    required String publishPolicy,
    required String ownerEmail,
  }) async {
    final study = _studies.doc();
    final member = study.collection('members').doc(_uid);
    final batch = _firestore!.batch();
    batch.set(study, {
      'name': name.trim(),
      'description': description.trim(),
      'owner_uid': _uid,
      'member_uids': [_uid],
      'member_roles': {_uid: 'owner'},
      'publish_policy': publishPolicy,
      'created_at': FieldValue.serverTimestamp(),
      'updated_at': FieldValue.serverTimestamp(),
    });
    batch.set(member, {
      'email': ownerEmail,
      'role': 'owner',
      'active': true,
      'added_by': _uid,
      'created_at': FieldValue.serverTimestamp(),
    });
    await batch.commit();
    return study.id;
  }

  Stream<List<StudyMember>> watchMembers(String studyId) =>
      _studies.doc(studyId).collection('members').snapshots().map((snapshot) {
        final members = snapshot.docs
            .map((doc) => StudyMember.fromMap(doc.id, doc.data()))
            .toList();
        members.sort((a, b) => a.email.compareTo(b.email));
        return members;
      });

  Future<void> addMember({
    required String studyId,
    required String memberUid,
    required String email,
    required String role,
  }) async {
    final study = _studies.doc(studyId);
    final batch = _firestore!.batch();
    batch.update(study, {
      'member_uids': FieldValue.arrayUnion([memberUid]),
      'member_roles.$memberUid': role,
      'updated_at': FieldValue.serverTimestamp(),
    });
    batch.set(study.collection('members').doc(memberUid), {
      'email': email.trim(),
      'role': role,
      'active': true,
      'added_by': _uid,
      'created_at': FieldValue.serverTimestamp(),
    });
    batch.set(study.collection('audit_log').doc(), {
      'action': 'member_added',
      'entity_type': 'member',
      'entity_id': memberUid,
      'created_by': _uid,
      'created_at': FieldValue.serverTimestamp(),
    });
    await batch.commit();
  }

  Stream<List<AdlQuestion>> watchQuestions(String studyId) => _studies
      .doc(studyId)
      .collection('question_bank')
      .snapshots()
      .map((snapshot) {
        final questions = snapshot.docs
            .map((doc) => AdlQuestion.fromMap(doc.id, doc.data()))
            .toList();
        questions.sort((a, b) => a.displayTopic.compareTo(b.displayTopic));
        return questions;
      });

  Future<void> saveQuestion({
    required String studyId,
    AdlQuestion? existing,
    required String topic,
    required String prompt,
    required String responseType,
    required bool active,
    AdlQuestionTemplate? template,
  }) async {
    final study = _studies.doc(studyId);
    final questions = study.collection('question_bank');
    final label = topic.trim();
    final code = adlTopicCode(label);
    await _firestore!.runTransaction((transaction) async {
      var ref = questions.doc(existing?.id ?? code);
      if (existing == null && (await transaction.get(ref)).exists) {
        // The first question owns the plain code. Additional questions can
        // share the topic while keeping distinct, immutable variable names.
        final suffix = questions.doc().id.toLowerCase();
        final base = code.length <= 43 ? code : code.substring(0, 43);
        ref = questions.doc('${base}_$suffix');
      }
      final data = <String, Object?>{
        'variable_name': existing?.variableName ?? ref.id,
        'activity_code': existing != null && label == existing.displayTopic
            ? existing.activityCode
            : code,
        'topic': label,
        'prompt': prompt.trim(),
        'response_type': responseType,
        'active': active,
        'updated_by': _uid,
        'updated_at': FieldValue.serverTimestamp(),
        if (template != null) 'template': template.toMap(),
        if (existing == null) 'created_at': FieldValue.serverTimestamp(),
      };
      transaction.set(ref, data, SetOptions(mergeFields: data.keys.toList()));
      transaction.set(study.collection('audit_log').doc(), {
        'action': existing == null ? 'question_created' : 'question_updated',
        'entity_type': 'question',
        'entity_id': ref.id,
        'created_by': _uid,
        'created_at': FieldValue.serverTimestamp(),
      });
    });
  }

  Stream<EndOfDaySurvey> watchEndOfDaySurvey(String studyId) => _studies
      .doc(studyId)
      .collection('surveys')
      .doc('end_of_day')
      .snapshots()
      .map(
        (snapshot) => snapshot.data() == null
            ? const EndOfDaySurvey.empty()
            : EndOfDaySurvey.fromMap(snapshot.data()!),
      );

  Future<void> saveDraft(String studyId, List<String> questionIds) async {
    final survey = _studies
        .doc(studyId)
        .collection('surveys')
        .doc('end_of_day');
    final batch = _firestore!.batch();
    batch.set(survey, {
      'name': 'End of Day Survey',
      'survey_type': 'end_of_day',
      'draft_question_ids': questionIds,
      'draft_status': 'draft',
      'draft_revision': FieldValue.increment(1),
      'updated_by': _uid,
      'updated_at': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    batch.set(_studies.doc(studyId).collection('audit_log').doc(), {
      'action': 'survey_draft_saved',
      'entity_type': 'survey',
      'entity_id': 'end_of_day',
      'created_by': _uid,
      'created_at': FieldValue.serverTimestamp(),
    });
    await batch.commit();
  }

  Future<void> submitForReview(String studyId) => _setDraftStatus(
    studyId: studyId,
    status: 'in_review',
    action: 'survey_submitted_for_review',
  );

  Future<void> returnToDraft(String studyId) => _setDraftStatus(
    studyId: studyId,
    status: 'draft',
    action: 'survey_returned_to_draft',
  );

  Future<void> _setDraftStatus({
    required String studyId,
    required String status,
    required String action,
  }) async {
    final survey = _studies
        .doc(studyId)
        .collection('surveys')
        .doc('end_of_day');
    final batch = _firestore!.batch();
    batch.update(survey, {
      'draft_status': status,
      'updated_by': _uid,
      'updated_at': FieldValue.serverTimestamp(),
    });
    batch.set(_studies.doc(studyId).collection('audit_log').doc(), {
      'action': action,
      'entity_type': 'survey',
      'entity_id': 'end_of_day',
      'created_by': _uid,
      'created_at': FieldValue.serverTimestamp(),
    });
    await batch.commit();
  }

  Future<String> publishEndOfDaySurvey(String studyId) async {
    final study = _studies.doc(studyId);
    final survey = study.collection('surveys').doc('end_of_day');
    return _firestore!.runTransaction((transaction) async {
      final surveySnapshot = await transaction.get(survey);
      if (!surveySnapshot.exists) {
        throw StateError('Save the End of Day Survey draft first.');
      }
      final data = surveySnapshot.data()!;
      final questionIds = (data['draft_question_ids'] as List? ?? const [])
          .whereType<String>()
          .toList();
      if (questionIds.isEmpty) {
        throw StateError('The survey must contain at least one question.');
      }
      final snapshots = <Map<String, dynamic>>[];
      for (final questionId in questionIds) {
        final question = await transaction.get(
          study.collection('question_bank').doc(questionId),
        );
        if (!question.exists) {
          throw StateError('Question $questionId no longer exists.');
        }
        final questionData = question.data()!;
        if (questionData['active'] != true) {
          throw StateError('Inactive questions cannot be published.');
        }
        snapshots.add({
          'question_id': questionId,
          'variable_name': questionData['variable_name'],
          'activity_code': questionData['activity_code'],
          'prompt': questionData['prompt'],
          'response_type': questionData['response_type'],
          if (questionData.containsKey('topic')) 'topic': questionData['topic'],
          if (questionData.containsKey('template'))
            'template': questionData['template'],
          'display_order': snapshots.length,
        });
      }

      final version = survey.collection('versions').doc();
      transaction.set(version, {
        'version_id': version.id,
        'survey_type': 'end_of_day',
        'source_draft_revision': data['draft_revision'] ?? 0,
        'question_snapshots': snapshots,
        'published_by': _uid,
        'published_at': FieldValue.serverTimestamp(),
      });
      transaction.update(survey, {
        'active_version_id': version.id,
        'draft_status': 'published',
        'published_by': _uid,
        'published_at': FieldValue.serverTimestamp(),
        'updated_by': _uid,
        'updated_at': FieldValue.serverTimestamp(),
      });
      transaction.set(study.collection('audit_log').doc(), {
        'action': 'survey_published',
        'entity_type': 'survey_version',
        'entity_id': version.id,
        'created_by': _uid,
        'created_at': FieldValue.serverTimestamp(),
      });
      return version.id;
    });
  }

  Stream<List<StudyParticipant>> watchParticipants(String studyId) => _studies
      .doc(studyId)
      .collection('participants')
      .snapshots()
      .map((snapshot) {
        final participants = snapshot.docs
            .map((doc) => StudyParticipant.fromMap(doc.id, doc.data()))
            .toList();
        participants.sort(
          (a, b) => a.participantCode.compareTo(b.participantCode),
        );
        return participants;
      });

  Future<void> addParticipant({
    required String studyId,
    required String participantUid,
    required String participantCode,
    required String displayName,
  }) async {
    final study = _studies.doc(studyId);
    final batch = _firestore!.batch();
    batch.set(study.collection('participants').doc(participantUid), {
      'participant_code': participantCode.trim(),
      'display_name': displayName.trim(),
      'active': true,
      'added_by': _uid,
      'created_at': FieldValue.serverTimestamp(),
      'updated_at': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    batch.set(study.collection('audit_log').doc(), {
      'action': 'participant_added',
      'entity_type': 'participant',
      'entity_id': participantUid,
      'created_by': _uid,
      'created_at': FieldValue.serverTimestamp(),
    });
    await batch.commit();
  }

  Stream<List<PublishedSurveyVersion>> watchPublishedVersions(String studyId) =>
      _studies
          .doc(studyId)
          .collection('surveys')
          .doc('end_of_day')
          .collection('versions')
          .snapshots()
          .map((snapshot) {
            final versions = snapshot.docs
                .map(
                  (doc) => PublishedSurveyVersion.fromMap(doc.id, doc.data()),
                )
                .toList();
            versions.sort((a, b) {
              final first = a.publishedAt;
              final second = b.publishedAt;
              if (first == null && second == null) return b.id.compareTo(a.id);
              if (first == null) return 1;
              if (second == null) return -1;
              return second.compareTo(first);
            });
            return versions;
          });

  Future<int> assignSurvey({
    required ResearchStudy study,
    required PublishedSurveyVersion version,
    required List<StudyParticipant> participants,
    required DateTime dueAt,
  }) async {
    if (participants.isEmpty) {
      throw StateError('Select at least one participant.');
    }
    if (version.questions.isEmpty) {
      throw StateError('The published survey version has no questions.');
    }
    if (participants.length > 100) {
      throw StateError('Assign at most 100 participants at a time.');
    }
    final day = dueAt.toLocal();
    final now = DateTime.now();
    final start = DateTime(day.year, day.month, day.day);
    final end = DateTime(day.year, day.month, day.day + 1);
    final usesEvents = version.usesEvents;
    if (usesEvents && (now.isBefore(start) || !now.isBefore(end))) {
      throw StateError('Set the due date to today for an event-based survey.');
    }
    final templates = version.questions
        .map((question) => AdlQuestionTemplate.fromMap(question['template']))
        .toList();
    final assignments = await Future.wait(
      participants.map((participant) async {
        if (!usesEvents) return (participant, version.questions);
        final events = await _firestore!
            .collection('sensor_model_audit')
            .doc(participant.uid)
            .collection('events')
            .where(
              'detected_at',
              isGreaterThanOrEqualTo: Timestamp.fromDate(start),
            )
            .where('detected_at', isLessThanOrEqualTo: Timestamp.fromDate(now))
            .get(const GetOptions(source: Source.server));
        final data = events.docs.map((doc) => doc.data()).toList();
        return (
          participant,
          [
            for (final (index, question) in version.questions.indexed)
              if (templates[index]?.includesFor(data) ?? true) question,
          ],
        );
      }),
    );
    final eligible = assignments.where((entry) => entry.$2.isNotEmpty).toList();
    if (eligible.isEmpty) return 0;

    final batch = _firestore!.batch();
    final dueKey =
        '${dueAt.year}${dueAt.month.toString().padLeft(2, '0')}${dueAt.day.toString().padLeft(2, '0')}';
    for (final (participant, questions) in eligible) {
      final assignment = _firestore!
          .collection('participant_inboxes')
          .doc(participant.uid)
          .collection('surveys')
          .doc('${study.id}_${version.id}_$dueKey');
      batch.set(assignment, {
        'study_id': study.id,
        'study_name': study.name,
        'survey_id': 'end_of_day',
        'survey_version_id': version.id,
        'survey_name': 'End of Day Survey',
        'question_snapshots': questions,
        'assigned_at': FieldValue.serverTimestamp(),
        'assigned_by': _uid,
        'due_at': Timestamp.fromDate(dueAt),
        'status': 'pending',
      });
    }
    batch.set(_studies.doc(study.id).collection('audit_log').doc(), {
      'action': 'survey_assigned',
      'entity_type': 'survey_version',
      'entity_id': version.id,
      'created_by': _uid,
      'created_at': FieldValue.serverTimestamp(),
    });
    await batch.commit();
    return eligible.length;
  }
}
