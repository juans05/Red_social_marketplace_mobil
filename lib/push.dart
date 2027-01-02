import 'dart:async';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'ads.dart' show BrandAdsScreen, CreatorAdsScreen;
import 'api.dart';
import 'chat.dart';
import 'communities.dart';
import 'earnings.dart' show EarningsScreen;
import 'live.dart';
import 'main.dart';
import 'shop.dart';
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
    if (m.data['type'] == 'CHAT' && m.data['senderId'] is String) {
      openChat(c, m.data['senderId'] as String);
    } else if (!openNotice(c, m.data['type'], m.data)) {
      Navigator.of(c).push(MaterialPageRoute(builder: (_) => const NotificationsScreen()));
    }
  }

  // Con la app abierta Android no muestra la notificación: se avisa con una barra abajo.
  static void _inApp(RemoteMessage m) {
    // La campana y los comentarios abiertos se actualizan con el mismo aviso (la barra queda detrás de una hoja).
    if (m.data['type'] != 'CHAT') refreshNotifUnread();
    final video = m.data['videoId'];
    if (m.data['type'] == 'COMMENT' && video is String) commentEvents.add(video);
    final c = navigatorKey.currentContext, n = m.notification;
    if (c == null || n == null) return;
    if (m.data['type'] == 'CHAT' && m.data['conversationId'] == visibleChatId) return;
    ScaffoldMessenger.maybeOf(c)?.showSnackBar(SnackBar(
      content: Text([n.title, n.body].whereType<String>().join('\n')),
      action: SnackBarAction(label: 'Ver', onPressed: () => _open(m)),
    ));
  }
}

/// Abre el lugar del que habla un aviso: sirve para el push (datos como texto) y para la lista de Avisos.
/// false = no tiene un lugar propio.
bool openNotice(BuildContext context, Object? type, Map<String, dynamic> data) {
  String? text(String key) => data[key] is String ? data[key] as String : null;
  void go(Widget screen) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
  final video = text('videoId'), order = text('orderId'), live = text('liveId'), user = text('username');
  final community = text('communityId'), slug = text('slug');
  switch ((type, text('kind'))) {
    case ('COMMENT', _) when video != null:
      go(ShortScreen(id: video, commentId: text('commentId')));
    case ('LIVE_STARTED', _) when live != null:
      openLive(context, live);
    case ('NEW_FOLLOWER', _) when user != null:
      openProfile(context, user);
    case ('ORDER_UPDATED', _) || ('SYSTEM', 'PAY_EXPIRING') when order != null:
      unawaited(_openOrder(context, order));
    case ('SYSTEM', 'LIVE_SCHEDULED' || 'LIVE_REMINDER'):
      go(const UpcomingLivesScreen());
    case ('SYSTEM', 'HOLD_EXPIRING'):
      openBag(context);
    case ('MODERATION', _) when video != null && text('decision') == 'APPROVED':
      go(ShortScreen(id: video));
    case ('MODERATION', _) when video != null:
      go(MyProfileScreen(user: api.user.value!)); // retirado: se ve su estado entre mis videos
    case ('MODERATION', _) when data['productId'] != null:
    case ('SYSTEM', 'STORE_INVITE' || 'STORE_VERIFICATION'):
      go(const SellerScreen());
    case ('SYSTEM', 'VIDEO_MUTED') when video != null:
      go(ShortScreen(id: video));
    case ('SYSTEM', 'WITHDRAWAL' || 'CHALLENGE_VOID' || 'COINS_PAID'):
      go(const EarningsScreen());
    case ('SYSTEM', 'AD'):
      go(text('to') == 'BRAND' ? const BrandAdsScreen() : const CreatorAdsScreen());
    case ('SYSTEM', 'COMMUNITY_PAYMENT_PENDING' || 'COMMUNITY_PAYMENT_CULQI') when community != null:
      go(CommunityPaymentsScreen(communityId: community));
    case ('SYSTEM', 'COMMUNITY_PAYMENT_APPROVED' || 'COMMUNITY_PAYMENT_REJECTED') when slug != null:
      go(CommunityScreen(slug: slug));
    default:
      return false;
  }
  return true;
}

// El mismo pedido lo ven dos: quien compra (pagar y seguirlo) y la tienda (revisar y despachar).
Future<void> _openOrder(BuildContext context, String id) async {
  try {
    final o = await api.request('GET', '/orders/$id') as Map<String, dynamic>;
    if (!context.mounted) return;
    final mine = (o['buyer'] as Map?)?['id'] == api.user.value?['id'];
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => mine ? PaymentScreen(orderId: id) : StoreOrderScreen(order: o)));
  } catch (_) {
    if (context.mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('No se pudo abrir el pedido. Revisa tu internet.')));
  }
}
