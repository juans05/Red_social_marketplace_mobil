import 'dart:async';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'api.dart';
import 'live.dart';
import 'main.dart';
import 'social.dart';

// Datos públicos del proyecto Firebase (van dentro de cualquier APK). Se pasan al compilar con
// --dart-define-from-file=firebase.json; sin ellos la app funciona igual, solo que sin push.
const _apiKey = String.fromEnvironment('FCM_API_KEY');

/// Notificaciones push: registra el token del teléfono al iniciar sesión y abre lo que corresponda al tocarlas.
class Push {
  static String? _sent; // token ya registrado para la cuenta actual
  static bool _on = false;

  static Future<void> init() async {
    if (_apiKey.isEmpty) return;
    try {
      await Firebase.initializeApp(
        options: const FirebaseOptions(
          apiKey: _apiKey,
          appId: String.fromEnvironment('FCM_APP_ID'),
          messagingSenderId: String.fromEnvironment('FCM_SENDER_ID'),
          projectId: String.fromEnvironment('FCM_PROJECT_ID'),
        ),
      );
    } catch (_) {
      return;
    }
    _on = true;
    api.beforeLogout = unregister;
    FirebaseMessaging.onMessageOpenedApp.listen(_open);
    FirebaseMessaging.onMessage.listen(_inApp);
    // ponytail: token clásico (getToken/onTokenRefresh), el que acepta el envío HTTP v1 del backend. Pasar a
    // register()/onRegistered cuando el backend mande por Installation ID.
    // ignore: deprecated_member_use
    FirebaseMessaging.instance.onTokenRefresh.listen((_) => _sync(force: true));
    final first = await FirebaseMessaging.instance.getInitialMessage(); // la app estaba cerrada y la abrió la notificación
    if (first != null) WidgetsBinding.instance.addPostFrameCallback((_) => _open(first));
    api.user.addListener(_sync);
    unawaited(_sync());
  }

  static Future<void> _sync({bool force = false}) async {
    if (api.user.value == null) {
      _sent = null;
      return;
    }
    try {
      final m = FirebaseMessaging.instance;
      final p = await m.requestPermission(); // Android 13+ muestra el permiso una vez
      if (p.authorizationStatus == AuthorizationStatus.denied) return;
      // ignore: deprecated_member_use
      final t = await m.getToken();
      if (t == null || (t == _sent && !force)) return;
      await api.request('PUT', '/users/me/push-token', body: {'token': t});
      _sent = t;
    } catch (_) {} // sin push no se rompe nada: los avisos siguen en la campana
  }

  /// Antes de cerrar sesión: este teléfono deja de recibir los avisos de la cuenta.
  static Future<void> unregister() async {
    final t = _sent;
    _sent = null;
    if (!_on || t == null) return;
    try {
      await api.request('DELETE', '/users/me/push-token', body: {'token': t});
    } catch (_) {}
  }

  static void _open(RemoteMessage m) {
    final c = navigatorKey.currentContext;
    if (c == null) return;
    final live = m.data['liveId'];
    if (m.data['type'] == 'LIVE_STARTED' && live is String) {
      openLive(c, live);
    } else {
      Navigator.of(c).push(MaterialPageRoute(builder: (_) => const NotificationsScreen()));
    }
  }

  // Con la app abierta Android no muestra la notificación: se avisa con una barra abajo.
  static void _inApp(RemoteMessage m) {
    final c = navigatorKey.currentContext, n = m.notification;
    if (c == null || n == null) return;
    ScaffoldMessenger.maybeOf(c)?.showSnackBar(SnackBar(
      content: Text([n.title, n.body].whereType<String>().join('\n')),
      action: SnackBarAction(label: 'Ver', onPressed: () => _open(m)),
    ));
  }
}
