import 'dart:io';

import 'package:path_provider/path_provider.dart';

Future<File> _file() async =>
    File('${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}guokit_im_demo_prefs.json');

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
  await f.parent.create(recursive: true);
  await f.writeAsString(value, flush: true);
}
