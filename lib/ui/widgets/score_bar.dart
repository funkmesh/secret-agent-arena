import 'package:flutter/material.dart';

import '../../game/models.dart';
import '../theme.dart';

/// Shows remaining agents per team and whose turn it is.
class ScoreBar extends StatelessWidget {
  final GameState state;
  const ScoreBar({super.key, required this.state});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        _TeamScore(
          team: Team.red,
          remaining: state.remainingAgents(Team.red),
          total: state.totalAgents(Team.red),
          active: !state.isOver && state.currentTeam == Team.red,
        ),
        const SizedBox(width: 12),
        Expanded(child: _TurnIndicator(state: state)),
        const SizedBox(width: 12),
        _TeamScore(
          team: Team.blue,
          remaining: state.remainingAgents(Team.blue),
          total: state.totalAgents(Team.blue),
          active: !state.isOver && state.currentTeam == Team.blue,
        ),
      ],
    );
  }
}

class _TeamScore extends StatelessWidget {
  final Team team;
  final int remaining;
  final int total;
  final bool active;
  const _TeamScore({
    required this.team,
    required this.remaining,
    required this.total,
    required this.active,
  });

  @override
  Widget build(BuildContext context) {
    final color = AppColors.forTeam(team);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: active ? 1 : 0.45),
        borderRadius: BorderRadius.circular(10),
        border: active
            ? Border.all(color: Colors.white, width: 2)
            : Border.all(color: Colors.transparent, width: 2),
      ),
      child: Column(
        children: [
          Text('$remaining',
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 24,
                  fontWeight: FontWeight.w900,
                  height: 1)),
          Text('${team.label} left',
              style: const TextStyle(color: Colors.white70, fontSize: 11)),
        ],
      ),
    );
  }
}

class _TurnIndicator extends StatelessWidget {
  final GameState state;
  const _TurnIndicator({required this.state});

  @override
  Widget build(BuildContext context) {
    String text;
    if (state.isOver) {
      text = '${state.winner?.label ?? ''} team wins!';
    } else {
      final role = state.phase == Phase.awaitingClue ? 'Spymaster' : 'Operative';
      text = "${state.currentTeam.label} $role's turn";
    }
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
      ),
    );
  }
}
