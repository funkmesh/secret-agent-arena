import 'package:flutter/material.dart';

import '../../game/models.dart';
import '../theme.dart';

/// A single board card. Shows the word; reveals color when [card.revealed].
/// When [showKey] is true (spymaster peek), hidden cards are tinted by kind.
class CardTile extends StatelessWidget {
  final BoardCard card;
  final bool showKey;
  final bool enabled;
  final VoidCallback? onTap;

  const CardTile({
    super.key,
    required this.card,
    required this.showKey,
    required this.enabled,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final revealed = card.revealed;
    final kindColor = AppColors.forKind(card.kind);

    late final Color bg;
    late final Color textColor;
    late final Border? border;

    if (revealed) {
      bg = kindColor;
      textColor = AppColors.textForKind(card.kind);
      border = null;
    } else if (showKey) {
      // Spymaster view: subtle tint + colored border to read the key.
      bg = Color.alphaBlend(kindColor.withValues(alpha: 0.22),
          AppColors.hiddenCard);
      textColor = AppColors.hiddenCardText;
      border = Border.all(color: kindColor, width: 2.5);
    } else {
      bg = AppColors.hiddenCard;
      textColor = AppColors.hiddenCardText;
      border = Border.all(color: Colors.black12, width: 1);
    }

    return Semantics(
      button: enabled,
      label: revealed
          ? '${card.word}, revealed ${card.kind.name}'
          : card.word,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(8),
          border: border,
          boxShadow: revealed
              ? null
              : const [
                  BoxShadow(
                    color: Colors.black26,
                    blurRadius: 3,
                    offset: Offset(0, 2),
                  )
                ],
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: enabled ? onTap : null,
            child: Stack(
              children: [
                if (revealed && card.kind == CardKind.assassin)
                  const Center(
                    child: Icon(Icons.dangerous,
                        color: Colors.white24, size: 40),
                  ),
                Center(
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        card.word,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: textColor,
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                          letterSpacing: 0.5,
                          decoration: revealed
                              ? TextDecoration.lineThrough
                              : null,
                          decorationColor: textColor.withValues(alpha: 0.5),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
