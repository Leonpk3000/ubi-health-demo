import 'package:flutter/material.dart';

import 'adl_question_template.dart';
import 'research_portal_models.dart';

class AdlQuestionDraft {
  const AdlQuestionDraft({
    required this.topic,
    required this.prompt,
    required this.responseType,
    required this.active,
    this.template,
  });

  final String topic;
  final String prompt;
  final String responseType;
  final bool active;
  final AdlQuestionTemplate? template;
}

class AdlQuestionEditor extends StatefulWidget {
  const AdlQuestionEditor({super.key, this.question});

  final AdlQuestion? question;

  @override
  State<AdlQuestionEditor> createState() => _AdlQuestionEditorState();
}

class _AdlQuestionEditorState extends State<AdlQuestionEditor> {
  static const _activities = {
    'use the kitchen': 'Use the kitchen',
    'eat dinner': 'Eat dinner',
    'take a shower': 'Take a shower',
    'cook a meal': 'Cook a meal',
    'take your medication': 'Take your medication',
  };
  static const _checkInPhrases = {
    'How did you feel': 'How did you feel',
    'How was your energy': 'How was your energy',
    'How was your mood': 'How was your mood',
  };
  static const _sensors = {
    'zigbee2mqtt/kitchen_motion_01': 'Kitchen motion sensor',
    'zigbee2mqtt/living_room_motion_01': 'Living room motion sensor',
  };
  static const _predictions = {
    'preparing_food': 'Cooking or preparing food',
    'eating': 'Eating',
    'bathing': 'Bathing',
    'lying_on_sofa': 'Lying on the sofa',
    'walking': 'Walking',
  };

  late final topic = TextEditingController(text: widget.question?.displayTopic);
  late final legacyPrompt = TextEditingController(
    text: widget.question?.prompt,
  );
  late AdlQuestionKind? kind = widget.question?.template?.kind;
  late bool active = widget.question?.active ?? true;
  final _slotsByKind = <AdlQuestionKind, Map<String, String>>{};
  String? error;

  bool get _editingLegacy => widget.question != null && kind == null;

  String get _responseType {
    final existing = widget.question;
    if (existing != null && kind == existing.template?.kind) {
      return existing.responseType;
    }
    return kind == AdlQuestionKind.fixedTime ? 'short_text' : 'yes_no_time';
  }

  Map<String, String> get _slots {
    final currentKind = kind!;
    return _slotsByKind.putIfAbsent(
      currentKind,
      () => _initialSlots(currentKind),
    );
  }

  Map<String, String> _initialSlots(AdlQuestionKind currentKind) {
    final existing = widget.question?.template;
    final saved = existing?.kind == currentKind ? existing : null;
    return {
      'phrase':
          saved?.phrase ??
          switch (currentKind) {
            AdlQuestionKind.confidence => 'eat dinner',
            AdlQuestionKind.fixedTime => 'How did you feel',
            _ => 'use the kitchen',
          },
      'sensor': saved?.sensorTopic ?? 'zigbee2mqtt/kitchen_motion_01',
      'model': saved?.modelVersion ?? 'VIBRATION-FAKE-1',
      'prediction': saved?.predictionCode ?? 'eating',
      'threshold': saved?.confidenceBelow?.toString() ?? '80',
      'time': saved?.timeOfDay ?? '08:00',
    };
  }

  @override
  void dispose() {
    topic.dispose();
    legacyPrompt.dispose();
    super.dispose();
  }

  AdlQuestionTemplate? get _template {
    final currentKind = kind;
    if (currentKind == null) return null;
    final slots = _slots;
    return AdlQuestionTemplate(
      kind: currentKind,
      phrase: slots['phrase']!.trim(),
      sensorTopic: slots['sensor']!.trim(),
      sensorEvent: widget.question?.template?.sensorEvent ?? 'motion_detected',
      modelVersion: slots['model']!.trim(),
      predictionCode: slots['prediction']!.trim(),
      confidenceBelow: int.tryParse(slots['threshold']!.trim()),
      timeOfDay: slots['time']!.trim(),
    );
  }

  void _save() {
    final template = _template;
    final label = topic.text.trim();
    String? message;
    if (kind == null && !_editingLegacy) {
      message = 'Choose a question type.';
    } else if (label.isEmpty) {
      message = 'Enter a topic.';
    } else if (template == null && legacyPrompt.text.trim().isEmpty) {
      message = 'Enter a question.';
    } else if (template != null && template.phrase.isEmpty) {
      message = 'Choose or enter the phrase to ask about.';
    } else if (kind == AdlQuestionKind.sensor &&
        template!.sensorTopic!.isEmpty) {
      message = 'Enter the sensor’s MQTT topic.';
    } else if (kind == AdlQuestionKind.confidence &&
        (template!.modelVersion!.isEmpty ||
            template.predictionCode!.isEmpty ||
            template.confidenceBelow == null ||
            template.confidenceBelow! < 1 ||
            template.confidenceBelow! > 100)) {
      message =
          'Enter a model, a predicted activity, and a threshold from 1 to 100.';
    } else if (kind == AdlQuestionKind.fixedTime &&
        !RegExp(r'^([01][0-9]|2[0-3]):[0-5][0-9]$')
            .hasMatch(template!.timeOfDay!)) {
      message = 'Enter a time in 24-hour HH:MM format.';
    }
    if (message != null) {
      setState(() => error = message);
      return;
    }
    Navigator.pop(
      context,
      AdlQuestionDraft(
        topic: label,
        prompt: template?.prompt(_responseType) ?? legacyPrompt.text.trim(),
        responseType: _responseType,
        active: active,
        template: template,
      ),
    );
  }

  Widget _slot(
    String key,
    String label,
    Map<String, String> choices,
    String customLabel, {
    int maxLength = 200,
    TextInputType? keyboardType,
  }) => _QuestionSlot(
    key: ValueKey((kind, key)),
    label: label,
    choices: choices,
    value: _slots[key]!,
    customLabel: customLabel,
    maxLength: maxLength,
    keyboardType: keyboardType,
    onChanged: (value) => setState(() {
      _slots[key] = value;
      error = null;
    }),
  );

  Widget _sentence(BuildContext context, AdlQuestionKind kind) {
    final theme = Theme.of(context);
    final textResponse = _responseType == 'short_text';
    final phrase = _slot(
      'phrase',
      textResponse ? 'Choose a question phrase' : 'Choose an activity',
      textResponse ? _checkInPhrases : _activities,
      textResponse
          ? 'Question phrase (e.g. How did you sleep)'
          : 'Activity phrase (e.g. walk the dog)',
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: DefaultTextStyle.merge(
          style: theme.textTheme.bodyLarge,
          child: Wrap(
            spacing: 6,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: switch (kind) {
              AdlQuestionKind.sensor => [
                const Text('Ask whether they'),
                phrase,
                const Text('when the'),
                _slot('sensor', 'Choose a sensor', _sensors, 'MQTT topic'),
                const Text('is triggered.'),
              ],
              AdlQuestionKind.confidence => [
                const Text('Ask whether they'),
                phrase,
                const Text('when the'),
                _slot('model', 'Choose a model', const {
                  'VIBRATION-FAKE-1': 'ADL algorithm (demo)',
                }, 'Model version'),
                const Text('predicts'),
                _slot(
                  'prediction',
                  'Choose a predicted activity',
                  _predictions,
                  'Activity code from model',
                ),
                const Text('with confidence below'),
                _slot(
                  'threshold',
                  'Choose a confidence threshold',
                  const {'60': '60%', '70': '70%', '80': '80%', '90': '90%'},
                  'Custom percentage',
                  maxLength: 3,
                  keyboardType: TextInputType.number,
                ),
              ],
              AdlQuestionKind.fixedTime => [
                Text(textResponse ? 'Ask' : 'Ask when they'),
                phrase,
                const Text('about'),
                _slot(
                  'time',
                  'Choose a time',
                  const {
                    '08:00': '08:00',
                    '12:00': '12:00',
                    '17:00': '17:00',
                    '20:00': '20:00',
                  },
                  'Custom time (HH:MM)',
                  maxLength: 5,
                  keyboardType: TextInputType.datetime,
                ),
                const Text('today.'),
              ],
            },
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final preview = _template;
    return AlertDialog(
      title: Text(
        widget.question == null ? 'New ADL question' : 'Edit question',
      ),
      content: SizedBox(
        width: 680,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: topic,
                maxLength: 120,
                decoration: const InputDecoration(
                  labelText: 'Topic',
                  hintText: 'Example: Eating',
                  counterText: '',
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _editingLegacy ? 'legacy' : kind?.code,
                isExpanded: true,
                hint: const Text('Select a type'),
                decoration: const InputDecoration(labelText: 'Question type'),
                items: [
                  if (widget.question != null &&
                      widget.question!.template == null)
                    const DropdownMenuItem(
                      value: 'legacy',
                      child: Text('Existing question'),
                    ),
                  for (final option in AdlQuestionKind.values)
                    DropdownMenuItem(
                      value: option.code,
                      child: Text(option.label),
                    ),
                ],
                onChanged: (code) => setState(() {
                  kind = AdlQuestionKind.values
                      .where((option) => option.code == code)
                      .firstOrNull;
                  error = null;
                }),
              ),
              if (_editingLegacy) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: legacyPrompt,
                  maxLength: 1000,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Participant-facing question',
                  ),
                ),
              ],
              if (preview != null) ...[
                const SizedBox(height: 12),
                _sentence(context, preview.kind),
                const SizedBox(height: 16),
                Text(
                  'Participant preview',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                Text(
                  preview.phrase.isEmpty
                      ? 'Choose a phrase to preview the question.'
                      : preview.prompt(_responseType),
                ),
              ],
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Available for new surveys'),
                value: active,
                onChanged: (value) => setState(() => active = value),
              ),
              if (error != null)
                Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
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
        FilledButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}

class _QuestionSlot extends StatefulWidget {
  const _QuestionSlot({
    super.key,
    required this.label,
    required this.choices,
    required this.value,
    required this.customLabel,
    required this.maxLength,
    required this.onChanged,
    this.keyboardType,
  });

  final String label;
  final Map<String, String> choices;
  final String value;
  final String customLabel;
  final int maxLength;
  final ValueChanged<String> onChanged;
  final TextInputType? keyboardType;

  @override
  State<_QuestionSlot> createState() => _QuestionSlotState();
}

class _QuestionSlotState extends State<_QuestionSlot> {
  static const _other = '__other__';
  late String selection = widget.choices.containsKey(widget.value)
      ? widget.value
      : _other;
  late final TextEditingController custom;
  bool focusCustom = false;

  @override
  void initState() {
    super.initState();
    custom = TextEditingController(
      text: selection == _other ? widget.value : '',
    );
  }

  @override
  void dispose() {
    custom.dispose();
    super.dispose();
  }

  void _select(String value) {
    if (value == selection) return;
    setState(() {
      selection = value;
      focusCustom = value == _other;
    });
    widget.onChanged(value == _other ? custom.text : value);
  }

  Widget _picker({Widget? child, Widget? icon}) => PopupMenuButton<String>(
    tooltip: widget.label,
    initialValue: selection,
    position: PopupMenuPosition.under,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    onSelected: _select,
    itemBuilder: (context) => [
      for (final choice in widget.choices.entries)
        PopupMenuItem(value: choice.key, child: Text(choice.value)),
      const PopupMenuItem(value: _other, child: Text('Other')),
    ],
    icon: icon,
    child: child,
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme;
    final textStyle = theme.textTheme.bodyMedium?.copyWith(
      color: color.onSurface,
      fontWeight: FontWeight.w600,
    );
    final arrow = Icon(Icons.arrow_drop_down, size: 20, color: color.primary);
    final radius = BorderRadius.circular(6);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 250),
      child: Material(
        color: color.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: color.outline),
        ),
        clipBehavior: Clip.antiAlias,
        child: selection == _other
            ? SizedBox(
                width: 250,
                child: Row(
                  children: [
                    Expanded(
                      child: Semantics(
                        label: widget.customLabel,
                        child: TextField(
                          controller: custom,
                          autofocus: focusCustom,
                          maxLength: widget.maxLength,
                          keyboardType: widget.keyboardType,
                          style: textStyle,
                          decoration: InputDecoration(
                            hintText: widget.customLabel,
                            counterText: '',
                            isDense: true,
                            filled: false,
                            border: InputBorder.none,
                            contentPadding: const EdgeInsets.only(left: 10),
                          ),
                          onChanged: widget.onChanged,
                        ),
                      ),
                    ),
                    _picker(icon: arrow),
                  ],
                ),
              )
            : _picker(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            widget.choices[selection]!,
                            style: textStyle,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 4),
                        arrow,
                      ],
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}
