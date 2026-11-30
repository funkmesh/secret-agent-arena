import 'package:flutter/material.dart';

import '../../ai/ai_log.dart';
import '../../game/game_engine.dart';
import '../../game/models.dart';
import '../../state/game_controller.dart';
import '../theme.dart';

/// The interactive control area: clue entry, guess controls, AI status, and
/// the end-of-game banner. Adapts to who controls the current role.
class ControlBar extends StatefulWidget {
  final GameState state;
  final GameController controller;
  const ControlBar({super.key, required this.state, required this.controller});

  @override
  State<ControlBar> createState() => _ControlBarState();
}

class _ControlBarState extends State<ControlBar> {
  final _clueController = TextEditingController();
  int _count = 1;

  @override
  void dispose() {
    _clueController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final controller = widget.controller;

    if (state.isOver) return _gameOver(context, state, controller);

    final role = controller.currentRole!;
    final isHuman = controller.isCurrentRoleHuman;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _roleHeader(context, role, controller),
        const SizedBox(height: 12),
        if (controller.aiStatus != null) ...[
          _statusBanner(controller.aiStatus!),
          const SizedBox(height: 12),
        ],
        if (controller.aiThinking)
          _thinking()
        else if (state.phase == Phase.awaitingClue && isHuman)
          _clueInput(context, controller)
        else if (state.phase == Phase.awaitingGuess && isHuman)
          _guessControls(context, state, controller)
        else
          _waitingForAi(context, controller),
      ],
    );
  }

  Widget _roleHeader(
      BuildContext context, Role role, GameController controller) {
    final cfg = controller.config.playerFor(role);
    final who = cfg.isHuman
        ? 'Human'
        : (controller.config.providerById(cfg.providerId)?.name ?? 'AI');
    final color = AppColors.forTeam(role.team);
    return Row(
      children: [
        Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text('${role.label} · $who',
              style: const TextStyle(fontWeight: FontWeight.bold)),
        ),
      ],
    );
  }

  // ---- clue entry (human spymaster) ----
  Widget _clueInput(BuildContext context, GameController controller) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Give a one-word clue and a number:',
            style: TextStyle(color: Colors.white70)),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _clueController,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(
                  hintText: 'Clue word',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                onSubmitted: (_) => _submitClue(context, controller),
              ),
            ),
            const SizedBox(width: 8),
            _Stepper(
              value: _count,
              min: 0,
              max: 9,
              onChanged: (v) => setState(() => _count = v),
            ),
          ],
        ),
        const SizedBox(height: 10),
        FilledButton.icon(
          onPressed: () => _submitClue(context, controller),
          icon: const Icon(Icons.send),
          label: const Text('Give clue'),
        ),
        const SizedBox(height: 6),
        Text(
          _count == 0
              ? 'Zero: clue unrelated — operative may guess until wrong.'
              : 'Operative may guess up to ${_count + 1} cards.',
          style: const TextStyle(color: Colors.white54, fontSize: 12),
        ),
      ],
    );
  }

  void _submitClue(BuildContext context, GameController controller) {
    final word = _clueController.text.trim();
    if (word.isEmpty) return;
    try {
      controller.humanGiveClue(word, _count);
      _clueController.clear();
      setState(() => _count = 1);
    } on GameRuleException catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message), backgroundColor: AppColors.red),
      );
    }
  }

  // ---- guess controls (human operative) ----
  Widget _guessControls(
      BuildContext context, GameState state, GameController controller) {
    final clue = state.currentClue!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _clueChip(clue),
        _clueReasoning(controller, clue),
        const SizedBox(height: 10),
        Text(
          'Tap a card to guess. '
          '${state.guessesRemaining} guess${state.guessesRemaining == 1 ? '' : 'es'} left'
          ' (${state.guessesMade} made).',
          style: const TextStyle(color: Colors.white70),
        ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: state.guessesMade >= 1
              ? () => controller.humanStopGuessing()
              : null,
          icon: const Icon(Icons.stop_circle_outlined),
          label: const Text('Stop guessing / end turn'),
        ),
      ],
    );
  }

  // ---- AI / waiting states ----
  Widget _waitingForAi(BuildContext context, GameController controller) {
    final paused = !controller.autoPlay;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.state.phase == Phase.awaitingGuess) ...[
          _clueChip(widget.state.currentClue!),
          _clueReasoning(controller, widget.state.currentClue!),
        ],
        const SizedBox(height: 10),
        Text(
          paused
              ? 'AI is paused. Resume it, or run a single step.'
              : 'Waiting for AI…',
          style: const TextStyle(color: Colors.white70),
        ),
        const SizedBox(height: 10),
        if (paused) ...[
          FilledButton.icon(
            onPressed: () => controller.setAutoPlay(true),
            icon: const Icon(Icons.play_arrow),
            label: const Text('Resume AI'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () => controller.stepAi(),
            icon: const Icon(Icons.skip_next),
            label: const Text('Run AI step'),
          ),
        ],
      ],
    );
  }

  Widget _thinking() {
    return Row(
      children: const [
        SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2)),
        SizedBox(width: 12),
        Expanded(child: Text('Thinking…', style: TextStyle(color: Colors.white70))),
      ],
    );
  }

  /// The concise, user-facing reasoning for the clue currently in play, taken
  /// from the most recent AI clue turn (the full chain-of-thought stays in the
  /// debug panel). Shows nothing for a human-given clue, or if the latest AI
  /// clue isn't the one in play (e.g. a human gave the current clue).
  Widget _clueReasoning(GameController controller, Clue clue) {
    AiTurnRecord? clueTurn;
    for (final t in controller.aiTurns.reversed) {
      if (t.kind == AiActionKind.clue) {
        clueTurn = t;
        break;
      }
    }
    // Only show it if that record is the clue currently on the table.
    if (clueTurn == null ||
        !clueTurn.outcome.contains('"${clue.word}"')) {
      return const SizedBox.shrink();
    }
    final reasoning = clueTurn.statedReasoning?.trim();
    if (reasoning == null || reasoning.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.psychology_outlined, size: 15, color: Colors.white38),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              reasoning,
              style: const TextStyle(
                  color: Colors.white60, fontSize: 12, height: 1.3),
            ),
          ),
        ],
      ),
    );
  }

  Widget _clueChip(Clue clue) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white24),
      ),
      child: Row(
        children: [
          const Icon(Icons.lightbulb_outline, size: 18, color: Colors.amber),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '"${clue.word.toUpperCase()}"  ·  ${clue.count == 0 ? '∞' : clue.count}',
              style: const TextStyle(
                  fontSize: 18, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }

  Widget _statusBanner(String text) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.amber.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.amber.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          const Icon(Icons.info_outline, size: 16, color: Colors.amber),
          const SizedBox(width: 8),
          Expanded(
              child: Text(text,
                  style: const TextStyle(fontSize: 12, color: Colors.white))),
        ],
      ),
    );
  }

  // ---- game over ----
  Widget _gameOver(
      BuildContext context, GameState state, GameController controller) {
    final winner = state.winner!;
    final color = AppColors.forTeam(winner);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            children: [
              const Icon(Icons.emoji_events, color: Colors.white, size: 36),
              const SizedBox(height: 8),
              Text('${winner.label} team wins!',
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 20,
                      fontWeight: FontWeight.bold)),
              if (state.endReason != null) ...[
                const SizedBox(height: 4),
                Text(state.endReason!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white70)),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: () => controller.newGame(),
          icon: const Icon(Icons.refresh),
          label: const Text('New game'),
        ),
      ],
    );
  }
}

class _Stepper extends StatelessWidget {
  final int value;
  final int min;
  final int max;
  final ValueChanged<int> onChanged;
  const _Stepper({
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: Colors.white24),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.remove),
            onPressed: value > min ? () => onChanged(value - 1) : null,
          ),
          SizedBox(
            width: 22,
            child: Text('$value',
                textAlign: TextAlign.center,
                style: const TextStyle(
                    fontSize: 18, fontWeight: FontWeight.bold)),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.add),
            onPressed: value < max ? () => onChanged(value + 1) : null,
          ),
        ],
      ),
    );
  }
}
