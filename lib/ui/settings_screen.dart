import 'dart:math';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../ai/provider.dart';
import '../ai/provider_factory.dart';
import '../ai/providers/openai_compatible.dart';
import '../config/provider_config.dart';
import '../game/models.dart';
import '../state/game_controller.dart';
import 'theme.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Players & Providers')),
      body: Consumer<GameController>(
        builder: (context, controller, _) {
          final config = controller.config;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              _section('Model providers'),
              const SizedBox(height: 4),
              const Text(
                'Add the AI backends you want to use. API keys are stored only '
                'on this device (browser local storage) and never leave it '
                'except to call the provider you configured. Local models '
                '(Ollama, LM Studio, …) need only a base URL.',
                style: TextStyle(color: Colors.white60, fontSize: 13),
              ),
              const SizedBox(height: 12),
              ...config.providers.map((p) => _ProviderTile(
                    provider: p,
                    onEdit: () => _editProvider(context, controller, p),
                    onDelete: () => _deleteProvider(context, controller, p),
                  )),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () => _editProvider(context, controller, null),
                icon: const Icon(Icons.add),
                label: const Text('Add provider'),
              ),
              const SizedBox(height: 24),
              _section('Role assignments'),
              const SizedBox(height: 8),
              ...Role.values.map((role) => _RoleRow(
                    role: role,
                    config: config,
                    onChanged: (player) =>
                        _assignRole(controller, role, player),
                  )),
              const SizedBox(height: 24),
              _section('AI pacing'),
              const SizedBox(height: 8),
              _DelaySlider(
                valueMs: config.aiStepDelayMs,
                onChanged: (ms) => controller.updateConfig(
                    config.copyWith(aiStepDelayMs: ms)),
              ),
              const SizedBox(height: 24),
              Center(
                child: Text(
                  'Tip: set both spymaster + operative on a team to AI to watch '
                  'AI-vs-AI, or mix humans and AIs freely.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white38, fontSize: 12),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _section(String title) => Text(title,
      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold));

  void _assignRole(
      GameController controller, Role role, PlayerConfig player) {
    final roles = Map<Role, PlayerConfig>.from(controller.config.roles);
    roles[role] = player;
    controller.updateConfig(controller.config.copyWith(roles: roles));
  }

  Future<void> _editProvider(BuildContext context, GameController controller,
      ProviderConfig? existing) async {
    final result = await showDialog<ProviderConfig>(
      context: context,
      builder: (_) => _ProviderDialog(existing: existing),
    );
    if (result == null) return;
    final providers = List<ProviderConfig>.from(controller.config.providers);
    final idx = providers.indexWhere((p) => p.id == result.id);
    if (idx >= 0) {
      providers[idx] = result;
    } else {
      providers.add(result);
    }
    await controller.updateConfig(
        controller.config.copyWith(providers: providers));
  }

  Future<void> _deleteProvider(BuildContext context,
      GameController controller, ProviderConfig provider) async {
    final providers = controller.config.providers
        .where((p) => p.id != provider.id)
        .toList();
    // Reset any roles that referenced the deleted provider back to human.
    final roles = Map<Role, PlayerConfig>.from(controller.config.roles);
    for (final entry in roles.entries.toList()) {
      if (!entry.value.isHuman && entry.value.providerId == provider.id) {
        roles[entry.key] = const PlayerConfig.human();
      }
    }
    await controller.updateConfig(
        controller.config.copyWith(providers: providers, roles: roles));
  }
}

class _ProviderTile extends StatelessWidget {
  final ProviderConfig provider;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  const _ProviderTile({
    required this.provider,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final hasKey = provider.apiKey != null && provider.apiKey!.isNotEmpty;
    return Card(
      child: ListTile(
        leading: const Icon(Icons.smart_toy_outlined),
        title: Text(provider.name),
        subtitle: Text(
          '${provider.kind.label} · ${provider.model} · ${provider.contextTokens} ctx'
          '${provider.baseUrl != null && provider.baseUrl!.isNotEmpty ? '\n${provider.baseUrl}' : ''}'
          '${hasKey ? ' · key set' : (provider.kind == ProviderKind.openAiCompatible ? ' · no key' : ' · key missing')}',
        ),
        isThreeLine:
            provider.baseUrl != null && provider.baseUrl!.isNotEmpty,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(icon: const Icon(Icons.edit), onPressed: onEdit),
            IconButton(
                icon: const Icon(Icons.delete_outline), onPressed: onDelete),
          ],
        ),
      ),
    );
  }
}

class _RoleRow extends StatelessWidget {
  final Role role;
  final AppConfig config;
  final ValueChanged<PlayerConfig> onChanged;
  const _RoleRow({
    required this.role,
    required this.config,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final player = config.playerFor(role);
    // Encode the current selection: 'human' or a provider id.
    final value = player.isHuman ? 'human' : (player.providerId ?? 'human');
    final color = AppColors.forTeam(role.team);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 10),
          Expanded(
              flex: 2,
              child: Text(role.label,
                  style: const TextStyle(fontWeight: FontWeight.w600))),
          Expanded(
            flex: 3,
            child: DropdownButtonFormField<String>(
              initialValue: _validValue(value),
              isExpanded: true,
              decoration: const InputDecoration(
                isDense: true,
                border: OutlineInputBorder(),
                contentPadding:
                    EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              ),
              items: [
                const DropdownMenuItem(value: 'human', child: Text('Human')),
                ...config.providers.map((p) => DropdownMenuItem(
                      value: p.id,
                      child: Text(p.name, overflow: TextOverflow.ellipsis),
                    )),
              ],
              onChanged: (v) {
                if (v == null || v == 'human') {
                  onChanged(const PlayerConfig.human());
                } else {
                  onChanged(PlayerConfig.ai(v));
                }
              },
            ),
          ),
        ],
      ),
    );
  }

  /// Guards against a dangling provider id (e.g. provider deleted).
  String _validValue(String value) {
    if (value == 'human') return 'human';
    final exists = config.providers.any((p) => p.id == value);
    return exists ? value : 'human';
  }
}

class _DelaySlider extends StatelessWidget {
  final int valueMs;
  final ValueChanged<int> onChanged;
  const _DelaySlider({required this.valueMs, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const Icon(Icons.timer_outlined, size: 20),
        Expanded(
          child: Slider(
            value: valueMs.toDouble().clamp(0, 3000),
            min: 0,
            max: 3000,
            divisions: 30,
            label: '${valueMs}ms',
            onChanged: (v) => onChanged(v.round()),
          ),
        ),
        SizedBox(
            width: 64,
            child: Text('${valueMs}ms', textAlign: TextAlign.right)),
      ],
    );
  }
}

/// Add/edit provider form.
class _ProviderDialog extends StatefulWidget {
  final ProviderConfig? existing;
  const _ProviderDialog({this.existing});

  @override
  State<_ProviderDialog> createState() => _ProviderDialogState();
}

class _ProviderDialogState extends State<_ProviderDialog> {
  late final TextEditingController _name;
  late final TextEditingController _model;
  late final TextEditingController _baseUrl;
  late final TextEditingController _apiKey;
  late final TextEditingController _contextTokens;
  late ProviderPreset _preset;
  bool _obscureKey = true;

  // Model discovery (OpenAI-compatible endpoints expose a models list).
  List<ModelInfo>? _models;
  bool _loadingModels = false;
  String? _modelsError;

  // Liveness test for the selected model.
  bool _testing = false;
  bool _testOk = false;
  String? _testError;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _name = TextEditingController(text: e?.name ?? '');
    _model = TextEditingController(text: e?.model ?? '');
    _baseUrl = TextEditingController(text: e?.baseUrl ?? '');
    _apiKey = TextEditingController(text: e?.apiKey ?? '');
    _contextTokens = TextEditingController(
        text: '${e?.contextTokens ?? kRecommendedContextTokens}');
    _preset = e != null ? ProviderPreset.infer(e) : ProviderPreset.lmStudio;
  }

  /// Switches preset and pre-fills the endpoint/name for the new one (without
  /// clobbering values the user has customised).
  void _selectPreset(ProviderPreset p) {
    final old = _preset;
    setState(() {
      _preset = p;
      final base = _baseUrl.text.trim();
      if (base.isEmpty || base == old.defaultBaseUrl) {
        _baseUrl.text = p.defaultBaseUrl ?? '';
      }
      final name = _name.text.trim();
      if (name.isEmpty || name == old.defaultName) {
        _name.text = p.defaultName;
      }
      _models = null;
      _modelsError = null;
      _testOk = false;
      _testError = null;
      _obscureKey = true;
    });
  }

  @override
  void dispose() {
    _name.dispose();
    _model.dispose();
    _baseUrl.dispose();
    _apiKey.dispose();
    _contextTokens.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.existing == null ? 'Add provider' : 'Edit provider'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<ProviderPreset>(
                initialValue: _preset,
                decoration: const InputDecoration(labelText: 'Provider'),
                items: ProviderPreset.values
                    .map((p) =>
                        DropdownMenuItem(value: p, child: Text(p.label)))
                    .toList(),
                onChanged: (p) {
                  if (p != null) _selectPreset(p);
                },
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _name,
                decoration: const InputDecoration(
                    labelText: 'Display name'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _baseUrl,
                onChanged: (_) => setState(() {
                  _models = null;
                  _modelsError = null;
                  _testOk = false;
                  _testError = null;
                }),
                decoration: InputDecoration(
                  labelText: _preset.kind == ProviderKind.openAiCompatible
                      ? 'Base URL'
                      : 'Base URL (optional)',
                  hintText: _baseUrlHint(),
                ),
              ),
              const SizedBox(height: 12),
              if (_preset.kind == ProviderKind.openAiCompatible) ...[
                _modelPicker(),
                const SizedBox(height: 12),
              ],
              TextField(
                controller: _model,
                onChanged: (_) {
                  if (_testOk || _testError != null) {
                    setState(() {
                      _testOk = false;
                      _testError = null;
                    });
                  }
                },
                decoration: InputDecoration(
                  labelText: 'Model',
                  hintText: _modelHint(),
                ),
              ),
              const SizedBox(height: 8),
              _modelTestRow(),
              const SizedBox(height: 12),
              TextField(
                controller: _apiKey,
                obscureText: _obscureKey,
                decoration: InputDecoration(
                  labelText: _preset.requiresKey
                      ? 'API key'
                      : 'API key (optional for local)',
                  suffixIcon: IconButton(
                    icon: Icon(_obscureKey
                        ? Icons.visibility
                        : Icons.visibility_off),
                    onPressed: () =>
                        setState(() => _obscureKey = !_obscureKey),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _contextTokens,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Context window (tokens)',
                  hintText: 'e.g. 8192',
                ),
              ),
              const SizedBox(height: 6),
              const Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'This game needs ≥ $kMinContextTokens tokens (strategy prompt + '
                  'the model\'s chain-of-thought + answer); $kRecommendedContextTokens '
                  'recommended. Set this to your model\'s loaded context length — '
                  'requests are capped to fit it.',
                  style: TextStyle(color: Colors.white38, fontSize: 12),
                ),
              ),
              const SizedBox(height: 8),
              const Align(
                alignment: Alignment.centerLeft,
                child: Text('Stored locally on this device only.',
                    style: TextStyle(color: Colors.white38, fontSize: 12)),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel')),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }

  // ---- model discovery ----
  Future<void> _fetchModels() async {
    final base = _baseUrl.text.trim();
    if (base.isEmpty) {
      setState(() => _modelsError = 'Enter the Base URL above first.');
      return;
    }
    setState(() {
      _loadingModels = true;
      _modelsError = null;
    });
    try {
      final models = await OpenAiCompatibleProvider.fetchModelInfos(
        baseUrl: base,
        apiKey: _apiKey.text.trim().isEmpty ? null : _apiKey.text.trim(),
        tryLmStudioApi: _preset.usesLmStudioApi,
      );
      if (!mounted) return;
      setState(() {
        _models = models;
        _loadingModels = false;
        _modelsError = models.isEmpty ? 'The endpoint returned no models.' : null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingModels = false;
        _modelsError = e is LlmException ? e.message : e.toString();
      });
    }
  }

  Widget _modelPicker() {
    final models = _models;
    final current = _model.text.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        OutlinedButton.icon(
          onPressed: _loadingModels ? null : _fetchModels,
          icon: _loadingModels
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.cloud_download_outlined, size: 18),
          label: Text(_loadingModels ? 'Fetching…' : 'Fetch models from endpoint'),
        ),
        if (_modelsError != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(_modelsError!,
                style: const TextStyle(color: AppColors.red, fontSize: 12)),
          ),
        if (models != null && models.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue:
                  models.any((m) => m.id == current) ? current : null,
              decoration: const InputDecoration(
                labelText: 'Pick a model',
                isDense: true,
                border: OutlineInputBorder(),
              ),
              items: [
                for (final m in models)
                  DropdownMenuItem(
                      value: m.id,
                      child:
                          Text(_modelLabel(m), overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (id) {
                if (id == null) return;
                final m = models.firstWhere((e) => e.id == id);
                setState(() {
                  _model.text = m.id;
                  // LM Studio reports the loaded context length — adopt it so the
                  // game caps requests correctly.
                  if (m.contextLength != null) {
                    final ctx = m.contextLength! < kMinContextTokens
                        ? kMinContextTokens
                        : m.contextLength!;
                    _contextTokens.text = '$ctx';
                  }
                });
                _testModel(); // confirm the picked model actually responds
              },
            ),
          ),
      ],
    );
  }

  /// Label for a model option, annotated with LM Studio's loaded/context info.
  String _modelLabel(ModelInfo m) {
    final bits = <String>[
      if (m.loaded) 'loaded',
      if (m.contextLength != null) '${m.contextLength} ctx',
    ];
    return bits.isEmpty ? m.id : '${m.id}  ·  ${bits.join(' · ')}';
  }

  /// Sends a tiny request to confirm the selected model actually responds.
  /// Works for any provider kind via [ProviderFactory].
  Future<void> _testModel() async {
    final model = _model.text.trim();
    if (model.isEmpty) return;
    setState(() {
      _testing = true;
      _testOk = false;
      _testError = null;
    });
    try {
      final provider = ProviderFactory.build(ProviderConfig(
        id: 'test',
        name: 'test',
        kind: _preset.kind,
        model: model,
        baseUrl: _baseUrl.text.trim().isEmpty ? null : _baseUrl.text.trim(),
        apiKey: _apiKey.text.trim().isEmpty ? null : _apiKey.text.trim(),
      ));
      // A reply (even empty content from a reasoning model) means it's alive;
      // an invalid model / bad endpoint / unreachable server throws.
      await provider.complete(
        const [ChatMessage.user('Reply with the single word: OK')],
        maxTokens: 16,
        temperature: 0,
      );
      if (!mounted) return;
      setState(() {
        _testing = false;
        _testOk = true;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _testing = false;
        _testError = e is LlmException ? e.message : e.toString();
      });
    }
  }

  Widget _modelTestRow() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        OutlinedButton.icon(
          onPressed: _testing ? null : _testModel,
          icon: _testing
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.network_check, size: 18),
          label: Text(_testing ? 'Testing…' : 'Test model'),
        ),
        const SizedBox(width: 10),
        Expanded(child: _testStatus()),
      ],
    );
  }

  Widget _testStatus() {
    if (_testing) {
      return const Text('Contacting the model…',
          style: TextStyle(color: Colors.white60, fontSize: 12));
    }
    if (_testError != null) {
      return Text('✗ ${_testError!}',
          style: const TextStyle(color: AppColors.red, fontSize: 12),
          maxLines: 2, overflow: TextOverflow.ellipsis);
    }
    if (_testOk) {
      return const Text('✓ Model is responding',
          style: TextStyle(color: Colors.greenAccent, fontSize: 12));
    }
    return const SizedBox.shrink();
  }

  String _modelHint() => _preset.modelHint;

  String _baseUrlHint() {
    switch (_preset) {
      case ProviderPreset.lmStudio:
        return 'http://127.0.0.1:1234 · /v1 added automatically';
      case ProviderPreset.ollama:
        return 'http://127.0.0.1:11434';
      case ProviderPreset.openAiCompatible:
        return 'http://host:port · /v1 added automatically';
      case ProviderPreset.openAi:
        return 'https://api.openai.com/v1';
      case ProviderPreset.anthropic:
        return 'https://api.anthropic.com';
      case ProviderPreset.google:
        return 'https://generativelanguage.googleapis.com/v1beta';
    }
  }

  void _save() {
    final name = _name.text.trim();
    final model = _model.text.trim();
    if (name.isEmpty || model.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Name and model are required.')),
      );
      return;
    }
    final id = widget.existing?.id ?? _newId();
    final ctx = int.tryParse(_contextTokens.text.trim()) ??
        kRecommendedContextTokens;
    Navigator.pop(
      context,
      ProviderConfig(
        id: id,
        name: name,
        kind: _preset.kind,
        model: model,
        baseUrl: _baseUrl.text.trim().isEmpty ? null : _baseUrl.text.trim(),
        apiKey: _apiKey.text.trim().isEmpty ? null : _apiKey.text.trim(),
        contextTokens: ctx < kMinContextTokens ? kMinContextTokens : ctx,
      ),
    );
  }

  static String _newId() =>
      'p${DateTime.now().millisecondsSinceEpoch}_${Random().nextInt(9999)}';
}
