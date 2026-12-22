import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/game_controller.dart';
import 'game_screen.dart';
import 'settings_screen.dart';
import 'theme.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const _Logo(),
                const SizedBox(height: 16),
                Text(
                  'A word-association spy game where any player — spymaster '
                  'or operative, red or blue — can be a human or an AI agent. '
                  'Plug in OpenAI, Anthropic, Google, or a local model.',
                  textAlign: TextAlign.center,
                  style: Theme.of(context)
                      .textTheme
                      .bodyLarge
                      ?.copyWith(color: Colors.white70),
                ),
                const SizedBox(height: 32),
                FilledButton.icon(
                  onPressed: () => _startGame(context),
                  icon: const Icon(Icons.play_arrow),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                  ),
                  label: const Text('New Game'),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(
                        builder: (_) => const SettingsScreen()),
                  ),
                  icon: const Icon(Icons.settings),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                  ),
                  label: const Text('Players & Providers'),
                ),
                const SizedBox(height: 24),
                const _Tips(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _startGame(BuildContext context) {
    context.read<GameController>().newGame();
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const GameScreen()),
    );
  }
}

class _Logo extends StatelessWidget {
  const _Logo();

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: const [
            _Pip(AppColors.red),
            _Pip(AppColors.blue),
            _Pip(AppColors.bystander),
            _Pip(AppColors.assassin),
          ],
        ),
        const SizedBox(height: 12),
        Text('SECRET AGENT',
            style: Theme.of(context).textTheme.displaySmall?.copyWith(
                fontWeight: FontWeight.w900, letterSpacing: 4)),
        Text('AI',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                color: AppColors.red,
                fontWeight: FontWeight.bold,
                letterSpacing: 8)),
      ],
    );
  }
}

class _Pip extends StatelessWidget {
  final Color color;
  const _Pip(this.color);
  @override
  Widget build(BuildContext context) {
    return Container(
      width: 22,
      height: 22,
      margin: const EdgeInsets.symmetric(horizontal: 3),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(4),
      ),
    );
  }
}

class _Tips extends StatelessWidget {
  const _Tips();
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.panel,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('How it works',
              style: Theme.of(context)
                  .textTheme
                  .titleSmall
                  ?.copyWith(fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          const Text(
            '• The starting team has 9 agents, the other 8, plus 7 bystanders '
            'and 1 assassin.\n'
            '• A spymaster gives a one-word clue and a number.\n'
            '• The operative guesses up to that number + 1 cards.\n'
            '• Reveal the assassin and your team loses instantly.\n'
            '• Configure AI players under “Players & Providers”.',
            style: TextStyle(color: Colors.white70, height: 1.5),
          ),
        ],
      ),
    );
  }
}
