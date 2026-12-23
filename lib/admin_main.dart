import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import 'adl_question_editor.dart';
import 'ema_data.dart';
import 'firebase_config.dart';
import 'research_portal_models.dart';
import 'research_portal_repository.dart';
import 'study_protocol.dart';
import 'study_protocol_repository.dart';

const _ink = Color(0xFF203B34);
const _green = Color(0xFF326A52);
const _muted = Color(0xFF78867E);
const _canvas = Color(0xFFF5F6F2);
const _line = Color(0xFFE1E7E0);

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ResearcherAdminApp());
}

class ResearcherAdminApp extends StatelessWidget {
  const ResearcherAdminApp({super.key, this.home});
  final Widget? home;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Ubi Health Researcher Admin',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      useMaterial3: true,
      scaffoldBackgroundColor: _canvas,
      colorScheme: ColorScheme.fromSeed(seedColor: _green),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.white,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: _line),
        ),
      ),
    ),
    home: home ?? const _FirebaseGate(),
  );
}

class _FirebaseGate extends StatefulWidget {
  const _FirebaseGate();

  @override
  State<_FirebaseGate> createState() => _FirebaseGateState();
}

class _FirebaseGateState extends State<_FirebaseGate> {
  late final Future<void> initialization = FirebaseConfig.ensureInitialized();

  @override
  Widget build(BuildContext context) => FutureBuilder<void>(
    future: initialization,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const Scaffold(body: Center(child: CircularProgressIndicator()));
      }
      if (snapshot.hasError) {
        return _MessagePage(
          icon: Icons.cloud_off_outlined,
          title: 'Firebase configuration required',
          message: 'Regenerate lib/firebase_options.dart with FlutterFire CLI and rebuild the dashboard.',
        );
      }
      return StreamBuilder<User?>(
        stream: FirebaseAuth.instance.authStateChanges(),
        builder: (context, auth) => auth.data == null
            ? const _ResearcherSignIn()
            : _ResearcherAuthorization(user: auth.data!),
      );
    },
  );
}

class _ResearcherSignIn extends StatefulWidget {
  const _ResearcherSignIn();

  @override
  State<_ResearcherSignIn> createState() => _ResearcherSignInState();
}

class _ResearcherSignInState extends State<_ResearcherSignIn> {
  final email = TextEditingController();
  final password = TextEditingController();
  bool busy = false;
  String? error;

  @override
  void dispose() {
    email.dispose();
    password.dispose();
    super.dispose();
  }

  Future<void> _signIn() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: email.text.trim(),
        password: password.text,
      );
    } on FirebaseAuthException catch (exception) {
      if (mounted) {
        setState(() => error = exception.message ?? 'Sign-in failed.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Icon(Icons.health_and_safety_outlined, size: 38),
                  const SizedBox(height: 18),
                  const Text(
                    'Researcher Admin',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: _ink,
                      fontSize: 26,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Sign in with an authorized researcher account.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: _muted),
                  ),
                  const SizedBox(height: 26),
                  TextField(
                    controller: email,
                    keyboardType: TextInputType.emailAddress,
                    autofillHints: const [AutofillHints.email],
                    decoration: const InputDecoration(labelText: 'Email'),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: password,
                    obscureText: true,
                    autofillHints: const [AutofillHints.password],
                    onSubmitted: (_) => _signIn(),
                    decoration: const InputDecoration(labelText: 'Password'),
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 12),
                    Text(error!, style: const TextStyle(color: Colors.red)),
                  ],
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: busy ? null : _signIn,
                    child: Text(busy ? 'Signing in…' : 'Sign In'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _ResearcherAuthorization extends StatefulWidget {
  const _ResearcherAuthorization({required this.user});
  final User user;

  @override
  State<_ResearcherAuthorization> createState() =>
      _ResearcherAuthorizationState();
}

class _ResearcherAuthorizationState extends State<_ResearcherAuthorization> {
  late final Future<bool> authorized = _checkAuthorization();

  Future<bool> _checkAuthorization() async {
    final token = await widget.user.getIdTokenResult(true);
    return token.claims?['researcher'] == true ||
        token.claims?['admin'] == true;
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<bool>(
    future: authorized,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const Scaffold(body: Center(child: CircularProgressIndicator()));
      }
      if (snapshot.data != true) {
        return _MessagePage(
          icon: Icons.lock_outline,
          title: 'Researcher access required',
          message: 'This account is signed in but does not have a researcher or admin custom claim.',
          action: TextButton(
            onPressed: FirebaseAuth.instance.signOut,
            child: const Text('Sign Out'),
          ),
        );
      }
      return const ResearcherProtocolDashboard();
    },
  );
}

class ResearcherProtocolDashboard extends StatefulWidget {
  const ResearcherProtocolDashboard({
    super.key,
    this.repository,
    this.protocolRepository,
  });
  final ResearchPortalRepository? repository;
  final StudyProtocolRepository? protocolRepository;

  @override
  State<ResearcherProtocolDashboard> createState() =>
      _ResearcherProtocolDashboardState();
}

class _ResearcherProtocolDashboardState
    extends State<ResearcherProtocolDashboard> {
  late final repository = widget.repository ?? ResearchPortalRepository();
  late final Future<void> initialization = repository.initialize();
  String? selectedStudyId;
  int section = 0;

  Future<void> _createStudy() async {
    final result = await showDialog<_StudyDraft>(
      context: context,
      builder: (context) => const _CreateStudyDialog(),
    );
    if (result == null) return;
    try {
      final id = await repository.createStudy(
        name: result.name,
        description: result.description,
        publishPolicy: result.publishPolicy,
        ownerEmail: repository.researcherEmail,
      );
      if (mounted) setState(() => selectedStudyId = id);
    } catch (error) {
      if (mounted) _showError(error);
    }
  }

  void _showError(Object error) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('The change could not be saved: $error')),
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<void>(
    future: initialization,
    builder: (context, init) {
      if (init.connectionState != ConnectionState.done) {
        return const Scaffold(body: Center(child: CircularProgressIndicator()));
      }
      return StreamBuilder<List<ResearchStudy>>(
        stream: repository.watchStudies(),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return _MessagePage(
              icon: Icons.error_outline,
              title: 'Studies could not be loaded',
              message: '${snapshot.error}',
              action: widget.repository != null
                  ? null
                  : TextButton(
                      onPressed: FirebaseAuth.instance.signOut,
                      child: const Text('Sign Out'),
                    ),
            );
          }
          if (!snapshot.hasData) {
            return const Scaffold(
              body: Center(child: CircularProgressIndicator()),
            );
          }
          final studies = snapshot.data!;
          if (studies.isEmpty) {
            return Scaffold(
              appBar: _appBar(),
              body: _EmptyStudies(onCreate: _createStudy),
            );
          }
          final selected = studies.firstWhere(
            (study) => study.id == selectedStudyId,
            orElse: () => studies.first,
          );
          selectedStudyId = selected.id;
          final sections = <Widget>[
            _StudyOverview(study: selected),
            _QuestionBank(
              study: selected,
              repository: repository,
              onError: _showError,
            ),
            _EndOfDayEditor(
              study: selected,
              repository: repository,
              onError: _showError,
            ),
            _ParticipantsPanel(
              study: selected,
              repository: repository,
              onError: _showError,
            ),
            _TeamPanel(
              study: selected,
              repository: repository,
              onError: _showError,
            ),
            _LegacyProtocolEditor(repository: widget.protocolRepository),
          ];
          return Scaffold(
            appBar: _appBar(),
            body: Column(
              children: [
                _StudyHeader(
                  studies: studies,
                  selected: selected,
                  onSelected: (id) => setState(() {
                    selectedStudyId = id;
                    section = 0;
                  }),
                  onCreate: _createStudy,
                ),
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (MediaQuery.sizeOf(context).width >= 900)
                        NavigationRail(
                          selectedIndex: section,
                          onDestinationSelected: (value) =>
                              setState(() => section = value),
                          labelType: NavigationRailLabelType.all,
                          destinations: const [
                            NavigationRailDestination(
                              icon: Icon(Icons.dashboard_outlined),
                              selectedIcon: Icon(Icons.dashboard),
                              label: Text('Overview'),
                            ),
                            NavigationRailDestination(
                              icon: Icon(Icons.quiz_outlined),
                              selectedIcon: Icon(Icons.quiz),
                              label: Text('ADL Questions'),
                            ),
                            NavigationRailDestination(
                              icon: Icon(Icons.fact_check_outlined),
                              selectedIcon: Icon(Icons.fact_check),
                              label: Text('EOD Survey'),
                            ),
                            NavigationRailDestination(
                              icon: Icon(Icons.people_alt_outlined),
                              selectedIcon: Icon(Icons.people_alt),
                              label: Text('Participants'),
                            ),
                            NavigationRailDestination(
                              icon: Icon(Icons.group_outlined),
                              selectedIcon: Icon(Icons.group),
                              label: Text('Team'),
                            ),
                            NavigationRailDestination(
                              icon: Icon(Icons.schedule_outlined),
                              selectedIcon: Icon(Icons.schedule),
                              label: Text('Legacy Schedule'),
                            ),
                          ],
                        ),
                      Expanded(child: sections[section]),
                    ],
                  ),
                ),
                if (MediaQuery.sizeOf(context).width < 900)
                  NavigationBar(
                    selectedIndex: section,
                    onDestinationSelected: (value) =>
                        setState(() => section = value),
                    destinations: const [
                      NavigationDestination(
                        icon: Icon(Icons.dashboard_outlined),
                        label: 'Overview',
                      ),
                      NavigationDestination(
                        icon: Icon(Icons.quiz_outlined),
                        label: 'Questions',
                      ),
                      NavigationDestination(
                        icon: Icon(Icons.fact_check_outlined),
                        label: 'EOD',
                      ),
                      NavigationDestination(
                        icon: Icon(Icons.people_alt_outlined),
                        label: 'Participants',
                      ),
                      NavigationDestination(
                        icon: Icon(Icons.group_outlined),
                        label: 'Team',
                      ),
                      NavigationDestination(
                        icon: Icon(Icons.schedule_outlined),
                        label: 'Schedule',
                      ),
                    ],
                  ),
              ],
            ),
          );
        },
      );
    },
  );

  AppBar _appBar() => AppBar(
    title: const Text('Ubi Health Researcher Portal'),
    actions: [
      if (widget.repository == null)
        TextButton(
          onPressed: FirebaseAuth.instance.signOut,
          child: const Text('Sign Out'),
        ),
      const SizedBox(width: 12),
    ],
  );
}

class _StudyHeader extends StatelessWidget {
  const _StudyHeader({
    required this.studies,
    required this.selected,
    required this.onSelected,
    required this.onCreate,
  });

  final List<ResearchStudy> studies;
  final ResearchStudy selected;
  final ValueChanged<String> onSelected;
  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) => Container(
    color: Colors.white,
    padding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
    child: Row(
      children: [
        Expanded(
          child: DropdownButtonFormField<String>(
            initialValue: selected.id,
            decoration: const InputDecoration(
              labelText: 'Active study',
              prefixIcon: Icon(Icons.science_outlined),
            ),
            items: [
              for (final study in studies)
                DropdownMenuItem(value: study.id, child: Text(study.name)),
            ],
            onChanged: (value) {
              if (value != null) onSelected(value);
            },
          ),
        ),
        const SizedBox(width: 12),
        OutlinedButton.icon(
          onPressed: onCreate,
          icon: const Icon(Icons.add),
          label: const Text('New Study'),
        ),
      ],
    ),
  );
}

class _EmptyStudies extends StatelessWidget {
  const _EmptyStudies({required this.onCreate});
  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 560),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.science_outlined, size: 52, color: _green),
              const SizedBox(height: 18),
              const Text(
                'Create your first study workspace',
                style: TextStyle(fontSize: 24, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 10),
              const Text(
                'Each workspace has its own team, ADL question bank, survey drafts, published versions, and participant data.',
                textAlign: TextAlign.center,
                style: TextStyle(color: _muted),
              ),
              const SizedBox(height: 22),
              FilledButton.icon(
                onPressed: onCreate,
                icon: const Icon(Icons.add),
                label: const Text('Create Study'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _StudyDraft {
  const _StudyDraft(this.name, this.description, this.publishPolicy);
  final String name;
  final String description;
  final String publishPolicy;
}

class _CreateStudyDialog extends StatefulWidget {
  const _CreateStudyDialog();

  @override
  State<_CreateStudyDialog> createState() => _CreateStudyDialogState();
}

class _CreateStudyDialogState extends State<_CreateStudyDialog> {
  final name = TextEditingController();
  final description = TextEditingController();
  String policy = 'review_required';

  @override
  void dispose() {
    name.dispose();
    description.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Create study workspace'),
    content: SizedBox(
      width: 520,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: name,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Study name'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: description,
            maxLines: 3,
            decoration: const InputDecoration(labelText: 'Description'),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: policy,
            decoration: const InputDecoration(labelText: 'Publishing policy'),
            items: const [
              DropdownMenuItem(
                value: 'review_required',
                child: Text('Review required before publishing'),
              ),
              DropdownMenuItem(
                value: 'direct_publish',
                child: Text('Authorized researchers may publish directly'),
              ),
            ],
            onChanged: (value) => setState(() => policy = value!),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          if (name.text.trim().isEmpty) return;
          Navigator.pop(
            context,
            _StudyDraft(name.text, description.text, policy),
          );
        },
        child: const Text('Create'),
      ),
    ],
  );
}

class _StudyOverview extends StatelessWidget {
  const _StudyOverview({required this.study});
  final ResearchStudy study;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(24),
    children: [
      Text(
        study.name,
        style: const TextStyle(
          color: _ink,
          fontSize: 30,
          fontWeight: FontWeight.w600,
        ),
      ),
      const SizedBox(height: 8),
      Text(
        study.description.isEmpty
            ? 'No study description yet.'
            : study.description,
        style: const TextStyle(color: _muted, fontSize: 16),
      ),
      const SizedBox(height: 24),
      Wrap(
        spacing: 16,
        runSpacing: 16,
        children: [
          _InfoCard(
            icon: Icons.security_outlined,
            title: 'Isolated workspace',
            body: 'Questions and survey versions in this study do not change another study.',
          ),
          _InfoCard(
            icon: Icons.approval_outlined,
            title: 'Publishing policy',
            body: study.reviewRequired
                ? 'A draft must be submitted for review before publication.'
                : 'Authorized team members may publish a saved draft directly.',
          ),
          const _InfoCard(
            icon: Icons.history_outlined,
            title: 'Versioned surveys',
            body: 'Published surveys are immutable snapshots. Later edits create a new version.',
          ),
        ],
      ),
      const SizedBox(height: 24),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: const [
              Text(
                'Recommended workflow',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
              ),
              SizedBox(height: 14),
              Text('1. Add stable ADL questions to the Question Bank.'),
              Text('2. Select questions for the End of Day Survey.'),
              Text('3. Save the draft, review it, and publish a version.'),
              Text('4. Assign the published version to study participants.'),
            ],
          ),
        ),
      ),
    ],
  );
}

class _InfoCard extends StatelessWidget {
  const _InfoCard({
    required this.icon,
    required this.title,
    required this.body,
  });
  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 300,
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: _green),
            const SizedBox(height: 12),
            Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Text(body, style: const TextStyle(color: _muted)),
          ],
        ),
      ),
    ),
  );
}

class _QuestionBank extends StatelessWidget {
  const _QuestionBank({
    required this.study,
    required this.repository,
    required this.onError,
  });
  final ResearchStudy study;
  final ResearchPortalRepository repository;
  final ValueChanged<Object> onError;

  Future<void> _edit(BuildContext context, [AdlQuestion? question]) async {
    final draft = await showDialog<AdlQuestionDraft>(
      context: context,
      builder: (context) => AdlQuestionEditor(question: question),
    );
    if (draft == null) return;
    try {
      await repository.saveQuestion(
        studyId: study.id,
        existing: question,
        topic: draft.topic,
        prompt: draft.prompt,
        responseType: draft.responseType,
        active: draft.active,
        template: draft.template,
      );
    } catch (error) {
      onError(error);
    }
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<List<AdlQuestion>>(
    stream: repository.watchQuestions(study.id),
    builder: (context, snapshot) {
      final questions = snapshot.data ?? const <AdlQuestion>[];
      final role = study.memberRoles[repository.researcherUid];
      final canEdit =
          role == 'owner' || role == 'publisher' || role == 'editor';
      return ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Row(
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'ADL Question Bank',
                      style: TextStyle(
                        fontSize: 28,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      'Create reusable questions for the End of Day Survey.',
                      style: TextStyle(color: _muted),
                    ),
                  ],
                ),
              ),
              if (canEdit)
                FilledButton.icon(
                  onPressed: () => _edit(context),
                  icon: const Icon(Icons.add),
                  label: const Text('New Question'),
                ),
            ],
          ),
          const SizedBox(height: 20),
          if (snapshot.connectionState == ConnectionState.waiting)
            const Center(child: CircularProgressIndicator())
          else if (questions.isEmpty)
            const _EmptyCard(
              message:
                  'No ADL questions yet. Create the first reusable question.',
            )
          else
            for (final question in questions)
              Card(
                child: ListTile(
                  leading: Icon(
                    question.active ? Icons.check_circle : Icons.pause_circle,
                    color: question.active ? _green : _muted,
                  ),
                  title: Text(question.prompt),
                  subtitle: Text(
                    [
                      question.displayTopic,
                      question.template?.kind.label,
                    ].whereType<String>().join(' • '),
                  ),
                  trailing: IconButton(
                    tooltip: 'Edit question',
                    onPressed: canEdit ? () => _edit(context, question) : null,
                    icon: const Icon(Icons.edit_outlined),
                  ),
                ),
              ),
        ],
      );
    },
  );
}

class _EndOfDayEditor extends StatefulWidget {
  const _EndOfDayEditor({
    required this.study,
    required this.repository,
    required this.onError,
  });
  final ResearchStudy study;
  final ResearchPortalRepository repository;
  final ValueChanged<Object> onError;

  @override
  State<_EndOfDayEditor> createState() => _EndOfDayEditorState();
}

class _EndOfDayEditorState extends State<_EndOfDayEditor> {
  final selected = <String>{};
  int? loadedRevision;
  bool busy = false;

  Future<void> _run(Future<void> Function() action, String message) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await action();
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(message)));
      }
    } catch (error) {
      widget.onError(error);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<List<AdlQuestion>>(
    stream: widget.repository.watchQuestions(widget.study.id),
    builder: (context, questionSnapshot) => StreamBuilder<EndOfDaySurvey>(
      stream: widget.repository.watchEndOfDaySurvey(widget.study.id),
      builder: (context, surveySnapshot) {
        final questions = questionSnapshot.data ?? const <AdlQuestion>[];
        final survey = surveySnapshot.data ?? const EndOfDaySurvey.empty();
        final role = widget.study.memberRoles[widget.repository.researcherUid];
        final canEdit =
            role == 'owner' || role == 'publisher' || role == 'editor';
        final canPublish = role == 'owner' || role == 'publisher';
        if (loadedRevision != survey.draftRevision) {
          loadedRevision = survey.draftRevision;
          selected
            ..clear()
            ..addAll(survey.draftQuestionIds);
        }
        final editable = canEdit && survey.draftStatus != 'in_review';
        final mayPublish =
            !widget.study.reviewRequired || survey.draftStatus == 'in_review';
        return ListView(
          padding: const EdgeInsets.all(24),
          children: [
            const Text(
              'End of Day Survey',
              style: TextStyle(fontSize: 28, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            const Text(
              'Build a study-specific survey from the ADL Question Bank. Publishing creates an immutable snapshot.',
              style: TextStyle(color: _muted),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                Chip(label: Text('Status: ${survey.draftStatus}')),
                Chip(label: Text('Draft revision: ${survey.draftRevision}')),
                Chip(
                  label: Text(
                    survey.activeVersionId == null
                        ? 'No published version'
                        : 'Active: ${survey.activeVersionId}',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (questions.isEmpty)
              const _EmptyCard(
                message: 'Create questions in the ADL Question Bank first.',
              )
            else
              Card(
                child: Column(
                  children: [
                    for (final question in questions)
                      CheckboxListTile(
                        value: selected.contains(question.id),
                        onChanged: !editable || !question.active
                            ? null
                            : (value) => setState(() {
                                if (value == true) {
                                  selected.add(question.id);
                                } else {
                                  selected.remove(question.id);
                                }
                              }),
                        title: Text(question.prompt),
                        subtitle: Text(
                          [
                            question.displayTopic,
                            question.template?.kind.label,
                            if (!question.active) 'Inactive',
                          ].whereType<String>().join(' • '),
                        ),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 18),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                FilledButton.icon(
                  onPressed: busy || !editable || selected.isEmpty
                      ? null
                      : () => _run(
                          () => widget.repository.saveDraft(
                            widget.study.id,
                            selected.toList(),
                          ),
                          'Draft saved.',
                        ),
                  icon: const Icon(Icons.save_outlined),
                  label: const Text('Save Draft'),
                ),
                if (widget.study.reviewRequired &&
                    survey.draftStatus == 'draft' &&
                    canEdit)
                  OutlinedButton.icon(
                    onPressed: busy || survey.draftQuestionIds.isEmpty
                        ? null
                        : () => _run(
                            () => widget.repository.submitForReview(
                              widget.study.id,
                            ),
                            'Draft submitted for review.',
                          ),
                    icon: const Icon(Icons.rate_review_outlined),
                    label: const Text('Submit for Review'),
                  ),
                if (survey.draftStatus == 'in_review' && canPublish)
                  OutlinedButton.icon(
                    onPressed: busy
                        ? null
                        : () => _run(
                            () => widget.repository.returnToDraft(
                              widget.study.id,
                            ),
                            'Survey returned to draft.',
                          ),
                    icon: const Icon(Icons.undo),
                    label: const Text('Return to Draft'),
                  ),
                FilledButton.tonalIcon(
                  onPressed:
                      busy ||
                          !canPublish ||
                          !mayPublish ||
                          survey.draftQuestionIds.isEmpty
                      ? null
                      : () async {
                          final messenger = ScaffoldMessenger.of(context);
                          setState(() => busy = true);
                          try {
                            final version = await widget.repository
                                .publishEndOfDaySurvey(widget.study.id);
                            if (mounted) {
                              messenger.showSnackBar(
                                SnackBar(
                                  content: Text('Published version $version.'),
                                ),
                              );
                            }
                          } catch (error) {
                            widget.onError(error);
                          } finally {
                            if (mounted) setState(() => busy = false);
                          }
                        },
                  icon: const Icon(Icons.publish_outlined),
                  label: Text(busy ? 'Working…' : 'Publish Version'),
                ),
              ],
            ),
            if (widget.study.reviewRequired &&
                survey.draftStatus != 'in_review') ...[
              const SizedBox(height: 12),
              const Text(
                'This study requires review. Save the draft, then submit it for review before publishing.',
                style: TextStyle(color: _muted),
              ),
            ],
          ],
        );
      },
    ),
  );
}

class _ParticipantsPanel extends StatelessWidget {
  const _ParticipantsPanel({
    required this.study,
    required this.repository,
    required this.onError,
  });

  final ResearchStudy study;
  final ResearchPortalRepository repository;
  final ValueChanged<Object> onError;

  Future<void> _addParticipant(BuildContext context) async {
    final draft = await showDialog<_ParticipantDraft>(
      context: context,
      builder: (context) => const _AddParticipantDialog(),
    );
    if (draft == null) return;
    try {
      await repository.addParticipant(
        studyId: study.id,
        participantUid: draft.uid,
        participantCode: draft.code,
        displayName: draft.displayName,
      );
    } catch (error) {
      onError(error);
    }
  }

  Future<void> _assign(
    BuildContext context,
    List<StudyParticipant> participants,
    List<PublishedSurveyVersion> versions,
  ) async {
    final draft = await showDialog<_AssignmentDraft>(
      context: context,
      builder: (context) =>
          _AssignSurveyDialog(participants: participants, versions: versions),
    );
    if (draft == null) return;
    try {
      final recipients = participants
          .where(
            (participant) => draft.participantUids.contains(participant.uid),
          )
          .toList();
      final count = await repository.assignSurvey(
        study: study,
        version: draft.version,
        participants: recipients,
        dueAt: draft.dueAt,
      );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              count == 0
                  ? 'No survey sent. None of the selected participants had matching questions.'
                  : count < recipients.length
                  ? 'Survey assigned to $count participant(s). ${recipients.length - count} had no matching questions.'
                  : 'Survey assigned to $count participant(s).',
            ),
          ),
        );
      }
    } catch (error) {
      onError(error);
    }
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<List<StudyParticipant>>(
    stream: repository.watchParticipants(study.id),
    builder: (context, participantSnapshot) =>
        StreamBuilder<List<PublishedSurveyVersion>>(
          stream: repository.watchPublishedVersions(study.id),
          builder: (context, versionSnapshot) {
            final participants =
                participantSnapshot.data ?? const <StudyParticipant>[];
            final versions =
                versionSnapshot.data ?? const <PublishedSurveyVersion>[];
            final role = study.memberRoles[repository.researcherUid];
            final canAssign =
                role == 'owner' || role == 'publisher' || role == 'editor';
            return ListView(
              padding: const EdgeInsets.all(24),
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Participants & Assignments',
                            style: TextStyle(
                              fontSize: 28,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            'Add a participant UID, then assign a published End of Day Survey version.',
                            style: TextStyle(color: _muted),
                          ),
                        ],
                      ),
                    ),
                    if (canAssign) ...[
                      OutlinedButton.icon(
                        onPressed: () => _addParticipant(context),
                        icon: const Icon(Icons.person_add_alt_1_outlined),
                        label: const Text('Add Participant'),
                      ),
                      const SizedBox(width: 10),
                      FilledButton.icon(
                        onPressed:
                            participants.where((item) => item.active).isEmpty ||
                                versions.isEmpty
                            ? null
                            : () => _assign(context, participants, versions),
                        icon: const Icon(Icons.send_outlined),
                        label: const Text('Assign Survey'),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 18),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      versions.isEmpty
                          ? 'No published survey version is available. Publish the End of Day Survey first.'
                          : '${versions.length} published version(s) available. The newest version is selected by default.',
                      style: const TextStyle(color: _muted),
                    ),
                  ),
                ),
                if (participantSnapshot.connectionState ==
                    ConnectionState.waiting)
                  const Center(child: CircularProgressIndicator())
                else if (participants.isEmpty)
                  const _EmptyCard(
                    message: 'No participants yet. Copy the UID shown in the participant app and add it here.',
                  )
                else
                  for (final participant in participants)
                    Card(
                      child: ListTile(
                        leading: CircleAvatar(
                          child: Text(
                            participant.participantCode.isEmpty
                                ? 'P'
                                : participant.participantCode.substring(0, 1),
                          ),
                        ),
                        title: Text(
                          participant.displayName.isEmpty
                              ? participant.participantCode
                              : '${participant.participantCode} · ${participant.displayName}',
                        ),
                        subtitle: SelectableText('UID: ${participant.uid}'),
                        trailing: Chip(
                          label: Text(
                            participant.active ? 'active' : 'inactive',
                          ),
                        ),
                      ),
                    ),
              ],
            );
          },
        ),
  );
}

class _ParticipantDraft {
  const _ParticipantDraft(this.uid, this.code, this.displayName);
  final String uid;
  final String code;
  final String displayName;
}

class _AddParticipantDialog extends StatefulWidget {
  const _AddParticipantDialog();

  @override
  State<_AddParticipantDialog> createState() => _AddParticipantDialogState();
}

class _AddParticipantDialogState extends State<_AddParticipantDialog> {
  final uid = TextEditingController();
  final code = TextEditingController();
  final displayName = TextEditingController();

  @override
  void dispose() {
    uid.dispose();
    code.dispose();
    displayName.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Add participant'),
    content: SizedBox(
      width: 540,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: uid,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'Participant Firebase UID',
              helperText: 'Copy this value from the participant app header.',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: code,
            decoration: const InputDecoration(
              labelText: 'Participant code',
              hintText: 'Example: P001',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: displayName,
            decoration: const InputDecoration(
              labelText: 'Display name (optional)',
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          if (uid.text.trim().isEmpty || code.text.trim().isEmpty) return;
          Navigator.pop(
            context,
            _ParticipantDraft(
              uid.text.trim(),
              code.text.trim(),
              displayName.text.trim(),
            ),
          );
        },
        child: const Text('Add'),
      ),
    ],
  );
}

class _AssignmentDraft {
  const _AssignmentDraft(this.version, this.participantUids, this.dueAt);
  final PublishedSurveyVersion version;
  final Set<String> participantUids;
  final DateTime dueAt;
}

class _AssignSurveyDialog extends StatefulWidget {
  const _AssignSurveyDialog({
    required this.participants,
    required this.versions,
  });
  final List<StudyParticipant> participants;
  final List<PublishedSurveyVersion> versions;

  @override
  State<_AssignSurveyDialog> createState() => _AssignSurveyDialogState();
}

class _AssignSurveyDialogState extends State<_AssignSurveyDialog> {
  late PublishedSurveyVersion version = widget.versions.first;
  final selected = <String>{};
  late DateTime dueAt = _defaultDue();

  DateTime _defaultDue() {
    final now = DateTime.now();
    final tonight = DateTime(now.year, now.month, now.day, 23, 59);
    return !version.usesEvents && !tonight.isAfter(now)
        ? DateTime(now.year, now.month, now.day + 1, 23, 59)
        : tonight;
  }

  Future<void> _pickDue() async {
    final date = await showDatePicker(
      context: context,
      initialDate: dueAt,
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (!mounted || date == null) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(dueAt),
    );
    if (!mounted || time == null) return;
    setState(() {
      dueAt = DateTime(date.year, date.month, date.day, time.hour, time.minute);
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Assign End of Day Survey'),
    content: SizedBox(
      width: 620,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<String>(
              initialValue: version.id,
              decoration: const InputDecoration(labelText: 'Published version'),
              items: [
                for (final item in widget.versions)
                  DropdownMenuItem(
                    value: item.id,
                    child: Text(
                      '${item.id} · ${item.questions.length} question(s)',
                    ),
                  ),
              ],
              onChanged: (id) => setState(() {
                version = widget.versions.firstWhere((item) => item.id == id);
                if (version.usesEvents &&
                    !DateUtils.isSameDay(dueAt, DateTime.now())) {
                  dueAt = _defaultDue();
                }
              }),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _pickDue,
              icon: const Icon(Icons.event_outlined),
              label: Text(
                'Due ${dueAt.year}-${two(dueAt.month)}-${two(dueAt.day)} ${two(dueAt.hour)}:${two(dueAt.minute)}',
              ),
            ),
            if (version.usesEvents)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text(
                  'Choose a due time today. Event-based questions use today’s matching records available when you assign the survey.',
                ),
              ),
            const SizedBox(height: 18),
            const Text(
              'Participants',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            for (final participant in widget.participants.where(
              (item) => item.active,
            ))
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: selected.contains(participant.uid),
                onChanged: (value) => setState(() {
                  if (value == true) {
                    selected.add(participant.uid);
                  } else {
                    selected.remove(participant.uid);
                  }
                }),
                title: Text(
                  participant.displayName.isEmpty
                      ? participant.participantCode
                      : '${participant.participantCode} · ${participant.displayName}',
                ),
                subtitle: Text(participant.uid),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton.icon(
        onPressed:
            selected.isEmpty ||
                !dueAt.isAfter(DateTime.now()) ||
                (version.usesEvents &&
                    !DateUtils.isSameDay(dueAt, DateTime.now()))
            ? null
            : () => Navigator.pop(
                context,
                _AssignmentDraft(version, Set.of(selected), dueAt),
              ),
        icon: const Icon(Icons.send_outlined),
        label: Text('Assign to ${selected.length}'),
      ),
    ],
  );
}

class _TeamPanel extends StatelessWidget {
  const _TeamPanel({
    required this.study,
    required this.repository,
    required this.onError,
  });
  final ResearchStudy study;
  final ResearchPortalRepository repository;
  final ValueChanged<Object> onError;

  Future<void> _add(BuildContext context) async {
    final result = await showDialog<_MemberDraft>(
      context: context,
      builder: (context) => const _AddMemberDialog(),
    );
    if (result == null) return;
    try {
      await repository.addMember(
        studyId: study.id,
        memberUid: result.uid,
        email: result.email,
        role: result.role,
      );
    } catch (error) {
      onError(error);
    }
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<List<StudyMember>>(
    stream: repository.watchMembers(study.id),
    builder: (context, snapshot) {
      final members = snapshot.data ?? const <StudyMember>[];
      final isOwner = study.ownerUid == repository.researcherUid;
      return ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Row(
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Study Team',
                      style: TextStyle(
                        fontSize: 28,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      'Access is scoped to this study workspace.',
                      style: TextStyle(color: _muted),
                    ),
                  ],
                ),
              ),
              if (isOwner)
                FilledButton.icon(
                  onPressed: () => _add(context),
                  icon: const Icon(Icons.person_add_outlined),
                  label: const Text('Add Member'),
                ),
            ],
          ),
          const SizedBox(height: 18),
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'For this prototype, enter the Firebase Authentication UID of an existing researcher account. A production release should replace this with email invitations sent by a trusted backend.',
                style: TextStyle(color: _muted),
              ),
            ),
          ),
          for (final member in members)
            Card(
              child: ListTile(
                leading: const CircleAvatar(child: Icon(Icons.person_outline)),
                title: Text(member.email.isEmpty ? member.uid : member.email),
                subtitle: Text('UID: ${member.uid}'),
                trailing: Chip(label: Text(member.role)),
              ),
            ),
        ],
      );
    },
  );
}

class _MemberDraft {
  const _MemberDraft(this.uid, this.email, this.role);
  final String uid;
  final String email;
  final String role;
}

class _AddMemberDialog extends StatefulWidget {
  const _AddMemberDialog();

  @override
  State<_AddMemberDialog> createState() => _AddMemberDialogState();
}

class _AddMemberDialogState extends State<_AddMemberDialog> {
  final uid = TextEditingController();
  final email = TextEditingController();
  String role = 'editor';

  @override
  void dispose() {
    uid.dispose();
    email.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Add study member'),
    content: SizedBox(
      width: 520,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: uid,
            decoration: const InputDecoration(labelText: 'Firebase Auth UID'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: email,
            decoration: const InputDecoration(labelText: 'Email label'),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: role,
            decoration: const InputDecoration(labelText: 'Study role'),
            items: const [
              DropdownMenuItem(value: 'editor', child: Text('Editor')),
              DropdownMenuItem(value: 'publisher', child: Text('Publisher')),
              DropdownMenuItem(value: 'analyst', child: Text('Analyst')),
            ],
            onChanged: (value) => setState(() => role = value!),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          if (uid.text.trim().isEmpty || email.text.trim().isEmpty) return;
          Navigator.pop(
            context,
            _MemberDraft(uid.text.trim(), email.text.trim(), role),
          );
        },
        child: const Text('Add'),
      ),
    ],
  );
}

class _EmptyCard extends StatelessWidget {
  const _EmptyCard({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(28),
      child: Center(
        child: Text(message, style: const TextStyle(color: _muted)),
      ),
    ),
  );
}

class _LegacyProtocolEditor extends StatefulWidget {
  const _LegacyProtocolEditor({this.repository});
  final StudyProtocolRepository? repository;

  @override
  State<_LegacyProtocolEditor> createState() => _LegacyProtocolEditorState();
}

class _LegacyProtocolEditorState extends State<_LegacyProtocolEditor> {
  late final repository =
      widget.repository ?? FirestoreStudyProtocolRepository();
  final responseWindow = TextEditingController();
  final version = TextEditingController();
  List<TimeOfDay?> times = List<TimeOfDay?>.filled(3, null);
  DateTime? effectiveFrom;
  StudyProtocol? loaded;
  bool enabled = true;
  bool busy = true;
  String? error;
  String? success;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    responseWindow.dispose();
    version.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final protocol = await repository.fetchRemote();
      if (protocol != null) {
        loaded = protocol;
        times = protocol.requiredTimes
            .take(3)
            .map((minute) => TimeOfDay(hour: minute ~/ 60, minute: minute % 60))
            .cast<TimeOfDay?>()
            .toList();
        while (times.length < 3) {
          times.add(null);
        }
        responseWindow.text = protocol.responseWindowMinutes.toString();
        version.text = protocol.protocolVersion;
        enabled = protocol.enabled;
        effectiveFrom = protocol.effectiveFrom?.toLocal();
      }
    } catch (exception) {
      error = 'The current protocol could not be loaded: $exception';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _pickTime(int index) async {
    final selected = await showTimePicker(
      context: context,
      initialTime: times[index] ?? TimeOfDay.now(),
    );
    if (selected != null) setState(() => times[index] = selected);
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final selected = await showDatePicker(
      context: context,
      initialDate: effectiveFrom ?? now,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: DateTime(now.year + 5),
    );
    if (selected != null) setState(() => effectiveFrom = selected);
  }

  bool _sameConfiguration(StudyProtocol first, StudyProtocol second) {
    final sameTimes =
        first.requiredTimes.length == second.requiredTimes.length &&
        first.requiredTimes.indexed.every(
          (item) => item.$2 == second.requiredTimes[item.$1],
        );
    return sameTimes &&
        first.responseWindowMinutes == second.responseWindowMinutes &&
        first.enabled == second.enabled &&
        first.effectiveFrom?.toUtc() == second.effectiveFrom?.toUtc();
  }

  Future<void> _save() async {
    final selectedTimes = times.whereType<TimeOfDay>().toList();
    final window = int.tryParse(responseWindow.text.trim());
    if (selectedTimes.length != 3 ||
        selectedTimes
                .map((time) => time.hour * 60 + time.minute)
                .toSet()
                .length !=
            3 ||
        window == null ||
        window < 1 ||
        window > 1440 ||
        version.text.trim().isEmpty) {
      setState(() {
        error = 'Select three unique times, enter a 1–1440 minute response window, and provide a protocol version.';
        success = null;
      });
      return;
    }
    final protocol = StudyProtocol(
      requiredTimes:
          selectedTimes.map((time) => time.hour * 60 + time.minute).toList()
            ..sort(),
      responseWindowMinutes: window,
      protocolVersion: version.text.trim(),
      enabled: enabled,
      updatedAt: null,
      effectiveFrom: effectiveFrom,
    );
    if (loaded != null &&
        !_sameConfiguration(loaded!, protocol) &&
        loaded!.protocolVersion == protocol.protocolVersion) {
      setState(() {
        error = 'Increase the protocol version before saving schedule changes.';
        success = null;
      });
      return;
    }
    setState(() {
      busy = true;
      error = null;
      success = null;
    });
    try {
      await repository.saveCurrent(protocol);
      loaded = protocol;
      success =
          'Protocol ${protocol.protocolVersion} was saved to study_protocol/current.';
    } catch (exception) {
      error = 'The protocol could not be saved: $exception';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Required Study Protocol',
                  style: TextStyle(
                    color: _ink,
                    fontSize: 24,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Changes are read-only for participants. Use a new protocol version whenever schedule settings change.',
                  style: TextStyle(color: _muted),
                ),
                const SizedBox(height: 26),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final width = constraints.maxWidth < 620
                        ? constraints.maxWidth
                        : (constraints.maxWidth - 24) / 3;
                    return Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        for (var index = 0; index < 3; index++)
                          SizedBox(
                            width: width,
                            child: OutlinedButton.icon(
                              onPressed: busy ? null : () => _pickTime(index),
                              icon: const Icon(Icons.schedule_outlined),
                              label: Text(
                                times[index]?.format(context) ??
                                    'Select time ${index + 1}',
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 20),
                TextField(
                  controller: responseWindow,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Response window (minutes)',
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: version,
                  decoration: const InputDecoration(
                    labelText: 'Protocol version',
                    hintText: 'Example: EMA-2026-02',
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: busy ? null : _pickDate,
                        icon: const Icon(Icons.event_outlined),
                        label: Text(
                          effectiveFrom == null
                              ? 'Effective immediately'
                              : 'Effective ${effectiveFrom!.year}-${two(effectiveFrom!.month)}-${two(effectiveFrom!.day)}',
                        ),
                      ),
                    ),
                    if (effectiveFrom != null)
                      IconButton(
                        tooltip: 'Use immediate activation',
                        onPressed: busy
                            ? null
                            : () => setState(() => effectiveFrom = null),
                        icon: const Icon(Icons.close_rounded),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Protocol enabled'),
                  subtitle: const Text(
                    'When disabled, required prompts are removed from participant schedules.',
                  ),
                  value: enabled,
                  onChanged: busy
                      ? null
                      : (value) => setState(() => enabled = value),
                ),
                if (error != null) ...[
                  const SizedBox(height: 12),
                  Text(error!, style: const TextStyle(color: Colors.red)),
                ],
                if (success != null) ...[
                  const SizedBox(height: 12),
                  Text(success!, style: const TextStyle(color: _green)),
                ],
                const SizedBox(height: 24),
                FilledButton.icon(
                  onPressed: busy ? null : _save,
                  icon: const Icon(Icons.cloud_upload_outlined),
                  label: Text(busy ? 'Working…' : 'Save Protocol'),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class _MessagePage extends StatelessWidget {
  const _MessagePage({
    required this.icon,
    required this.title,
    required this.message,
    this.action,
  });

  final IconData icon;
  final String title;
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 44, color: _muted),
              const SizedBox(height: 18),
              Text(
                title,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                message,
                textAlign: TextAlign.center,
                style: const TextStyle(color: _muted),
              ),
              if (action != null) ...[const SizedBox(height: 16), action!],
            ],
          ),
        ),
      ),
    ),
  );
}
