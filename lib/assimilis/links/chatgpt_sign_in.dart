import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

import '../../hub/brand.dart';
import 'chatgpt_auth.dart';

/// Runs "Sign in with ChatGPT" with a small window that shows the one-time code (copied for you) while the browser
/// is open. Returns the message to show; never throws.
Future<String> signInWithChatGpt() async {
  final code = ''.obs;
  var cancelled = false;
  var open = false;
  void show(String c, Uri page) {
    code.value = c;
    Clipboard.setData(ClipboardData(text: c));
    if (open) return;
    open = true;
    Get.dialog<void>(
      AlertDialog(
        title: const Text('Sign in with ChatGPT'),
        content: Obx(() => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('1. Sign in on the page that opened (${page.host}${page.path}).', style: AssimilisBrand.body(13)),
              const SizedBox(height: 6),
              Text('2. Enter this code. It is already copied:', style: AssimilisBrand.body(13)),
              const SizedBox(height: 10),
              Center(child: SelectableText(code.value, style: AssimilisBrand.display(26).copyWith(letterSpacing: 4))),
              const SizedBox(height: 10),
              Text('3. Come back here. HES finishes by itself.', style: AssimilisBrand.body(13)),
            ])),
        actions: [
          TextButton(onPressed: () => Clipboard.setData(ClipboardData(text: code.value)), child: const Text('COPY CODE')),
          TextButton(
            onPressed: () {
              cancelled = true;
              Get.back<void>();
            },
            child: const Text('CANCEL'),
          ),
        ],
      ),
      barrierDismissible: false,
    ).whenComplete(() => open = false);
  }

  try {
    return await ChatGptAuth.instance.signIn(onCode: show, cancelled: () => cancelled);
  } catch (e) {
    return '$e'.replaceFirst('Exception: ', '');
  } finally {
    if (open) Get.back<void>();
  }
}
