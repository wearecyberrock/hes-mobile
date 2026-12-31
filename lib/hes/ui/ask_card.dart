import 'package:flutter/material.dart';
import 'package:get/get.dart';

import 'hes_ui.dart';
import 'self_pages.dart';

/// A yes/no card from HES. Hidden from HES's own navigator, so no agent can press it. With no screen to show it on
/// (HES is in the background) the answer is no: what waited stays waiting.
Future<bool> askCard(String title, String body, {String yes = 'YES'}) async {
  if (Get.testMode || Get.context == null) return false;
  final ok = await Get.dialog<bool>(
    SelfView.hide(Theme(
      data: Hes.theme(),
      child: AlertDialog(
        backgroundColor: AssimilisBrand.panel,
        title: Text(title),
        content: SingleChildScrollView(child: Text(body)),
        actions: [
          TextButton(onPressed: () => Get.back(result: false), child: const Text('NOT NOW')),
          FilledButton(onPressed: () => Get.back(result: true), child: Text(yes)),
        ],
      ),
    )),
    barrierDismissible: false,
  );
  return ok == true;
}
