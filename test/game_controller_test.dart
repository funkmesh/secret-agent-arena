import 'dart:math';

import 'package:secret_agent_arena/game/models.dart';
import 'package:secret_agent_arena/state/game_controller.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // The default config assigns all roles to humans, so newGame() does no async
  // AI work — these stay deterministic without a provider or init().
  GameController controller() => GameController(rng: Random(1));

  test('debug mode defaults to on and toggles', () {
    final c = controller();
    expect(c.debugMode, true);
    c.setDebugMode(false);
    expect(c.debugMode, false);
    c.dispose();
  });

  test('newGame re-enables auto-play (so the AI never gets stuck paused)', () {
    final c = controller();
    // Simulate a prior error/pause that disabled auto-play.
    c.setAutoPlay(false);
    expect(c.autoPlay, false);

    c.newGame(startingTeam: Team.red);
    expect(c.autoPlay, true, reason: 'a fresh game must resume AI auto-play');
    c.dispose();
  });

  test('newGame clears the AI transcript', () {
    final c = controller();
    c.newGame(startingTeam: Team.red);
    expect(c.aiTurns, isEmpty);
    c.dispose();
  });
}
