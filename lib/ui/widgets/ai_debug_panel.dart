import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../ai/ai_log.dart';
import '../../state/game_controller.dart';
import '../theme.dart';

/// Debug-mode panel: a scrollable list of every AI action this game, each
/// showing the model's stated reasoning. Tapping a row opens the full prompt,
/// chain-of-thought, and raw response.
class AiDebugPanel extends StatelessWidget {
  const AiDebugPanel({super.key});

  @override
  Widget build(BuildContext context) {
    return Consumer<GameController>(
      builder: (context, c, _) {
        final turns = c.aiTurns;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text('AI debug · ${turns.length} action(s)',
                        style: Theme.of(context)
                            .textTheme
                            .titleSmall
                            ?.copyWith(fontWeight: FontWeight.bold)),
                  ),
                  Tooltip(
                    message: 'Copy full debug log',
                    child: IconButton(
                      icon: const Icon(Icons.copy_all, size: 18),
                      onPressed: turns.isEmpty
                          ? null
                          : () async {
                              await Clipboard.setData(
                                  ClipboardData(text: c.exportDebugLog()));
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                      content: Text(
                                          'AI debug log copied to clipboard.')),
                                );
                              }
                            },
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: turns.isEmpty
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(16),
                        child: Text(
                          'AI reasoning will appear here once an AI takes a turn.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Colors.white38, fontSize: 13),
                        ),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      itemCount: turns.length,
                      itemBuilder: (context, i) =>
                          _TurnTile(turn: turns[turns.length - 1 - i]),
                    ),
            ),
          ],
        );
      },
    );
  }
}

class _TurnTile extends StatelessWidget {
  final AiTurnRecord turn;
  const _TurnTile({required this.turn});

  @override
  Widget build(BuildContext context) {
    final color = AppColors.forTeam(turn.role.team);
    final reasoning = turn.statedReasoning?.trim();
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      color: AppColors.background,
      child: InkWell(
        onTap: () => showDialog(
          context: context,
          builder: (_) => _TurnDetailDialog(turn: turn),
        ),
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    turn.kind == AiActionKind.clue
                        ? Icons.lightbulb_outline
                        : Icons.touch_app_outlined,
                    size: 14,
                    color: turn.failed ? AppColors.red : color,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '${turn.role.label} · ${turn.kind.label}',
                      style: TextStyle(
                          color: color,
                          fontWeight: FontWeight.bold,
                          fontSize: 12),
                    ),
                  ),
                  const Icon(Icons.chevron_right,
                      size: 16, color: Colors.white38),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                turn.outcome,
                style: TextStyle(
                    color: turn.failed ? AppColors.red : Colors.white,
                    fontWeight: FontWeight.w600,
                    fontSize: 13),
              ),
              if (turn.failed && turn.error != null) ...[
                const SizedBox(height: 2),
                Text(turn.error!,
                    style: const TextStyle(color: AppColors.red, fontSize: 11)),
              ],
              if (reasoning != null && reasoning.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  reasoning,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style:
                      const TextStyle(color: Colors.white70, fontSize: 12, height: 1.3),
                ),
              ],
              const SizedBox(height: 2),
              Text('tap for full prompt · thinking · response',
                  style: TextStyle(
                      color: Colors.white24,
                      fontSize: 10,
                      fontStyle: FontStyle.italic)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Full detail for one AI turn: the exact prompt, chain-of-thought, raw
/// response, and parsed outcome.
class _TurnDetailDialog extends StatelessWidget {
  final AiTurnRecord turn;
  const _TurnDetailDialog({required this.turn});

  @override
  Widget build(BuildContext context) {
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720, maxHeight: 640),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(turn.headline,
                        style: const TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 15)),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text('provider: ${turn.providerName}',
                  style: const TextStyle(color: Colors.white54, fontSize: 12)),
            ),
            const Divider(),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                children: [
                  for (final m in turn.prompt)
                    _section('PROMPT · ${m.role.name}', m.content),
                  _section('FULL THINKING (native chain-of-thought)',
                      _orNone(turn.thinking)),
                  _section('REASONING (concise — shown to player)',
                      _orNone(turn.statedReasoning)),
                  _section('RAW RESPONSE', _orNone(turn.rawResponse)),
                  _section('OUTCOME', turn.outcome),
                  if (turn.failed && turn.error != null)
                    _section('ERROR', turn.error!),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  icon: const Icon(Icons.copy, size: 16),
                  label: const Text('Copy this turn'),
                  onPressed: () async {
                    await Clipboard.setData(
                        ClipboardData(text: turn.toLogText()));
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Turn copied.')),
                      );
                    }
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _orNone(String? s) =>
      (s == null || s.trim().isEmpty) ? '(none)' : s.trim();

  Widget _section(String label, String body) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: const TextStyle(
                  color: Colors.amber,
                  fontWeight: FontWeight.bold,
                  fontSize: 11,
                  letterSpacing: 0.5)),
          const SizedBox(height: 4),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppColors.background,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: Colors.white12),
            ),
            child: SelectableText(
              body,
              style: const TextStyle(
                  fontSize: 12,
                  height: 1.4,
                  fontFamily: 'monospace',
                  color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }
}
