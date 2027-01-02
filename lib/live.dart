import 'dart:async';
import 'dart:io' show File;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:image_picker/image_picker.dart';
import 'package:livekit_client/livekit_client.dart' as lk;
import 'package:socket_io_client/socket_io_client.dart' as io;
import 'ads.dart' show CreatorAdsScreen, LiveAdCard;
import 'api.dart';
import 'branches.dart';
import 'challenges.dart';
import 'communities.dart';
import 'main.dart' show Busy, requireAccount;
import 'shop.dart';
import 'social.dart' show publishVideoFlow, BlocksScreen, FriendsScreen, hasRole, showReportSheet, withAccount;
import 'theme.dart';

typedef Json = Map<String, dynamic>;

/// Abre un LIVE y deja deslizar a los demás que están al aire. [lives]: la fila «En vivo ahora» de Inicio, en su orden;
/// sin ella (tienda, enlace, aviso) se pide la lista y sigue después de este.
void openLive(BuildContext context, String id, {List<Json>? lives}) =>
    Navigator.of(context).push(MaterialPageRoute(fullscreenDialog: true, builder: (_) => LiveSwiper(firstId: id, lives: lives)));

/// Orden al deslizar: la fila de Inicio tal cual (el tocado queda en su lugar y los anteriores, a la derecha);
/// sin ella, solo el tocado y luego se suma el resto.
List<String> swipeOrder(String first, List<Json>? lives) {
  final ids = [for (final l in lives ?? const <Json>[]) l['id'] as String];
  if (!ids.contains(first)) ids.insert(0, first);
  return ids;
}

/// LIVE uno al lado del otro: a la izquierda el siguiente, a la derecha el anterior. Solo el de pantalla cuenta
/// como espectador; el siguiente se precarga y el anterior se suelta a los 10 s (lo hace [LiveViewerScreen]).
class LiveSwiper extends StatefulWidget {
  const LiveSwiper({super.key, required this.firstId, this.lives});
  final String firstId;
  final List<Json>? lives;
  @override
  State<LiveSwiper> createState() => _LiveSwiperState();
}

class _LiveSwiperState extends State<LiveSwiper> {
  static const _storage = FlutterSecureStorage();
  static const _hintKey = 'live_swipe_hint';
  late final List<String> _ids = swipeOrder(widget.firstId, widget.lives);
  late int _current;
  late final PageController _pages;
  bool _hint = false;
  Timer? _hintTimer;

  @override
  void initState() {
    super.initState();
    _current = _ids.indexOf(widget.firstId);
    _pages = PageController(initialPage: _current);
    if (widget.lives == null) _refresh();
    _storage.read(key: _hintKey).then((v) {
      if (v == null && mounted) {
        setState(() => _hint = true);
        _hintTimer = Timer(const Duration(seconds: 3), _hideHint);
      }
    }).catchError((_) {});
  }

  @override
  void dispose() {
    _hintTimer?.cancel();
    _pages.dispose();
    super.dispose();
  }

  void _hideHint() {
    if (!_hint) return;
    _hintTimer?.cancel();
    if (_ids.length > 1) _storage.write(key: _hintKey, value: '1').catchError((_) {}); // solo si se llegó a ver
    if (mounted) setState(() => _hint = false);
  }

  /// Suma al final los LIVE que empezaron mientras se miraba (la API solo da los que están al aire).
  Future<void> _refresh() async {
    try {
      final r = (await api.request('GET', '/lives') as List).cast<Json>();
      if (!mounted) return;
      setState(() {
        for (final l in r) {
          if (!_ids.contains(l['id'])) _ids.add(l['id'] as String);
        }
      });
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    // Con el teclado abierto no se desliza (catálogo, Bolsa y regalos son hojas encima: ya lo bloquean).
    final typing = MediaQuery.viewInsetsOf(context).bottom > 0;
    return Stack(children: [
      PageView.builder(
        controller: _pages,
        allowImplicitScrolling: true, // deja construido el de cada lado: el siguiente se precarga
        physics: typing ? const NeverScrollableScrollPhysics() : null,
        itemCount: _ids.length + 1,
        onPageChanged: (i) {
          _hideHint();
          setState(() => _current = i);
          if (i == _ids.length) _refresh();
        },
        itemBuilder: (_, i) => i == _ids.length
            ? const _NoMoreLives()
            : LiveViewerScreen(key: ValueKey(_ids[i]), liveId: _ids[i], active: i == _current, preload: i == _current + 1),
      ),
      if (_hint && _ids.length > 1)
        IgnorePointer(
          child: Align(
            alignment: const Alignment(0, -0.15),
            child: _glass(
              const Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.arrow_back_rounded, color: Colors.white, size: 30),
                SizedBox(height: 6),
                Text('Desliza a la izquierda\npara ver otro LIVE', textAlign: TextAlign.center, style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
              ]),
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              radius: 18,
            ),
          ),
        ),
    ]);
  }
}

/// Después del último LIVE al aire.
class _NoMoreLives extends StatelessWidget {
  const _NoMoreLives();
  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: ink,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              const Icon(Icons.arrow_back_rounded, color: Colors.white70, size: 36),
              const SizedBox(height: 16),
              Text('Ya viste todos los LIVE de ahora', textAlign: TextAlign.center, style: display(24, color: Colors.white)),
              const SizedBox(height: 8),
              const Text('Sigue a tus tiendas y te avisamos cuando empiecen.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white70)),
              const SizedBox(height: 24),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: ink, minimumSize: const Size(200, 48)),
                onPressed: () => Navigator.of(context).popUntil((r) => r.isFirst),
                child: const Text('Volver al inicio'),
              ),
            ]),
          ),
        ),
      );
}

Widget _glass(Widget child, {EdgeInsets padding = const EdgeInsets.symmetric(horizontal: 8, vertical: 4), double radius = 8}) => ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: Container(padding: padding, color: Colors.black.withValues(alpha: 0.35), child: child),
      ),
    );

String clock(Duration d) => d.isNegative ? '0:00' : '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

// ======================= Estado en vivo compartido =======================

/// Estado de la sala: lo alimentan el detalle inicial y los eventos del socket. Lo usan quien mira y quien transmite.
mixin LiveRoom<T extends StatefulWidget> on State<T> {
  String get liveId;
  io.Socket? socket;
  lk.Room? room;
  Json? live, offer, game, result;
  Json? challenge; // reto del LIVE: uno a la vez; al cerrarse se ve unos segundos
  /// Vitrina: productos encendidos, el último primero. [pinned] es el primero («lo quiero» sin número).
  List<Json> showcase = [];
  Json? get pinned => showcase.firstOrNull;
  final chat = <Json>[];
  Json? replyingTo; // mensaje que se está respondiendo; null: comentario general
  int viewers = 0;
  bool ended = false;
  String? videoError;
  Timer? ticker;
  final chatText = TextEditingController();
  Json? notice, heldPill; // aviso privado de «Comenta y es tuyo» y pastilla «Alguien separó»
  Json? bigGift; // regalo grande en el centro de la pantalla unos segundos
  int yapaCount = 0; // pedidos que van para la yapa
  Timer? _noticeTimer, _pillTimer, _giftTimer, _challengeTimer;
  lk.LocalVideoTrack? preview; // cámara ya abierta antes de empezar: se ve al instante mientras conecta
  bool _previewPublished = false;

  /// Opciones del LIVE que elige quien transmite (botón ⋯).
  bool opt(String k, [bool byDefault = true]) => ((live?['settings'] as Map?)?[k] as bool?) ?? byDefault;
  bool get commentToHold => live?['mode'] == 'COMMERCE' && opt('commentToHold');
  /// Palabra para separar que eligió quien transmite; vacía = «lo quiero», «mío» o «separo».
  String get holdWord => ((live?['settings'] as Map?)?['keyword'] as String?) ?? '';
  /// Cuánto se guarda lo separado en este LIVE (lo elige quien transmite).
  int get holdMinutes => ((live?['settings'] as Map?)?['holdMinutes'] as int?) ?? 30;
  /// Yapa: meta de pedidos (0 = sin yapa) y el premio que puso la tienda.
  int get yapaGoal => live?['mode'] == 'COMMERCE' ? ((live?['settings'] as Map?)?['yapaGoal'] as int? ?? 0) : 0;
  String get yapaPrize => ((live?['settings'] as Map?)?['yapaPrize'] as String?) ?? '';

  /// Tiendas y sucursales que venden en este LIVE.
  List<Json> get sellers => [for (final s in (live?['sellers'] as List?) ?? const []) Map<String, dynamic>.from(s as Map)];

  /// Quien mira deslizando: solo el LIVE en pantalla tiene sonido y calidad alta; el de al lado se precarga.
  bool get focused => true;

  Future<void> connectRoom() async {
    await loadRoom();
    connectSocket();
  }

  /// Detalle y chat del LIVE, sin entrar a la sala (no cuenta como espectador).
  Future<void> loadRoom() async {
    final chatFuture = api.request('GET', '/lives/$liveId/chat')..ignore(); // a la vez que el detalle
    final l = live = await api.request('GET', '/lives/$liveId') as Json;
    showcase = showcaseOf(l);
    offer = l['offer'] as Json?;
    game = l['game'] as Json?;
    challenge = l['challenge'] as Json?;
    viewers = l['viewers'] as int? ?? 0;
    yapaCount = l['yapaCount'] as int? ?? 0;
    ended = ended || l['status'] == 'ENDED';
    final c = ((await chatFuture) as List).cast<Json>();
    chat
      ..clear()
      ..addAll(c);
  }

  /// Entra a la sala del chat: desde aquí cuenta como espectador.
  void connectSocket() {
    if (socket != null) return;
    final s = socket = liveSocket(liveId);
    void on(String ev, void Function(dynamic) f) => s.on(ev, (d) {
          if (mounted) setState(() => f(d));
        });
    // Con datos móviles el socket se corta y reconecta solo; lo que pasó mientras (una oferta, otro
    // producto en pantalla, una trivia) se perdería. Al reconectar se vuelve a leer el estado del LIVE.
    var firstConnect = true;
    s.onConnect((_) {
      if (firstConnect) {
        firstConnect = false;
      } else {
        resync();
      }
    });
    on('chat', (d) {
      chat.add(Map<String, dynamic>.from(d as Map));
      if (chat.length > 60) chat.removeAt(0);
    });
    on('chat_removed', (d) {
      final id = (d as Map)['id'];
      chat.removeWhere((m) => m['id'] == id);
      for (final m in chat) {
        if ((m['replyTo'] as Map?)?['id'] == id) m.remove('replyTo');
      }
      if (replyingTo?['id'] == id) replyingTo = null;
    });
    on('showcase', (d) => showcase = [for (final p in d as List) Map<String, dynamic>.from(p as Map)]);
    on('offer', (d) => offer = d == null ? null : Map<String, dynamic>.from(d as Map));
    on('game', (d) {
      game = Map<String, dynamic>.from(d as Map);
      result = null;
    });
    on('game_result', (d) => result = Map<String, dynamic>.from(d as Map));
    on('viewers', (d) => viewers = (d as Map)['viewers'] as int? ?? viewers);
    on('yapa', (d) => yapaCount = (d as Map)['count'] as int? ?? yapaCount);
    on('stock', (d) {
      final m = d as Map;
      showcase = [for (final p in showcase) p['id'] == m['productId'] ? {...p, 'stock': m['stock']} : p];
      if (offer != null && (offer!['product'] as Map)['id'] == m['productId'] && m['offerUnitsLeft'] != null) offer = {...offer!, 'unitsLeft': m['offerUnitsLeft']};
    });
    on('ended', (_) => ended = true);
    on('sellers', (d) => live = {...?live, 'sellers': d});
    on('challenge', (d) {
      final c = challenge = Map<String, dynamic>.from(d as Map);
      _challengeTimer?.cancel();
      if (c['status'] == 'PENDING' || c['status'] == 'ACCEPTED') return;
      _challengeTimer = Timer(Duration(seconds: c['status'] == 'DONE' ? 10 : 5), () {
        if (mounted && challenge?['id'] == c['id']) setState(() => challenge = null);
      });
    });
    on('gift', (d) {
      final g = Map<String, dynamic>.from(d as Map);
      final n = g['count'] as int? ?? 1;
      chat.add({'id': 'gift-${g['id']}', 'user': g['user'], 'body': 'mandó ${n > 1 ? '$n ' : ''}${g['name']} ${g['emoji']}'});
      if (chat.length > 60) chat.removeAt(0);
      if ((g['coins'] as int? ?? 0) >= 100) {
        bigGift = g;
        _giftTimer?.cancel();
        _giftTimer = Timer(const Duration(seconds: 3), () {
          if (mounted) setState(() => bigGift = null);
        });
      }
    });
    on('settings', (d) => live = {...?live, 'settings': Map<String, dynamic>.from(d as Map)});
    on('held', (d) {
      heldPill = Map<String, dynamic>.from(d as Map);
      _pillTimer?.cancel();
      _pillTimer = Timer(const Duration(seconds: 3), () {
        if (mounted) setState(() => heldPill = null);
      });
    });
    ticker ??= Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  void disconnectSocket() {
    socket?.dispose();
    socket = null;
  }

  /// Estado actual del LIVE (producto en pantalla, oferta, trivia, opciones), por si se perdió algún aviso.
  Future<void> resync() async {
    try {
      final l = await api.request('GET', '/lives/$liveId') as Json;
      if (!mounted) return;
      setState(() {
        live = {...?live, ...l};
        showcase = showcaseOf(l);
        offer = l['offer'] as Json?;
        game = l['game'] as Json?;
        challenge = l['challenge'] as Json?;
        viewers = l['viewers'] as int? ?? viewers;
        yapaCount = l['yapaCount'] as int? ?? yapaCount;
        ended = ended || l['status'] == 'ENDED';
      });
    } catch (_) {}
  }

  /// Conecta el video de LiveKit. Sin claves configuradas el LIVE sigue (chat, productos), solo sin imagen.
  /// [token]: el que ya se pidió al crear el LIVE (ahorra una vuelta). [track]: la cámara ya abierta.
  Future<void> connectVideo({bool publish = false, lk.CameraPosition camera = lk.CameraPosition.front, FutureOr<Json>? token, lk.LocalVideoTrack? track}) async {
    try {
      final t = token != null ? await token : await api.request('POST', '/lives/$liveId/token') as Json;
      final r = room = lk.Room(roomOptions: const lk.RoomOptions(adaptiveStream: true, dynacast: true));
      r.addListener(_onRoom);
      await r.connect(t['url'] as String, t['token'] as String);
      if (publish) {
        if (track != null) {
          await r.localParticipant?.publishVideoTrack(track);
          _previewPublished = true;
        } else {
          await r.localParticipant?.setCameraEnabled(true, cameraCaptureOptions: lk.CameraCaptureOptions(cameraPosition: camera));
        }
        await r.localParticipant?.setMicrophoneEnabled(true);
      }
      _onRoom();
    } catch (e) {
      if (mounted) setState(() => videoError = errorText(e));
    }
  }

  void _onRoom() {
    applyFocus();
    if (mounted) setState(() {});
  }

  /// Sin foco: sin sonido y en la calidad más baja. Solo sobre pistas ya suscritas (antes LiveKit no lo envía).
  void applyFocus() {
    for (final p in room?.remoteParticipants.values ?? const <lk.RemoteParticipant>[]) {
      for (final pub in p.audioTrackPublications) {
        if (pub.subscribed) focused ? pub.enable() : pub.disable();
      }
      for (final pub in p.videoTrackPublications) {
        if (pub.subscribed) pub.setVideoQuality(focused ? lk.VideoQuality.HIGH : lk.VideoQuality.LOW);
      }
    }
  }

  void disconnectVideo() {
    final r = room;
    room = null;
    r?.removeListener(_onRoom);
    r?.disconnect();
    r?.dispose();
  }

  /// Transmite desde OBS (apaisado): el video va arriba y los comentarios debajo. Se sabe por quién publica y no por
  /// el tamaño: la cámara de un celular en vertical puede anunciarse como apaisada.
  bool get wide => room?.remoteParticipants.values.any((p) => p.identity.startsWith('obs-')) ?? false;

  lk.VideoTrack? get videoTrack {
    final r = room;
    if (r == null) return null;
    for (final p in <lk.Participant>[?r.localParticipant, ...r.remoteParticipants.values]) {
      for (final pub in p.videoTrackPublications) {
        if (pub.muted) continue; // cámara en pausa
        if (pub.track case final lk.VideoTrack t) return t;
      }
    }
    return null;
  }

  void disposeRoom() {
    ticker?.cancel();
    _noticeTimer?.cancel();
    _pillTimer?.cancel();
    _giftTimer?.cancel();
    _challengeTimer?.cancel();
    chatText.dispose();
    disconnectSocket();
    disconnectVideo();
    if (!_previewPublished) preview?.dispose(); // si se publicó, la apaga la sala al desconectar
  }

  /// Campo para comentar (quien mira) o responder (quien transmite).
  Widget chatInput({String hint = 'Comenta…'}) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (replyingTo != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: _glass(
              Row(mainAxisSize: MainAxisSize.min, children: [
                Flexible(child: Text('Respondiendo a @${(replyingTo!['user'] as Map)['username']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 13))),
                IconButton(tooltip: 'Cancelar respuesta', visualDensity: VisualDensity.compact, onPressed: () => setState(() => replyingTo = null), icon: const Icon(Icons.close, size: 16, color: Colors.white)),
              ]),
              padding: const EdgeInsets.only(left: 12),
              radius: 999,
            ),
          ),
        _glass(
        TextField(
          controller: chatText,
          enabled: !ended,
          readOnly: api.user.value == null, // sin cuenta: tocar ofrece crearla
          onTap: api.user.value == null ? () => requireAccount(context, 'para comentar') : null,
          style: const TextStyle(color: Colors.white),
          textInputAction: TextInputAction.send,
          maxLength: 200,
          onSubmitted: (v) {
            sendChat(v);
            chatText.clear();
          },
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: const TextStyle(color: Colors.white70),
            filled: false,
            counterText: '',
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          ),
        ),
        padding: EdgeInsets.zero,
        radius: 999,
        ),
      ]);

  void sendChat(String text) {
    if (text.trim().isEmpty) return;
    // Parece un «lo quiero»: se ve «Separando…» al instante y el servidor confirma (nunca «es tuyo» antes).
    if (commentToHold && !(live?['isHost'] == true) && _looksLikeHold(text) && !text.contains('?')) showNotice({'status': 'PENDING'});
    socket?.emitWithAck('chat', {'liveId': liveId, 'body': text.trim(), if (replyingTo != null) 'replyToId': replyingTo!['id']}, ack: _onHoldAck);
    if (replyingTo != null) setState(() => replyingTo = null);
  }

  static final _usualHold = RegExp(r'^\s*(lo\s+(quiero|kiero)|m[ií]o|separo|#?\d{1,3})(\s|$|!)', caseSensitive: false);
  static final _numberHold = RegExp(r'^\s*#?\d{1,3}(\s|$|!)');
  // Solo para mostrar «Separando…» al instante; el servidor decide (y entiende tildes y mayúsculas).
  bool _looksLikeHold(String text) {
    if (holdWord.isEmpty) return _usualHold.hasMatch(text);
    final t = text.trim().toLowerCase(), w = holdWord.toLowerCase();
    return _numberHold.hasMatch(text) || t == w || t.startsWith('$w ');
  }

  void _onHoldAck(dynamic r) {
    if (!mounted || r is! Map) return;
    if (r['hold'] is Map) return showNotice(Map<String, dynamic>.from(r['hold'] as Map));
    if (notice?['status'] == 'PENDING') setState(() => notice = null);
    if (r['ok'] != true && r['error'] != null) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${r['error']}')));
  }

  /// Avisos de una línea que se van solos (4 s; elegir talla, 10 s).
  void showNotice(Json n) {
    _noticeTimer?.cancel();
    setState(() => notice = n);
    if (n['status'] == 'HELD') refreshHolds();
    if (n['status'] == 'PENDING') return;
    _noticeTimer = Timer(Duration(seconds: n['status'] == 'CHOOSE' ? 10 : 4), () {
      if (mounted) setState(() => notice = null);
    });
  }

  void _holdOption(String productId, String option) {
    showNotice({'status': 'PENDING'});
    socket?.emitWithAck('hold', {'liveId': liveId, 'productId': productId, 'option': option}, ack: _onHoldAck);
  }

  void _unhold(String holdId) {
    setState(() => notice = null);
    socket?.emitWithAck('unhold', {'liveId': liveId, 'holdId': holdId}, ack: (_) => refreshHolds());
  }

  /// Aviso privado de «Comenta y es tuyo» (solo lo ve quien escribió).
  Widget noticeLayer() {
    final n = notice;
    if (n == null) return const SizedBox.shrink();
    final title = (n['product'] as Map?)?['title'] ?? '';
    Widget btn(String t, VoidCallback onTap, {bool primary = true}) => Padding(
          padding: const EdgeInsets.only(left: 6),
          child: primary
              ? FilledButton(onPressed: onTap, style: FilledButton.styleFrom(backgroundColor: ink, foregroundColor: Colors.white, minimumSize: const Size(0, 36), padding: const EdgeInsets.symmetric(horizontal: 12)), child: Text(t))
              : OutlinedButton(onPressed: onTap, style: OutlinedButton.styleFrom(foregroundColor: ink, minimumSize: const Size(0, 36), padding: const EdgeInsets.symmetric(horizontal: 12)), child: Text(t)),
        );
    final (String text, List<Widget> actions) = switch (n['status']) {
      'PENDING' => ('Separando…', <Widget>[]),
      'HELD' => (
          '¡Es tuyo! $title${n['option'] != null ? ' · ${n['option']}' : ''} · ${holdTime(holdMinutes)}',
          [btn('Pagar', () => openBag(context)), btn('Deshacer', () => _unhold((n['hold'] as Map)['id'] as String), primary: false)],
        ),
      'CHOOSE' => (
          '¿Cuál quieres?',
          [
            for (final o in (n['options'] as List).cast<Map>())
              if ((o['stock'] as int? ?? 0) > 0) btn('${o['label']}', () => _holdOption((n['product'] as Map)['id'] as String, '${o['label']}'), primary: false),
          ],
        ),
      'SOLD_OUT' => ('Se agotó $title', <Widget>[]),
      'ALREADY' => ('Ya lo separaste: está en tu Bolsa', <Widget>[]),
      'LIMIT' => ('Ya tienes 10 separados. Paga o quita alguno', <Widget>[]),
      'OWN' => ('Es de tu tienda. Para probar la compra, entra con otra cuenta', <Widget>[]),
      'BUSY' => ('Un momento: estamos separando lo anterior', <Widget>[]),
      'NO_PRODUCT' => ('Escribe el número del producto: lo ves en el Catálogo', <Widget>[]),
      _ => ('Ese número no está en esta tienda', <Widget>[]),
    };
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
        constraints: const BoxConstraints(minHeight: 48),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)),
        child: Row(children: [
          Expanded(child: Text(text, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13))),
          if (n['status'] == 'CHOOSE')
            Flexible(flex: 2, child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: actions)))
          else
            ...actions,
        ]),
      ),
    );
  }

  /// Regalo grande (100 monedas o más) en el centro, con el nombre de quien lo manda. Los chicos van al chat.
  Widget giftLayer() {
    final g = bigGift;
    if (g == null) return const SizedBox.shrink();
    final n = g['count'] as int? ?? 1;
    return IgnorePointer(
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
          decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.92), borderRadius: BorderRadius.circular(20)),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('${g['emoji']}', style: const TextStyle(fontSize: 64)),
            Text('${(g['user'] as Map)['username']} mandó ${n > 1 ? '$n× ' : 'un '}${g['name']}', style: const TextStyle(fontWeight: FontWeight.w800)),
          ]),
        ),
      ),
    );
  }

  /// «Alguien separó · quedan N» para todos, sin nombre (si quien transmite lo tiene encendido).
  Widget heldPillLayer() {
    final h = heldPill;
    if (h == null) return const SizedBox.shrink();
    final left = h['stock'] as int? ?? 0;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Align(
        alignment: Alignment.centerLeft,
        child: _glass(
          Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.local_offer_outlined, color: Colors.white, size: 14),
            const SizedBox(width: 6),
            Flexible(child: Text('Alguien separó ${h['title']} · ${left > 0 ? 'quedan $left' : 'agotado'}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600))),
          ]),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          radius: 999,
        ),
      ),
    );
  }

  Widget videoLayer() {
    final t = videoTrack ?? (_previewPublished ? null : preview); // ya publicada, pausar muestra el aviso
    if (t != null) return lk.VideoTrackRenderer(t, fit: wide ? lk.VideoViewFit.contain : lk.VideoViewFit.cover);
    return DecoratedBox(
      decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF2A2320), ink])),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(
              videoError ??
                  (ended
                      ? 'Este LIVE terminó'
                      // Conectado pero sin imagen: quien transmite pausó o salió de la app y puede volver.
                      : room?.connectionState == lk.ConnectionState.connected
                          ? 'LIVE en pausa · vuelve en un momento'
                          : 'Conectando…'), textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)),
        ),
      ),
    );
  }

  /// Comentarios con fondo desenfocado para leerse sobre cualquier imagen.
  Widget chatLayer() => ShaderMask(
        shaderCallback: (r) => const LinearGradient(begin: Alignment.topCenter, end: Alignment.center, colors: [Colors.transparent, Colors.black]).createShader(r),
        blendMode: BlendMode.dstIn,
        child: ListView(reverse: true, padding: EdgeInsets.zero, shrinkWrap: true, children: [
          for (final m in chat.reversed.take(wide ? 30 : 8))
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Align(
                alignment: Alignment.centerLeft,
                // Tocar un mensaje es responderlo. Los avisos de regalos no se responden.
                child: Semantics(
                  button: true,
                  hint: 'Responder',
                  child: GestureDetector(
                    onTap: ended || '${m['id']}'.startsWith('gift-')
                        ? null
                        : () {
                            if (api.user.value == null) {
                              requireAccount(context, 'para comentar');
                            } else {
                              setState(() => replyingTo = m);
                            }
                          },
                    child: _glass(
                      Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                        if (m['replyTo'] case final Map q)
                          Text('↪ @${q['username']}: ${q['body']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 12)),
                        RichText(
                          text: TextSpan(style: const TextStyle(color: Colors.white, fontSize: 14, height: 1.3), children: [
                            TextSpan(text: '${(m['user'] as Map)['username']}  ', style: const TextStyle(fontWeight: FontWeight.w700, color: Color(0xFFFFD9CE))),
                            TextSpan(text: '${m['body']}'),
                          ]),
                        ),
                      ]),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                      radius: 16,
                    ),
                  ),
                ),
              ),
            ),
        ]),
      );

  Widget offerBanner() {
    final o = offer;
    if (o == null) return const SizedBox.shrink();
    final rest = DateTime.parse(o['endsAt'] as String).difference(DateTime.now());
    if (rest.isNegative) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(color: fucsia, borderRadius: BorderRadius.circular(14)),
      child: Row(children: [
        const Icon(Icons.bolt, color: ink),
        const SizedBox(width: 6),
        Expanded(
          child: Text('Oferta relámpago −${o['percent']}% · ${(o['product'] as Map)['title']}',
              maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: ink, fontWeight: FontWeight.w700)),
        ),
        Text('${clock(rest)} · quedan ${o['unitsLeft']}', style: const TextStyle(color: ink, fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()])),
      ]),
    );
  }

  /// Yapa del LIVE: la meta se llena con pedidos; al llegar, la tienda da el premio.
  Widget yapaBanner() {
    final goal = yapaGoal;
    if (goal <= 0) return const SizedBox.shrink();
    final done = yapaCount >= goal;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Semantics(
        liveRegion: done,
        child: _glass(
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(
                child: Text(done ? '🎁 ¡Yapa desbloqueada!' : '🎁 YAPA · Llegando a $goal pedidos',
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
              ),
              Text('${done ? goal : yapaCount} / $goal', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()])),
            ]),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(value: (yapaCount / goal).clamp(0, 1).toDouble(), minHeight: 8, color: fucsia, backgroundColor: Colors.white24),
            ),
            const SizedBox(height: 6),
            Text(yapaPrize, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white)),
          ]),
          padding: const EdgeInsets.all(12),
          radius: 14,
        ),
      ),
    );
  }

  Widget topBar({List<Widget> extra = const []}) {
    final host = live?['host'] as Json?;
    return Row(children: [
      // Solo la foto (el nombre queda para lectores de pantalla): deja espacio al video.
      Semantics(label: '${host?['username'] ?? ''}', child: _glass(Avatar(user: host, size: 34), padding: const EdgeInsets.all(3), radius: 999)),
      const SizedBox(width: 8),
      if (!ended) const LiveBadge(),
      const SizedBox(width: 6),
      _glass(Row(mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.visibility_outlined, size: 14, color: Colors.white),
        const SizedBox(width: 4),
        Text('$viewers', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 12)),
      ])),
      ...extra,
      const Spacer(),
      IconButton.filled(
        tooltip: 'Cerrar',
        style: IconButton.styleFrom(backgroundColor: Colors.black38, foregroundColor: Colors.white),
        onPressed: () => Navigator.maybePop(context),
        icon: const Icon(Icons.close),
      ),
    ]);
  }
}

/// [loading]: espera al servidor; gira en lugar del ícono y no se puede volver a tocar.
/// Productos encendidos a la vez (el backend apaga el más antiguo pasado el tope).
const maxShowcase = 6;

/// Vitrina del detalle del LIVE; un servidor sin vitrina manda solo el producto en pantalla.
List<Json> showcaseOf(Json l) => [for (final p in (l['showcase'] as List?) ?? [if (l['pinned'] != null) l['pinned']]) Map<String, dynamic>.from(p as Map)];

Widget roundAction(IconData icon, String label, VoidCallback onTap, {int badge = 0, bool loading = false}) => Semantics(
      button: true,
      label: loading ? '$label, cargando' : label,
      child: InkWell(
        onTap: loading ? null : onTap,
        customBorder: const CircleBorder(),
        child: _glass(
          loading
              ? const SizedBox(width: 24, height: 24, child: Padding(padding: EdgeInsets.all(2), child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white)))
              : Badge(isLabelVisible: badge > 0, label: Text('$badge'), backgroundColor: fucsia, textColor: ink, child: Icon(icon, color: Colors.white)),
          padding: const EdgeInsets.all(12),
          radius: 999,
        ),
      ),
    );

// ======================= Ver un LIVE =======================

/// [active]: es el LIVE en pantalla (chat, sonido, cuenta como espectador). [preload]: es el siguiente al deslizar:
/// se conecta el video por detrás, sin sonido y en calidad baja. Si deja de ser alguno de los dos, el video
/// sigue conectado 10 s más por si la persona vuelve.
class LiveViewerScreen extends StatefulWidget {
  const LiveViewerScreen({super.key, required this.liveId, this.active = true, this.preload = false});
  final String liveId;
  final bool active, preload;
  @override
  State<LiveViewerScreen> createState() => _LiveViewerScreenState();
}

class _LiveViewerScreenState extends State<LiveViewerScreen> with LiveRoom {
  Future<Json>? _early; // permiso de video pedido al abrir
  @override
  String get liveId => widget.liveId;
  @override
  bool get focused => widget.active;
  String? _error;
  bool _answering = false, _chatOpen = false, _catalogLoading = false; // si la vendedora apagó los comentarios, se abren con un botón
  bool _video = false; // video pedido (conectando o conectado)
  Timer? _release;
  final _rail = PageController(viewportFraction: 0.85);
  int _railPage = 0;

  @override
  void initState() {
    super.initState();
    if (widget.active || widget.preload) {
      _early = api.request('POST', '/lives/${widget.liveId}/token').then((t) => t as Json)..ignore(); // si falla, se ve al conectar
    }
    loadRoom().then((_) {
      if (mounted) setState(_focusChanged);
    }).catchError((Object e) {
      if (mounted) setState(() => _error = errorText(e));
    });
  }

  @override
  void didUpdateWidget(LiveViewerScreen old) {
    super.didUpdateWidget(old);
    if (live != null && (old.active != widget.active || old.preload != widget.preload)) {
      if (widget.active && !old.active) loadRoom().then((_) => mounted ? setState(() {}) : null, onError: (_) {}); // chat al día
      _focusChanged();
    }
  }

  void _focusChanged() {
    widget.active ? connectSocket() : disconnectSocket();
    _release?.cancel();
    if (widget.active || widget.preload) {
      if (!_video && !ended) {
        _video = true;
        videoError = null;
        connectVideo(token: _early);
        _early = null; // una sola vez: al volver se pide uno nuevo
      }
    } else if (_video) {
      _release = Timer(const Duration(seconds: 10), () {
        if (!mounted) return;
        _video = false;
        setState(disconnectVideo);
      });
    }
    applyFocus();
  }

  @override
  void dispose() {
    _release?.cancel();
    _rail.dispose();
    disposeRoom();
    super.dispose();
  }

  Future<void> _answer(int i) async {
    final g = game!;
    setState(() {
      _answering = true;
      game = {...g, 'myChoice': i};
    });
    try {
      await api.request('POST', '/games/${g['id']}/answer', body: {'choice': i});
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorText(e))));
    }
    if (mounted) setState(() => _answering = false);
  }

  Future<void> _catalog() async {
    setState(() => _catalogLoading = true);
    final List<Json> items;
    try {
      items = ((await api.request('GET', '/lives/$liveId/catalog')) as List).cast<Json>();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorText(e))));
      return;
    } finally {
      if (mounted) setState(() => _catalogLoading = false);
    }
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (c) => CatalogSheet(items: items, onTap: (p) {
        Navigator.pop(c);
        _hold(p);
      }),
    );
  }

  void _hold(Json p) {
    if (api.user.value == null) return;
    final o = offer != null && (offer!['product'] as Map)['id'] == p['id'] && DateTime.parse(offer!['endsAt'] as String).isAfter(DateTime.now()) && (offer!['unitsLeft'] as int) > 0 ? offer : null;
    showHoldSheet(context, p, liveId: liveId, offer: o, minutes: holdMinutes);
  }

  @override
  Widget build(BuildContext context) {
    final commerce = live?['mode'] == 'COMMERCE';
    final typing = wide && MediaQuery.viewInsetsOf(context).bottom > 0; // con el teclado, el chat necesita el espacio
    return Scaffold(
      backgroundColor: ink,
      resizeToAvoidBottomInset: true,
      body: Stack(fit: StackFit.expand, children: [
        if (!wide) videoLayer(),
        const DecoratedBox(
          decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment(0, 0.1), end: Alignment.bottomCenter, colors: [Colors.transparent, Color(0xCC000000)])),
        ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              topBar(extra: [
                if (live?['isHost'] != true)
                  IconButton(
                    tooltip: 'Denunciar LIVE',
                    icon: const Icon(Icons.flag_outlined, color: Colors.white),
                    onPressed: () => withAccount(context, 'para denunciar', () => showReportSheet(context, liveId, targetType: 'LIVE')),
                  ),
              ]),
              if (wide) Padding(padding: const EdgeInsets.only(top: 8), child: AspectRatio(aspectRatio: 16 / 9, child: videoLayer())),
              if (_error != null) Padding(padding: const EdgeInsets.all(16), child: Text(_error!, style: const TextStyle(color: Colors.white))),
              const SizedBox(height: 10),
              offerBanner(),
              yapaBanner(),
              heldPillLayer(),
              if (!wide) const Spacer(),
              if (wide && !ended && widget.active && !typing) LiveAdCard(liveId: liveId),
              if (wide && commerce && !ended && showcase.isNotEmpty && !typing) ...[const SizedBox(height: 10), _showcaseRail()],
              if (wide) Expanded(child: Align(alignment: Alignment.bottomLeft, child: (opt('showChat') || _chatOpen) ? chatLayer() : null)),
              if (game != null) _gameCard(),
              if (challenge != null)
                ChallengeCard(key: ValueKey(challenge!['id']), challenge: challenge!, isHost: live?['isHost'] == true)
              else if (!ended && opt('acceptsChallenges', false) && live?['isHost'] != true)
                Align(
                  alignment: Alignment.centerLeft,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: FilledButton(
                      style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: ink, minimumSize: const Size(0, 44), padding: const EdgeInsets.symmetric(horizontal: 16)),
                      onPressed: () => api.user.value == null ? requireAccount(context, 'para lanzar un reto') : showChallengeSheet(context, liveId, (live?['host'] as Map?)?['username'] as String?),
                      child: const Text('🎯 Lanzar un reto'),
                    ),
                  ),
                ),
              if (ended)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: _glass(const Text('El LIVE terminó. Lo que separaste sigue en tu Bolsa.', style: TextStyle(color: Colors.white)), padding: const EdgeInsets.all(12), radius: 14),
                ),
              if (!wide && (opt('showChat') || _chatOpen)) ConstrainedBox(constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.28), child: chatLayer()),
              if (!wide && !ended && widget.active) LiveAdCard(liveId: liveId),
              if (!wide && commerce && !ended && showcase.isNotEmpty) ...[const SizedBox(height: 10), _showcaseRail()],
              noticeLayer(),
              const SizedBox(height: 10),
              Row(children: [
                Expanded(child: chatInput(hint: commentToHold ? 'Escribe «${holdWord.isEmpty ? 'lo quiero' : holdWord}» o el número' : 'Comenta…')),
                if (!opt('showChat')) ...[const SizedBox(width: 8), roundAction(_chatOpen ? Icons.speaker_notes_off_outlined : Icons.chat_bubble_outline, _chatOpen ? 'Ocultar comentarios' : 'Ver comentarios', () => setState(() => _chatOpen = !_chatOpen))],
                if (!ended && live?['isHost'] != true) ...[
                  const SizedBox(width: 8),
                  roundAction(Icons.card_giftcard_rounded, 'Regalos', () => api.user.value == null ? requireAccount(context, 'para regalar') : showGiftSheet(context, liveId, (live?['host'] as Map?)?['username'] as String?)),
                ],
                if (commerce) ...[
                  const SizedBox(width: 8),
                  roundAction(Icons.grid_view_rounded, 'Catálogo', _catalog, loading: _catalogLoading),
                  const SizedBox(width: 8),
                  ValueListenableBuilder(
                    valueListenable: holdsCount,
                    builder: (_, n, _) => roundAction(Icons.shopping_bag_outlined, 'Bolsa', () => api.user.value == null ? requireAccount(context, 'para separar') : openBag(context), badge: n),
                  ),
                ],
              ]),
            ]),
          ),
        ),
        giftLayer(),
      ]),
    );
  }

  // Vitrina abajo: se desliza de derecha a izquierda. Encima del video el gesto sigue cambiando de LIVE.
  Widget _showcaseRail() {
    if (showcase.length == 1) return _productCard(showcase.first);
    final page = _railPage.clamp(0, showcase.length - 1);
    return Column(children: [
      SizedBox(
        height: 84,
        child: PageView.builder(
          controller: _rail,
          padEnds: false,
          itemCount: showcase.length,
          onPageChanged: (i) => setState(() => _railPage = i),
          itemBuilder: (_, i) => Padding(padding: const EdgeInsets.only(right: 8), child: _productCard(showcase[i])),
        ),
      ),
      const SizedBox(height: 6),
      ExcludeSemantics(
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          for (var i = 0; i < showcase.length; i++)
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              margin: const EdgeInsets.symmetric(horizontal: 2),
              width: i == page ? 14 : 5,
              height: 5,
              decoration: BoxDecoration(color: i == page ? Colors.white : Colors.white54, borderRadius: BorderRadius.circular(3)),
            ),
        ]),
      ),
    ]);
  }

  Widget _productCard(Json p) {
    final o = offer != null && (offer!['product'] as Map)['id'] == p['id'] && DateTime.parse(offer!['endsAt'] as String).isAfter(DateTime.now()) ? offer : null;
    final stock = p['stock'] as int? ?? 0;
    final price = livePrice(p, o), seller = sellerLabel(p, sellers.length);
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18)),
      child: Row(children: [
        productImage(p, w: 52, h: 64, radius: 12),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              // Número para «lo quiero 3» (solo si la vendedora usa «Separar comentando»).
              if (p['code'] != null && (commentToHold || showcase.length > 1))
                Container(
                  margin: const EdgeInsets.only(right: 6),
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  decoration: BoxDecoration(border: Border.all(color: ink, width: 1.5), borderRadius: BorderRadius.circular(6)),
                  child: Text('${p['code']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
                ),
              Expanded(child: Text('${p['title']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600))),
            ]),
            Row(children: [
              Text(soles(price), style: display(17)),
              if (price != p['price']) ...[const SizedBox(width: 6), Text(soles(p['price']), style: const TextStyle(color: muted, decoration: TextDecoration.lineThrough, fontSize: 12))],
            ]),
            Text('${stock > 0 ? 'Quedan $stock' : 'Agotado'}${seller == null ? '' : ' · $seller'}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: stock > 0 ? muted : danger, fontSize: 12)),
          ]),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: fucsia, foregroundColor: ink, minimumSize: const Size(96, 44)),
          onPressed: stock == 0 || ended ? null : () => api.user.value == null ? requireAccount(context, 'para separar') : _hold(p),
          child: const Text('Separar'),
        ),
      ]),
    );
  }

  Widget _gameCard() {
    final g = game!, options = (g['options'] as List).cast<String>();
    final r = result?['gameId'] == g['id'] ? result : null;
    final rest = DateTime.parse(g['endsAt'] as String).difference(DateTime.now());
    final mine = g['myChoice'] as int?;
    if (r == null && rest.inSeconds < -5) return const SizedBox.shrink(); // se cerró sin que llegara el resultado
    final won = r != null && mine == r['correctIndex'];
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: Colors.white, borderRadius: card),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const Icon(Icons.quiz_outlined, size: 18),
          const SizedBox(width: 6),
          Text(r == null ? 'Trivia · gana ${g['prizePercent']}% en ${g['storeName'] ?? 'esta tienda'}' : 'Resultado', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
          const Spacer(),
          if (r == null) Text('${rest.inSeconds.clamp(0, 99)} s', style: display(16, color: rest.inSeconds <= 3 ? danger : ink)),
        ]),
        const SizedBox(height: 8),
        Text('${g['question']}', style: display(18)),
        const SizedBox(height: 10),
        for (var i = 0; i < options.length; i++)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(
                backgroundColor: r != null && i == r['correctIndex'] ? greenBg : mine == i ? line : null,
                side: BorderSide(color: r != null && i == r['correctIndex'] ? green : mine == i ? ink : line, width: 1.5),
                minimumSize: const Size.fromHeight(44),
              ),
              onPressed: mine != null || r != null || rest.isNegative || _answering || api.user.value == null ? null : () => _answer(i),
              child: Text(options[i], style: const TextStyle(color: ink)),
            ),
          ),
        if (r != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              won ? '¡Acertaste! Ganaste ${r['prizePercent']}% de descuento en tus separados de ${g['storeName'] ?? 'esta tienda'}.' : mine == null ? '${r['winners']} persona(s) acertaron.' : 'Esta vez no. ¡Atento a la próxima!',
              textAlign: TextAlign.center,
              style: TextStyle(color: won ? green : muted, fontWeight: FontWeight.w600),
            ),
          ),
      ]),
    );
  }
}

// ======================= Regalos =======================

/// Panel de regalos. Muestra el saldo y gasta monedas; no hay «Recargar», enlaces ni precios en soles (regla de Google Play:
/// las monedas se compran solo en la web, y la app no dice dónde).
Future<void> showGiftSheet(BuildContext context, String liveId, String? host) =>
    showModalBottomSheet<void>(context: context, isScrollControlled: true, builder: (_) => _GiftSheet(liveId: liveId, host: host));

class _GiftSheet extends StatefulWidget {
  const _GiftSheet({required this.liveId, this.host});
  final String liveId;
  final String? host;
  @override
  State<_GiftSheet> createState() => _GiftSheetState();
}

class _GiftSheetState extends State<_GiftSheet> with Busy {
  Json? _w;
  String? _gift;
  int _count = 1;

  @override
  void initState() {
    super.initState();
    run(() async => _w = await api.request('GET', '/wallet/me') as Json);
  }

  Future<void> _send(Json g) => run(() async {
        final r = await api.request('POST', '/lives/${widget.liveId}/gifts', body: {'giftId': g['id'], 'count': _count}) as Json;
        _w = {..._w!, 'coins': r['coins']};
      });

  @override
  Widget build(BuildContext context) {
    final w = _w;
    final gifts = ((w?['gifts'] as List?) ?? const []).cast<Json>();
    final coins = w?['coins'] as int? ?? 0;
    final g = gifts.where((x) => x['id'] == _gift).firstOrNull;
    final cost = g == null ? 0 : (g['coins'] as int) * _count;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text(widget.host == null ? 'Regalar' : 'Regalar a @${widget.host}', style: display(18))),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(color: line, borderRadius: BorderRadius.circular(999)),
              child: Text('🪙 $coins', style: const TextStyle(fontWeight: FontWeight.w700)),
            ),
          ]),
          const SizedBox(height: 12),
          if (w == null) const LinearProgressIndicator(),
          GridView.count(
            crossAxisCount: 4,
            shrinkWrap: true,
            mainAxisSpacing: 6,
            crossAxisSpacing: 6,
            childAspectRatio: 0.85,
            physics: const NeverScrollableScrollPhysics(),
            children: [
              for (final x in gifts)
                InkWell(
                  onTap: () => setState(() => _gift = x['id'] as String),
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    decoration: BoxDecoration(color: line.withValues(alpha: 0.5), borderRadius: BorderRadius.circular(12), border: Border.all(color: _gift == x['id'] ? ink : Colors.transparent, width: 2)),
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                      Text('${x['emoji']}', style: const TextStyle(fontSize: 28)),
                      Text('${x['name']}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                      Text('🪙 ${x['coins']}', style: const TextStyle(fontSize: 11, color: muted)),
                    ]),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Row(children: [
            const Expanded(child: Text('Cantidad')),
            for (final n in ((w?['counts'] as List?) ?? const [1]).cast<int>())
              Padding(padding: const EdgeInsets.only(left: 6), child: ChoiceChip(label: Text(n == 1 ? '1' : '×$n'), selected: _count == n, onSelected: (_) => setState(() => _count = n))),
          ]),
          const SizedBox(height: 6),
          errorLine(context),
          if (g != null && cost > coins)
            Padding(padding: const EdgeInsets.only(bottom: 6), child: Text('Te faltan ${cost - coins} monedas', textAlign: TextAlign.center, style: const TextStyle(color: muted)))
          else
            const Padding(padding: EdgeInsets.only(bottom: 6), child: Text('Un regalo enviado no se devuelve.', textAlign: TextAlign.center, style: TextStyle(color: muted, fontSize: 12))),
          submit(g == null ? 'Elige un regalo' : 'Enviar ${_count > 1 ? '$_count× ' : ''}${g['name']} · $cost monedas', g == null || cost > coins ? null : () => _send(g)),
        ]),
      ),
    );
  }
}

/// Catálogo del LIVE con su estado. Quien mira separa; quien transmite lo muestra en pantalla.
class CatalogSheet extends StatelessWidget {
  const CatalogSheet({super.key, required this.items, required this.onTap, this.trailing, this.title = 'Catálogo'});
  final List<Json> items;
  final void Function(Json) onTap;
  /// Quien transmite: el interruptor de la vitrina en lugar del estado.
  final Widget Function(Json)? trailing;
  final String title;

  static const _states = {'OFFER': ('Oferta', fucsia, ink), 'ON_SCREEN': ('En vitrina', ink, Colors.white), 'UPCOMING': ('Próximo', line, ink), 'SHOWN': ('Ya mostrado', line, muted)};

  @override
  Widget build(BuildContext context) => SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.7,
        child: Column(children: [
          Text(title, style: display(20)),
          const SizedBox(height: 8),
          Expanded(
            child: items.isEmpty
                ? const Center(child: Text('La tienda aún no tiene productos', style: TextStyle(color: muted)))
                : ListView(children: [
                    for (final p in items)
                      ListTile(
                        leading: productImage(p, w: 48, h: 60, radius: 10),
                        title: Text('${p['code'] != null ? '${p['code']} · ' : ''}${p['title']}', maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Row(children: [
                          Text(soles(livePrice(p, {'offerPrice': ?p['offerPrice']})), style: const TextStyle(fontWeight: FontWeight.w700, color: ink)),
                          const SizedBox(width: 8),
                          Flexible(child: Text('stock ${p['stock']}${(p['seller'] as Map?)?['branchName'] == null ? '' : ' · ${sellerLabel(p, 2)}'}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12))),
                        ]),
                        trailing: trailing?.call(p) ??
                            Builder(builder: (_) {
                              final (label, bg, fg) = _states[p['state']] ?? ('', line, ink);
                              return Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
                                child: Text(label, style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: 12)),
                              );
                            }),
                        onTap: () => onTap(p),
                      ),
                  ]),
          ),
        ]),
      );
}

/// Si la app se cerró con un LIVE abierto (o Android la reinició al salir), ofrece volver a él o terminarlo.
/// Devuelve true si había uno.
Future<bool> checkOpenLive(BuildContext context) async {
  final Json? found;
  try {
    found = await api.request('GET', '/lives/mine') as Json?;
  } catch (_) {
    return false;
  }
  if (found == null || !context.mounted) return found != null;
  final live = found, on = live['status'] == 'LIVE';
  final back = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('Tienes un LIVE abierto'),
      content: Text(on ? '“${live['title']}” está en pausa. ¿Vuelves a transmitir o lo terminas?' : '“${live['title']}” quedó preparado sin empezar. Termínalo para crear otro.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Terminar LIVE')),
        if (on) FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Volver al LIVE')),
      ],
    ),
  );
  if (back == null || !context.mounted) return true;
  if (back) {
    Navigator.of(context).push(MaterialPageRoute(fullscreenDialog: true, builder: (_) => BroadcastScreen(liveId: live['id'] as String)));
    return true;
  }
  final messenger = ScaffoldMessenger.of(context);
  try {
    await api.request('POST', '/lives/${live['id']}/end');
    messenger.showSnackBar(const SnackBar(content: Text('LIVE terminado')));
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(errorText(e))));
  }
  return true;
}

// ======================= Crear: estudio de cámara =======================

enum CreateMode { video, live }

/// Estudio a pantalla completa: vista previa de la cámara, herramientas con ícono y pestañas VIDEO · LIVE · COMUNIDAD.
class CreateScreen extends StatefulWidget {
  const CreateScreen({super.key, this.mode = CreateMode.live, this.commerce = false, this.scheduled});
  final Json? scheduled; // LIVE programado que se va a abrir: {id, title, mode}
  final CreateMode mode;
  final bool commerce;
  @override
  State<CreateScreen> createState() => _CreateScreenState();
}

class _CreateScreenState extends State<CreateScreen> with Busy {
  final _title = TextEditingController();
  final _description = TextEditingController();
  late CreateMode _mode = widget.mode;
  late bool _commerce = widget.commerce;
  String _audience = 'PUBLIC'; // amigos y súper amigos: solo LIVE social
  // Opciones del LIVE elegidas antes de empezar (las mismas del botón ⋯ durante la transmisión).
  static const _defaultOpts = {'commentToHold': true, 'announce': true, 'showHolds': false, 'showChat': true, 'acceptsChallenges': false};
  final _opts = Map<String, bool>.of(_defaultOpts);
  final _keyword = TextEditingController(); // vacía = las palabras de siempre
  ({int goal, String prize}) _yapa = (goal: 0, prize: '');
  int _holdMinutes = 30;
  int? _credits;
  // Tiendas con las que puede vender en LIVE: las suyas y donde presenta o administra con permiso de LIVE.
  List<Json> _sellStores = [];
  List<String> _selling = []; // claves elegidas, en orden: la primera pone los minutos
  List<Json> get _chosen => [for (final k in _selling) ..._sellStores.where((x) => sellerKey(x) == k)];
  Json? get _sellStore => _chosen.firstOrNull;
  bool get _canYapa => _chosen.isEmpty || _chosen.any((x) => x['yapa'] != false);
  lk.LocalVideoTrack? _cam;
  var _pos = lk.CameraPosition.front;
  bool _noCamera = false;
  // «Crear emisión»: los mismos tres pasos de la web, antes de abrir la cámara.
  late bool _details = widget.mode == CreateMode.live && widget.scheduled == null;
  DateTime? _when; // null: se transmite ahora
  int _step = 0;
  XFile? _thumb;
  bool _rules = false;

  @override
  void initState() {
    super.initState();
    if (widget.scheduled case final s?) {
      _title.text = '${s['title']}';
      _commerce = s['mode'] == 'COMMERCE';
      _startCamera();
    }
    api.request('GET', '/credits/me').then((r) {
      if (mounted) setState(() => _credits = (r as Json)['balanceSeconds'] as int?);
    }).catchError((_) {});
    if (hasRole(api.user.value, ['SELLER'])) {
      api.request('GET', '/stores/sellers').then((r) {
        final rows = (r as List).cast<Json>();
        if (!mounted) return;
        // Empieza con la tienda con la que se trabaja (su primera sucursal lista).
        final ready = rows.where((x) => x['missing'] == null);
        final first = ready.where((x) => x['storeId'] == api.store.value).firstOrNull ?? ready.firstOrNull ?? rows.firstOrNull;
        setState(() {
          _sellStores = rows;
          _selling = [if (first != null) sellerKey(first)];
        });
      }).catchError((_) {});
    }
  }

  Future<void> _pickStore() async {
    final keys = await pickSellers(context, _sellStores, _selling);
    if (keys == null || !mounted) return;
    _selling = keys;
    await api.selectStore(_sellStore!['storeId'] as String); // «Productos» abre esa misma tienda
    if (!mounted) return;
    setState(() {
      if (!_canYapa) _yapa = (goal: 0, prize: '');
    });
  }

  @override
  void dispose() {
    _stopCamera();
    _title.dispose();
    _description.dispose();
    _keyword.dispose();
    super.dispose();
  }

  Future<void> _startCamera() async {
    try {
      final t = await lk.LocalVideoTrack.createCameraTrack(lk.CameraCaptureOptions(cameraPosition: _pos));
      await t.start();
      if (!mounted) {
        await t.dispose();
        return;
      }
      setState(() {
        _cam = t;
        _noCamera = false;
      });
    } catch (_) {
      if (mounted) setState(() => _noCamera = true);
    }
  }

  // La cámara se libera antes de grabar con la del sistema o de transmitir.
  Future<void> _stopCamera() async {
    final t = _cam;
    _cam = null;
    await t?.stop();
    await t?.dispose();
  }

  Future<void> _flip() async {
    _pos = _pos.switched();
    await _cam?.setCameraPosition(_pos).catchError((_) {});
    if (mounted) setState(() {});
  }

  void _setMode(CreateMode m) {
    setState(() => _mode = m);
    if (m == CreateMode.video) {
      _stopCamera();
    } else if (_cam == null) {
      _startCamera();
    }
  }

  // Se crea, se pide el token y recién entonces se inicia: si el video no está disponible no se gastan minutos.
  Future<void> _go() async {
    var open = false; // ya había un LIVE abierto: se ofrece volver o terminarlo
    await run(() async {
      final nav = Navigator.of(context);
      final Json l;
      final thumb = _thumb == null ? null : await api.uploadMedia('cover', _thumb!.path);
      try {
        l = widget.scheduled != null
            ? await api.request('POST', '/lives/${widget.scheduled!['id']}/open') as Json
            : await api.request('POST', '/lives', body: {
          'thumbnailPublicId': ?thumb,
          'title': _title.text.trim(),
          'mode': _commerce ? 'COMMERCE' : 'SOCIAL',
          'visibility': _commerce ? 'PUBLIC' : _audience,
          if (_description.text.trim().isNotEmpty) 'description': _description.text.trim(),
          'rulesAccepted': true, // marcó la casilla en «Visibilidad» y vio el aviso de música
          if (_commerce && _sellStore != null) 'storeId': _sellStore!['storeId'],
          if (_commerce && (_chosen.length > 1 || _chosen.any((s) => s['branchId'] != null))) 'sellers': sellerRefs(_sellStores, _selling),
        }) as Json;
      } on ApiException catch (e) {
        if (e.code != 'LIVE_ALREADY_ACTIVE') rethrow;
        open = true;
        return;
      }
      final changed = <String, Object>{
        for (final e in _opts.entries) if (e.value != _defaultOpts[e.key]) e.key: e.value,
        if (_commerce && _keyword.text.trim().isNotEmpty) 'keyword': _keyword.text.trim(),
        if (_commerce && _yapa.goal > 0) ...{'yapaGoal': _yapa.goal, 'yapaPrize': _yapa.prize},
        if (_commerce && _holdMinutes != 30) 'holdMinutes': _holdMinutes,
      };
      final Json token;
      try {
        // El token del video y las opciones van a la vez; el token se reusa al conectar.
        (token, _) = await (
          api.request('POST', '/lives/${l['id']}/token').then((t) => t as Json),
          changed.isEmpty ? Future<void>.value() : api.request('PATCH', '/lives/${l['id']}/settings', body: changed).then((_) {}, onError: (_) {}), // si falla, se cambian con ⋯
        ).wait;
      } catch (e) {
        await api.request('POST', '/lives/${l['id']}/end').catchError((_) => null);
        throw e is ParallelWaitError ? e.errors.$1 ?? e : e;
      }
      await api.request('POST', '/lives/${l['id']}/start');
      // La cámara que ya se ve pasa tal cual al LIVE: sin apagarla y volver a abrirla.
      final cam = _cam;
      _cam = null;
      nav.pushReplacement(MaterialPageRoute(
          fullscreenDialog: true, builder: (_) => BroadcastScreen(liveId: l['id'] as String, camera: _pos, token: token, track: cam)));
    });
    if (open && mounted) await checkOpenLive(context);
  }

  @override
  Widget build(BuildContext context) {
    if (_details) return _wizard();
    final cam = _cam;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(fit: StackFit.expand, children: [
        if (_mode == CreateMode.video)
          const DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF3A2A24), ink])))
        else if (cam != null)
          lk.VideoTrackRenderer(cam, fit: lk.VideoViewFit.cover)
        else
          DecoratedBox(
            decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF3A2A24), ink])),
            child: Align(
              alignment: const Alignment(0, -0.35),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(_noCamera ? Icons.no_photography_outlined : Icons.photo_camera_outlined, color: Colors.white38, size: 48),
                const SizedBox(height: 8),
                Text(_noCamera ? 'No pudimos abrir la cámara.\nRevisa el permiso en los ajustes del teléfono.' : 'Abriendo cámara…',
                    textAlign: TextAlign.center, style: const TextStyle(color: Colors.white60)),
              ]),
            ),
          ),
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              stops: [0, 0.18, 0.5, 1],
              colors: [Color(0x99000000), Colors.transparent, Colors.transparent, Color(0xCC000000)],
            ),
          ),
        ),
        SafeArea(
          bottom: false,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 4, 12, 0),
              child: Row(children: [
                IconButton(tooltip: 'Cerrar', icon: const Icon(Icons.close_rounded, color: Colors.white, size: 30), onPressed: () => Navigator.pop(context)),
                if (_mode == CreateMode.live)
                  IconButton(tooltip: 'Editar detalles', icon: const Icon(Icons.edit_note_rounded, color: Colors.white, size: 30), onPressed: () => setState(() {
                        _details = true;
                        _step = 0;
                      })),
                const Spacer(),
                if (_mode == CreateMode.live && _commerce && _credits != null && (_sellStore?['own'] as bool? ?? true))
                  _glass(
                    Row(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.timer_outlined, color: Colors.white, size: 18),
                      const SizedBox(width: 6),
                      Text('${(_credits! / 60).floor()} min de venta', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                    ]),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                    radius: 999,
                  ),
              ]),
            ),
            const Spacer(),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: _mode == CreateMode.live ? _livePanel() : _videoPanel(),
            ),
            const SizedBox(height: 14),
            _tabs(),
          ]),
        ),
      ]),
    );
  }

  static const _steps = ['Detalles', 'Personalización', 'Visibilidad'];

  Future<void> _pickThumb() async {
    final f = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1600, imageQuality: 85);
    if (f != null && mounted) setState(() => _thumb = f);
  }

  Future<void> _pickWhen() async {
    final now = DateTime.now();
    final day = await showDatePicker(context: context, initialDate: _when ?? now, firstDate: now, lastDate: now.add(const Duration(days: 30)));
    if (day == null || !mounted) return;
    final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(_when ?? now.add(const Duration(hours: 1))));
    if (time != null && mounted) setState(() => _when = DateTime(day.year, day.month, day.day, time.hour, time.minute));
  }

  Future<void> _schedule() => run(() async {
        final nav = Navigator.of(context), messenger = ScaffoldMessenger.of(context);
        final thumb = _thumb == null ? null : await api.uploadMedia('cover', _thumb!.path);
        final l = await api.request('POST', '/lives', body: {
          'thumbnailPublicId': ?thumb,
          'title': _title.text.trim(),
          'mode': _commerce ? 'COMMERCE' : 'SOCIAL',
          'visibility': _commerce ? 'PUBLIC' : _audience,
          if (_description.text.trim().isNotEmpty) 'description': _description.text.trim(),
          'rulesAccepted': true,
          'scheduledAt': _when!.toUtc().toIso8601String(),
          if (_commerce && _sellStore != null) 'storeId': _sellStore!['storeId'],
          if (_commerce && (_chosen.length > 1 || _chosen.any((s) => s['branchId'] != null))) 'sellers': sellerRefs(_sellStores, _selling),
        }) as Json;
        final changed = <String, Object>{
          for (final e in _opts.entries) if (e.value != _defaultOpts[e.key]) e.key: e.value,
          if (_commerce && _keyword.text.trim().isNotEmpty) 'keyword': _keyword.text.trim(),
        };
        // Si fallan las opciones, el LIVE igual quedó programado: se cambian al transmitir.
        if (changed.isNotEmpty) await api.request('PATCH', '/lives/${l['id']}/settings', body: changed).then((_) {}, onError: (_) {});
        messenger.showSnackBar(SnackBar(content: Text('LIVE programado para ${liveWhen(_when!)}')));
        nav.pop();
      });

  void _next() {
    FocusManager.instance.primaryFocus?.unfocus();
    if (_step < 2) return setState(() => _step++);
    if (_when != null) {
      _schedule();
      return;
    }
    setState(() => _details = false);
    if (_cam == null) _startCamera(); // recién aquí se pide la cámara
  }

  Widget _wizard() {
    const panel = Color(0xFF212121);
    final ready = switch (_step) { 0 => _title.text.trim().length >= 3, 1 => true, _ => _rules };
    Widget heading(String title, String sub) => Padding(
          padding: const EdgeInsets.only(top: 20, bottom: 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            if (sub.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(sub, style: const TextStyle(color: Colors.white60, fontSize: 13))),
          ]),
        );
    Widget option(String key, String title) => CheckboxListTile(
          value: _opts[key],
          onChanged: (v) => setState(() => _opts[key] = v!),
          title: Text(title, style: const TextStyle(fontSize: 15)),
          controlAffinity: ListTileControlAffinity.leading,
          contentPadding: EdgeInsets.zero,
        );
    Widget audience(String value, String title, String sub) => ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon((_commerce ? 'PUBLIC' : _audience) == value ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded),
          title: Text(title),
          subtitle: Text(sub, style: const TextStyle(color: Colors.white60)),
          onTap: () => setState(() => _audience = value),
        );

    final pages = [
      [
        TextField(
          controller: _title,
          maxLength: 80,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(labelText: 'Título (obligatorio)', hintText: 'Añade un título que describa tu emisión'),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _description,
          maxLength: 300,
          minLines: 4,
          maxLines: 6,
          decoration: const InputDecoration(labelText: 'Descripción', alignLabelWithHint: true, hintText: 'Cuenta de qué va tu emisión'),
        ),
        heading('Tipo de emisión', 'De venta: con vitrina y pedidos (tienda aprobada y con minutos). Social: para conversar.'),
        SegmentedButton<bool>(
          segments: const [ButtonSegment(value: true, label: Text('De venta')), ButtonSegment(value: false, label: Text('Social'))],
          selected: {_commerce},
          onSelectionChanged: (v) => setState(() => _commerce = v.first),
        ),
        heading('Miniatura', 'Sube una imagen que muestre de qué trata tu emisión. Es la que se ve antes de entrar.'),
        Align(
          alignment: Alignment.centerLeft,
          child: InkWell(
            onTap: _pickThumb,
            borderRadius: BorderRadius.circular(8),
            child: Container(
              width: 200,
              height: 112,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(border: Border.all(color: Colors.white38), borderRadius: BorderRadius.circular(8)),
              child: _thumb == null
                  ? const Column(mainAxisAlignment: MainAxisAlignment.center, children: [Icon(Icons.add_photo_alternate_outlined), SizedBox(height: 6), Text('Subir miniatura')])
                  : Image.file(File(_thumb!.path), fit: BoxFit.cover),
            ),
          ),
        ),
        if (_thumb != null) Align(alignment: Alignment.centerLeft, child: TextButton(onPressed: () => setState(() => _thumb = null), child: const Text('Quitar miniatura'))),
      ],
      [
        const Text('Ajustes para adaptar tu emisión a lo que necesitas.', style: TextStyle(color: Colors.white60)),
        heading('Chat en directo', ''),
        option('showChat', 'Mostrar el chat a quienes miran'),
        if (_commerce) ...[
          heading('Ventas', ''),
          option('commentToHold', 'Separar escribiendo en el chat («lo quiero», «mío»)'),
          option('announce', 'Avisar «Alguien separó…», sin decir quién'),
          TextField(
            controller: _keyword,
            maxLength: 20,
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[\p{L} ]', unicode: true))],
            decoration: const InputDecoration(labelText: 'Palabra clave para separar (opcional)', hintText: 'yo'),
          ),
        ],
        heading('Participación', ''),
        option('acceptsChallenges', 'Aceptar retos de quienes miran'),
      ],
      [
        const Text('Decide quién puede ver tu emisión.', style: TextStyle(color: Colors.white60)),
        const SizedBox(height: 8),
        audience('PUBLIC', 'Público', 'Toda la comunidad puede ver tu emisión'),
        if (_commerce)
          const Text('Las emisiones de venta son siempre públicas.', style: TextStyle(color: Colors.white60))
        else ...[
          audience('FRIENDS', 'Amigos', 'Las personas que sigues y te siguen'),
          audience('CLOSE_FRIENDS', 'Súper amigos', 'Solo tu lista de súper amigos'),
        ],
        const SizedBox(height: 12),
        CheckboxListTile(
          value: _rules,
          onChanged: (v) => setState(() => _rules = v!),
          title: const Text('No usaré música ajena y cumpliré las normas', style: TextStyle(fontSize: 15)),
          controlAffinity: ListTileControlAffinity.leading,
          contentPadding: EdgeInsets.zero,
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.event_outlined),
          title: Text(_when == null ? 'Programar para más tarde' : 'Programado: ${liveWhen(_when!)}'),
          subtitle: const Text('Tus seguidores reciben un aviso y un recordatorio', style: TextStyle(color: Colors.white60)),
          trailing: _when == null ? null : IconButton(tooltip: 'Transmitir ahora', icon: const Icon(Icons.close_rounded), onPressed: () => setState(() => _when = null)),
          onTap: _pickWhen,
        ),
        if (error != null) Text(error!, style: const TextStyle(color: Color(0xFFFFB4A3))),
      ],
    ];

    return Theme(
      data: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF3EA6FF), brightness: Brightness.dark).copyWith(surface: panel),
        scaffoldBackgroundColor: panel,
        inputDecorationTheme: const InputDecorationTheme(border: OutlineInputBorder(), floatingLabelBehavior: FloatingLabelBehavior.always),
      ),
      child: PopScope(
        canPop: _step == 0,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) setState(() => _step--);
        },
        child: Scaffold(
          appBar: AppBar(
            backgroundColor: panel,
            title: const Text('Crear emisión'),
            automaticallyImplyLeading: false,
            actions: [IconButton(tooltip: 'Cerrar', icon: const Icon(Icons.close_rounded), onPressed: () => Navigator.of(context).pop())],
          ),
          body: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Row(children: [
                for (var i = 0; i < _steps.length; i++)
                  Expanded(
                    child: Column(children: [
                      FittedBox(fit: BoxFit.scaleDown, child: Text(_steps[i], style: TextStyle(fontWeight: FontWeight.w600, color: i <= _step ? Colors.white : Colors.white38))),
                      const SizedBox(height: 6),
                      Row(children: [
                        Expanded(child: Container(height: 2, color: i == 0 ? Colors.transparent : (i <= _step ? Colors.white : Colors.white24))),
                        Icon(i < _step ? Icons.circle : Icons.radio_button_unchecked_rounded, size: 18, color: i <= _step ? Colors.white : Colors.white38),
                        Expanded(child: Container(height: 2, color: i == 2 ? Colors.transparent : (i < _step ? Colors.white : Colors.white24))),
                      ]),
                    ]),
                  ),
              ]),
            ),
            Expanded(
              child: ListView(key: ValueKey(_step), padding: const EdgeInsets.fromLTRB(20, 12, 20, 24), children: [
                Text(_steps[_step], style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
                const SizedBox(height: 16),
                ...pages[_step],
              ]),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                  if (_step > 0) TextButton(onPressed: () => setState(() => _step--), child: const Text('Atrás')),
                  const SizedBox(width: 10),
                  FilledButton(
                    style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black),
                    onPressed: ready && !loading ? _next : null,
                    child: Text(_step < 2 ? 'Siguiente' : (_when == null ? 'Hecho' : 'Programar')),
                  ),
                ]),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _livePanel() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
          _Tool(icon: Icons.flip_camera_ios_rounded, label: 'Girar', onTap: _cam == null ? null : _flip),
          _Tool(icon: _commerce ? Icons.storefront_rounded : Icons.forum_rounded, label: _commerce ? 'Venta' : 'Social', onTap: _pickMode),
          if (_commerce)
            _Tool(icon: Icons.inventory_2_rounded, label: 'Productos', onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SellerScreen())))
          else
            _Tool(icon: audiences[_audience]!.$1, label: audiences[_audience]!.$3, onTap: _pickAudience),
          _Tool(icon: Icons.tune_rounded, label: 'Ajustes', onTap: _settings),
        ]),
        const SizedBox(height: 14),
        _glass(
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              ValueListenableBuilder(valueListenable: api.user, builder: (_, u, _) => Avatar(user: u, size: 40)),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _title,
                  maxLength: 80,
                  onChanged: (_) => setState(() {}),
                  style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600),
                  cursorColor: fucsia,
                  decoration: const InputDecoration(
                    hintText: 'Agrega un título',
                    hintStyle: TextStyle(color: Colors.white60, fontWeight: FontWeight.w500),
                    counterText: '',
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                  ),
                ),
              ),
            ]),
            if (_commerce && _sellStores.length > 1)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: InkWell(
                  onTap: _pickStore,
                  borderRadius: BorderRadius.circular(10),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(children: [
                      const Icon(Icons.storefront_rounded, color: Colors.white70, size: 18),
                      const SizedBox(width: 6),
                      Expanded(child: Text(_chosen.length > 1 ? 'Venden ${_chosen.length}: ${_chosen.map(sellerName).join(', ')}' : 'Vendes con: ${_sellStore == null ? 'elige una tienda' : sellerName(_sellStore!)}',
                          maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600))),
                      const Icon(Icons.arrow_drop_down_rounded, color: Colors.white),
                    ]),
                  ),
                ),
              ),
            if (error != null)
              Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(error!, style: const TextStyle(color: Color(0xFFFFB4A3), fontSize: 13))),
            // Aviso antes de cada LIVE: quien transmite no puede decir que no sabía (Términos §4 y §11).
            const Padding(
              padding: EdgeInsets.only(bottom: 6),
              child: Row(children: [
                Icon(Icons.music_off_outlined, color: Colors.white70, size: 16),
                SizedBox(width: 6),
                Expanded(
                  child: Text('Sin música de otros, ni de fondo. Si suena, pueden cortar tu LIVE y quedarte 90 días sin LIVE.',
                      style: TextStyle(color: Colors.white70, fontSize: 12)),
                ),
              ]),
            ),
            const SizedBox(height: 6),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: fucsia,
                foregroundColor: ink,
                disabledBackgroundColor: fucsia.withValues(alpha: 0.4),
                disabledForegroundColor: ink.withValues(alpha: 0.7),
                minimumSize: const Size.fromHeight(54),
                textStyle: display(18, color: ink),
              ),
              icon: loading ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2, color: ink)) : const Icon(Icons.sensors_rounded),
              label: const Text('Empezar LIVE'),
              onPressed: loading || _title.text.trim().length < 3 ? null : _go,
            ),
          ]),
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
          radius: 22,
        ),
      ]);

  // Short: un video que ya está en el teléfono (como en las apps de video), no se graba aquí.
  Widget _videoPanel() => _glass(
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Icon(Icons.video_library_rounded, color: Colors.white, size: 40),
          const SizedBox(height: 8),
          Text('Sube un video de tu galería', textAlign: TextAlign.center, style: display(20, color: Colors.white)),
          const SizedBox(height: 4),
          const Text('Hasta 5 minutos. Se publica al toque.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white70)),
          const SizedBox(height: 16),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: ink, minimumSize: const Size.fromHeight(54)),
            icon: const Icon(Icons.add_rounded),
            label: const Text('Elegir video'),
            onPressed: () => publishVideoFlow(context),
          ),
        ]),
        padding: const EdgeInsets.all(16),
        radius: 22,
      );

  Widget _tabs() => Container(
        color: Colors.black,
        padding: EdgeInsets.only(top: 10, bottom: 10 + MediaQuery.paddingOf(context).bottom),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          _tab('SHORT', _mode == CreateMode.video, () => _setMode(CreateMode.video)),
          _tab('LIVE', _mode == CreateMode.live, () => _setMode(CreateMode.live)),
          _tab('COMUNIDAD', false, () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const CommunitiesScreen(pickToPost: true)))),
        ]),
      );

  Widget _tab(String label, bool selected, VoidCallback onTap) => Semantics(
        selected: selected,
        button: true,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(label, style: TextStyle(color: selected ? Colors.white : Colors.white54, fontWeight: FontWeight.w800, fontSize: 15, letterSpacing: 0.6)),
              const SizedBox(height: 5),
              Container(width: 5, height: 5, decoration: BoxDecoration(shape: BoxShape.circle, color: selected ? fucsia : Colors.transparent)),
            ]),
          ),
        ),
      );

  Future<void> _pickMode() async {
    final r = await showModalBottomSheet<bool>(
      context: context,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('¿Para qué es tu LIVE?', style: display(22)),
            const SizedBox(height: 12),
            _SheetCard(children: [
              _SheetRow(icon: Icons.forum_rounded, title: 'Social', body: 'Conversa con tu gente. Gratis y sin vender.', trailing: _check(!_commerce), onTap: () => Navigator.pop(c, false)),
              _SheetRow(
                icon: Icons.storefront_rounded,
                title: 'Venta',
                body: 'Muestra productos de tu tienda, lanza ofertas y trivias. Necesitas tienda aprobada y minutos.',
                trailing: _check(_commerce),
                onTap: () => Navigator.pop(c, true),
              ),
            ]),
          ]),
        ),
      ),
    );
    if (r != null) setState(() => _commerce = r);
  }

  // Público del LIVE: comunidad (todos), amigos (se siguen mutuamente) o súper amigos (mi lista).
  Future<void> _pickAudience() async {
    List<Json>? friends;
    var asked = false;
    final r = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.white,
      isScrollControlled: true,
      builder: (c) => StatefulBuilder(builder: (c, set) {
        if (!asked) {
          asked = true;
          api.request('GET', '/users/me/friends').then((v) {
            if (c.mounted) set(() => friends = (v as List).cast<Json>());
          }).catchError((_) {
            if (c.mounted) set(() => friends = []);
          });
        }
        String people(int n) => n == 1 ? '1 persona' : '$n personas';
        final f = friends;
        Widget option(String value, Widget sub) {
          final (icon, color, title) = audiences[value]!;
          final on = _audience == value;
          return InkWell(
            onTap: () => Navigator.pop(c, value),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(children: [
                CircleAvatar(radius: 26, backgroundColor: color, child: Icon(icon, color: color == line ? ink : Colors.white, size: 28)),
                const SizedBox(width: 14),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w500)), sub])),
                Icon(on ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, color: on ? ink : muted, size: 26),
              ]),
            ),
          );
        }

        const subStyle = TextStyle(color: muted, fontSize: 15);
        return SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('Público', style: display(20)),
            const SizedBox(height: 10),
            const Divider(),
            const SizedBox(height: 6),
            option('PUBLIC', const Text('Todos pueden entrar', style: subStyle)),
            option('FRIENDS', Text(f == null ? 'Cargando…' : '${people(f.length)} · se siguen mutuamente contigo', style: subStyle)),
            option(
              'CLOSE_FRIENDS',
              InkWell(
                onTap: () async {
                  await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const FriendsScreen()));
                  if (c.mounted) set(() => asked = false);
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text(f == null ? 'Cargando…' : '${people(f.where((x) => x['isCloseFriend'] == true).length)} · Editar lista ›', style: subStyle),
                ),
              ),
            ),
            Container(
              margin: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: paper, borderRadius: BorderRadius.circular(14)),
              child: const Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Icons.info_outline_rounded, size: 22),
                SizedBox(width: 10),
                Expanded(
                  child: Text('Con Amigos o Súper amigos solo ese público recibe el aviso y puede entrar. Nadie se entera de quién está en tu lista de súper amigos.',
                      style: TextStyle(color: muted, fontSize: 14, height: 1.35)),
                ),
              ]),
            ),
          ]),
        );
      }),
    );
    if (r != null) setState(() => _audience = r);
  }

  Widget _check(bool on) => Icon(on ? Icons.check_circle_rounded : Icons.circle_outlined, color: on ? ink : line);

  Future<void> _settings() => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (c) => Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(c).bottom),
          child: SafeArea(
            child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('Ajustes del LIVE', style: display(22)),
              const SizedBox(height: 12),
              _SheetCard(children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Padding(padding: EdgeInsets.only(top: 14), child: Icon(Icons.notes_rounded, size: 26)),
                    const SizedBox(width: 14),
                    Expanded(
                      child: TextField(
                        controller: _description,
                        maxLength: 300,
                        maxLines: 3,
                        minLines: 1,
                        decoration: const InputDecoration(labelText: 'Descripción (opcional)', hintText: 'Qué vas a mostrar o conversar'),
                      ),
                    ),
                  ]),
                ),
              ]),
              const SizedBox(height: 10),
              StatefulBuilder(builder: (c, setSheet) {
                Widget toggle(String key, String title, String sub) => SwitchListTile(
                      title: Text(title),
                      subtitle: Text(sub),
                      value: _opts[key]!,
                      onChanged: (v) => setSheet(() => _opts[key] = v),
                    );
                return _SheetCard(children: [
                  Align(alignment: Alignment.centerLeft, child: Padding(padding: const EdgeInsets.fromLTRB(16, 14, 16, 0), child: Text('Opciones del LIVE', style: display(16)))),
                  if (_commerce) ...[
                    toggle('commentToHold', 'Separar comentando', 'Con tu palabra clave o el número del producto'),
                    if (_opts['commentToHold']!)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                        child: TextField(
                          controller: _keyword,
                          maxLength: 20,
                          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[\p{L} ]', unicode: true))],
                          decoration: const InputDecoration(labelText: 'Palabra clave (opcional)', hintText: 'Ej.: la llevo', helperText: 'Vacía: «lo quiero», «mío» o «separo»'),
                        ),
                      ),
                    _holdPicker(_holdMinutes, (m) => setSheet(() => _holdMinutes = m)),
                    if (_canYapa) ListTile(
                      leading: const Icon(Icons.card_giftcard_rounded),
                      title: const Text('Yapa (opcional)'),
                      subtitle: Text(_yapa.goal > 0 ? '${_yapa.goal} pedidos: ${_yapa.prize}' : 'Premio para todos al llegar a una meta de pedidos', maxLines: 2, overflow: TextOverflow.ellipsis),
                      trailing: const Icon(Icons.edit_outlined),
                      onTap: () async {
                        final y = await _askYapa(context, _yapa.goal, _yapa.prize);
                        if (y != null) setSheet(() => _yapa = y);
                      },
                    ),
                    toggle('announce', 'Avisar a todos «Alguien separó»', 'Sin nombre, en una pastilla chica'),
                    toggle('showHolds', 'Mostrar mis separaciones', 'Quién separó, encima del video (solo tú lo ves)'),
                  ],
                  toggle('acceptsChallenges', 'Acepto retos', 'Quien mira te lanza retos con monedas. Tú decides cuáles aceptas'),
                  toggle('showChat', 'Comentarios sobre el video', 'Apagado: quien mira los abre con un botón'),
                  const Align(alignment: Alignment.centerLeft, child: Padding(padding: EdgeInsets.fromLTRB(16, 0, 16, 12), child: Text('Puedes cambiarlas en pleno LIVE con el botón ⋯.', style: TextStyle(color: muted, fontSize: 12)))),
                ]);
              }),
              const SizedBox(height: 10),
              _SheetCard(children: [
                _SheetRow(
                  icon: Icons.block_rounded,
                  title: 'Personas bloqueadas',
                  body: 'Revisa a quién bloqueaste.',
                  trailing: const Icon(Icons.chevron_right_rounded, color: muted),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const BlocksScreen())),
                ),
                _SheetRow(
                  icon: Icons.storefront_rounded,
                  title: 'Mi tienda y productos',
                  body: 'Prepara lo que vas a mostrar en un LIVE de venta.',
                  trailing: const Icon(Icons.chevron_right_rounded, color: muted),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SellerScreen())),
                ),
              ]),
            ])),
          ),
        ),
      );
}

/// Herramienta del estudio: ícono grande sobre la cámara con su nombre debajo.
class _Tool extends StatelessWidget {
  const _Tool({required this.icon, required this.label, this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        enabled: onTap != null,
        label: label,
        excludeSemantics: true,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Opacity(
            opacity: onTap == null ? 0.45 : 1,
            child: SizedBox(
              width: 72,
              height: 64,
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(icon, color: Colors.white, size: 30, shadows: const [Shadow(blurRadius: 8, color: Colors.black54)]),
                const SizedBox(height: 4),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(label,
                      maxLines: 1, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600, shadows: [Shadow(blurRadius: 6, color: Colors.black54)])),
                ),
              ]),
            ),
          ),
        ),
      );
}

class _SheetCard extends StatelessWidget {
  const _SheetCard({required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Material(color: Colors.white, borderRadius: card, clipBehavior: Clip.antiAlias, child: Column(children: children));
}

class _SheetRow extends StatelessWidget {
  const _SheetRow({required this.icon, required this.title, required this.body, required this.trailing, required this.onTap});
  final IconData icon;
  final String title, body;
  final Widget trailing;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, size: 26),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(body, style: const TextStyle(color: muted, fontSize: 14)),
              ]),
            ),
            const SizedBox(width: 8),
            trailing,
          ]),
        ),
      );
}

/// Pantalla de quien transmite: cámara, chat, cifras (sin nombres) y herramientas de venta.
class BroadcastScreen extends StatefulWidget {
  const BroadcastScreen({super.key, required this.liveId, this.camera = lk.CameraPosition.front, this.token, this.track});
  final String liveId;
  final lk.CameraPosition camera;
  final Json? token; // pedido al crear el LIVE
  final lk.LocalVideoTrack? track; // cámara de la vista previa
  @override
  State<BroadcastScreen> createState() => _BroadcastScreenState();
}

class _BroadcastScreenState extends State<BroadcastScreen> with LiveRoom, WidgetsBindingObserver {
  @override
  String get liveId => widget.liveId;
  Json? _stats;
  Timer? _poll;
  final _started = DateTime.now();
  bool _paused = false, _autoPaused = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    preview = widget.track;
    // Chat/productos y video conectan a la vez: el video no espera al chat.
    connectRoom().catchError((_) {});
    connectVideo(publish: true, camera: widget.camera, token: widget.token, track: widget.track);
    _loadStats();
    _poll = Timer.periodic(const Duration(seconds: 5), (_) => _loadStats());
  }

  Future<void> _loadStats() async {
    try {
      final s = await api.request('GET', '/lives/$liveId/stats') as Json;
      if (mounted) setState(() => _stats = s);
    } catch (_) {}
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    disposeRoom();
    super.dispose();
  }

  /// Pausa: apaga cámara y micrófono sin salir de la sala; quien mira ve "LIVE en pausa".
  Future<void> _setPaused(bool p) async {
    setState(() => _paused = p);
    final me = room?.localParticipant;
    try {
      await me?.setCameraEnabled(!p, cameraCaptureOptions: lk.CameraCaptureOptions(cameraPosition: widget.camera));
      await me?.setMicrophoneEnabled(!p);
    } catch (_) {}
  }

  // Salir de la app pausa el LIVE y volver lo reanuda (si lo pausó la salida, no el botón).
  // Si Android cierra la app, quien mira sigue viendo "en pausa" y al abrirla se ofrece volver.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (ended) return;
    if ((state == AppLifecycleState.hidden || state == AppLifecycleState.paused) && !_paused) {
      _autoPaused = true;
      _setPaused(true);
    } else if (state == AppLifecycleState.resumed && _autoPaused) {
      _autoPaused = false;
      _setPaused(false);
    }
  }

  Future<void> _end() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('¿Terminar el LIVE?'),
        content: Text('Lo separado sigue reservado para tus clientes por ${holdTime(holdMinutes)}.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Seguir')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Terminar')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    // Se sale al instante; el cierre va al servidor por detrás. Si falla, se ofrece reintentar
    // (y sin video el servidor lo termina solo a los 15 min).
    final messenger = ScaffoldMessenger.of(context);
    ended = true;
    Navigator.pop(context);
    Future<void> send() => api.request('POST', '/lives/$liveId/end').then((_) {}, onError: (Object e) {
          messenger.showSnackBar(SnackBar(
            content: Text('No se pudo terminar el LIVE: ${errorText(e)}'),
            duration: const Duration(seconds: 10),
            action: SnackBarAction(label: 'Reintentar', onPressed: () => send()),
          ));
        });
    send();
  }

  /// Cambia una opción del LIVE; quien mira la recibe al instante por el socket.
  Future<void> _setOption(String key, Object value) => _setOptions({key: value});

  Future<void> _setOptions(Map<String, Object> changes) async {
    final before = live?['settings'];
    setState(() => live = {...?live, 'settings': {...?(before as Map?), ...changes}});
    try {
      await api.request('PATCH', '/lives/$liveId/settings', body: changes);
    } catch (e) {
      if (!mounted) return;
      setState(() => live = {...?live, 'settings': before});
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorText(e))));
    }
  }

  /// Quién separó qué: solo lo ve quien transmite.
  Future<void> _holdsSheet() => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (_) => SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.6,
          child: Column(children: [
            Padding(padding: const EdgeInsets.all(16), child: Text('Separaciones', style: display(20))),
            Expanded(
              child: ((_stats?['recent'] as List?) ?? const []).isEmpty
                  ? const Center(child: Text('Aún nadie separó', style: TextStyle(color: muted)))
                  : ListView(children: [for (final h in (_stats!['recent'] as List).cast<Map>()) _holdTile(h)]),
            ),
          ]),
        ),
      );

  Widget _holdTile(Map h, {bool light = false}) {
    final ago = DateTime.now().difference(DateTime.parse(h['createdAt'] as String));
    final when = ago.inMinutes < 1 ? 'hace ${ago.inSeconds} s' : 'hace ${ago.inMinutes} min';
    final what = '${(h['product'] as Map)['title']}${h['option'] != null ? ' · ${h['option']}' : ''}';
    if (light) return Text('@${(h['user'] as Map)['username']} · $what · $when', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 12));
    return ListTile(
      title: Text('@${(h['user'] as Map)['username']}', style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text('$what · $when'),
      trailing: h['status'] == 'ORDERED' ? const Text('En pedido', style: TextStyle(color: muted, fontSize: 12)) : null,
    );
  }

  /// Un solo botón para pausar/reanudar, terminar y las opciones de este LIVE.
  Future<void> _options() => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (c) => SafeArea(
          child: StatefulBuilder(builder: (c, setSheet) {
            Widget toggle(String key, String title, String sub, {bool byDefault = true}) => SwitchListTile(
                  title: Text(title),
                  subtitle: Text(sub),
                  value: opt(key, byDefault),
                  onChanged: (v) async {
                    final f = _setOption(key, v);
                    setSheet(() {});
                    await f;
                    setSheet(() {});
                  },
                );
            final commerce = live?['mode'] == 'COMMERCE';
            return SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            ListTile(
              leading: Icon(_paused ? Icons.play_arrow_rounded : Icons.pause_rounded),
              title: Text(_paused ? 'Reanudar' : 'Pausar'),
              subtitle: Text(_paused ? 'Vuelven la cámara y el micrófono' : 'Quien mira ve "LIVE en pausa"'),
              onTap: () {
                Navigator.pop(c);
                _autoPaused = false;
                _setPaused(!_paused);
              },
            ),
            ListTile(
              leading: const Icon(Icons.stop_circle_outlined, color: Colors.red),
              title: const Text('Terminar LIVE', style: TextStyle(color: Colors.red)),
              onTap: () {
                Navigator.pop(c);
                _end();
              },
            ),
            const Divider(),
            Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 0), child: Text('Configuración de este LIVE', style: display(16))),
            if (commerce) ...[
              toggle('commentToHold', 'Separar comentando', 'Con tu palabra clave o el número del producto'),
              if (opt('commentToHold'))
                ListTile(
                  leading: const Icon(Icons.key_rounded),
                  title: const Text('Palabra clave'),
                  subtitle: Text(holdWord.isEmpty ? '«lo quiero», «mío» o «separo»' : '«$holdWord»'),
                  trailing: const Icon(Icons.edit_outlined),
                  onTap: () async {
                    final w = await _askKeyword(context, holdWord);
                    if (w == null || w == holdWord) return;
                    final f = _setOption('keyword', w);
                    setSheet(() {});
                    await f;
                    setSheet(() {});
                  },
                ),
              _holdPicker(holdMinutes, (m) async {
                final f = _setOption('holdMinutes', m);
                setSheet(() {});
                await f;
                setSheet(() {});
              }),
              if ((live?['tools'] as Json?)?['yapa'] ?? true) ListTile(
                leading: const Icon(Icons.card_giftcard_rounded),
                title: const Text('Yapa'),
                subtitle: Text(yapaGoal > 0 ? '$yapaGoal pedidos: $yapaPrize' : 'Premio para todos al llegar a una meta de pedidos', maxLines: 2, overflow: TextOverflow.ellipsis),
                trailing: const Icon(Icons.edit_outlined),
                onTap: () async {
                  final y = await _askYapa(context, yapaGoal, yapaPrize);
                  if (y == null) return;
                  final f = _setOptions({'yapaGoal': y.goal, 'yapaPrize': y.prize});
                  setSheet(() {});
                  await f;
                  setSheet(() {});
                },
              ),
              ListTile(
                leading: const Icon(Icons.storefront_rounded),
                title: const Text('Quién vende'),
                subtitle: Text(sellers.map(sellerName).join(', '), maxLines: 2, overflow: TextOverflow.ellipsis),
                trailing: const Icon(Icons.edit_outlined),
                onTap: () async {
                  await _editSellers();
                  if (c.mounted) setSheet(() {});
                },
              ),
              toggle('announce', 'Avisar a todos «Alguien separó»', 'Sin nombre, en una pastilla chica'),
              toggle('showHolds', 'Mostrar mis separaciones', 'Quién separó, encima del video (solo tú lo ves)', byDefault: false),
            ],
            toggle('acceptsChallenges', 'Acepto retos', 'Quien mira te lanza retos con monedas. Tú decides cuáles aceptas', byDefault: false),
            ListTile(
              leading: const Icon(Icons.campaign_outlined),
              title: const Text('Anunciar una marca'),
              subtitle: const Text('Tus campañas de publicidad aceptadas'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () {
                Navigator.pop(c);
                Navigator.of(context).push(MaterialPageRoute(builder: (_) => const CreatorAdsScreen()));
              },
            ),
            ListTile(
              leading: const Icon(Icons.emoji_events_outlined),
              title: const Text('Retos de Ventigo'),
              subtitle: const Text('Premio según cuánta gente mire'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () {
                Navigator.pop(c);
                Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChallengesScreen(liveId: liveId)));
              },
            ),
            toggle('showChat', 'Comentarios sobre el video', 'Apagado: quien mira los abre con un botón'),
          ]),
            );
          }),
        ),
      );

  /// Sumar o quitar tiendas en pleno LIVE. Lo ya separado se queda en la Bolsa de cada quien.
  Future<void> _editSellers() async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final rows = ((await api.request('GET', '/stores/sellers')) as List).cast<Json>();
      if (!mounted) return;
      final keys = await pickSellers(context, rows, [for (final s in sellers) sellerKey(s)]);
      if (keys == null) return;
      final now = await api.request('PUT', '/lives/$liveId/sellers', body: {'sellers': sellerRefs(rows, keys)});
      if (mounted) setState(() => live = {...?live, 'sellers': now});
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(errorText(e))));
    }
  }

  // La hoja abre al instante y carga el catálogo adentro.
  Future<void> _tools() => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (_) => HostTools(
          liveId: liveId,
          tools: live?['tools'] as Json?,
          sellers: sellers,
          heldByProduct: (_stats?['heldByProduct'] as Map?) ?? const {},
          showcase: showcase,
          onShowcase: (l) {
            if (mounted) setState(() => showcase = l);
          },
        ),
      );

  @override
  Widget build(BuildContext context) {
    final commerce = live?['mode'] == 'COMMERCE';
    final secondsLeft = _stats?['secondsLeft'] as int?;
    return PopScope(
      canPop: ended,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _end();
      },
      child: Scaffold(
        backgroundColor: ink,
        body: Stack(fit: StackFit.expand, children: [
          videoLayer(),
          const DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment(0, 0.2), end: Alignment.bottomCenter, colors: [Colors.transparent, Color(0xCC000000)]))),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                topBar(extra: [
                  const SizedBox(width: 6),
                  _glass(Text(clock(DateTime.now().difference(_started)), style: const TextStyle(color: Colors.white, fontSize: 12, fontFeatures: [FontFeature.tabularFigures()]))),
                ]),
                if (commerce && _stats != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Row(children: [
                      InkWell(onTap: _holdsSheet, borderRadius: BorderRadius.circular(999), child: _stat('${_stats!['held']}', 'separados ›')),
                      const SizedBox(width: 8),
                      _stat('${_stats!['orders']}', 'pedidos'),
                      if (secondsLeft != null) ...[const SizedBox(width: 8), _stat('${(secondsLeft / 60).floor()}', 'min restantes')],
                    ]),
                  ),
                if (commerce && opt('showHolds', false) && ((_stats?['recent'] as List?) ?? const []).isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: _glass(
                      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [for (final h in (_stats!['recent'] as List).take(3).cast<Map>()) _holdTile(h, light: true)]),
                      padding: const EdgeInsets.all(10),
                      radius: 14,
                    ),
                  ),
                const SizedBox(height: 10),
                offerBanner(),
                yapaBanner(),
                heldPillLayer(),
                const Spacer(),
                if (challenge != null) ChallengeCard(key: ValueKey(challenge!['id']), challenge: challenge!, isHost: true),
                if (game != null && result?['gameId'] != game!['id'])
                  _glass(Text('Trivia en curso: ${game!['question']}', style: const TextStyle(color: Colors.white)), padding: const EdgeInsets.all(12), radius: 14),
                if (result != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: _glass(Text('Trivia: ${result!['winners']} persona(s) acertaron y ganaron ${result!['prizePercent']}%', style: const TextStyle(color: Colors.white)), padding: const EdgeInsets.all(12), radius: 14),
                  ),
                const SizedBox(height: 8),
                ConstrainedBox(constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.3), child: chatLayer()),
                if (showcase.isNotEmpty && !ended)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Semantics(
                      button: true,
                      label: 'En vitrina: ${showcase.map((p) => p['title']).join(', ')}. Cambiar',
                      child: InkWell(
                        onTap: ended ? null : _tools,
                        borderRadius: BorderRadius.circular(14),
                        child: _glass(
                          ExcludeSemantics(
                            child: Row(children: [
                              Expanded(
                                child: Text(showcase.length == 1 ? 'En vitrina: ${pinned!['title']}' : 'En vitrina · ${showcase.length}',
                                    maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white)),
                              ),
                              for (final p in showcase) Padding(padding: const EdgeInsets.only(left: 4), child: productImage(p, w: 28, h: 34, radius: 6)),
                            ]),
                          ),
                          padding: const EdgeInsets.all(8),
                          radius: 14,
                        ),
                      ),
                    ),
                  ),
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(child: chatInput(hint: 'Responde al chat…')),
                  if (commerce) ...[const SizedBox(width: 8), roundAction(Icons.local_offer_outlined, 'Productos, ofertas y juegos', ended ? () {} : _tools)],
                  const SizedBox(width: 8),
                  roundAction(_paused ? Icons.play_arrow_rounded : Icons.more_horiz_rounded, 'Opciones del LIVE', _options),
                ]),
              ]),
            ),
          ),
          giftLayer(),
        ]),
      ),
    );
  }

  Widget _stat(String n, String label) => _glass(
        RichText(text: TextSpan(style: const TextStyle(color: Colors.white, fontSize: 13), children: [TextSpan(text: n, style: display(16, color: Colors.white)), TextSpan(text: ' $label')])),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        radius: 999,
      );
}

/// Herramientas de quien vende: mostrar un producto, lanzar una oferta relámpago o una trivia.
class HostTools extends StatefulWidget {
  const HostTools({super.key, required this.liveId, this.tools, this.sellers = const [], required this.heldByProduct, required this.showcase, required this.onShowcase});
  final String liveId;
  /// Lo que puede usar quien transmite (dueña: todo; presentador: lo que le marcaron, con sus topes).
  final Json? tools;
  final List<Json> sellers;
  final Map heldByProduct;
  final List<Json> showcase;
  /// La vitrina cambia en la pantalla de quien transmite sin esperar al servidor.
  final void Function(List<Json>) onShowcase;
  @override
  State<HostTools> createState() => _HostToolsState();
}

class _HostToolsState extends State<HostTools> with Busy, SingleTickerProviderStateMixin {
  bool _has(String k) => (widget.tools?[k] as bool?) ?? true;
  int get _maxOffer => (widget.tools?['maxOfferPercent'] as int?) ?? 70;
  int get _maxPrize => (widget.tools?['maxPrizePercent'] as int?) ?? 50;
  late final _tabNames = [if (_has('showcase')) 'Producto', if (_has('offers')) 'Oferta', if (_has('trivia')) 'Trivia'];
  late final _tabs = TabController(length: _tabNames.length, vsync: this);
  String? _offerProduct;
  late int _percent = [20, 10].firstWhere((v) => v <= _maxOffer, orElse: () => _maxOffer), _minutes = 3, _units = 3;
  final _question = TextEditingController();
  final _options = List.generate(4, (_) => TextEditingController());
  int _correct = 0;
  late int _prize = [15, 10].firstWhere((v) => v <= _maxPrize, orElse: () => _maxPrize);
  List<Json>? _products; // null = cargando
  // Tiendas distintas del LIVE: el cupón de la trivia lo da una.
  late final Map<String, String> _stores = {for (final s in widget.sellers) '${s['storeId']}': '${s['storeName']}'};
  late String? _prizeStore = _stores.keys.firstOrNull;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() => run(() async => _products = ((await api.request('GET', '/lives/${widget.liveId}/catalog')) as List).cast<Json>());

  // Crear un producto sin salir del LIVE: la transmisión sigue detrás y la lista se actualiza al volver.
  Future<void> _newProduct() async {
    final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => const ProductForm()));
    if (saved != true || !mounted) return;
    await _load();
  }

  late List<Json> _shown = widget.showcase;
  final _toggling = <String>{};

  // Encender o apagar en la vitrina: el interruptor se mueve al instante y gira hasta que el servidor responde.
  // Si falla, vuelve atrás y se avisa.
  Future<void> _toggle(Json p) async {
    final id = p['id'] as String, on = _shown.any((x) => x['id'] == id), before = _shown;
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _toggling.add(id);
      _shown = on ? [for (final x in _shown) if (x['id'] != id) x] : [p, ..._shown].take(maxShowcase).toList();
    });
    widget.onShowcase(_shown);
    try {
      final r = await api.request('POST', '/lives/${widget.liveId}/${on ? 'unpin' : 'pin'}', body: {'productId': id});
      if (r is List) _shown = [for (final x in r) Map<String, dynamic>.from(x as Map)];
    } catch (e) {
      _shown = before;
      messenger.showSnackBar(SnackBar(content: Text('No se pudo ${on ? 'apagar' : 'encender'}: ${errorText(e)}')));
    }
    widget.onShowcase(_shown);
    if (mounted) setState(() => _toggling.remove(id));
  }

  Future<void> _do(String path, Map<String, dynamic> body, String done) => run(() async {
        final nav = Navigator.of(context), messenger = ScaffoldMessenger.of(context);
        await api.request('POST', '/lives/${widget.liveId}/$path', body: body);
        messenger.showSnackBar(SnackBar(content: Text(done)));
        nav.pop();
      });

  @override
  Widget build(BuildContext context) {
    final products = _products ?? const <Json>[];
    final offerP = products.where((p) => p['id'] == _offerProduct).firstOrNull;
    final options = _options.map((c) => c.text.trim()).where((s) => s.isNotEmpty).toList();
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.75,
        child: Column(children: [
          if (_tabNames.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Text('La dueña no te dio herramientas para este LIVE. Puedes presentar los productos hablando.', style: TextStyle(color: muted))),
          if (_tabNames.isNotEmpty) TabBar(controller: _tabs, labelColor: ink, indicatorColor: fucsia, tabs: [for (final t in _tabNames) Tab(text: t)]),
          errorLine(context),
          Expanded(
            child: TabBarView(controller: _tabs, children: [
              // Mostrar en pantalla
              if (_has('showcase')) Column(children: [
                Align(
                  alignment: Alignment.centerRight,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    child: TextButton.icon(onPressed: loading ? null : _newProduct, icon: const Icon(Icons.add_rounded), label: const Text('Nuevo producto')),
                  ),
                ),
                Expanded(
                  child: _products == null
                      ? const Center(child: CircularProgressIndicator())
                      : CatalogSheet(
                          title: 'En vitrina · ${_shown.length} de $maxShowcase',
                          items: [for (final p in products) {...p, 'title': '${p['title']}${_shown.length > 1 && _shown.first['id'] == p['id'] ? ' · primero' : ''}${widget.heldByProduct[p['id']] != null ? ' · ${widget.heldByProduct[p['id']]} separados' : ''}'}],
                          trailing: (p) {
                            final busy = _toggling.contains(p['id']);
                            // Mientras el servidor responde, el interruptor se cambia por «cargando».
                            if (busy) return const SizedBox(width: 52, child: Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5))));
                            return Switch(
                              value: _shown.any((x) => x['id'] == p['id']),
                              activeTrackColor: ink,
                              onChanged: (_) => _toggle(products.firstWhere((x) => x['id'] == p['id'])),
                            );
                          },
                          // El título lleva «· N separados»: a la vitrina va el producto original.
                          onTap: (p) {
                            if (!_toggling.contains(p['id'])) _toggle(products.firstWhere((x) => x['id'] == p['id']));
                          },
                        ),
                ),
              ]),
              // Oferta relámpago
              if (_has('offers')) ListView(padding: const EdgeInsets.all(20), children: [
                const Text('Descuento por tiempo y unidades limitadas. El precio se respeta para quien separe en ese tiempo.', style: TextStyle(color: muted, fontSize: 13)),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: _offerProduct,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Producto'),
                  items: [for (final p in products) DropdownMenuItem(value: p['id'] as String, child: Text('${p['title']} · stock ${p['stock']}', overflow: TextOverflow.ellipsis))],
                  onChanged: (v) => setState(() => _offerProduct = v),
                ),
                const SizedBox(height: 16),
                const Text('Descuento', style: TextStyle(fontWeight: FontWeight.w700)),
                Wrap(spacing: 8, children: [for (final v in [10, 20, 30, 50, 70].where((v) => v <= _maxOffer)) ChoiceChip(label: Text('−$v%'), selected: _percent == v, onSelected: (_) => setState(() => _percent = v))]),
                const SizedBox(height: 12),
                const Text('Duración', style: TextStyle(fontWeight: FontWeight.w700)),
                Wrap(spacing: 8, children: [for (final v in [1, 3, 5]) ChoiceChip(label: Text('$v min'), selected: _minutes == v, onSelected: (_) => setState(() => _minutes = v))]),
                const SizedBox(height: 12),
                Row(children: [
                  const Text('Unidades', style: TextStyle(fontWeight: FontWeight.w700)),
                  const Spacer(),
                  IconButton(tooltip: 'Menos', onPressed: _units > 1 ? () => setState(() => _units--) : null, icon: const Icon(Icons.remove)),
                  Text('$_units', style: display(18)),
                  IconButton(tooltip: 'Más', onPressed: _units < ((offerP?['stock'] as int?) ?? 1) ? () => setState(() => _units++) : null, icon: const Icon(Icons.add)),
                ]),
                if (offerP != null) Text('Precio en oferta: ${soles((double.parse('${offerP['price']}') * (100 - _percent) / 100).toStringAsFixed(2))}', style: const TextStyle(color: muted)),
                const SizedBox(height: 16),
                submit('Lanzar oferta', offerP == null || _units > (offerP['stock'] as int) ? null : () => _do('offers', {'productId': _offerProduct, 'percent': _percent, 'minutes': _minutes, 'units': _units}, 'Oferta lanzada')),
              ]),
              // Trivia
              if (_has('trivia')) ListView(padding: const EdgeInsets.all(20), children: [
                const Text('12 segundos para responder. Quienes aciertan ganan un cupón en tu tienda mientras dure el LIVE (lo asumes tú).', style: TextStyle(color: muted, fontSize: 13)),
                const SizedBox(height: 12),
                TextField(controller: _question, maxLength: 140, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Pregunta')),
                for (var i = 0; i < 4; i++)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Row(children: [
                      // ignore: deprecated_member_use
                      Radio<int>(value: i, groupValue: _correct, onChanged: (v) => setState(() => _correct = v!)),
                      Expanded(child: TextField(controller: _options[i], maxLength: 40, onChanged: (_) => setState(() {}), decoration: InputDecoration(labelText: 'Opción ${i + 1}${i < 2 ? '' : ' (opcional)'}', counterText: ''))),
                    ]),
                  ),
                const SizedBox(height: 4),
                const Text('Marca la respuesta correcta. Nadie la ve hasta que termina el tiempo.', style: TextStyle(color: muted, fontSize: 12)),
                const SizedBox(height: 12),
                if (_stores.length > 1) ...[
                  const Text('Quién da el premio', style: TextStyle(fontWeight: FontWeight.w700)),
                  Wrap(spacing: 8, children: [for (final MapEntry(:key, :value) in _stores.entries) ChoiceChip(label: Text(value), selected: _prizeStore == key, onSelected: (_) => setState(() => _prizeStore = key))]),
                  const SizedBox(height: 12),
                ],
                const Text('Premio', style: TextStyle(fontWeight: FontWeight.w700)),
                Wrap(spacing: 8, children: [for (final v in [5, 10, 15, 20].where((v) => v <= _maxPrize)) ChoiceChip(label: Text('$v% de descuento'), selected: _prize == v, onSelected: (_) => setState(() => _prize = v))]),
                const SizedBox(height: 16),
                submit(
                  'Lanzar trivia',
                  _question.text.trim().length < 5 || options.length < 2 || _options[_correct].text.trim().isEmpty
                      ? null
                      : () {
                          // Se envían solo las opciones escritas; el índice correcto se reubica entre ellas.
                          final filled = [for (var i = 0; i < 4; i++) if (_options[i].text.trim().isNotEmpty) i];
                          _do('games', {
                            'question': _question.text.trim(),
                            'options': [for (final i in filled) _options[i].text.trim()],
                            'correctIndex': filled.indexOf(_correct),
                            'prizePercent': _prize,
                            if (_stores.length > 1) 'storeId': _prizeStore,
                          }, 'Trivia lanzada');
                        },
                ),
              ]),
            ]),
          ),
        ]),
      ),
    );
  }
}


/// Pide la palabra clave para separar. Vacía = las de siempre. null = canceló.
Future<String?> _askKeyword(BuildContext context, String current) {
  final c = TextEditingController(text: current);
  return showDialog<String>(
    context: context,
    builder: (d) => AlertDialog(
      title: const Text('Palabra clave'),
      content: TextField(
        controller: c,
        autofocus: true,
        maxLength: 20,
        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[\p{L} ]', unicode: true))],
        decoration: const InputDecoration(hintText: 'Ej.: la llevo', helperText: 'Vacía: «lo quiero», «mío» o «separo»'),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancelar')),
        FilledButton(onPressed: () => Navigator.pop(d, c.text.trim().replaceAll(RegExp(r'\s+'), ' ')), child: const Text('Guardar')),
      ],
    ),
  ); // sin dispose: el diálogo aún se anima al cerrar y el controlador muere con él
}

/// Pide la yapa: meta de pedidos y premio. Meta 0 = sin yapa. null = canceló.
Future<({int goal, String prize})?> _askYapa(BuildContext context, int goal, String prize) {
  final g = TextEditingController(text: goal > 0 ? '$goal' : '');
  final p = TextEditingController(text: prize);
  final form = GlobalKey<FormState>();
  return showDialog<({int goal, String prize})>(
    context: context,
    builder: (d) => AlertDialog(
      title: const Text('Yapa del LIVE'),
      content: Form(
        key: form,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Todos ven la barra y cada pedido la llena. Al llegar, das el premio en los pedidos de este LIVE.'),
          const SizedBox(height: 12),
          TextFormField(
            controller: g,
            autofocus: goal == 0,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(3)],
            decoration: const InputDecoration(labelText: 'Meta de pedidos', hintText: 'Ej.: 30'),
          ),
          TextFormField(
            controller: p,
            maxLength: 80,
            decoration: const InputDecoration(labelText: 'La yapa', hintText: 'Ej.: un scrunchie gratis en cada pedido'),
            validator: (v) => (int.tryParse(g.text) ?? 0) > 0 && (v ?? '').trim().isEmpty ? 'Escribe cuál es la yapa' : null,
          ),
        ]),
      ),
      actions: [
        if (goal > 0) TextButton(onPressed: () => Navigator.pop(d, (goal: 0, prize: '')), child: const Text('Quitar')),
        TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancelar')),
        FilledButton(
          onPressed: () {
            if (!form.currentState!.validate()) return;
            final n = int.tryParse(g.text) ?? 0;
            Navigator.pop(d, (goal: n, prize: n > 0 ? p.text.trim().replaceAll(RegExp(r'\s+'), ' ') : ''));
          },
          child: const Text('Guardar'),
        ),
      ],
    ),
  ); // sin dispose: el diálogo aún se anima al cerrar y los controladores mueren con él
}

/// Cuánto se guarda lo separado en el LIVE: de 10 min a 24 h.
Widget _holdPicker(int value, ValueChanged<int> onChanged) => ListTile(
      leading: const Icon(Icons.timer_outlined),
      title: const Text('Tiempo para pagar'),
      subtitle: const Text('Lo que separan se guarda este tiempo; si no pagan, vuelve al stock'),
      trailing: DropdownButton<int>(
        value: holdChoices.contains(value) ? value : 30,
        underline: const SizedBox.shrink(),
        items: [for (final m in holdChoices) DropdownMenuItem(value: m, child: Text(holdTime(m)))],
        onChanged: (m) => m == null ? null : onChanged(m),
      ),
    );

/// «jue 3 ene, 7:05 p. m.» en la hora del teléfono.
String liveWhen(DateTime at) {
  final d = at.toLocal();
  const days = ['lun', 'mar', 'mié', 'jue', 'vie', 'sáb', 'dom'];
  const months = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'set', 'oct', 'nov', 'dic'];
  final hour = d.hour % 12 == 0 ? 12 : d.hour % 12;
  return '${days[d.weekday - 1]} ${d.day} ${months[d.month - 1]}, $hour:${'${d.minute}'.padLeft(2, '0')} ${d.hour < 12 ? 'a. m.' : 'p. m.'}';
}

/// Los LIVE programados que me tocan; en los míos, empezar o cancelar.
class UpcomingLivesScreen extends StatefulWidget {
  const UpcomingLivesScreen({super.key});
  @override
  State<UpcomingLivesScreen> createState() => _UpcomingLivesScreenState();
}

class _UpcomingLivesScreenState extends State<UpcomingLivesScreen> with Busy {
  List<Json> _items = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() => run(() async => _items = ((await api.request('GET', '/lives/scheduled')) as List).cast<Json>());

  Future<void> _cancel(String id) => run(() async {
        await api.request('DELETE', '/lives/$id/schedule');
        _items.removeWhere((l) => l['id'] == id);
      });

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('LIVE programados')),
        body: RefreshIndicator(
          onRefresh: _load,
          child: ListView(children: [
            errorLine(context),
            if (!loading && _items.isEmpty) const Padding(padding: EdgeInsets.all(32), child: Text('No hay LIVE programados', textAlign: TextAlign.center, style: TextStyle(color: muted))),
            for (final l in _items)
              ListTile(
                leading: const Icon(Icons.event_outlined),
                title: Text('${l['title']}'),
                subtitle: Text('${liveWhen(DateTime.parse(l['scheduledAt'] as String))} · @${(l['host'] as Json)['username']}'),
                trailing: l['mine'] == true
                    ? Row(mainAxisSize: MainAxisSize.min, children: [
                        IconButton(tooltip: 'Cancelar LIVE', icon: const Icon(Icons.delete_outline), onPressed: loading ? null : () => _cancel(l['id'] as String)),
                        FilledButton(
                          style: FilledButton.styleFrom(minimumSize: const Size(0, 36)),
                          onPressed: () => Navigator.of(context).pushReplacement(MaterialPageRoute(fullscreenDialog: true, builder: (_) => CreateScreen(scheduled: l))),
                          child: const Text('Empezar'),
                        ),
                      ])
                    : null,
              ),
          ]),
        ),
      );
}
