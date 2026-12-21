import 'package:material_ui/material_ui.dart';

import 'package:yata/shared/theme/todo_theme.dart';

/// List row item in `homeview/HomeViewFragment`.
class const HomeListTile({
  super.key,
  required final String title,
  required final IconData icon,
  required final Color iconColor,
  required final int count,
  required final VoidCallback onTap,
  final String? emoji,
  final bool isSelected = false,
  final bool isGrouped = false,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final selectedBg = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : theme.colorScheme.primary.withValues(alpha: 0.08);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: isSelected ? selectedBg : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Material(
          type: MaterialType.transparency,
          borderRadius: BorderRadius.circular(6),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(6),
            child: Container(
              constraints: const BoxConstraints(minHeight: 46),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  if (isGrouped) ...[
                    Container(
                      width: 2,
                      height: 20,
                      margin: const EdgeInsets.only(left: 4, right: 12),
                      color: theme.dividerColor,
                    ),
                  ],
                  if (emoji != null)
                    SizedBox(
                      width: 22,
                      child: Center(
                        child: Text(
                          emoji!,
                          style: const TextStyle(fontSize: 18),
                        ),
                      ),
                    )
                  else
                    Icon(icon, size: 22, color: iconColor),
                  const SizedBox(width: 16),
                  Expanded(
                    child: AnimatedDefaultTextStyle(
                      duration: const Duration(milliseconds: 180),
                      style: (theme.textTheme.bodyLarge ?? const TextStyle())
                          .copyWith(
                            fontSize: 15,
                            fontWeight: isSelected
                                ? FontWeight.w600
                                : FontWeight.normal,
                          ),
                      child: Text(title, overflow: TextOverflow.ellipsis),
                    ),
                  ),
                  if (count > 0)
                    Text(
                      '$count',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: TodoColors.secondaryText(theme.brightness),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
