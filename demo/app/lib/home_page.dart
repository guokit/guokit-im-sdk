import 'package:flutter/material.dart';
import 'package:guokit_im_ui/guokit_im_ui.dart';

import 'demo_api.dart';

/// 主页：底部「消息」「通讯录」「我」三个 Tab。
class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.account,
    required this.seed,
    required this.onSeedChanged,
    required this.onLogout,
  });

  final DemoAccount account;
  final Color seed;
  final ValueChanged<Color> onSeedChanged;
  final Future<void> Function() onLogout;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(index: _tab, children: [
        const _MessagesTab(),
        const ImContactsPage(),
        _MeTab(account: widget.account, seed: widget.seed, onSeedChanged: widget.onSeedChanged, onLogout: widget.onLogout),
      ]),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: const [
          NavigationDestination(
            icon: ImUnreadBadge(child: Icon(Icons.chat_bubble_outline)),
            selectedIcon: ImUnreadBadge(child: Icon(Icons.chat_bubble)),
            label: '消息',
          ),
          NavigationDestination(icon: Icon(Icons.contacts_outlined), selectedIcon: Icon(Icons.contacts), label: '通讯录'),
          NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: '我'),
        ],
      ),
    );
  }
}

class _MessagesTab extends StatelessWidget {
  const _MessagesTab();

  @override
  Widget build(BuildContext context) => const ImConversationListPage();
}

class _MeTab extends StatelessWidget {
  const _MeTab({required this.account, required this.seed, required this.onSeedChanged, required this.onLogout});

  final DemoAccount account;
  final Color seed;
  final ValueChanged<Color> onSeedChanged;
  final Future<void> Function() onLogout;

  static const _seeds = <(String, Color)>[
    ('蓝', Color(0xFF2563EB)),
    ('青', Color(0xFF0F766E)),
    ('橙', Color(0xFFC2410C)),
    ('紫', Color(0xFF7C3AED)),
  ];

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('我')),
      body: ListView(children: [
        ListTile(
          leading: ImAvatar(id: account.userId, name: account.nickname, url: account.avatarUrl, size: 48),
          title: Text(account.nickname),
          subtitle: Text(account.userId),
        ),
        const Divider(),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: Text('主题色（演示换皮）', style: t.textTheme.labelLarge),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Wrap(spacing: 8, children: [
            for (final (name, color) in _seeds)
              ChoiceChip(
                label: Text(name),
                avatar: CircleAvatar(backgroundColor: color, radius: 8),
                selected: seed == color,
                onSelected: (_) => onSeedChanged(color),
              ),
          ]),
        ),
        const SizedBox(height: 16),
        ListTile(
          leading: const Icon(Icons.privacy_tip_outlined),
          title: const Text('隐私'),
          trailing: const Icon(Icons.chevron_right),
          // GuokitImUi 包在 MaterialApp 外面，直接 push 即可拿到作用域。
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ImPrivacyPage())),
        ),
        ListTile(
          leading: const Icon(Icons.support_agent),
          title: const Text('联系客服'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ImChatPage.service())),
        ),
        ListTile(
          leading: const Icon(Icons.logout),
          title: const Text('切换账号'),
          onTap: onLogout,
        ),
      ]),
    );
  }
}
