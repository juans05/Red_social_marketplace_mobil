import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:livekit_client/livekit_client.dart' as lk;
import 'package:socket_io_client/socket_io_client.dart' as io;
import 'api.dart';
import 'main.dart' show Busy;
import 'shop.dart';
import 'theme.dart';

typedef Json = Map<String, dynamic>;

void openLive(BuildContext context, String id) =>
    Navigator.of(context).push(MaterialPageRoute(fullscreenDialog: true, builder: (_) => LiveViewerScreen(liveId: id)));

/// Tira horizontal de quienes están en vivo (arriba del inicio).
class LiveStrip extends StatefulWidget {
  const LiveStrip({super.key});
  @override
  State<LiveStrip> createState() => _LiveStripState();
}

class _LiveStripState extends State<LiveStrip> {
  List<Json> _lives = [];
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _load();
    _poll = Timer.periodic(const Duration(seconds: 30), (_) => _load()); // quien empieza o termina aparece sin recargar
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  void _load() => api.request('GET', '/lives').then((r) {
        if (mounted) setState(() => _lives = (r as List).cast<Json>());
      }).catchError((_) {});

  @override
  Widget build(BuildContext context) {
    if (_lives.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      height: 96,
      child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), children: [
        for (final l in _lives)
          Semantics(
            button: true,
            label: 'LIVE de ${(l['host'] as Json)['username']}: ${l['title']}',
            child: InkWell(
              onTap: () => openLive(context, l['id'] as String),
              child: SizedBox(
                width: 72,
                child: Column(children: [
                  Stack(clipBehavior: Clip.none, alignment: Alignment.bottomCenter, children: [
                    Container(
                      padding: const EdgeInsets.all(2.5),
                      decoration: const BoxDecoration(shape: BoxShape.circle, color: coral),
                      child: Container(padding: const EdgeInsets.all(2), decoration: const BoxDecoration(shape: BoxShape.circle, color: cream), child: Avatar(user: l['host'] as Json, size: 52)),
                    ),
                    const Positioned(bottom: -6, child: LiveBadge(small: true)),
                  ]),
                  const SizedBox(height: 10),
                  Text('${(l['host'] as Json)['username']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: muted)),
                ]),
              ),
            ),
          ),
      ]),
    );
  }
}

/// Tarjeta de un LIVE de venta con el producto que está mostrando.
class LiveCard extends StatelessWidget {
  const LiveCard({super.key, required this.live});
  final Json live;
  @override
  Widget build(BuildContext context) {
    final l = live, host = l['host'] as Json, pinned = l['pinned'] as Json?;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: InkWell(
        borderRadius: card,
        onTap: () => openLive(context, l['id'] as String),
        child: Ink(
          decoration: BoxDecoration(color: Colors.white, borderRadius: card, border: Border.all(color: line)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            AspectRatio(
              aspectRatio: 4 / 3,
              child: ClipRRect(
                borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
                child: Stack(fit: StackFit.expand, children: [
                  pinned == null ? const ColoredBox(color: ink, child: Icon(Icons.sensors, color: Colors.white54, size: 48)) : productImage(pinned, radius: 0),
                  Positioned(
                    left: 12,
                    top: 12,
                    child: Row(children: [
                      const LiveBadge(),
                      const SizedBox(width: 6),
                      _glass(Text('${l['viewers']} viendo', style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600))),
                    ]),
                  ),
                ]),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Row(children: [
                Avatar(user: host, size: 36),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${l['title']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                    Text('${(l['store'] as Json?)?['name'] ?? '@${host['username']}'}', style: const TextStyle(color: muted, fontSize: 13)),
                  ]),
                ),
                if (pinned != null) Text(soles(pinned['price']), style: display(17)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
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
  Json? live, pinned, offer, game, result;
  final chat = <Json>[];
  int viewers = 0;
  bool ended = false;
  String? videoError;
  Timer? ticker;

  Future<void> connectRoom() async {
    final l = live = await api.request('GET', '/lives/$liveId') as Json;
    pinned = l['pinned'] as Json?;
    offer = l['offer'] as Json?;
    game = l['game'] as Json?;
    viewers = l['viewers'] as int? ?? 0;
    ended = l['status'] == 'ENDED';
    chat.addAll(((await api.request('GET', '/lives/$liveId/chat')) as List).cast<Json>());
    final s = socket = liveSocket(liveId);
    void on(String ev, void Function(dynamic) f) => s.on(ev, (d) {
          if (mounted) setState(() => f(d));
        });
    on('chat', (d) {
      chat.add(Map<String, dynamic>.from(d as Map));
      if (chat.length > 60) chat.removeAt(0);
    });
    on('chat_removed', (d) => chat.removeWhere((m) => m['id'] == (d as Map)['id']));
    on('pinned', (d) => pinned = Map<String, dynamic>.from(d as Map));
    on('offer', (d) => offer = d == null ? null : Map<String, dynamic>.from(d as Map));
    on('game', (d) {
      game = Map<String, dynamic>.from(d as Map);
      result = null;
    });
    on('game_result', (d) => result = Map<String, dynamic>.from(d as Map));
    on('viewers', (d) => viewers = (d as Map)['viewers'] as int? ?? viewers);
    on('stock', (d) {
      final m = d as Map;
      if (pinned?['id'] == m['productId']) pinned = {...pinned!, 'stock': m['stock']};
      if (offer != null && (offer!['product'] as Map)['id'] == m['productId'] && m['offerUnitsLeft'] != null) offer = {...offer!, 'unitsLeft': m['offerUnitsLeft']};
    });
    on('ended', (_) => ended = true);
    ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  /// Conecta el video de LiveKit. Sin claves configuradas el LIVE sigue (chat, productos), solo sin imagen.
  Future<void> connectVideo({bool publish = false}) async {
    try {
      final t = await api.request('POST', '/lives/$liveId/token') as Json;
      final r = room = lk.Room(roomOptions: const lk.RoomOptions(adaptiveStream: true, dynacast: true));
      r.addListener(_onRoom);
      await r.connect(t['url'] as String, t['token'] as String);
      if (publish) {
        await r.localParticipant?.setCameraEnabled(true);
        await r.localParticipant?.setMicrophoneEnabled(true);
      }
      _onRoom();
    } catch (e) {
      if (mounted) setState(() => videoError = errorText(e));
    }
  }

  void _onRoom() {
    if (mounted) setState(() {});
  }

  lk.VideoTrack? get videoTrack {
    final r = room;
    if (r == null) return null;
    for (final p in <lk.Participant>[?r.localParticipant, ...r.remoteParticipants.values]) {
      for (final pub in p.videoTrackPublications) {
        if (pub.track case final lk.VideoTrack t) return t;
      }
    }
    return null;
  }

  void disposeRoom() {
    ticker?.cancel();
    socket?.dispose();
    room?.removeListener(_onRoom);
    room?.disconnect();
    room?.dispose();
  }

  void sendChat(String text) {
    if (text.trim().isEmpty) return;
    socket?.emitWithAck('chat', {'liveId': liveId, 'body': text.trim()}, ack: (r) {
      if (r is Map && r['ok'] != true && r['error'] != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${r['error']}')));
      }
    });
  }

  Widget videoLayer() {
    final t = videoTrack;
    if (t != null) return lk.VideoTrackRenderer(t, fit: lk.VideoViewFit.cover);
    return DecoratedBox(
      decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF2A2320), ink])),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(videoError ?? (ended ? 'Este LIVE terminó' : 'Conectando…'), textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)),
        ),
      ),
    );
  }

  /// Comentarios con fondo desenfocado para leerse sobre cualquier imagen.
  Widget chatLayer() => ShaderMask(
        shaderCallback: (r) => const LinearGradient(begin: Alignment.topCenter, end: Alignment.center, colors: [Colors.transparent, Colors.black]).createShader(r),
        blendMode: BlendMode.dstIn,
        child: ListView(reverse: true, padding: EdgeInsets.zero, shrinkWrap: true, children: [
          for (final m in chat.reversed.take(8))
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Align(
                alignment: Alignment.centerLeft,
                child: _glass(
                  RichText(
                    text: TextSpan(style: const TextStyle(color: Colors.white, fontSize: 14, height: 1.3), children: [
                      TextSpan(text: '${(m['user'] as Map)['username']}  ', style: const TextStyle(fontWeight: FontWeight.w700, color: Color(0xFFFFD9CE))),
                      TextSpan(text: '${m['body']}'),
                    ]),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  radius: 16,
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
      decoration: BoxDecoration(color: coral, borderRadius: BorderRadius.circular(14)),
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

  Widget topBar({List<Widget> extra = const []}) {
    final host = live?['host'] as Json?;
    return Row(children: [
      _glass(
        Row(mainAxisSize: MainAxisSize.min, children: [
          Avatar(user: host, size: 30),
          const SizedBox(width: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 140),
            child: Text('${host?['username'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
          ),
        ]),
        padding: const EdgeInsets.fromLTRB(4, 4, 12, 4),
        radius: 999,
      ),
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

// ======================= Ver un LIVE =======================

class LiveViewerScreen extends StatefulWidget {
  const LiveViewerScreen({super.key, required this.liveId});
  final String liveId;
  @override
  State<LiveViewerScreen> createState() => _LiveViewerScreenState();
}

class _LiveViewerScreenState extends State<LiveViewerScreen> with LiveRoom {
  @override
  String get liveId => widget.liveId;
  final _text = TextEditingController();
  String? _error;
  bool _answering = false;

  @override
  void initState() {
    super.initState();
    connectRoom().then((_) {
      if (!ended) connectVideo();
      if (mounted) setState(() {});
    }).catchError((Object e) {
      if (mounted) setState(() => _error = errorText(e));
    });
  }

  @override
  void dispose() {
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
    final items = ((await api.request('GET', '/lives/$liveId/catalog')) as List).cast<Json>();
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
    showHoldSheet(context, p, liveId: liveId, offer: o);
  }

  @override
  Widget build(BuildContext context) {
    final commerce = live?['mode'] == 'COMMERCE';
    return Scaffold(
      backgroundColor: ink,
      resizeToAvoidBottomInset: true,
      body: Stack(fit: StackFit.expand, children: [
        videoLayer(),
        const DecoratedBox(
          decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment(0, 0.1), end: Alignment.bottomCenter, colors: [Colors.transparent, Color(0xCC000000)])),
        ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              topBar(),
              if (_error != null) Padding(padding: const EdgeInsets.all(16), child: Text(_error!, style: const TextStyle(color: Colors.white))),
              const SizedBox(height: 10),
              offerBanner(),
              const Spacer(),
              if (game != null) _gameCard(),
              if (ended)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: _glass(const Text('El LIVE terminó. Lo que separaste sigue en Separados.', style: TextStyle(color: Colors.white)), padding: const EdgeInsets.all(12), radius: 14),
                ),
              ConstrainedBox(constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.28), child: chatLayer()),
              if (commerce && pinned != null) ...[const SizedBox(height: 10), _productCard(pinned!)],
              const SizedBox(height: 10),
              Row(children: [
                Expanded(
                  child: _glass(
                    TextField(
                      controller: _text,
                      enabled: api.user.value != null && !ended,
                      style: const TextStyle(color: Colors.white),
                      textInputAction: TextInputAction.send,
                      maxLength: 200,
                      onSubmitted: (v) {
                        sendChat(v);
                        _text.clear();
                      },
                      decoration: const InputDecoration(
                        hintText: 'Comenta…',
                        hintStyle: TextStyle(color: Colors.white70),
                        filled: false,
                        counterText: '',
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      ),
                    ),
                    padding: EdgeInsets.zero,
                    radius: 999,
                  ),
                ),
                if (commerce) ...[
                  const SizedBox(width: 8),
                  _roundAction(Icons.grid_view_rounded, 'Catálogo', _catalog),
                  const SizedBox(width: 8),
                  ValueListenableBuilder(
                    valueListenable: holdsCount,
                    builder: (_, n, _) => _roundAction(Icons.shopping_bag_outlined, 'Separados', () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const HoldsScreen())), badge: n),
                  ),
                ],
              ]),
            ]),
          ),
        ),
      ]),
    );
  }

  Widget _roundAction(IconData icon, String label, VoidCallback onTap, {int badge = 0}) => Semantics(
        button: true,
        label: label,
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: _glass(
            Badge(isLabelVisible: badge > 0, label: Text('$badge'), backgroundColor: coral, textColor: ink, child: Icon(icon, color: Colors.white)),
            padding: const EdgeInsets.all(12),
            radius: 999,
          ),
        ),
      );

  Widget _productCard(Json p) {
    final o = offer != null && (offer!['product'] as Map)['id'] == p['id'] && DateTime.parse(offer!['endsAt'] as String).isAfter(DateTime.now()) ? offer : null;
    final stock = p['stock'] as int? ?? 0;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18)),
      child: Row(children: [
        productImage(p, w: 52, h: 64, radius: 12),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${p['title']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
            Row(children: [
              Text(soles(o?['offerPrice'] ?? p['price']), style: display(17)),
              if (o != null) ...[const SizedBox(width: 6), Text(soles(p['price']), style: const TextStyle(color: muted, decoration: TextDecoration.lineThrough, fontSize: 12))],
            ]),
            Text(stock > 0 ? 'Quedan $stock' : 'Agotado', style: TextStyle(color: stock > 0 ? muted : danger, fontSize: 12)),
          ]),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: coral, foregroundColor: ink, minimumSize: const Size(96, 44)),
          onPressed: stock == 0 || api.user.value == null || ended ? null : () => _hold(p),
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
          Text(r == null ? 'Trivia · gana ${g['prizePercent']}% en esta tienda' : 'Resultado', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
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
              won ? '¡Acertaste! Ganaste ${r['prizePercent']}% de descuento en tus separados de esta tienda.' : mine == null ? '${r['winners']} persona(s) acertaron.' : 'Esta vez no. ¡Atento a la próxima!',
              textAlign: TextAlign.center,
              style: TextStyle(color: won ? green : muted, fontWeight: FontWeight.w600),
            ),
          ),
      ]),
    );
  }
}

/// Catálogo del LIVE con su estado. Quien mira separa; quien transmite lo muestra en pantalla.
class CatalogSheet extends StatelessWidget {
  const CatalogSheet({super.key, required this.items, required this.onTap, this.host = false});
  final List<Json> items;
  final void Function(Json) onTap;
  final bool host;

  static const _states = {'OFFER': ('Oferta', coral, ink), 'ON_SCREEN': ('En pantalla', ink, Colors.white), 'UPCOMING': ('Próximo', line, ink), 'SHOWN': ('Ya mostrado', line, muted)};

  @override
  Widget build(BuildContext context) => SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.7,
        child: Column(children: [
          Text('Catálogo', style: display(20)),
          const SizedBox(height: 8),
          Expanded(
            child: items.isEmpty
                ? const Center(child: Text('La tienda aún no tiene productos', style: TextStyle(color: muted)))
                : ListView(children: [
                    for (final p in items)
                      ListTile(
                        leading: productImage(p, w: 48, h: 60, radius: 10),
                        title: Text('${p['title']}', maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Row(children: [
                          Text(soles(p['offerPrice'] ?? p['price']), style: const TextStyle(fontWeight: FontWeight.w700, color: ink)),
                          const SizedBox(width: 8),
                          Text('stock ${p['stock']}', style: const TextStyle(fontSize: 12)),
                        ]),
                        trailing: Builder(builder: (_) {
                          final (label, bg, fg) = _states[p['state']] ?? ('', line, ink);
                          return Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
                            child: Text(host && p['state'] != 'ON_SCREEN' ? 'Mostrar' : label, style: TextStyle(color: host && p['state'] != 'ON_SCREEN' ? ink : fg, fontWeight: FontWeight.w700, fontSize: 12)),
                          );
                        }),
                        onTap: () => onTap(p),
                      ),
                  ]),
          ),
        ]),
      );
}

// ======================= Hacer un LIVE =======================

class GoLiveScreen extends StatefulWidget {
  const GoLiveScreen({super.key, this.commerce = false});
  final bool commerce;
  @override
  State<GoLiveScreen> createState() => _GoLiveScreenState();
}

class _GoLiveScreenState extends State<GoLiveScreen> with Busy {
  final _title = TextEditingController();
  late bool _commerce = widget.commerce;
  int? _credits;

  @override
  void initState() {
    super.initState();
    api.request('GET', '/credits/me').then((r) {
      if (mounted) setState(() => _credits = (r as Json)['balanceSeconds'] as int?);
    }).catchError((_) {});
  }

  // Se crea, se pide el token y recién entonces se inicia: si el video no está disponible no se gastan minutos.
  Future<void> _go() => run(() async {
        final nav = Navigator.of(context);
        final l = await api.request('POST', '/lives', body: {'title': _title.text.trim(), 'mode': _commerce ? 'COMMERCE' : 'SOCIAL'}) as Json;
        try {
          await api.request('POST', '/lives/${l['id']}/token');
        } catch (e) {
          await api.request('POST', '/lives/${l['id']}/end').catchError((_) => null);
          rethrow;
        }
        await api.request('POST', '/lives/${l['id']}/start');
        nav.pushReplacement(MaterialPageRoute(fullscreenDialog: true, builder: (_) => BroadcastScreen(liveId: l['id'] as String)));
      });

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Hacer un LIVE')),
        body: ListView(padding: const EdgeInsets.all(20), children: [
          TextField(controller: _title, maxLength: 80, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Título', hintText: 'Ej. Feria de chompas de alpaca')),
          const SizedBox(height: 8),
          _mode(false, Icons.forum_outlined, 'Social', 'Conversa con tu gente. Gratis y sin vender.'),
          const SizedBox(height: 10),
          _mode(true, Icons.storefront_outlined, 'Venta', 'Muestra productos de tu tienda, lanza ofertas y trivias.'),
          if (_commerce)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                _credits == null ? 'Necesitas una tienda aprobada y minutos de LIVE.' : 'Tienes ${(_credits! / 60).floor()} minutos de LIVE de venta.',
                style: const TextStyle(color: muted, fontSize: 13),
              ),
            ),
          errorLine(context),
          const SizedBox(height: 24),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: coral, foregroundColor: ink),
            icon: const Icon(Icons.sensors),
            label: loading ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Empezar LIVE'),
            onPressed: loading || _title.text.trim().length < 3 ? null : _go,
          ),
        ]),
      );

  Widget _mode(bool commerce, IconData icon, String title, String body) => InkWell(
        borderRadius: card,
        onTap: () => setState(() => _commerce = commerce),
        child: Ink(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: Colors.white, borderRadius: card, border: Border.all(color: _commerce == commerce ? ink : line, width: _commerce == commerce ? 2 : 1)),
          child: Row(children: [
            Icon(icon),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(title, style: display(17)), Text(body, style: const TextStyle(color: muted, fontSize: 13))])),
            Icon(_commerce == commerce ? Icons.radio_button_checked : Icons.radio_button_off),
          ]),
        ),
      );
}

/// Pantalla de quien transmite: cámara, chat, cifras (sin nombres) y herramientas de venta.
class BroadcastScreen extends StatefulWidget {
  const BroadcastScreen({super.key, required this.liveId});
  final String liveId;
  @override
  State<BroadcastScreen> createState() => _BroadcastScreenState();
}

class _BroadcastScreenState extends State<BroadcastScreen> with LiveRoom {
  @override
  String get liveId => widget.liveId;
  Json? _stats;
  Timer? _poll;
  final _started = DateTime.now();

  @override
  void initState() {
    super.initState();
    connectRoom().then((_) => connectVideo(publish: true)).catchError((_) {});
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
    _poll?.cancel();
    disposeRoom();
    super.dispose();
  }

  Future<void> _end() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('¿Terminar el LIVE?'),
        content: const Text('Lo separado sigue reservado para tus clientes por 30 minutos.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Seguir')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Terminar')),
        ],
      ),
    );
    if (ok != true) return;
    await api.request('POST', '/lives/$liveId/end').catchError((_) => null);
    if (mounted) Navigator.pop(context);
  }

  Future<void> _tools() async {
    final items = ((await api.request('GET', '/lives/$liveId/catalog')) as List).cast<Json>();
    if (!mounted) return;
    await showModalBottomSheet<void>(context: context, isScrollControlled: true, builder: (_) => HostTools(liveId: liveId, products: items, heldByProduct: (_stats?['heldByProduct'] as Map?) ?? const {}));
  }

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
                      _stat('${_stats!['held']}', 'separados'),
                      const SizedBox(width: 8),
                      _stat('${_stats!['orders']}', 'pedidos'),
                      if (secondsLeft != null) ...[const SizedBox(width: 8), _stat('${(secondsLeft / 60).floor()}', 'min restantes')],
                    ]),
                  ),
                const SizedBox(height: 10),
                offerBanner(),
                const Spacer(),
                if (game != null && result?['gameId'] != game!['id'])
                  _glass(Text('Trivia en curso: ${game!['question']}', style: const TextStyle(color: Colors.white)), padding: const EdgeInsets.all(12), radius: 14),
                if (result != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: _glass(Text('Trivia: ${result!['winners']} persona(s) acertaron y ganaron ${result!['prizePercent']}%', style: const TextStyle(color: Colors.white)), padding: const EdgeInsets.all(12), radius: 14),
                  ),
                const SizedBox(height: 8),
                ConstrainedBox(constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.3), child: chatLayer()),
                if (pinned != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: _glass(
                      Row(children: [
                        productImage(pinned!, w: 40, h: 48, radius: 8),
                        const SizedBox(width: 10),
                        Expanded(child: Text('En pantalla: ${pinned!['title']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white))),
                        Text('stock ${pinned!['stock']}', style: const TextStyle(color: Colors.white70, fontSize: 12)),
                      ]),
                      padding: const EdgeInsets.all(8),
                      radius: 14,
                    ),
                  ),
                const SizedBox(height: 10),
                Row(children: [
                  if (commerce)
                    Expanded(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: ink),
                        icon: const Icon(Icons.local_offer_outlined),
                        label: const Text('Productos, ofertas y juegos'),
                        onPressed: ended ? null : _tools,
                      ),
                    )
                  else
                    const Spacer(),
                  const SizedBox(width: 8),
                  FilledButton(
                    style: FilledButton.styleFrom(backgroundColor: coral, foregroundColor: ink, minimumSize: const Size(100, 52)),
                    onPressed: _end,
                    child: const Text('Terminar'),
                  ),
                ]),
              ]),
            ),
          ),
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
  const HostTools({super.key, required this.liveId, required this.products, required this.heldByProduct});
  final String liveId;
  final List<Json> products;
  final Map heldByProduct;
  @override
  State<HostTools> createState() => _HostToolsState();
}

class _HostToolsState extends State<HostTools> with Busy, SingleTickerProviderStateMixin {
  late final _tabs = TabController(length: 3, vsync: this);
  String? _offerProduct;
  int _percent = 20, _minutes = 3, _units = 3;
  final _question = TextEditingController();
  final _options = List.generate(4, (_) => TextEditingController());
  int _correct = 0, _prize = 15;

  Future<void> _do(String path, Map<String, dynamic> body, String done) => run(() async {
        final nav = Navigator.of(context), messenger = ScaffoldMessenger.of(context);
        await api.request('POST', '/lives/${widget.liveId}/$path', body: body);
        messenger.showSnackBar(SnackBar(content: Text(done)));
        nav.pop();
      });

  @override
  Widget build(BuildContext context) {
    final products = widget.products;
    final offerP = products.where((p) => p['id'] == _offerProduct).firstOrNull;
    final options = _options.map((c) => c.text.trim()).where((s) => s.isNotEmpty).toList();
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.75,
        child: Column(children: [
          TabBar(controller: _tabs, labelColor: ink, indicatorColor: coral, tabs: const [Tab(text: 'Producto'), Tab(text: 'Oferta'), Tab(text: 'Trivia')]),
          errorLine(context),
          Expanded(
            child: TabBarView(controller: _tabs, children: [
              // Mostrar en pantalla
              CatalogSheet(
                host: true,
                items: [for (final p in products) {...p, 'title': '${p['title']}${widget.heldByProduct[p['id']] != null ? ' · ${widget.heldByProduct[p['id']]} separados' : ''}'}],
                onTap: (p) => _do('pin', {'productId': p['id']}, 'Producto en pantalla'),
              ),
              // Oferta relámpago
              ListView(padding: const EdgeInsets.all(20), children: [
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
                Wrap(spacing: 8, children: [for (final v in [10, 20, 30, 50]) ChoiceChip(label: Text('−$v%'), selected: _percent == v, onSelected: (_) => setState(() => _percent = v))]),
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
              ListView(padding: const EdgeInsets.all(20), children: [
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
                const Text('Premio', style: TextStyle(fontWeight: FontWeight.w700)),
                Wrap(spacing: 8, children: [for (final v in [10, 15, 20]) ChoiceChip(label: Text('$v% de descuento'), selected: _prize == v, onSelected: (_) => setState(() => _prize = v))]),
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
