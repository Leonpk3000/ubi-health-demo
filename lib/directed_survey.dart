import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import 'firebase_config.dart';

class DirectedSurveyQuestion {
  const DirectedSurveyQuestion({
    required this.id,
    required this.variableName,
    required this.activityCode,
    required this.prompt,
    required this.responseType,
    required this.displayOrder,
  });

  final String id;
  final String variableName;
  final String activityCode;
  final String prompt;
  final String responseType;
  final int displayOrder;

  factory DirectedSurveyQuestion.fromMap(Map<String, dynamic> data) =>
      DirectedSurveyQuestion(
        id: data['question_id'] as String? ?? '',
        variableName: data['variable_name'] as String? ?? '',
        activityCode: data['activity_code'] as String? ?? '',
        prompt: data['prompt'] as String? ?? '',
        responseType: data['response_type'] as String? ?? 'time',
        displayOrder: (data['display_order'] as num?)?.toInt() ?? 0,
      );
}

class DirectedSurveyAssignment {
  const DirectedSurveyAssignment({
    required this.id,
    required this.studyId,
    required this.studyName,
    required this.surveyId,
    required this.surveyVersionId,
    required this.surveyName,
    required this.questions,
    required this.assignedAt,
    required this.dueAt,
    required this.status,
  });

  final String id;
  final String studyId;
  final String studyName;
  final String surveyId;
  final String surveyVersionId;
  final String surveyName;
  final List<DirectedSurveyQuestion> questions;
  final DateTime? assignedAt;
  final DateTime dueAt;
  final String status;

  bool get overdue =>
      status == 'pending' && DateTime.now().isAfter(dueAt.toLocal());

  factory DirectedSurveyAssignment.fromMap(
    String id,
    Map<String, dynamic> data,
  ) {
    final rawQuestions = data['question_snapshots'];
    final questions = rawQuestions is List
        ? rawQuestions
              .whereType<Map>()
              .map(
                (item) => DirectedSurveyQuestion.fromMap(
                  Map<String, dynamic>.from(item),
                ),
              )
              .toList()
        : <DirectedSurveyQuestion>[];
    questions.sort((a, b) => a.displayOrder.compareTo(b.displayOrder));
    return DirectedSurveyAssignment(
      id: id,
      studyId: data['study_id'] as String? ?? '',
      studyName: data['study_name'] as String? ?? '',
      surveyId: data['survey_id'] as String? ?? '',
      surveyVersionId: data['survey_version_id'] as String? ?? '',
      surveyName: data['survey_name'] as String? ?? 'End of Day Survey',
      questions: List.unmodifiable(questions),
      assignedAt: _date(data['assigned_at']),
      dueAt: _date(data['due_at']) ?? DateTime.now(),
      status: data['status'] as String? ?? 'pending',
    );
  }

  static DateTime? _date(Object? value) {
    if (value == null) return null;
    if (value is DateTime) return value;
    if (value is Timestamp) return value.toDate();
    return null;
  }
}

class DirectedSurveyAnswer {
  const DirectedSurveyAnswer({
    required this.questionId,
    required this.variableName,
    required this.responseType,
    required this.occurred,
    required this.reportedTimes,
    this.text,
  });

  final String questionId;
  final String variableName;
  final String responseType;
  final bool? occurred;
  final List<DateTime> reportedTimes;
  final String? text;

  Map<String, dynamic> toFirestore() => {
    'question_id': questionId,
    'variable_name': variableName,
    'response_type': responseType,
    'occurred': occurred,
    if (text != null) 'text': text,
    'reported_times': reportedTimes
        .map((time) => Timestamp.fromDate(time))
        .toList(),
  };
}

class DirectedSurveyRepository {
  DirectedSurveyRepository({FirebaseFirestore? firestore, FirebaseAuth? auth})
    : this._(firestore, auth);

  DirectedSurveyRepository._(this._firestore, this._auth);

  FirebaseFirestore? _firestore;
  FirebaseAuth? _auth;

  Future<void> initialize() async {
    await FirebaseConfig.ensureInitialized();
    _firestore ??= FirebaseFirestore.instance;
    _auth ??= FirebaseAuth.instance;
  }

  String get participantUid {
    final uid = _auth?.currentUser?.uid;
    if (uid == null) throw StateError('Participant sign-in is required.');
    return uid;
  }

  CollectionReference<Map<String, dynamic>> get _inbox => _firestore!
      .collection('participant_inboxes')
      .doc(participantUid)
      .collection('surveys');

  Stream<List<DirectedSurveyAssignment>> watchAssignments() =>
      _inbox.snapshots().map((snapshot) {
        final assignments = snapshot.docs
            .map((doc) => DirectedSurveyAssignment.fromMap(doc.id, doc.data()))
            .toList();
        assignments.sort((a, b) {
          if (a.status != b.status) return a.status == 'pending' ? -1 : 1;
          return a.dueAt.compareTo(b.dueAt);
        });
        return assignments;
      });

  Future<void> submit({
    required DirectedSurveyAssignment assignment,
    required DateTime startedAt,
    required List<DirectedSurveyAnswer> answers,
  }) async {
    final now = DateTime.now();
    await _inbox.doc(assignment.id).update({
      'status': 'completed',
      'response': {
        'answers': answers.map((answer) => answer.toFirestore()).toList(),
        'started_at': Timestamp.fromDate(startedAt),
        'submitted_at': FieldValue.serverTimestamp(),
        'client_submitted_at': Timestamp.fromDate(now),
        'utc_offset_minutes': now.timeZoneOffset.inMinutes,
      },
    });
  }
}
