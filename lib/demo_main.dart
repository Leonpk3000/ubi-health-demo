import 'dart:async';

import 'package:flutter/material.dart';

import 'admin_main.dart' as researcher;
import 'demo_repositories.dart';
import 'ema_controller.dart';
import 'main.dart' as participant;
import 'notification_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final workspace = DemoWorkspace();
  final portal = DemoResearcherRepository(workspace);
  await portal.seed();
  runApp(PortfolioDemo(workspace: workspace, portal: portal));
}

class PortfolioDemo extends StatefulWidget {
  const PortfolioDemo({
    super.key,
    required this.workspace,
    required this.portal,
  });

  final DemoWorkspace workspace;
  final DemoResearcherRepository portal;

  @override
  State<PortfolioDemo> createState() => _PortfolioDemoState();
}

class _PortfolioDemoState extends State<PortfolioDemo> {
  final protocol = DemoProtocolRepository();
  late final controllers = List.generate(
    2,
    (_) => EmaController(
      store: DemoEmaStore(),
      notifications: _DemoNotifications(),
      protocolRepository: protocol,
    ),
  );
  int selected = 0;

  @override
  void dispose() {
    for (final controller in controllers) {
      controller.dispose();
    }
    unawaited(widget.workspace.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Ubi Health Portfolio Demo',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF326A52)),
      useMaterial3: true,
    ),
    home: Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Wrap(
                spacing: 12,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text(
                    'Portfolio demo · Synthetic data',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  for (final (index, label) in [
                    'Researcher Portal',
                    'Participant A',
                    'Participant B',
                  ].indexed)
                    ChoiceChip(
                      label: Text(label),
                      selected: selected == index,
                      onSelected: (_) => setState(() => selected = index),
                    ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: selected == 0
                  ? researcher.ResearcherAdminApp(
                      home: researcher.ResearcherProtocolDashboard(
                        repository: widget.portal,
                        protocolRepository: protocol,
                      ),
                    )
                  : Center(
                      child: SizedBox(
                        width: 520,
                        child: participant.MyApp(
                          key: ValueKey(selected),
                          controller: controllers[selected - 1],
                          directedSurveyRepository: DemoParticipantRepository(
                            widget.workspace,
                            selected == 1
                                ? DemoWorkspace.participantA
                                : DemoWorkspace.participantB,
                          ),
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _DemoNotifications extends NotificationService {
  @override
  bool get supported => false;

  @override
  bool get localSensorFallbackSupported => false;
}
