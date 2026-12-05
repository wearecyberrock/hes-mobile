import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:get/get.dart';
import 'package:hive_flutter/hive_flutter.dart';
// import 'firebase_options.dart';
import 'controllers/settings_controller.dart';
import 'controllers/cloud_model_controller.dart';
import 'controllers/server_controller.dart';
import 'controllers/model_controller.dart';
import 'core/theme.dart';
//////
import 'core/routes.dart';
import 'services/hive_service.dart';
import 'services/inference_service.dart';
import 'services/cluster_service.dart';
import 'services/cloud_service.dart';
import 'services/download_service.dart';
import 'services/update_service.dart';
import 'services/device_info_service.dart';
import 'services/local_image_service.dart';
import 'services/app_log_service.dart';
import 'services/crash_reporting_service.dart';
import 'services/image_generation_notification_service.dart';
import 'core/constants.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'assimilis/models/shared_library.dart';
import 'assimilis/a2a/a2a.dart';
import 'assimilis/links/hermes_link.dart';
import 'hub/hub_view.dart' show phoneAgentOnboarded;
import 'phone_agent/private_agent_main.dart' as phone_agent;
import 'hes/hes_controller.dart';
import 'workstation/pocketstrike_main.dart' show sharedPreferencesProvider;

/// Phone Agent floating bubble. flutter_overlay_window starts this entry point by name
/// from the main library, so it has to live here.
@pragma('vm:entry-point')
void overlayMain() => phone_agent.overlayMain();

void main() {
  final appLogBuffer = <String>[];

  runZonedGuarded(() async {
    WidgetsFlutterBinding.ensureInitialized();

    // Register logger first so everything routes to it
    final appLog = AppLogService();
    Get.put(appLog);

    // Flush buffered prints
    for (final line in appLogBuffer) {
      appLog.info(line);
    }
    appLogBuffer.clear();

    appLog.info('App started');

    // Initialize Firebase before any Firebase-dependent services
    try {
      // await Firebase.initializeApp(
      //   options: DefaultFirebaseOptions.currentPlatform,
      // );
    } catch (e) {
      appLog.error('[Firebase] Initialization failed', details: e);
    }

    // Support phones and tablets in portrait or landscape.
    if (!kIsWeb) {
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    }

    // Initialize Hive
    await Hive.initFlutter();

    // Register global services
    await Get.putAsync(() => HiveService().init().timeout(
          const Duration(seconds: 10),
          onTimeout: () {
            appLog.error('HiveService.init timed out');
            return HiveService();
          },
        ));
    await Get.putAsync(() => DeviceInfoService().init().timeout(
          const Duration(seconds: 10),
          onTimeout: () {
            appLog.error('DeviceInfoService.init timed out');
            return DeviceInfoService();
          },
        ));

    // Settings controller must be initialized before runApp for theme support
    final settingsController = Get.put(SettingsController());
    Get.put(CloudModelController());

    if (ClusterService.isSupported) Get.put(ClusterService(), permanent: true);
    Get.put(InferenceService());
    Get.put(CloudService());
    Get.put(DownloadService());
    if (UpdateService.isSupported) Get.put(UpdateService(), permanent: true);
    Get.put(LocalImageService());
    final crashReporting = await Get.putAsync(() => CrashReportingService().init().timeout(
          const Duration(seconds: 10),
          onTimeout: () {
            appLog.error('CrashReportingService.init timed out');
            return CrashReportingService();
          },
        ));
    FlutterError.onError = (details) {
      FlutterError.presentError(details);
      appLog.error(
        details.exceptionAsString(),
        details: details.stack?.toString() ?? 'No stack',
      );
      crashReporting.recordFlutterFatal(details);
    };
    PlatformDispatcher.instance.onError = (error, stack) {
      appLog.error(
        error.toString(),
        details: stack.toString(),
      );
      crashReporting.recordFatal(error, stack, reason: 'platform_dispatcher');
      return true;
    };
    final imageNotifications = Get.put(ImageGenerationNotificationService());
    try {
      await imageNotifications.init();
      await imageNotifications.configureBackgroundService();
    } catch (e) {
      appLog.error('[Notifications] Init failed', details: e);
    }
    appLog.info('Notifications initialized');
    Get.put(ServerController(), permanent: true);
    Get.put(ModelController());
    appLog.info('All services initialized, launching app');

    // Auto-configure inference settings based on device RAM
    _autoConfigureForDevice();

    // Keep last model as a quick-load option, but do not auto-load on startup.
    _validateLastModel();

    // Phone Agent (PrivateAgent) start-up and the Workstation (PocketStrike) shared prefs.
    try {
      phoneAgentOnboarded = await phone_agent.initPhoneAgent();
    } catch (e) {
      appLog.error('[PhoneAgent] init failed', details: e);
    }
    final prefs = await SharedPreferences.getInstance();
    await SharedModelLibrary.init(); // one model folder for every agent

    // Agent-to-agent with Assimilis and other 3MA devices (A2A over Wi-Fi / Tailscale).
    A2a.askHandler = (text, {bool allowOffload = false}) async {
      if (await HermesLink.instance.configured) {
        return HermesLink.instance.chat(text);
      }
      final inf = Get.find<InferenceService>();
      if (inf.isModelLoaded.value) {
        return (await inf.generate(prompt: text, source: 'a2a')).trim();
      }
      return 'HES ready: install the System Core or pair your Assimilis in System → Brain.';
    };
    unawaited(A2a.instance.start());

    // HES: the System (state, guard, alarms, brain, sync). Never blocks boot for long: the phone may be its home screen.
    await Get.putAsync(() => HesController().init(), permanent: true);

    runApp(ProviderScope(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      child: const PrivateLMApp(),
    ));

    // Apply system UI after frame is rendered so Get.mediaQuery is available
    WidgetsBinding.instance.addPostFrameCallback((_) {
      settingsController.setThemeMode(settingsController.themeMode.value);
    });
  }, (error, stack) async {
    if (Get.isRegistered<AppLogService>()) {
      Get.find<AppLogService>().error(
        'Uncaught zone error: $error',
        details: stack.toString(),
      );
    }
    if (Get.isRegistered<CrashReportingService>()) {
      await Get.find<CrashReportingService>()
          .recordFatal(error, stack, reason: 'run_zoned_guarded');
    }
  }, zoneSpecification: ZoneSpecification(
    print: (self, parent, zone, line) {
      if (Get.isRegistered<AppLogService>()) {
        Get.find<AppLogService>().info(line);
      } else {
        appLogBuffer.add(line);
      }
      parent.print(zone, line);
    },
  ));
}

/// Validates that remembered models still exist on disk.
/// Does NOT auto-load — the HomeView will ask the user on first launch.
void _validateLastModel() async {
  final hive = Get.find<HiveService>();
  final downloadService = Get.find<DownloadService>();

  // Validate last text/LLM model
  final textModelName = hive.getSetting<String>(AppConstants.keyLocalModelName);
  final textModelPath = hive.getSetting<String>(AppConstants.keyLocalModelPath);
  if (textModelName != null &&
      textModelName.isNotEmpty &&
      textModelPath != null &&
      textModelPath.isNotEmpty) {
    if (!await downloadService.isModelDownloaded(textModelName)) {
      await hive.setSetting(AppConstants.keyLocalModelPath, '');
      await hive.setSetting(AppConstants.keyLocalModelName, '');
    }
  }

  // Validate last image model
  final imageModelName =
      hive.getSetting<String>(AppConstants.keyImageModelName);
  final imageModelPath =
      hive.getSetting<String>(AppConstants.keyImageModelPath);
  if (imageModelName != null &&
      imageModelName.isNotEmpty &&
      imageModelPath != null &&
      imageModelPath.isNotEmpty) {
    if (!await downloadService.isModelDownloaded(imageModelName)) {
      await hive.setSetting(AppConstants.keyImageModelPath, '');
      await hive.setSetting(AppConstants.keyImageModelName, '');
    }
  }
}

/// Auto-set optimized inference params based on device RAM (only on first launch).
void _autoConfigureForDevice() {
  final hive = Get.find<HiveService>();
  final device = Get.find<DeviceInfoService>();

  // Only auto-configure if user hasn't already set values (first launch)
  final hasConfigured =
      hive.getSetting<bool>('device_auto_configured') ?? false;
  if (hasConfigured) return;

  hive.setSetting(AppConstants.keyContextSize, device.recommendedContextSize);
  hive.setSetting(AppConstants.keyMaxTokens, device.recommendedMaxTokens);
  hive.setSetting(AppConstants.keyTemperature, 0.3);
  hive.setSetting('device_auto_configured', true);

  Get.find<AppLogService>().info(
      '[AutoConfig] Set context=${device.recommendedContextSize}, '
      'maxTokens=${device.recommendedMaxTokens} for ${device.totalRamGB.value.toStringAsFixed(1)}GB RAM');
}

class PrivateLMApp extends StatelessWidget {
  const PrivateLMApp({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = Get.find<SettingsController>();
    return Obx(() {
      final themeMode = settings.themeMode.value;
      final scale = settings.fontScale.value; // read here → Obx tracks it
      return GetMaterialApp(
        title: 'HES',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.lightTheme,
        darkTheme: AppTheme.darkTheme,
        themeMode: themeMode,
        initialRoute: AppRoutes.hes,
        getPages: AppPages.pages,
        builder: (ctx, child) => MediaQuery(
          data: MediaQuery.of(ctx).copyWith(
            textScaler: TextScaler.linear(scale),
          ),
          child: child!,
        ),
      );
    });
  }
}
