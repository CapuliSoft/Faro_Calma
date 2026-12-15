import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Manages local system notifications when a soothing audio session
/// continues playing in the background so the user knows what is running
/// and how to stop it.
class BackgroundNotificationService {
  BackgroundNotificationService._();

  static final BackgroundNotificationService instance =
      BackgroundNotificationService._();

  static const int _soundTherapyNotificationId = 1001;
  static const String _channelId = 'sound_therapy_background';
  static const String _channelName = 'Terapia de Sonido en segundo plano';
  static const String _channelDescription =
      'Informa cuando una frecuencia binaural sigue activa al minimizar la app.';

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  bool _initialized = false;

  Future<void> init() async {
    if (_initialized || kIsWeb) return;

    const androidSettings = AndroidInitializationSettings(
      '@mipmap/ic_launcher',
    );
    const darwinSettings = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );

    const initSettings = InitializationSettings(
      android: androidSettings,
      iOS: darwinSettings,
      macOS: darwinSettings,
    );

    try {
      await _plugin.initialize(initSettings);
      _initialized = true;
    } catch (_) {
      // Fail gracefully on unsupported platforms
    }
  }

  Future<void> requestPermissionIfNeeded() async {
    if (!_initialized || kIsWeb) return;
    try {
      final androidPlugin = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      await androidPlugin?.requestNotificationsPermission();
    } catch (_) {}
  }

  Future<void> showSoundTherapyBackgroundNotification({
    required String frequencyTitle,
    required bool isSpanish,
  }) async {
    if (!_initialized || kIsWeb) return;

    const androidDetails = AndroidNotificationDetails(
      _channelId,
      _channelName,
      channelDescription: _channelDescription,
      importance: Importance.low,
      priority: Priority.low,
      ongoing: true,
      autoCancel: false,
      playSound: false,
      enableVibration: false,
      silent: true,
      icon: '@mipmap/ic_launcher',
    );

    const details = NotificationDetails(
      android: androidDetails,
      iOS: DarwinNotificationDetails(presentSound: false),
    );

    final title = isSpanish
        ? 'Terapia de Sonido activa'
        : 'Sound Therapy active';
    final body = isSpanish
        ? '$frequencyTitle sigue sonando en segundo plano. Toca aquí para volver y pausar o detener el audio.'
        : '$frequencyTitle is playing in the background. Tap here to return and pause or stop the audio.';

    try {
      await _plugin.show(
        _soundTherapyNotificationId,
        title,
        body,
        details,
      );
    } catch (_) {}
  }

  Future<void> cancelSoundTherapyNotification() async {
    if (!_initialized || kIsWeb) return;
    try {
      await _plugin.cancel(_soundTherapyNotificationId);
    } catch (_) {}
  }
}
