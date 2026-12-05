import 'package:flutter/material.dart';
import 'package:guokit_im/guokit_im.dart';
import 'package:guokit_im_ui/guokit_im_ui.dart';

/// 演示宿主扩展：「+」面板里的「发商品」，选一件商品用 `sendCustom` 发业务卡片。
ImMoreItem productItem(GuokitIm im) => ImMoreItem(
  icon: Icons.shopping_bag_outlined,
  label: '发商品',
  onTap: (context, target) async {
    final p = await showModalBottomSheet<_Product>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final p in _products)
              ListTile(
                leading: const Icon(Icons.inventory_2_outlined),
                title: Text(p.title),
                subtitle: Text('${p.subtitle} · ¥${p.price}'),
                onTap: () => Navigator.pop(ctx, p),
              ),
          ],
        ),
      ),
    );
    if (p == null) return;
    final m = await im.sendCustom(target.to, p.data, '[商品] ${p.title}', groupId: target.groupId);
    if (m.status == ImMessageStatus.rejected && context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(m.errorMessage ?? '消息未能发出')));
    }
  },
);

class _Product {
  const _Product(this.id, this.title, this.subtitle, this.price, this.stock);

  final String id;
  final String title;
  final String subtitle;
  final String price;
  final String stock;

  /// 业务卡片外壳，字段上限见接入文档 §5.9。
  Map<String, dynamic> get data => {
    'im_card': {
      'kind': 'product',
      'title': title,
      'subtitle': subtitle,
      'fields': [
        {'label': '价格', 'value': '¥$price'},
        {'label': '库存', 'value': stock},
      ],
      'web_link': 'https://example.com/products/$id',
    },
  };
}

const _products = [
  _Product('p1001', '无线降噪耳机', '40 小时续航，支持双设备连接', '399', '充足'),
  _Product('p1002', '机械键盘 87 键', '热插拔轴体，白色背光', '269', '仅剩 12 件'),
  _Product('p1003', '便携咖啡杯', '316 不锈钢，保温 6 小时', '89', '充足'),
];
