import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'state/game_controller.dart';
import 'ui/home_screen.dart';
import 'ui/theme.dart';

void main() {
  runApp(const CodenamesApp());
}

class CodenamesApp extends StatelessWidget {
  const CodenamesApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (_) => GameController()..init(),
      child: MaterialApp(
        title: 'Codenames AI',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        home: const HomeScreen(),
      ),
    );
  }
}
