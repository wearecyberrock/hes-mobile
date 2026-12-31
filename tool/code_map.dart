import 'dart:io';

import 'package:hes/hes/engine/code_map.dart';

/// Writes assets/code_map.txt. Run from the project folder: dart run tool/code_map.dart
void main() => File('assets/code_map.txt').writeAsStringSync(CodeMap.make(sources()));

Map<String, String> sources() => {
      for (final d in ['lib/hes', 'lib/phone_agent/services', 'android/app/src/main/kotlin/com/assimilis/hes'])
        for (final f in Directory(d).listSync(recursive: true).whereType<File>())
          if (f.path.endsWith('.dart') || f.path.endsWith('.kt')) f.path.replaceAll('\\', '/').replaceFirst('android/app/src/main/kotlin/com/assimilis/hes/', 'kotlin/'): f.readAsStringSync(),
    };
