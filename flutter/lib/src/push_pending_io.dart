/// io 平台：存在应用支持目录下的一个小文件里，App 被杀后下次启动还能补发解绑。
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

Future<File> _file() async => File(
  p.join(
    (await getApplicationSupportDirectory()).path,
    'guokit_im_push_pending.json',
  ),
);

Future<String?> read() async {
  final f = await _file();
  return await f.exists() ? f.readAsString() : null;
}

Future<void> write(String? value) async {
  final f = await _file();
  if (value == null) {
    if (await f.exists()) await f.delete();
    return;
  }
  await f.writeAsString(value, flush: true);
}
