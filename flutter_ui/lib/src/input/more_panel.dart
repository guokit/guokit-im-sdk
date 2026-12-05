import 'package:flutter/material.dart';

/// 「+」面板的一格。
class ImPanelEntry {
  const ImPanelEntry(this.icon, this.label, this.onTap);

  final IconData icon;
  final String label;
  final VoidCallback onTap;
}

/// 「+」面板：四列网格。
class ImMorePanel extends StatelessWidget {
  const ImMorePanel({super.key, required this.entries});

  final List<ImPanelEntry> entries;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return SizedBox(
      height: 220,
      child: GridView.count(
        crossAxisCount: 4,
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        mainAxisSpacing: 12,
        childAspectRatio: 0.85,
        children: [
          for (final e in entries)
            InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: e.onTap,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(color: scheme.surface, borderRadius: BorderRadius.circular(14)),
                    child: Icon(e.icon, size: 28, color: scheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 6),
                  Text(e.label, style: tt.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
