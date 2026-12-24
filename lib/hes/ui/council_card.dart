import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../security/security_center.dart';
import 'hes_ui.dart';
import 'self_pages.dart';

/// The Council's last step: the player's own tap (and their PIN for security changes). Hidden from HES's navigator, so
/// no agent can press it.
Future<bool> councilCard({required String title, required String stake, required String reason, int minutes = 0, SecurityCenter? pin}) async {
  final code = TextEditingController();
  final wrong = ''.obs;
  final ok = await Get.dialog<bool>(
    SelfView.hide(Theme(
      data: Hes.theme(),
      child: AlertDialog(
        title: const Text('The Council agrees'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('This will $title${minutes > 0 ? ' for $minutes minutes' : ''}.'),
            const SizedBox(height: 10),
            Text(stake),
            if (reason.isNotEmpty) ...[const SizedBox(height: 10), Text('Your reason: $reason')],
            if (pin != null)
              Obx(() => TextField(
                    controller: code,
                    obscureText: true,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(labelText: 'Your HES PIN', errorText: wrong.value.isEmpty ? null : wrong.value),
                  )),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Get.back(result: false), child: const Text('LEAVE IT')),
          FilledButton(
            onPressed: () {
              if (pin != null && !pin.checkPin(code.text)) {
                wrong.value = 'That PIN is wrong';
                return;
              }
              Get.back(result: true);
            },
            child: const Text('DO IT'),
          ),
        ],
      ),
    )),
    barrierDismissible: false,
  );
  return ok == true;
}
