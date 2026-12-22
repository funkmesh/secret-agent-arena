import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../game/models.dart';
import '../state/game_controller.dart';
import 'settings_screen.dart';
import 'theme.dart';
import 'widgets/ai_debug_panel.dart';
import 'widgets/card_tile.dart';
import 'widgets/control_bar.dart';
import 'widgets/log_panel.dart';
import 'widgets/score_bar.dart';

class GameScreen extends StatelessWidget {
  const GameScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Secret Agent Arena'),
        actions: [
          Consumer<GameController>(
            builder: (context, c, _) => Row(
              children: [
                Tooltip(
                  message: c.revealKey
                      ? 'Hide key (spymaster view)'
                      : 'Reveal key (spymaster view)',
                  child: IconButton(
                    icon: Icon(c.revealKey
                        ? Icons.visibility
                        : Icons.visibility_off),
                    onPressed: () => c.setRevealKey(!c.revealKey),
                  ),
                ),
                Tooltip(
                  message: c.autoPlay ? 'Pause AI auto-play' : 'Resume AI',
                  child: IconButton(
                    icon: Icon(c.autoPlay ? Icons.pause : Icons.play_arrow),
                    onPressed: () => c.setAutoPlay(!c.autoPlay),
                  ),
                ),
                Tooltip(
                  message: c.debugMode
                      ? 'Debug mode on (AI reasoning shown)'
                      : 'Debug mode off',
                  child: IconButton(
                    icon: Icon(c.debugMode
                        ? Icons.bug_report
                        : Icons.bug_report_outlined),
                    color: c.debugMode ? AppColors.blue : null,
                    onPressed: () => c.setDebugMode(!c.debugMode),
                  ),
                ),
                IconButton(
                  tooltip: 'New game',
                  icon: const Icon(Icons.refresh),
                  onPressed: () => c.newGame(),
                ),
                IconButton(
                  tooltip: 'Players & providers',
                  icon: const Icon(Icons.settings),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(
                        builder: (_) => const SettingsScreen()),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      body: Consumer<GameController>(
        builder: (context, controller, _) {
          final state = controller.state;
          if (state == null) {
            return const Center(child: Text('No game in progress.'));
          }
          return LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 900;
              final board = _Board(state: state, controller: controller);
              final side = _SidePanel(state: state, controller: controller);

              if (wide) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      flex: 3,
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          children: [
                            ScoreBar(state: state),
                            const SizedBox(height: 12),
                            Expanded(child: board),
                          ],
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 360,
                      child: Container(
                        color: AppColors.panel,
                        child: side,
                      ),
                    ),
                  ],
                );
              }
              return ListView(
                padding: const EdgeInsets.all(12),
                children: [
                  ScoreBar(state: state),
                  const SizedBox(height: 12),
                  AspectRatio(aspectRatio: 1, child: board),
                  const SizedBox(height: 12),
                  side,
                ],
              );
            },
          );
        },
      ),
    );
  }
}

class _Board extends StatelessWidget {
  final GameState state;
  final GameController controller;
  const _Board({required this.state, required this.controller});

  @override
  Widget build(BuildContext context) {
    final canGuess = state.phase == Phase.awaitingGuess &&
        controller.isCurrentRoleHuman &&
        !controller.aiThinking;

    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 5,
        childAspectRatio: 1.5,
        crossAxisSpacing: 8,
        mainAxisSpacing: 8,
      ),
      itemCount: state.cards.length,
      itemBuilder: (context, i) {
        final card = state.cards[i];
        return CardTile(
          card: card,
          showKey: controller.revealKey,
          enabled: canGuess && !card.revealed,
          onTap: () => controller.humanGuess(i),
        );
      },
    );
  }
}

class _SidePanel extends StatelessWidget {
  final GameState state;
  final GameController controller;
  const _SidePanel({required this.state, required this.controller});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: ControlBar(state: state, controller: controller),
        ),
        const Divider(height: 1),
        // In debug mode, offer a tab to inspect AI reasoning alongside the log.
        Flexible(
          child: controller.debugMode
              ? _LogAndDebugTabs(log: state.log)
              : LogPanel(log: state.log),
        ),
      ],
    );
  }
}

class _LogAndDebugTabs extends StatelessWidget {
  final List<LogEntry> log;
  const _LogAndDebugTabs({required this.log});

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Column(
        children: [
          const TabBar(
            labelStyle: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
            tabs: [
              Tab(text: 'Game log', height: 38),
              Tab(text: 'AI debug', height: 38),
            ],
          ),
          Expanded(
            child: TabBarView(
              children: [
                LogPanel(log: log),
                const AiDebugPanel(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
