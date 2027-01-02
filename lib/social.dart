import 'dart:async';
import 'dart:io';
import 'dart:ui' show ImageFilter;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:image_picker/image_picker.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_compress/video_compress.dart';
import 'package:video_player/video_player.dart';
import 'ads.dart' show CreatorAdsScreen;
import 'api.dart';
import 'chat.dart';
import 'challenges.dart' show ChallengesScreen, levelBadge;
import 'earnings.dart' show EarningsScreen;
import 'push.dart' show openNotice;
import 'saved.dart';
import 'communities.dart';
import 'filters.dart' show fetchCategories;
import 'live.dart';
import 'main.dart' show Busy, openAuth, requireAccount;
import 'moderation.dart';
import 'shop.dart';
import 'store.dart' show StoreScreen;
import 'theme.dart';

typedef Json = Map<String, dynamic>;
typedef Loader = Future<Json> Function(String? cursor); // devuelve {items, nextCursor}

bool hasRole(Json? user, List<String> roles) => (user?['roles'] as List? ?? []).any(roles.contains);

/// Avisos sin leer (cabecera de Inicio).
final notifUnread = ValueNotifier<int>(0);

/// El último short publicado desde esta app: Perfil lo muestra al instante.
final shortPublished = ValueNotifier<Json?>(null);

/// Llegó un aviso de comentario en este video (id): la hoja abierta se vuelve a pedir.
final commentEvents = StreamController<String>.broadcast();

Future<void> refreshNotifUnread() async {
  if (api.user.value == null) return;
  try {
    notifUnread.value = ((await api.request('GET', '/users/me/notifications')) as Json)['unread'] as int;
  } catch (_) {}
}

/// Sin cuenta, lo que necesita una (crear, chatear, ver avisos, la bolsa) pide crearla primero.
void withAccount(BuildContext context, String why, VoidCallback action) => api.user.value == null ? requireAccount(context, why) : action();

/// Barra inferior solo con íconos: Inicio · Explorar · Comunidades · Tienda · Perfil. [user] null = mirando sin cuenta.
class Shell extends StatefulWidget {
  const Shell({super.key, required this.user});
  final Json? user;
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int _tab = 0; // 0 Inicio, 1 Explorar, 2 Comunidades, 3 Tienda, 4 Perfil

  @override
  void initState() {
    super.initState();
    if (widget.user == null) return;
    refreshHolds();
    refreshChatUnread();
    refreshNotifUnread();
    startChatSocket();
    WidgetsBinding.instance.addPostFrameCallback((_) => _recover());
  }

  /// Android puede cerrar Ventigo mientras la cámara del sistema está abierta (poca memoria u
  /// "No conservar actividades"): al volver la app arranca de cero. Se recupera lo que quedó a medias.
  Future<void> _recover() async {
    if (!mounted || await checkOpenLive(context)) return;
    if (defaultTargetPlatform != TargetPlatform.android) return;
    final lost = await ImagePicker().retrieveLostData().catchError((_) => LostDataResponse.empty());
    final video = lost.file;
    if (lost.type != RetrieveType.video || video == null || !mounted) return;
    await publishPickedVideo(context, video);
  }

  @override
  void dispose() {
    if (widget.user != null) stopChatSocket();
    super.dispose();
  }

  void _select(int i) {
    setState(() => _tab = i);
    if (i == 0) refreshNotifUnread();
  }

  @override
  Widget build(BuildContext context) {
    final user = widget.user;
    // Solo íconos (el nombre queda para lectores de pantalla); la pantalla actual va en una píldora fucsia.
    NavigationDestination dest(String label, Widget icon, Widget selected) => NavigationDestination(icon: icon, selectedIcon: selected, label: label, tooltip: label);
    return Scaffold(
      extendBody: true, // el contenido pasa por debajo del vidrio
      body: IndexedStack(index: _tab, children: [
        const HomeScreen(),
        const ExploreScreen(),
        const CommunitiesScreen(),
        const ShopTab(),
        user == null ? const GuestProfile() : MyProfileScreen(user: user),
      ]),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: card,
          boxShadow: [BoxShadow(color: const Color(0xFF6D28D9).withValues(alpha: 0.38), blurRadius: 24, offset: const Offset(0, 8))],
        ),
        child: ClipRRect(
        borderRadius: card,
        child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: MediaQuery.removePadding(
        context: context,
        removeBottom: true,
        removeTop: true, // si no, la barra reserva arriba el alto de la barra de estado
        child: DecoratedBox(
        // Degradado «fiesta»: violeta a fucsia; los íconos blancos se leen en todo el ancho (más de 4.5:1).
        decoration: const BoxDecoration(gradient: LinearGradient(colors: [Color(0xF23B1291), Color(0xF27C27C9), Color(0xF2D6006A)])),
        child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8), // la píldora no toca el borde
        child: NavigationBarTheme(
          data: NavigationBarTheme.of(context).copyWith(
            backgroundColor: Colors.transparent,
            indicatorColor: amarillo,
            indicatorShape: const StadiumBorder(),
            iconTheme: WidgetStateProperty.resolveWith((s) => IconThemeData(color: s.contains(WidgetState.selected) ? ink : Colors.white)),
          ),
          child: NavigationBar(
            labelBehavior: NavigationDestinationLabelBehavior.alwaysHide,
            height: 64,
            selectedIndex: _tab,
            onDestinationSelected: _select,
            destinations: [
              dest('Inicio', const Icon(Icons.home_outlined, size: 26), const Icon(Icons.home_rounded, size: 26)),
              dest('Explorar', const Icon(Icons.search_rounded, size: 26), const Icon(Icons.manage_search_rounded, size: 26)),
              dest('Comunidades', const Icon(Icons.groups_outlined, size: 26), const Icon(Icons.groups_rounded, size: 26)),
              dest(
                'Tienda',
                ValueListenableBuilder(
                  valueListenable: holdsCount,
                  builder: (_, n, _) => Badge(isLabelVisible: n > 0, label: Text('$n'), backgroundColor: Colors.white, textColor: ink, child: const Icon(Icons.storefront_outlined, size: 26)),
                ),
                const Icon(Icons.storefront_rounded, size: 26),
              ),
              dest(
                'Perfil',
                user == null
                    ? const Icon(Icons.account_circle_outlined, size: 26)
                    : ValueListenableBuilder(valueListenable: api.user, builder: (_, u, _) => Avatar(user: u ?? user, size: 26)),
                user == null
                    ? const Icon(Icons.account_circle_rounded, size: 26)
                    : Container(
                        padding: const EdgeInsets.all(2),
                        decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: ink, width: 2)),
                        child: ValueListenableBuilder(valueListenable: api.user, builder: (_, u, _) => Avatar(user: u ?? user, size: 22)),
                      ),
              ),
            ],
          ),
        ),
        ),
        ),
        ),
        ),
        ),
        ),
      ),
    );
  }
}

/// Inicio en vitrina (no un video a pantalla completa): bienvenida sin cuenta, LIVE en curso y shorts en 2 columnas.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const _storage = FlutterSecureStorage();
  static const _welcomeKey = 'welcome_closed';
  final _videos = <Json>[];
  List<Json> _lives = [];
  String _tab = 'for_you'; // o 'following'
  String? _cursor, _error;
  bool _loading = false, _done = false, _welcome = false;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _loadLives();
    _poll = Timer.periodic(const Duration(seconds: 30), (_) => _loadLives()); // quien empieza o termina aparece sin recargar
    _more();
    if (api.user.value == null) {
      _storage.read(key: _welcomeKey).then((v) {
        if (mounted && v == null) setState(() => _welcome = true);
      }).catchError((_) {});
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _loadLives() async {
    try {
      final r = (await api.request('GET', '/lives') as List).cast<Json>();
      if (mounted) setState(() => _lives = r);
    } catch (_) {}
  }

  Future<void> _more() async {
    if (_loading || _done) return;
    final tab = _tab;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await api.request('GET', '/feed?tab=$tab${_cursor == null ? '' : '&cursor=$_cursor'}') as Json;
      if (tab == _tab) {
        _videos.addAll((r['items'] as List).cast<Json>());
        _cursor = r['nextCursor'] as String?;
        _done = _cursor == null;
      }
    } catch (e) {
      if (tab == _tab) _error = errorText(e);
    }
    if (!mounted) return;
    setState(() => _loading = false);
    if (tab != _tab) _more(); // cambió de pestaña mientras cargaba
  }

  void _select(String tab) {
    if (tab == _tab) return;
    if (tab == 'following' && api.user.value == null) {
      requireAccount(context, 'para ver a quienes sigues');
      return;
    }
    setState(() {
      _tab = tab;
      _videos.clear();
      _cursor = null;
      _done = false;
      _error = null;
    });
    _more();
  }

  Future<void> _refresh() async {
    setState(() {
      _videos.clear();
      _cursor = null;
      _done = false;
    });
    await Future.wait([_loadLives(), _more()]);
  }

  void _closeWelcome() {
    setState(() => _welcome = false);
    _storage.write(key: _welcomeKey, value: '1').catchError((_) {});
  }

  @override
  Widget build(BuildContext context) {
    Widget icon(String tip, IconData i, ValueNotifier<int> count, String why, Widget Function() screen) => ValueListenableBuilder(
          valueListenable: count,
          builder: (_, n, _) => IconButton(
            tooltip: n > 0 ? '$tip, $n sin leer' : tip,
            icon: Badge(isLabelVisible: n > 0, label: Text('$n'), backgroundColor: fucsia, textColor: ink, child: Icon(i, size: 26)),
            onPressed: () => withAccount(context, why, () async {
              await Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen()));
              refreshNotifUnread();
            }),
          ),
        );
    final cell = (MediaQuery.sizeOf(context).width - 16 * 2 - 10) / 2;
    return Scaffold(
      appBar: AppBar(
        centerTitle: false,
        titleSpacing: 16,
        title: Row(mainAxisSize: MainAxisSize.min, children: [
          const VentigoMark(size: 30),
          const SizedBox(width: 8),
          const Wordmark(size: 24),
        ]),
        actions: [
          IconButton(tooltip: 'Crear', icon: const Icon(Icons.add_box_outlined, size: 26), onPressed: () => withAccount(context, 'para crear', () => showCreateSheet(context))),
          icon('Chat', Icons.chat_bubble_outline_rounded, chatUnread, 'para chatear con tus amigos', () => const ChatsScreen()),
          icon('Avisos', Icons.notifications_none_rounded, notifUnread, 'para recibir avisos', () => const NotificationsScreen()),
          const SizedBox(width: 4),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: NotificationListener<ScrollNotification>(
          onNotification: (n) {
            if (n.metrics.axis == Axis.vertical && n.metrics.extentAfter < 600) _more(); // precarga antes del final
            return false;
          },
          child: CustomScrollView(slivers: [
            if (_welcome) SliverToBoxAdapter(child: _Welcome(onClose: _closeWelcome)),
            SliverToBoxAdapter(
              child: Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 8), child: Text('En vivo ahora', style: display(18))),
            ),
            SliverToBoxAdapter(
              child: _lives.isEmpty
                  ? const _GoLiveTile()
                  : LiveRow(lives: _lives),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                child: Wrap(spacing: 8, children: [
                  for (final (tab, label) in [('for_you', 'Para ti'), ('following', 'Siguiendo')])
                    ChoiceChip(label: Text(label), selected: _tab == tab, showCheckmark: false, onSelected: (_) => _select(tab)),
                ]),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: SliverGrid.builder(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 2, crossAxisSpacing: 10, mainAxisSpacing: 14, mainAxisExtent: cell * 4 / 3 + 48),
                itemCount: _videos.length,
                itemBuilder: (_, i) => _ShortTile(video: _videos[i], width: cell, onTap: () => openVideos(context, _videos, i)),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(24, 24, 24, 24 + MediaQuery.paddingOf(context).bottom),
                child: _loading
                    ? const Center(child: VentigoLoader())
                    : _error != null
                        ? Column(children: [Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: muted)), TextButton(onPressed: _more, child: const Text('Reintentar'))])
                        : _videos.isEmpty
                            ? Text(_tab == 'following' ? 'Aquí verás los shorts de quienes sigues.\nEmpieza por "Para ti" y sigue a quien te guste.' : 'Todavía no hay shorts publicados',
                                textAlign: TextAlign.center, style: const TextStyle(color: muted, height: 1.4))
                            : const SizedBox.shrink(),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Bienvenida solo sin cuenta; al cerrarla no vuelve.
class _Welcome extends StatelessWidget {
  const _Welcome({required this.onClose});
  final VoidCallback onClose;
  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.fromLTRB(16, 4, 16, 4),
        padding: const EdgeInsets.fromLTRB(14, 6, 4, 6),
        decoration: BoxDecoration(borderRadius: card, border: Border.all(color: line)),
        child: Row(children: [
          const Expanded(
            child: Text('Mira sin cuenta. Créala para seguir, comentar o separar.', style: TextStyle(color: muted, fontSize: 13, height: 1.3)),
          ),
          const SizedBox(width: 8),
          FilledButton(
            style: _compactButton.merge(FilledButton.styleFrom(backgroundColor: fucsia, foregroundColor: ink)),
            onPressed: () => openAuth(context, register: true),
            child: const Text('Crear cuenta'),
          ),
          IconButton(tooltip: 'Cerrar', onPressed: onClose, icon: const Icon(Icons.close_rounded, size: 20)),
        ]),
      );
}

const _liveTileWidth = 100.0, _liveTileHeight = 130.0;

/// Sin nadie en vivo: una fila con un ícono que late e invita a empezar un LIVE (pide cuenta si no hay sesión).
class _GoLiveTile extends StatefulWidget {
  const _GoLiveTile();
  @override
  State<_GoLiveTile> createState() => _GoLiveTileState();
}

class _GoLiveTileState extends State<_GoLiveTile> with SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 900), lowerBound: 0.88, upperBound: 1);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Respeta "reducir movimiento" del sistema.
    MediaQuery.disableAnimationsOf(context) ? _pulse.value = 1 : _pulse.repeat(reverse: true);
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: 'Nadie está en vivo. Haz tu LIVE',
        excludeSemantics: true,
        child: InkWell(
          onTap: () => withAccount(
              context, 'para hacer un LIVE', () => Navigator.of(context).push(MaterialPageRoute(fullscreenDialog: true, builder: (_) => const CreateScreen()))),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Row(children: [
              ScaleTransition(
                scale: _pulse,
                child: Container(
                  width: 40,
                  height: 40,
                  decoration: const BoxDecoration(color: fucsia, shape: BoxShape.circle),
                  child: const Icon(Icons.sensors_rounded, color: ink, size: 22),
                ),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Text.rich(TextSpan(children: [
                  TextSpan(text: 'Nadie está en vivo. ', style: TextStyle(color: muted)),
                  TextSpan(text: 'Haz tu LIVE', style: TextStyle(fontWeight: FontWeight.w700)),
                ])),
              ),
              const Icon(Icons.chevron_right_rounded, color: muted),
            ]),
          ),
        ),
      );
}

/// Fila «En vivo ahora» de Inicio y de Tienda: tarjetas chicas que se deslizan de lado.
class LiveRow extends StatelessWidget {
  const LiveRow({super.key, required this.lives, this.padding = const EdgeInsets.symmetric(horizontal: 16)});
  final List<Json> lives;
  final EdgeInsets padding;
  @override
  Widget build(BuildContext context) => SizedBox(
        height: 156,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: padding,
          itemCount: lives.length,
          separatorBuilder: (_, _) => const SizedBox(width: 10),
          itemBuilder: (_, i) => _LiveTile(live: lives[i], lives: lives),
        ),
      );
}

/// Un LIVE en curso: quién, cuántos miran y, si vende, el producto en pantalla con su precio.
class _LiveTile extends StatelessWidget {
  const _LiveTile({required this.live, required this.lives});
  final Json live;
  final List<Json> lives; // la fila entera: al deslizar dentro del LIVE se sigue su orden
  @override
  Widget build(BuildContext context) {
    final l = live, host = l['host'] as Json, pinned = l['pinned'] as Json?, aud = l['visibility'] as String?;
    final private = aud == 'FRIENDS' || aud == 'CLOSE_FRIENDS';
    return Semantics(
      button: true,
      label: 'LIVE${private ? ' para ${audiences[aud]!.$3.toLowerCase()}' : ''} de ${host['username']}, ${l['viewers'] ?? 0} viendo'
          '${pinned == null ? '' : ', ${pinned['title']} a ${soles(pinned['price'])}'}',
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => openLive(context, l['id'] as String, lives: lives),
        child: SizedBox(
          width: _liveTileWidth,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: SizedBox(
                height: _liveTileHeight,
                child: Stack(fit: StackFit.expand, children: [
                  pinned == null
                      ? DecoratedBox(decoration: BoxDecoration(gradient: gradientFor('${host['id']}')), child: Center(child: Avatar(user: host, size: 44)))
                      : productImage(pinned, radius: 0, decodeWidth: _liveTileWidth),
                  const Positioned(left: 6, top: 6, child: LiveBadge(small: true)),
                  Positioned(
                    right: 6,
                    top: 6,
                    child: private
                        ? AudienceBadge(audience: aud!)
                        : Container(
                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(6)),
                            child: Row(mainAxisSize: MainAxisSize.min, children: [
                              const Icon(Icons.visibility_outlined, size: 11),
                              const SizedBox(width: 2),
                              Text(compact(l['viewers']), style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700)),
                            ]),
                          ),
                  ),
                  if (pinned != null)
                    Positioned(
                      left: 6,
                      right: 6,
                      bottom: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(8)),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('${pinned['title']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 10)),
                          Text(soles(pinned['price']), style: display(12)),
                        ]),
                      ),
                    ),
                ]),
              ),
            ),
            const SizedBox(height: 6),
            Text('@${host['username']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
          ]),
        ),
      ),
    );
  }
}

/// Short en la vitrina: portada con vistas, descripción y autor debajo.
class _ShortTile extends StatelessWidget {
  const _ShortTile({required this.video, required this.width, required this.onTap});
  final Json video;
  final double width;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final v = video, owner = v['owner'] as Json, caption = (v['caption'] as String?) ?? '';
    return Semantics(
      button: true,
      label: 'Short de ${owner['username']}: ${caption.isEmpty ? 'sin descripción' : caption}, ${v['viewCount'] ?? 0} vistas',
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Stack(fit: StackFit.expand, children: [
                _thumb(v, width),
                Positioned(
                  left: 6,
                  bottom: 6,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(6)),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.play_arrow_rounded, size: 14),
                      Text(compact(v['viewCount']), style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                    ]),
                  ),
                ),
              ]),
            ),
          ),
          const SizedBox(height: 6),
          Text(caption, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          const SizedBox(height: 3),
          Row(children: [
            Avatar(user: owner, size: 18),
            const SizedBox(width: 5),
            Expanded(child: Text('@${owner['username']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: muted))),
          ]),
        ]),
      ),
    );
  }
}

/// Pestaña Tienda: catálogo de todas las tiendas y la Bolsa en la cabecera.
class ShopTab extends StatelessWidget {
  const ShopTab({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          centerTitle: false,
          title: Text('Tienda', style: display(24)),
          actions: [
            ValueListenableBuilder(
              valueListenable: holdsCount,
              builder: (_, n, _) => IconButton(
                tooltip: n > 0 ? 'Bolsa, $n separados' : 'Bolsa',
                icon: Badge(isLabelVisible: n > 0, label: Text('$n'), backgroundColor: fucsia, textColor: ink, child: const Icon(Icons.shopping_bag_outlined, size: 27)),
                onPressed: () => withAccount(context, 'para ver tu bolsa', () => openBag(context)),
              ),
            ),
            const SizedBox(width: 4),
          ],
        ),
        body: const ShopHome(),
      );
}

/// Perfil sin cuenta: invita a crearla o a iniciar sesión.
class GuestProfile extends StatelessWidget {
  const GuestProfile({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(28),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const Center(child: VentigoMark(size: 64)),
                const SizedBox(height: 16),
                Text('Tu perfil en Ventigo', textAlign: TextAlign.center, style: display(26)),
                const SizedBox(height: 6),
                const Text('Crea tu cuenta para seguir a quien te gusta, separar en los LIVE, unirte a comunidades y publicar tus shorts.',
                    textAlign: TextAlign.center, style: TextStyle(color: muted, height: 1.4)),
                const SizedBox(height: 24),
                FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: fucsia, foregroundColor: ink),
                  onPressed: () => openAuth(context, register: true),
                  child: const Text('Crear cuenta'),
                ),
                const SizedBox(height: 8),
                OutlinedButton(onPressed: () => openAuth(context), child: const Text('Ya tengo cuenta')),
              ]),
            ),
          ),
        ),
      );
}


/// "Crear": lista simple con íconos; cada opción abre el estudio de cámara o la pantalla que corresponde.
Future<void> showCreateSheet(BuildContext context) {
  final seller = hasRole(api.user.value, ['SELLER']);
  void go(Widget screen, {bool full = false}) {
    Navigator.pop(context);
    Navigator.of(context).push(MaterialPageRoute(fullscreenDialog: full, builder: (_) => screen));
  }

  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.white,
    isScrollControlled: true, // son varias filas: en pantallas bajas se desliza
    builder: (c) => SafeArea(
      child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        const SizedBox(height: 14),
        Text('Crear', style: display(20)),
        const SizedBox(height: 10),
        const Divider(),
        // ponytail: video y short se guardan igual; separarlos necesita un tipo en el servidor.
        _CreateRow(icon: Icons.video_library_outlined, label: 'Subir un video', onTap: () => go(const UploadScreen(kind: 'video'), full: true)),
        _CreateRow(icon: Icons.slow_motion_video_rounded, label: 'Subir un short', onTap: () => go(const UploadScreen(), full: true)),
        _CreateRow(icon: Icons.sensors_rounded, label: 'Hacer un LIVE', onTap: () => go(const CreateScreen(), full: true)),
        if (seller) _CreateRow(icon: Icons.storefront_rounded, label: 'Hacer un LIVE de venta', onTap: () => go(const CreateScreen(commerce: true), full: true)),
        _CreateRow(icon: Icons.forum_outlined, label: 'Publicación en comunidad', onTap: () => go(const CommunitiesScreen(pickToPost: true))),
        _CreateRow(icon: Icons.group_add_outlined, label: 'Comunidad', onTap: () => go(const CommunityForm())),
        _CreateRow(icon: Icons.sell_outlined, label: seller ? 'Producto' : 'Abrir mi tienda', onTap: () => go(const SellerScreen()), last: true),
        const SizedBox(height: 8),
      ])),
    ),
  );
}

class _CreateRow extends StatelessWidget {
  const _CreateRow({required this.icon, required this.label, required this.onTap, this.last = false});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool last;
  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.only(left: 20),
          child: Row(children: [
            Icon(icon, size: 28),
            const SizedBox(width: 18),
            Expanded(
              child: Container(
                height: 58,
                alignment: Alignment.centerLeft,
                decoration: BoxDecoration(border: last ? null : const Border(bottom: BorderSide(color: line))),
                child: Text(label, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w500)),
              ),
            ),
          ]),
        ),
      );
}


/// Duración máxima de un short. Con la compresión de abajo cabe en los 100 MB del plan gratis de Cloudinary.
const maxShortSeconds = 300;

/// Cómo comprimir un short antes de subirlo (null = se sube tal cual).
/// Achicar en el celular es lo más lento, así que solo se hace si no entra en el límite de 100 MB
/// (con margen): un video corto se sube tal cual. Si hace falta, se baja a 720p (~20 MB/min)
/// y, si pasa de 3 min, a 540p (~12 MB/min).
VideoQuality? shortQuality(double seconds, int bytes) {
  if (bytes <= 90 * 1024 * 1024) return null; // entra sin achicar
  return seconds > 180 ? VideoQuality.Res960x540Quality : VideoQuality.Res1280x720Quality;
}

/// Elegir video de la galería, describirlo, declarar derechos y publicarlo.
Future<bool> publishVideoFlow(BuildContext context, {String kind = 'short'}) async {
  final video = await ImagePicker().pickVideo(source: ImageSource.gallery);
  if (video == null || !context.mounted) return false;
  return publishPickedVideo(context, video, kind: kind);
}

/// Revisa el video elegido y abre la pantalla de nuevo short (la subida empieza ahí mismo).
/// Devuelve true si el video quedó publicado o en revisión.
Future<bool> publishPickedVideo(BuildContext context, XFile video, {String kind = 'short'}) async {
  final messenger = ScaffoldMessenger.of(context);
  final MediaInfo info;
  try {
    info = await VideoCompress.getMediaInfo(video.path);
  } catch (_) {
    messenger.showSnackBar(const SnackBar(content: Text('No pudimos leer ese video. Prueba con otro.')));
    return false;
  }
  final seconds = (info.duration ?? 0) / 1000;
  if (seconds > maxShortSeconds) {
    messenger.showSnackBar(SnackBar(content: Text('Ese video dura ${clock(Duration(seconds: seconds.round()))}. El máximo es ${maxShortSeconds ~/ 60} minutos.')));
    return false;
  }
  if (!context.mounted) return false;
  final message = await Navigator.of(context).push<String>(MaterialPageRoute(
      fullscreenDialog: true, builder: (_) => NewShortScreen(path: video.path, seconds: seconds, bytes: info.filesize, kind: kind)));
  if (message != null) messenger.showSnackBar(SnackBar(content: Text(message)));
  return message != null;
}

/// Primer paso para subir: solo se elige Video o Short y el archivo.
class UploadScreen extends StatefulWidget {
  const UploadScreen({super.key, this.kind = 'short'});
  final String kind;
  @override
  State<UploadScreen> createState() => _UploadScreenState();
}

class _UploadScreenState extends State<UploadScreen> {
  // ponytail: video y short se guardan igual; separarlos necesita un tipo en el servidor.
  late String _kind = widget.kind;

  Future<void> _pick() async {
    if (await publishVideoFlow(context, kind: _kind) && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          leading: IconButton(tooltip: 'Cerrar', icon: const Icon(Icons.close_rounded), onPressed: () => Navigator.pop(context)),
          title: const Text('Subir'),
        ),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: Column(children: [
              SegmentedButton<String>(
                showSelectedIcon: false,
                segments: const [ButtonSegment(value: 'video', label: Text('Video')), ButtonSegment(value: 'short', label: Text('Short'))],
                selected: {_kind},
                onSelectionChanged: (v) => setState(() => _kind = v.first),
              ),
              const SizedBox(height: 16),
              Expanded(
                child: InkWell(
                  onTap: _pick,
                  borderRadius: BorderRadius.circular(18),
                  child: Ink(
                    width: double.infinity,
                    decoration: BoxDecoration(border: Border.all(color: muted.withValues(alpha: 0.45), width: 2), borderRadius: BorderRadius.circular(18)),
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                      const CircleAvatar(radius: 34, backgroundColor: paper, child: Icon(Icons.arrow_upward_rounded, color: ink, size: 32)),
                      const SizedBox(height: 14),
                      Text('Sube tu video', style: display(20)),
                      const SizedBox(height: 6),
                      const Text('Hasta 5 minutos', style: TextStyle(color: muted)),
                      const SizedBox(height: 18),
                      FilledButton(onPressed: _pick, child: const Text('Elegir video')),
                    ]),
                  ),
                ),
              ),
            ]),
          ),
        ),
      );
}

/// Nuevo short: vista previa, pie de video, quién lo ve y más opciones. El video se prepara y sube
/// apenas se abre la pantalla, mientras la persona escribe; "Publicar" solo espera lo que falte.
class NewShortScreen extends StatefulWidget {
  const NewShortScreen({super.key, required this.path, required this.seconds, this.bytes, this.kind = 'short'});
  final String kind; // 'short' o 'video': solo cambia el título
  final String path;
  final double seconds;
  final int? bytes;
  @override
  State<NewShortScreen> createState() => _NewShortScreenState();
}

class _NewShortScreenState extends State<NewShortScreen> {
  final _caption = TextEditingController();
  late final _preview = VideoPlayerController.file(File(widget.path));
  final _status = ValueNotifier<(String, double?)>(('Preparando video…', null)); // texto y avance de 0 a 1
  late Future<String> _upload; // public_id en Cloudinary
  bool _uploadFailed = false;
  String _audience = 'PUBLIC';
  String? _category; // en qué fila de Explorar sale
  List<Json> _categories = [];
  bool _allCategories = false;
  bool _commentsOff = false, _hideLikes = false, _hideShares = false, _rights = false, _publishing = false;
  bool? _muteAudio; // null = aún no respondió la pregunta de la música
  String? _error;

  /// Pregunta si suena música ajena. Devuelve false si cerró sin responder.
  Future<bool> _askMusic() async {
    final mute = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.music_note_rounded, color: fucsiaDark),
        title: const Text('¿Tu video tiene música?'),
        content: const Text('Si suena una canción de otro artista, aunque sea de fondo, quítale el sonido para que no retiren tu video.\n\n'
            'Se quita todo el audio, también tu voz.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('No tiene música ajena')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Quitar el sonido')),
        ],
      ),
    );
    if (mute == null || !mounted) return false;
    setState(() => _muteAudio = mute);
    return true;
  }
  List<Json> _products = []; // etiquetados, en orden (solo vendedores)
  final _seller = hasRole(api.user.value, ['SELLER']);

  Future<void> _pickProducts() async {
    final picked = await showModalBottomSheet<List<Json>>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _ProductPicker(selected: _products),
    );
    if (picked != null) setState(() => _products = picked);
  }

  @override
  void initState() {
    super.initState();
    _preview.initialize().then((_) {
      if (!mounted) return;
      _preview
        ..setLooping(true)
        ..setVolume(0)
        ..play();
      setState(() {});
    }).catchError((_) {});
    _begin();
    // Si las categorías no cargan, se publica igual sin elegir.
    fetchCategories().then((c) {
      if (mounted) setState(() => _categories = c);
    }).catchError((_) {});
    WidgetsBinding.instance.addPostFrameCallback((_) => _askMusic()); // mientras el video sube
  }

  @override
  void dispose() {
    _preview.dispose();
    _caption.dispose();
    _status.dispose();
    super.dispose();
  }

  void _show(String text, double? progress) {
    if (mounted) _status.value = (text, progress);
  }

  // ponytail: si la persona cierra la pantalla, la subida termina igual y el archivo queda sin usar
  // en Cloudinary; borrarlo con un barrido de subidas huérfanas si llega a pesar.
  void _begin() {
    _uploadFailed = false;
    _upload = _prepareAndUpload();
    _upload.catchError((Object e) {
      _uploadFailed = true;
      _show('No se pudo subir: ${errorText(e)}', null);
      return '';
    });
  }

  Future<String> _prepareAndUpload() async {
    var path = widget.path;
    try {
      final quality = shortQuality(widget.seconds, widget.bytes ?? await File(path).length());
      if (quality != null) {
        final sub = VideoCompress.compressProgress$.subscribe((p) => _show('Preparando video… ${p.round()}%', p / 100));
        try {
          final small = await VideoCompress.compressVideo(path, quality: quality, includeAudio: true);
          if (small?.path == null) throw ApiException(0, 'No pudimos preparar el video. Prueba con otro.');
          path = small!.path!;
        } finally {
          sub.unsubscribe();
        }
      }
      _show('Subiendo… 0%', 0);
      final id = await api.uploadMedia('video', path, onProgress: (p) => _show('Subiendo… ${(p * 100).round()}%', p));
      _show('Video listo', 1);
      return id;
    } finally {
      VideoCompress.deleteAllCache().catchError((_) => null); // borra la copia achicada
    }
  }

  Future<void> _publish() async {
    if (_muteAudio == null && !await _askMusic()) return; // cerró la pregunta sin responder
    if (_uploadFailed) _begin(); // reintenta la subida
    setState(() {
      _publishing = true;
      _error = null;
    });
    try {
      final id = await _upload;
      final v = await api.createVideo(id,
          caption: _caption.text.trim(),
          visibility: _audience,
          categoryId: _category,
          commentsOff: _commentsOff,
          hideLikes: _hideLikes,
          hideShares: _hideShares,
          muteAudio: _muteAudio ?? false,
          productIds: [for (final p in _products) p['id'] as String]);
      shortPublished.value = v;
      if (!mounted) return;
      Navigator.pop(
          context,
          switch (v['status']) {
            'READY' => '¡Short publicado! Ya está en tu perfil',
            'PROCESSING' => '¡Listo! Lo estamos revisando y se publica en unos segundos',
            _ => 'Short enviado. Lo revisaremos antes de publicarlo y te avisaremos',
          });
    } catch (e) {
      if (!mounted) return;
      final music = e is ApiException && e.code == 'CONTENT_MUSIC';
      setState(() {
        _publishing = false;
        _error = music ? null : errorText(e);
      });
      if (music) await _musicBlocked(errorText(e));
    }
  }

  /// El servidor reconoció una canción con autor: no se publicó.
  Future<void> _musicBlocked(String message) async {
    final mute = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.music_off_rounded, color: Color(0xFFC62828)),
        title: Text('No se publicó tu ${widget.kind}'),
        content: Text(message.replaceFirst('No se publicó: s', 'S')),
        actionsOverflowDirection: VerticalDirection.down,
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Elegir otro video')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Publicar sin sonido')),
        ],
      ),
    );
    if (!mounted || mute == null) return;
    if (!mute) return Navigator.pop(context);
    setState(() => _muteAudio = true);
    await _publish();
  }

  Widget _who(String value, String title, String sub) {
    final on = _audience == value;
    return Expanded(
      child: InkWell(
        onTap: () => setState(() => _audience = value),
        borderRadius: BorderRadius.circular(12),
        child: Container(
          constraints: const BoxConstraints(minHeight: 62),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(border: Border.all(color: on ? ink : line, width: on ? 2 : 1), borderRadius: BorderRadius.circular(12)),
          child: Semantics(
            selected: on,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
              Text(sub, style: const TextStyle(color: muted, fontSize: 12)),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _label(String text, [String hint = '']) => Padding(
        padding: const EdgeInsets.only(top: 18, bottom: 8),
        child: Row(children: [
          Text(text, style: const TextStyle(fontWeight: FontWeight.w700)),
          if (hint.isNotEmpty) Text('  $hint', style: const TextStyle(color: muted, fontSize: 12)),
        ]),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          leading: IconButton(tooltip: 'Cerrar', icon: const Icon(Icons.close_rounded), onPressed: () => Navigator.pop(context)),
          title: Text('Nuevo ${widget.kind}'),
        ),
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
          Row(children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: SizedBox(
                width: 100,
                height: 140,
                child: ColoredBox(
                  color: Colors.black,
                  child: _preview.value.isInitialized
                      ? FittedBox(
                          fit: BoxFit.cover,
                          clipBehavior: Clip.hardEdge,
                          child: SizedBox(width: _preview.value.size.width, height: _preview.value.size.height, child: VideoPlayer(_preview)))
                      : const Center(child: CircularProgressIndicator(color: Colors.white)),
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                ValueListenableBuilder(
                  valueListenable: _status,
                  builder: (_, s, _) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(s.$1, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                    const SizedBox(height: 8),
                    LinearProgressIndicator(value: s.$2, minHeight: 6, borderRadius: BorderRadius.circular(4), color: fucsia, backgroundColor: line),
                  ]),
                ),
                TextButton(
                  style: TextButton.styleFrom(padding: EdgeInsets.zero),
                  onPressed: _publishing ? null : () => Navigator.pop(context),
                  child: const Text('Cambiar video'),
                ),
              ]),
            ),
          ]),
          _label('Descripción'),
          TextField(
            controller: _caption,
            maxLength: 500,
            minLines: 3,
            maxLines: 5,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(hintText: '¿De qué trata tu ${widget.kind}?'),
          ),
          if (_categories.isNotEmpty) ...[
            _label('Categoría', 'obligatoria'),
            Wrap(spacing: 8, runSpacing: 4, children: [
              for (final c in _allCategories ? _categories : _categories.take(4))
                ChoiceChip(
                  label: Text('${c['name']}'),
                  selected: _category == c['id'],
                  onSelected: (_) => setState(() => _category = c['id'] as String),
                ),
              if (!_allCategories && _categories.length > 4) ActionChip(label: const Text('Ver más'), onPressed: () => setState(() => _allCategories = true)),
            ]),
          ],
          _label('¿Quién lo ve?'),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _who('PUBLIC', 'Todos', 'Cualquiera'),
            const SizedBox(width: 8),
            _who('FOLLOWERS', 'Seguidores', 'Te siguen'),
          ]),
          const SizedBox(height: 8),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _who('CLOSE_FRIENDS', 'Súper amigos', 'Tu lista'),
            const SizedBox(width: 8),
            _who('PRIVATE', 'Solo yo', 'Entregar publicidad'),
          ]),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Quitar el sonido', style: TextStyle(fontWeight: FontWeight.w700)),
            subtitle: const Text('Actívalo si suena música de otra persona. Se quita todo el audio, también tu voz', style: TextStyle(color: muted, fontSize: 13)),
            value: _muteAudio ?? false,
            onChanged: (v) => setState(() => _muteAudio = v),
          ),
          if (_seller) ...[
            const Divider(height: 32),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.sell_outlined),
              title: Text('Productos', style: display(17)),
              subtitle: Text(_products.isEmpty ? 'Etiqueta hasta $maxShortProducts de tu tienda para que los separen desde el video' : '${_products.length} etiquetado${_products.length == 1 ? '' : 's'}',
                  style: const TextStyle(color: muted, fontSize: 13)),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: _pickProducts,
            ),
            if (_products.isNotEmpty)
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final p in _products)
                  InputChip(
                    avatar: productImage(p, w: 24, h: 24, radius: 6, decodeWidth: 24),
                    label: Text('${p['title']}', overflow: TextOverflow.ellipsis),
                    onDeleted: () => setState(() => _products = [..._products]..remove(p)),
                  ),
              ]),
          ],
          const Divider(height: 24),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: Text('Más opciones', style: display(17)),
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Desactivar comentarios'),
                value: _commentsOff,
                onChanged: (v) => setState(() => _commentsOff = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Ocultar me gusta'),
                subtitle: const Text('Solo tú verás cuántos tiene'),
                value: _hideLikes,
                onChanged: (v) => setState(() => _hideLikes = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Ocultar veces compartido'),
                subtitle: const Text('Solo tú verás cuántas veces se compartió'),
                value: _hideShares,
                onChanged: (v) => setState(() => _hideShares = v),
              ),
            ],
          ),
          const Divider(height: 24),
          const Text('Usa solo música tuya o libre de derechos: canciones de artistas, aunque suenen de fondo, no. '
              'Subir contenido ajeno puede retirar el video, dejarte sin LIVE 90 días y suspender tu cuenta.',
              style: TextStyle(color: muted, fontSize: 12)),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ),
        ]),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              // El backend exige esta declaración (rightsConfirmed); se marca de forma consciente, nunca por defecto.
              CheckboxListTile(
                value: _rights,
                onChanged: (v) => setState(() => _rights = v ?? false),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('El video y su música son míos o tengo permiso, y cumple las normas', style: TextStyle(fontSize: 13)),
              ),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: fucsia, foregroundColor: ink, minimumSize: const Size.fromHeight(50)),
                onPressed: !_rights || _publishing || (_categories.isNotEmpty && _category == null) ? null : _publish,
                child: _publishing
                    ? ValueListenableBuilder(
                        valueListenable: _status,
                        builder: (_, s, _) => Text(s.$2 == 1 ? 'Publicando…' : s.$1),
                      )
                    : const Text('Publicar'),
              ),
            ]),
          ),
        ),
      );
}

const maxShortProducts = 3; // igual que el backend

/// Elegir productos activos de mi tienda para etiquetar en un short. Devuelve la selección en orden.
class _ProductPicker extends StatefulWidget {
  const _ProductPicker({required this.selected});
  final List<Json> selected;
  @override
  State<_ProductPicker> createState() => _ProductPickerState();
}

class _ProductPickerState extends State<_ProductPicker> with Busy {
  List<Json> _all = [];
  late final List<Json> _picked = [...widget.selected];

  @override
  void initState() {
    super.initState();
    run(() async => _all = ((await api.request('GET', '/products/mine')) as List).cast<Json>().where((p) => p['status'] == 'ACTIVE').toList());
  }

  bool _isPicked(Json p) => _picked.any((x) => x['id'] == p['id']);

  void _toggle(Json p) => setState(() {
        if (_isPicked(p)) {
          _picked.removeWhere((x) => x['id'] == p['id']);
        } else if (_picked.length < maxShortProducts) {
          _picked.add(p);
        }
      });

  @override
  Widget build(BuildContext context) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.7,
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
              child: Row(children: [
                Expanded(child: Text('Etiquetar productos', style: display(18))),
                Text('${_picked.length}/$maxShortProducts', style: const TextStyle(color: muted)),
              ]),
            ),
            Expanded(
              child: loading
                  ? const Center(child: VentigoLoader())
                  : _all.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(error ?? 'No tienes productos activos en tu tienda', textAlign: TextAlign.center, style: const TextStyle(color: muted)),
                          ),
                        )
                      : ListView(children: [
                          for (final p in _all)
                            CheckboxListTile(
                              value: _isPicked(p),
                              onChanged: _isPicked(p) || _picked.length < maxShortProducts ? (_) => _toggle(p) : null,
                              secondary: productImage(p, w: 44, h: 44, radius: 8, decodeWidth: 44),
                              title: Text('${p['title']}', maxLines: 1, overflow: TextOverflow.ellipsis),
                              subtitle: Text('${soles(p['price'])} · ${p['stock'] ?? 0} en stock'),
                            ),
                        ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
              child: FilledButton(onPressed: () => Navigator.pop(context, _picked), child: const Text('Listo')),
            ),
          ]),
        ),
      );
}

/// Shorts uno tras otro (deslizar hacia arriba) a partir de una lista ya cargada: vitrina, perfil o Explorar.
class VideoFeed extends StatefulWidget {
  const VideoFeed({super.key, required this.videos, this.initialIndex = 0});
  final List<Json> videos;
  final int initialIndex;
  @override
  State<VideoFeed> createState() => _VideoFeedState();
}

class _VideoFeedState extends State<VideoFeed> {
  late final _pages = PageController(initialPage: widget.initialIndex);
  late int _current = widget.initialIndex;

  @override
  void initState() {
    super.initState();
    _preloadNext();
  }

  // El siguiente se baja antes de que deslicen.
  void _preloadNext() {
    final next = widget.videos.elementAtOrNull(_current + 1);
    final url = next?['playbackUrl'] as String?;
    if (url != null && ((next!['durationSeconds'] as int?) ?? 0) <= _preloadSeconds) videoFile(videoSrc(url), download: true).ignore();
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PageView.builder(
        controller: _pages,
        scrollDirection: Axis.vertical,
        itemCount: widget.videos.length,
        onPageChanged: (i) {
          setState(() => _current = i);
          _preloadNext();
        },
        itemBuilder: (_, i) => VideoPage(key: ValueKey(widget.videos[i]['id']), video: widget.videos[i], active: i == _current),
      );
}

/// El video a 720p: tope de 1280 por lado, así vale en vertical y horizontal. Lo que no es de Cloudinary queda igual.
String videoSrc(String url) => url.replaceFirstMapped(RegExp(r'(/video/upload/q_auto(,vc_auto)?)/'), (m) => '${m[1]},w_1280,h_1280,c_limit/');

/// Videos guardados en el celular para no volver a bajarlos: los últimos 50, hasta 7 días.
final _videos = CacheManager(Config('videos', stalePeriod: const Duration(days: 7), maxNrOfCacheObjects: 50));

/// El archivo guardado de [url], o null. Con [download] lo baja si falta. Sin almacenamiento, se ve en directo.
@visibleForTesting
Future<File?> Function(String url, {required bool download}) videoFile = (url, {required download}) async {
  try {
    return download ? await _videos.getSingleFile(url) : (await _videos.getFileFromCache(url))?.file;
  } catch (_) {
    return null;
  }
};

/// Los más largos no se bajan por adelantado: gastarían datos en algo que quizá no se vea.
const _preloadSeconds = 90;

/// Un short: el video en una tarjeta y debajo autor, descripción y acciones en fila.
/// Con [actions] en false (revisión de moderación) es solo el video con el autor encima.
class VideoPage extends StatefulWidget {
  const VideoPage({super.key, required this.video, required this.active, this.actions = true});
  final Json video;
  final bool active, actions;
  @override
  State<VideoPage> createState() => _VideoPageState();
}

class _VideoPageState extends State<VideoPage> {
  VideoPlayerController? _c;
  late bool _liked = widget.video['likedByMe'] == true;
  late int? _likes = widget.video['likeCount'] as int?; // null = el autor lo ocultó
  late int _comments = (widget.video['commentCount'] as int?) ?? 0;
  late int? _shares = widget.video['shareCount'] as int?; // null = el autor lo ocultó
  bool _viewSent = false;
  bool _visible = true, _resume = false;

  @override
  void initState() {
    super.initState();
    if (widget.active) _start();
  }

  // Flutter apaga TickerMode cuando otra pantalla tapa esta (perfil, tienda): sin esto el audio sigue.
  // Las hojas (comentarios, separar) no la tapan y el video continúa.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = TickerMode.valuesOf(context).enabled;
    if (visible == _visible) return;
    _visible = visible;
    if (!visible) {
      _resume = _c?.value.isPlaying ?? false; // si la persona lo pausó, sigue en pausa al volver
      _c?.pause();
    } else if (_resume) {
      _c?.play();
    }
  }

  @override
  void didUpdateWidget(VideoPage old) {
    super.didUpdateWidget(old);
    if (widget.active && _c == null) _start();
    if (!widget.active) _stop();
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  int _turn = 0; // cada arranque o parada deja sin efecto el anterior que aún esperaba

  Future<void> _start() async {
    final url = widget.video['playbackUrl'] as String?;
    if (url == null) return;
    final turn = ++_turn;
    final src = videoSrc(url);
    final file = await videoFile(src, download: false);
    if (!mounted || turn != _turn) return;
    final c = _c = file != null ? VideoPlayerController.file(file) : VideoPlayerController.networkUrl(Uri.parse(src));
    try {
      await c.initialize();
    } catch (_) {
      return; // queda la portada; el error de red no rompe el feed
    }
    if (!mounted || _c != c) return c.dispose();
    await c.setLooping(true);
    if (_visible) {
      await c.play();
    } else {
      _resume = true;
    }
    setState(() {});
    // Vista tras 2 s reproduciendo (no al pasar de largo). El backend la cuenta una vez por día.
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted && _c == c && c.value.isPlaying && !_viewSent && api.user.value != null) {
        _viewSent = true;
        api.request('POST', '/videos/${widget.video['id']}/view').ignore();
      }
    });
  }

  void _stop() {
    _turn++;
    _c?.dispose();
    _c = null;
  }

  Future<void> _toggleLike() async {
    final on = !_liked;
    final before = _likes;
    setState(() {
      _liked = on;
      if (before != null) _likes = before + (on ? 1 : -1);
    });
    try {
      final r = await api.request(on ? 'POST' : 'DELETE', '/videos/${widget.video['id']}/like') as Json;
      if (mounted) setState(() => _likes = r['likeCount'] as int?);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _liked = !on;
        _likes = before;
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorText(e))));
    }
  }

  Future<void> _openComments() async {
    final n = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      builder: (_) => CommentsSheet(
          videoId: widget.video['id'] as String,
          ownerId: (widget.video['owner'] as Json)['id'] as String,
          sells: ((widget.video['products'] as List?) ?? const []).isNotEmpty),
    );
    if (n != null && mounted) setState(() => _comments = n);
  }

  Future<void> _share() async {
    final owner = widget.video['owner'] as Json;
    await SharePlus.instance.share(ShareParams(text: 'Mira este short de @${owner['username']} en Ventigo: ${videoLink('${widget.video['id']}')}'));
    try {
      final r = await api.request('POST', '/videos/${widget.video['id']}/share', auth: api.user.value != null) as Json;
      if (mounted) setState(() => _shares = r['shareCount'] as int?);
    } catch (_) {} // el conteo no debe estorbar al compartir
  }

  void _more() => showModalBottomSheet<void>(
        context: context,
        builder: (c) => SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(
              leading: const Icon(Icons.person_outline_rounded),
              title: const Text('Ver perfil'),
              onTap: () {
                Navigator.pop(c);
                openProfile(context, (widget.video['owner'] as Json)['username'] as String);
              },
            ),
            if (api.user.value != null)
              ListTile(
                leading: const Icon(Icons.flag_outlined, color: danger),
                title: const Text('Denunciar', style: TextStyle(color: danger)),
                onTap: () {
                  Navigator.pop(c);
                  showReportSheet(context, widget.video['id'] as String);
                },
              ),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final v = widget.video, owner = v['owner'] as Json, c = _c;
    final thumb = v['thumbnailUrl'] as String?;
    final caption = v['caption'] as String?;
    final products = ((v['products'] as List?) ?? const []).cast<Json>();
    final player = GestureDetector(
      onTap: () {
        if (c == null || !c.value.isInitialized) return;
        c.value.isPlaying ? c.pause() : c.play();
        setState(() {});
      },
      onDoubleTap: api.user.value == null || _liked ? null : _toggleLike,
      child: Stack(fit: StackFit.expand, children: [
        const ColoredBox(color: Colors.black),
        if (c != null && c.value.isInitialized)
          FittedBox(fit: BoxFit.cover, clipBehavior: Clip.hardEdge, child: SizedBox(width: c.value.size.width, height: c.value.size.height, child: VideoPlayer(c)))
        else if (thumb != null)
          netImage(thumb, fit: BoxFit.cover),
        if (c != null && c.value.isInitialized && !c.value.isPlaying)
          const Center(child: Icon(Icons.play_arrow_rounded, size: 80, color: Colors.white70, semanticLabel: 'En pausa')),
      ]),
    );
    if (!widget.actions) {
      const shadow = [Shadow(blurRadius: 8, color: Colors.black54)];
      return Stack(fit: StackFit.expand, children: [
        player,
        Positioned(
          left: 14,
          right: 14,
          bottom: 16,
          child: Text('@${owner['username']}${caption?.isNotEmpty ?? false ? '\n$caption' : ''}',
              maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700, shadows: shadow)),
        ),
      ]);
    }
    Widget pill(IconData icon, String label, VoidCallback onTap, {Color color = ink, required String tooltip}) => Semantics(
          button: true,
          label: tooltip,
          excludeSemantics: true,
          child: InkWell(
            borderRadius: BorderRadius.circular(999),
            onTap: onTap,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(999), border: Border.all(color: line, width: 1.5)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(icon, size: 20, color: color),
                if (label.isNotEmpty) ...[const SizedBox(width: 6), Text(label, style: const TextStyle(fontWeight: FontWeight.w700))],
              ]),
            ),
          ),
        );
    void profile() => openProfile(context, owner['username'] as String);
    return Column(children: [
      Expanded(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: ClipRRect(borderRadius: card, child: player))),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          InkWell(
            onTap: profile,
            borderRadius: BorderRadius.circular(12),
            child: Row(children: [
              Avatar(user: owner, size: 38),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('@${owner['username']}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                  Text('${compact(v['viewCount'])} vistas', style: const TextStyle(color: muted, fontSize: 12)),
                ]),
              ),
            ]),
          ),
          if (v['adLabel'] != null)
            Container(
              margin: const EdgeInsets.only(top: 6),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(999)),
              child: Text('${v['adLabel']}', style: const TextStyle(color: ink, fontSize: 11, fontWeight: FontWeight.w800)),
            ),
          if (caption?.isNotEmpty ?? false) ...[
            const SizedBox(height: 8),
            Text(caption!, maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, height: 1.35)),
          ],
          if (v['featured'] case final Json top when v['commentsOff'] != true)
            InkWell(
              onTap: _openComments,
              child: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text('Opinión destacada: «${top['body']}»', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, color: muted)),
              ),
            ),
          if (products.isNotEmpty) ...[
            const SizedBox(height: 10),
            SizedBox(
              height: 64,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: products.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (_, i) => _ShortProduct(product: products[i], wide: products.length == 1),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Wrap(spacing: 8, children: [
            pill(_liked ? Icons.favorite_rounded : Icons.favorite_border_rounded, _likes == null ? '' : compact(_likes), () => withAccount(context, 'para dar me gusta', _toggleLike),
                color: _liked ? fucsiaDark : ink, tooltip: '${_liked ? 'Quitar me gusta' : 'Me gusta'}${_likes == null ? '' : ', $_likes'}'),
            if (v['commentsOff'] != true) pill(Icons.mode_comment_outlined, compact(_comments), _openComments, tooltip: 'Opiniones, $_comments'),
            pill(Icons.share_outlined, _shares == null ? '' : compact(_shares), _share, tooltip: 'Compartir${_shares == null ? '' : ', $_shares veces'}'),
            MarkButtons(
              key: ValueKey(v['id']),
              target: 'video',
              id: v['id'] as String,
              kinds: const ['dislike', 'save'],
              liked: _liked,
              // «No me gusta» quita mi me gusta.
              onChanged: (m) {
                if (_liked && m['liked'] == false) {
                  setState(() {
                    _liked = false;
                    if (_likes != null) _likes = _likes! - 1;
                  });
                }
              },
            ),
            pill(Icons.more_horiz_rounded, '', _more, tooltip: 'Más opciones'),
          ]),
        ]),
      ),
    ]);
  }
}


/// Producto etiquetado en un short: foto, nombre, precio y Separar (abre la hoja de tallas).
class _ShortProduct extends StatelessWidget {
  const _ShortProduct({required this.product, required this.wide});
  final Json product;
  final bool wide; // uno solo: ocupa todo el ancho
  @override
  Widget build(BuildContext context) {
    final p = product, soldOut = (p['stock'] as int? ?? 0) == 0;
    void open() => withAccount(context, 'para separar', () => showHoldSheet(context, p));
    return Semantics(
      button: true,
      label: '${p['title']}, ${soles(p['price'])}${soldOut ? ', agotado' : ''}. Separar',
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: soldOut ? null : open,
        child: Container(
          width: wide ? MediaQuery.sizeOf(context).width - 32 : 250,
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), border: Border.all(color: line, width: 1.5)),
          child: Row(children: [
            productImage(p, w: 46, h: 46, radius: 10, decodeWidth: 46),
            const SizedBox(width: 10),
            Expanded(
              child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${p['title']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                Text(soldOut ? 'Agotado' : soles(p['price']), style: soldOut ? const TextStyle(color: muted, fontSize: 13) : display(14)),
              ]),
            ),
            const SizedBox(width: 6),
            FilledButton(
              style: FilledButton.styleFrom(
                  backgroundColor: fucsia, foregroundColor: ink, minimumSize: const Size(0, 36), padding: const EdgeInsets.symmetric(horizontal: 12)),
              onPressed: soldOut ? null : open,
              child: const Text('Separar'),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Comentarios de un video. Devuelve el total al cerrar para actualizar el contador.
class CommentsSheet extends StatefulWidget {
  const CommentsSheet({super.key, required this.videoId, required this.ownerId, this.focus, this.sells = false});
  final String videoId, ownerId;
  final bool sells; // el video tiene productos: se puede decir de qué trata la opinión
  final String? focus; // comentario señalado: su hilo sale primero, abierto y marcado
  @override
  State<CommentsSheet> createState() => _CommentsSheetState();
}

class _CommentsSheetState extends State<CommentsSheet> with Busy {
  final _text = TextEditingController();
  List<Json> _items = [];
  int? _count;
  Json? _to; // comentario que se está respondiendo; null: comentario general
  String _view = 'sort=top';
  String? _topic;
  static const _views = {'sort=top': 'Más apoyadas', 'sort=recent': 'Recientes', 'sort=top&buyers=1': 'Compraron'};
  static const _topics = {'PRODUCT': 'Producto', 'SERVICE': 'Atención', 'SHIPPING': 'Envío'};
  final _open = <Object?>{}; // hilos con todas las respuestas a la vista

  List<Json> _replies(Json c) => ((c['replies'] as List?) ?? const []).cast<Json>();
  int get _total => _items.fold(0, (n, c) => n + 1 + _replies(c).length);

  StreamSubscription<String>? _pushed;
  AppLifecycleListener? _resumed; // con la app en segundo plano el aviso no llega aquí

  Future<List<Json>> _fetch([String? view]) async =>
      (((await api.request('GET', '/videos/${widget.videoId}/comments?${view ?? _view}${widget.focus == null ? '' : '&focus=${widget.focus}'}')) as Json)['items'] as List).cast<Json>();

  // El total no cambia al filtrar: «Compraron» es solo una vista.
  Future<void> _show(String view) => run(() async {
        final items = await _fetch(view);
        _items = items;
        _view = view;
      });

  Future<void> _like(Json c) => run(() async {
        final r = await api.request(c['likedByMe'] == true ? 'DELETE' : 'POST', '/videos/comments/${c['id']}/like') as Json;
        c['likedByMe'] = r['liked'];
        c['likeCount'] = r['likeCount'];
      });

  Future<void> _refresh() async {
    try {
      final items = await _fetch();
      if (!mounted) return;
      setState(() {
        _items = items;
        if (!_view.contains('buyers')) _count = _total;
      });
    } catch (_) {} // sin red quedan los que ya estaban
  }

  @override
  void initState() {
    super.initState();
    run(() async {
      _items = await _fetch();
      if (widget.focus != null && _items.isNotEmpty) _open.add(_items.first['id']);
    });
    _pushed = commentEvents.stream.where((id) => id == widget.videoId).listen((_) => _refresh());
    _resumed = AppLifecycleListener(onResume: _refresh);
  }

  @override
  void dispose() {
    _pushed?.cancel();
    _resumed?.dispose();
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() => run(() async {
        final body = _text.text.trim();
        if (body.isEmpty) return;
        final c = await api.request('POST', '/videos/${widget.videoId}/comments',
            body: {'body': body, if (_to != null) 'replyToId': _to!['id'] else if (_topic != null) 'topic': _topic}) as Json;
        _text.clear();
        _to = null;
        _topic = null;
        if (c['parentId'] case final String parent) {
          final root = _items.firstWhere((x) => x['id'] == parent);
          root['replies'] = [..._replies(root), c];
          _open.add(parent);
        } else {
          _items.insert(0, c);
        }
        _count = _view.contains('buyers') ? (_count ?? 0) + 1 : _total;
      });

  Future<void> _remove(Json c) => run(() async {
        await api.request('DELETE', '/videos/comments/${c['id']}');
        _items.remove(c);
        for (final root in _items) {
          root['replies'] = _replies(root).where((r) => r['id'] != c['id']).toList();
        }
        if (_to?['id'] == c['id']) _to = null;
        if (!_view.contains('buyers')) _count = _total;
      });

  Widget _badge(String label) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(6), border: Border.all(color: fucsiaDark, width: 1.5)),
        child: Text(label, style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: fucsiaDark)),
      );

  Widget _comment(Json c, {bool reply = false}) {
    final me = api.user.value?['id'];
    final user = c['user'] as Json;
    return ListTile(
      tileColor: c['id'] == widget.focus ? line : null,
      contentPadding: EdgeInsets.only(left: reply ? 56 : 16, right: 8),
      leading: Avatar(user: user, size: reply ? 28 : 36),
      title: Wrap(spacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
        Text('@${user['username']}', style: const TextStyle(fontSize: 13, color: muted)),
        if (c['seller'] == true) _badge('VENDEDORA'),
        if (c['bought'] == true) _badge('COMPRÓ'),
        if (_topics[c['topic']] case final String topic) Text('· $topic', style: const TextStyle(fontSize: 12, color: muted)),
      ]),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${c['replyTo'] != null ? '@${c['replyTo']} ' : ''}${c['body']}', style: const TextStyle(color: ink, fontSize: 15)),
        Row(mainAxisSize: MainAxisSize.min, children: [
          Semantics(
            button: true,
            selected: c['likedByMe'] == true,
            label: 'Me gusta, ${c['likeCount'] ?? 0}',
            excludeSemantics: true,
            child: TextButton.icon(
              style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(48, 32), alignment: Alignment.centerLeft, foregroundColor: c['likedByMe'] == true ? fucsiaDark : muted),
              onPressed: loading ? null : () => withAccount(context, 'para dar me gusta', () => _like(c)),
              icon: Icon(c['likedByMe'] == true ? Icons.favorite_rounded : Icons.favorite_border_rounded, size: 16),
              label: Text('${c['likeCount'] ?? 0}'),
            ),
          ),
          if (me != null)
            TextButton(
              style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 12), minimumSize: const Size(64, 32)),
              onPressed: () => setState(() => _to = c),
              child: const Text('Responder'),
            ),
        ]),
      ]),
      trailing: user['id'] == me || widget.ownerId == me
          ? IconButton(tooltip: 'Borrar comentario', icon: const Icon(Icons.delete_outline), onPressed: loading ? null : () => _remove(c))
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.pop(context, _count);
      },
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.7,
          child: Column(children: [
            Text('Opiniones', style: display(20)),
            Wrap(spacing: 8, children: [
              for (final MapEntry(:key, :value) in _views.entries)
                ChoiceChip(label: Text(value), selected: _view == key, showCheckmark: false, onSelected: (_) => _show(key)),
            ]),
            errorLine(context),
            Expanded(
              child: _items.isEmpty && !loading
                  ? Center(child: Text(_view.contains('buyers') ? 'Todavía no opina nadie que haya comprado' : 'Sé la primera persona en opinar', style: const TextStyle(color: muted)))
                  : ListView(children: [
                      for (final c in _items) ...[
                        _comment(c),
                        for (final r in _open.contains(c['id']) ? _replies(c) : _replies(c).take(1)) _comment(r, reply: true),
                        if (!_open.contains(c['id']) && _replies(c).length > 1)
                          Align(
                            alignment: Alignment.centerLeft,
                            child: Padding(
                              padding: const EdgeInsets.only(left: 56),
                              child: TextButton(onPressed: () => setState(() => _open.add(c['id'])), child: Text('Ver ${_replies(c).length - 1} respuestas más')),
                            ),
                          ),
                      ],
                    ]),
            ),
            if (_to != null)
              Padding(
                padding: const EdgeInsets.only(left: 16, right: 8),
                child: Row(children: [
                  Expanded(child: Text('Respondiendo a @${(_to!['user'] as Json)['username']}', style: const TextStyle(color: muted, fontSize: 13))),
                  IconButton(tooltip: 'Cancelar respuesta', onPressed: () => setState(() => _to = null), icon: const Icon(Icons.close, size: 18)),
                ]),
              ),
            if (api.user.value != null && _to == null && widget.sells)
              Wrap(spacing: 8, children: [
                for (final MapEntry(:key, :value) in _topics.entries)
                  ChoiceChip(label: Text(value), selected: _topic == key, showCheckmark: false, onSelected: (on) => setState(() => _topic = on ? key : null)),
              ]),
            if (api.user.value != null)
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 6, 16, 0),
                child: Text('Aquí tu opinión no se censura. Eso sí: sin insultos, sin amenazas y sin odio.', style: TextStyle(fontSize: 12, color: muted)),
              ),
            if (api.user.value != null)
              SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
                  child: Row(children: [
                    Expanded(child: TextField(controller: _text, maxLength: 500, decoration: InputDecoration(hintText: _to == null ? 'Escribe tu opinión' : 'Escribe tu respuesta', counterText: '', isDense: true))),
                    IconButton(tooltip: 'Enviar', onPressed: loading ? null : _send, icon: const Icon(Icons.send)),
                  ]),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

void openProfile(BuildContext context, String username) {
  if (username == api.user.value?['username']) return; // el propio perfil está en su pestaña
  Navigator.of(context).push(MaterialPageRoute(builder: (_) => ProfileScreen(username: username)));
}

void openVideos(BuildContext context, List<Json> videos, int index) => Navigator.of(context).push(MaterialPageRoute(
    builder: (_) => Scaffold(appBar: AppBar(), body: SafeArea(top: false, child: VideoFeed(videos: videos, initialIndex: index)))));

/// Un short abierto desde su enlace (`tapza://open/v/<id>`).
class ShortScreen extends StatefulWidget {
  const ShortScreen({super.key, required this.id, this.commentId});
  final String id;
  final String? commentId; // desde un aviso: se abren los comentarios en ese
  @override
  State<ShortScreen> createState() => _ShortScreenState();
}

class _ShortScreenState extends State<ShortScreen> with Busy {
  Json? _video;

  @override
  void initState() {
    super.initState();
    run(() async => _video = await api.request('GET', '/videos/${Uri.encodeComponent(widget.id)}') as Json).then((_) {
      final v = _video, comment = widget.commentId;
      if (v == null || comment == null || !mounted) return;
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (_) => CommentsSheet(videoId: widget.id, ownerId: (v['owner'] as Json)['id'] as String, focus: comment, sells: ((v['products'] as List?) ?? const []).isNotEmpty),
      );
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(),
        body: SafeArea(
          top: false,
          child: _video != null
              ? VideoFeed(videos: [_video!])
              : Center(
                  child: loading
                      ? const VentigoLoader()
                      : Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(error ?? 'Este short no está disponible', textAlign: TextAlign.center, style: const TextStyle(color: muted)),
                        ),
                ),
        ),
      );
}

/// Grilla de 3 columnas pegadas con el número de vistas.
class VideoGrid extends StatelessWidget {
  const VideoGrid({super.key, required this.videos, this.badge, this.onLongPress, this.sliver = false});
  final bool sliver;
  final List<Json> videos;
  final Widget? Function(Json v)? badge;
  final void Function(Json v)? onLongPress;

  static const _grid = SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, childAspectRatio: 3 / 4, crossAxisSpacing: 2, mainAxisSpacing: 2);

  @override
  Widget build(BuildContext context) => sliver
      ? SliverGrid.builder(gridDelegate: _grid, itemCount: videos.length, itemBuilder: _tile)
      : GridView.builder(shrinkWrap: true, padding: EdgeInsets.zero, physics: const NeverScrollableScrollPhysics(), gridDelegate: _grid, itemCount: videos.length, itemBuilder: _tile);

  Widget _tile(BuildContext context, int i) {
      final v = videos[i];
      return Semantics(
        button: true,
        label: 'Video: ${v['caption'] ?? 'sin descripción'}, ${v['viewCount'] ?? 0} vistas',
        excludeSemantics: true,
        child: InkWell(
          onTap: () => openVideos(context, videos, i),
          onLongPress: onLongPress == null ? null : () => onLongPress!(v),
          child: Stack(fit: StackFit.expand, children: [
            _thumb(v, MediaQuery.sizeOf(context).width / 3), // cuadrícula de 3
            const Align(alignment: Alignment.topRight, child: Padding(padding: EdgeInsets.all(6), child: Icon(Icons.slow_motion_video_rounded, size: 18, color: Colors.white, shadows: [Shadow(blurRadius: 4)]))),
            if (badge?.call(v) case final b?) Positioned(left: 4, top: 4, child: b),
            Positioned(
              left: 6,
              bottom: 5,
              child: Row(children: [
                const Icon(Icons.visibility_outlined, size: 16, color: Colors.white, shadows: [Shadow(blurRadius: 4)]),
                const SizedBox(width: 3),
                Text(compact(v['viewCount']), style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600, shadows: [Shadow(blurRadius: 4)])),
              ]),
            ),
          ]),
        ),
      );
  }

}

/// 1234 → "1.2 mil", 4600000 → "4.6 mill.".
String compact(Object? n) {
  final v = (n as num?) ?? 0;
  String f(num x) => x.toStringAsFixed(x < 10 ? 1 : 0).replaceAll(RegExp(r'\.0$'), '');
  if (v >= 1000000) return '${f(v / 1000000)} mill.';
  if (v >= 1000) return '${f(v / 1000)} mil';
  return '$v';
}

/// Etiqueta de un LIVE. Canal: sin tienda y con más de 30 minutos al aire.
String liveTag(Json live, DateTime now) {
  if (live['store'] != null) return 'Tienda';
  final start = DateTime.tryParse('${live['startedAt']}');
  final min = start == null ? 0 : now.difference(start).inMinutes;
  if (min <= 30) return '';
  return 'Canal · ${min < 60 ? '$min min' : '${min ~/ 60} h ${min % 60} min'}';
}

class ExploreScreen extends StatefulWidget {
  const ExploreScreen({super.key});
  @override
  State<ExploreScreen> createState() => _ExploreScreenState();
}

class _ExploreScreenState extends State<ExploreScreen> {
  final _q = TextEditingController();
  final _scroll = ScrollController();
  List<Json> _videos = [], _users = [], _promoted = []; // _videos: resultados o «Más shorts»
  List<Json> _lives = [];
  List<Json>? _categories;
  final List<(String, List<Json>)> _rows = []; // categoría y sus shorts
  final _seen = <Object?>{}; // para no repetir en «Más shorts» lo que ya salió en una fila
  String? _cursor, _error;
  int _at = 0, _turn = 0; // categoría que toca pedir; _turn descarta respuestas viejas
  bool _loading = true, _searching = false, _done = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_fill);
    _load();
  }

  @override
  void dispose() {
    _scroll.dispose();
    _q.dispose();
    super.dispose();
  }

  /// Desde cero: al abrir, al buscar y al deslizar para actualizar.
  Future<void> _load() async {
    final turn = ++_turn;
    final q = _q.text.trim();
    setState(() {
      _loading = true;
      _error = null;
      _searching = q.length >= 2;
      _videos = [];
      _users = [];
      _promoted = [];
      _lives = [];
      _categories = null;
      _rows.clear();
      _seen.clear();
      _cursor = null;
      _at = 0;
      _done = false;
    });
    try {
      if (_searching) {
        final r = await api.request('GET', '/search?q=${Uri.encodeQueryComponent(q)}') as Json;
        if (turn != _turn || !mounted) return;
        _videos = (r['videos'] as List).cast<Json>();
        _users = (r['users'] as List).cast<Json>();
        _promoted = ((r['promoted'] ?? []) as List).cast<Json>();
        _done = true;
      } else {
        final lives = (await api.request('GET', '/lives') as List).cast<Json>();
        if (turn != _turn || !mounted) return;
        _lives = lives;
      }
    } catch (e) {
      if (turn != _turn || !mounted) return;
      _error = errorText(e);
    }
    setState(() => _loading = false);
    _fill();
  }

  /// Pide más mientras falte contenido por debajo de lo que se ve.
  void _fill() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_loading && !_done && _error == null && _scroll.hasClients && _scroll.position.extentAfter < 600) _next();
      });

  // Primero una fila por categoría y después todos los demás shorts, sin fin.
  Future<void> _next() async {
    final turn = _turn;
    setState(() => _loading = true);
    try {
      final categories = _categories ??= await fetchCategories();
      if (turn != _turn || !mounted) return;
      if (_at < categories.length) {
        // ponytail: una consulta por categoría, de 3 en 3 (igual que la web); si pesa, un endpoint que las junte.
        final group = categories.skip(_at).take(3).toList();
        final found = await Future.wait([for (final c in group) api.request('GET', '/explore?categoryId=${c['id']}')]);
        if (turn != _turn || !mounted) return;
        _at += group.length;
        for (var i = 0; i < group.length; i++) {
          final items = ((found[i] as Json)['items'] as List).cast<Json>();
          _seen.addAll(items.map((v) => v['id']));
          if (items.isNotEmpty) _rows.add(('${group[i]['name']}', items));
        }
      } else {
        final r = await api.request('GET', '/explore${_cursor == null ? '' : '?cursor=$_cursor'}') as Json;
        if (turn != _turn || !mounted) return;
        _videos.addAll((r['items'] as List).cast<Json>().where((v) => _seen.add(v['id'])));
        _cursor = r['nextCursor'] as String?;
        _done = _cursor == null;
      }
    } catch (e) {
      if (turn != _turn || !mounted) return;
      _error = errorText(e);
    }
    setState(() => _loading = false);
    _fill();
  }

  void _retry() {
    if (_searching || _categories == null && _lives.isEmpty) {
      _load();
    } else {
      setState(() => _error = null);
      _fill();
    }
  }

  Widget _title(String text) => Padding(padding: const EdgeInsets.fromLTRB(16, 16, 16, 8), child: Text(text, style: display(18)));

  /// Fila que se desliza de lado.
  Widget _strip(double height, int count, Widget Function(int i) item) => SizedBox(
        height: height,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          itemCount: count,
          separatorBuilder: (_, _) => const SizedBox(width: 10),
          itemBuilder: (_, i) => item(i),
        ),
      );

  Widget _live(Json l) {
    final host = l['host'] as Json;
    final who = '${(l['store'] as Json?)?['name'] ?? host['displayName'] ?? '@${host['username']}'}';
    final tag = liveTag(l, DateTime.now());
    final thumb = l['thumbnailUrl'] as String?;
    const empty = ColoredBox(color: ink, child: Icon(Icons.sensors, color: Colors.white54, size: 40));
    return SizedBox(
      width: 250,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => openLive(context, l['id'] as String),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: AspectRatio(
              aspectRatio: 16 / 9,
              child: Stack(fit: StackFit.expand, children: [
                thumb == null ? empty : netImage(thumb, decodeWidth: 250, fit: BoxFit.cover, fallback: empty, loading: empty),
                const Positioned(left: 8, top: 8, child: LiveBadge()),
                if (tag.isNotEmpty)
                  Positioned(
                    left: 8,
                    bottom: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(color: ink.withValues(alpha: .82), borderRadius: BorderRadius.circular(6)),
                      child: Text(tag, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
                    ),
                  ),
              ]),
            ),
          ),
          const SizedBox(height: 8),
          Row(children: [
            Avatar(user: host, size: 32),
            const SizedBox(width: 8),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${l['title']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                Text(who, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: muted, fontSize: 13)),
              ]),
            ),
          ]),
        ]),
      ),
    );
  }

  Widget _short(List<Json> videos, int i) => SizedBox(
        width: 130,
        child: Semantics(
          button: true,
          label: 'Video: ${videos[i]['caption'] ?? 'sin descripción'}, ${videos[i]['viewCount'] ?? 0} vistas',
          excludeSemantics: true,
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => openVideos(context, videos, i),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: Stack(fit: StackFit.expand, children: [
                _thumb(videos[i], 130),
                Positioned(
                  left: 8,
                  bottom: 6,
                  child: Text('${compact(videos[i]['viewCount'])} vistas',
                      style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700, shadows: [Shadow(blurRadius: 4)])),
                ),
              ]),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: TextField(
            controller: _q,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _load(),
            decoration: InputDecoration(
              hintText: 'Buscar personas, shorts o #etiquetas',
              prefixIcon: const Icon(Icons.search_rounded),
              isDense: true,
              fillColor: line,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(999), borderSide: BorderSide.none),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(999), borderSide: BorderSide.none),
              focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(999), borderSide: const BorderSide(color: ink)),
              suffixIcon: _q.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Limpiar',
                      icon: const Icon(Icons.close),
                      onPressed: () {
                        _q.clear();
                        _load();
                      }),
            ),
          ),
        ),
        body: RefreshIndicator(
          onRefresh: _load,
          child: CustomScrollView(controller: _scroll, physics: const AlwaysScrollableScrollPhysics(), slivers: [
            SliverList.list(children: [
              if (_lives.isNotEmpty) ...[_title('En vivo'), _strip(195, _lives.length, (i) => _live(_lives[i]))],
              for (final (name, videos) in _rows) ...[_title(name), _strip(208, videos.length, (i) => _short(videos, i))],
            for (final p in _promoted)
              ListTile(
                leading: productImage(p, w: 44, h: 52, radius: 10),
                title: Text('${p['title']}'),
                subtitle: Text('Promocionado · ${soles(p['price'])} · ${(p['store'] as Json)['name']}'),
                onTap: () async {
                  try {
                    final full = await api.request('GET', '/products/${p['id']}') as Json;
                    if (context.mounted) await showHoldSheet(context, full);
                  } catch (e) {
                    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorText(e))));
                  }
                },
              ),
            for (final u in _users)
              ListTile(
                leading: Avatar(user: u, size: 44),
                title: Text('${u['displayName']}'),
                subtitle: Text('@${u['username']}'),
                onTap: () => openProfile(context, u['username'] as String),
              ),
              if (!_searching && _videos.isNotEmpty) _title('Más shorts'),
            ]),
            VideoGrid(videos: _videos, sliver: true),
            SliverToBoxAdapter(
              child: _error != null
                  ? ListTile(title: Text(_error!), trailing: TextButton(onPressed: _retry, child: const Text('Reintentar')))
                  : _loading
                      ? const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
                      : _done && _videos.isEmpty && _users.isEmpty && _rows.isEmpty
                          ? Padding(padding: const EdgeInsets.all(32), child: Text(_searching ? 'Sin resultados' : 'Aún no hay tendencias', textAlign: TextAlign.center))
                          : SizedBox(height: 24 + MediaQuery.paddingOf(context).bottom),
            ),
          ]),
        ),
      );
}

/// Perfil de otra persona: seguir, silenciar, bloquear y sus videos.
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key, required this.username});
  final String username;
  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> with Busy {
  Json? _p;
  List<Json> _videos = [];
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() => run(() async {
        final u = Uri.encodeComponent(widget.username);
        final r = await Future.wait([api.request('GET', '/users/$u'), api.request('GET', '/users/$u/videos')]);
        _p = r[0] as Json;
        _videos = ((r[1] as Json)['items'] as List).cast<Json>();
      });

  Future<void> _follow() => run(() async {
        final on = _p!['isFollowing'] != true;
        await api.request(on ? 'POST' : 'DELETE', '/users/${_p!['id']}/follow');
        await _load();
      });

  Future<void> _block(String? kind) async {
    if (kind == 'SHARE') return showShareProfile(context, _p!);
    if (kind == 'CLOSE') {
      final on = _p!['isCloseFriend'] != true;
      return run(() async {
        await api.request(on ? 'PUT' : 'DELETE', '/users/me/close-friends/${_p!['id']}');
        await _load();
      });
    }
    final name = '@${_p!['username']}';
    if (kind != null) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(kind == 'BLOCK' ? '¿Bloquear a $name?' : '¿Silenciar a $name?'),
          content: Text(kind == 'BLOCK'
              ? 'No verán sus perfiles ni videos y se dejarán de seguir. No se le avisará.'
              : 'Sus videos dejarán de salir en tus feeds. Podrás ver su perfil.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
            TextButton(onPressed: () => Navigator.pop(c, true), child: Text(kind == 'BLOCK' ? 'Bloquear' : 'Silenciar')),
          ],
        ),
      );
      if (ok != true) return;
    }
    await run(() async {
      await (kind == null
          ? api.request('DELETE', '/users/${_p!['id']}/block')
          : api.request('POST', '/users/${_p!['id']}/block', body: {'kind': kind}));
      await _load();
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = _p;
    return Scaffold(
      appBar: AppBar(title: Text('@${widget.username}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)), actions: [
        if (p != null)
          PopupMenuButton<String?>(
            tooltip: 'Más opciones',
            onSelected: _block,
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'SHARE', child: Text('Compartir perfil')),
              if (api.user.value != null) ...[
              if (p['isFriend'] == true)
                PopupMenuItem(value: 'CLOSE', child: Text(p['isCloseFriend'] == true ? 'Quitar de súper amigos' : 'Agregar a súper amigos')),
              ...p['blockedAs'] == null
                  ? const [PopupMenuItem(value: 'MUTE', child: Text('Silenciar')), PopupMenuItem(value: 'BLOCK', child: Text('Bloquear'))]
                  : [PopupMenuItem(value: null, child: Text(p['blockedAs'] == 'BLOCK' ? 'Desbloquear' : 'Dejar de silenciar'))],
              ],
            ],
          ),
      ]),
      body: p == null
          ? Center(child: loading ? const VentigoLoader() : errorLine(context))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(children: [
                ProfileHeader(profile: p, onListClosed: _load),
                if (p['followsMe'] == true || p['isCloseFriend'] == true)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                    child: Wrap(spacing: 8, children: [
                      if (p['followsMe'] == true && p['isFriend'] != true) const _Tag(icon: Icons.person_add_alt_1_rounded, label: 'Te sigue'),
                      if (p['isFriend'] == true) const _Tag(icon: Icons.people_alt_rounded, label: 'Se siguen mutuamente'),
                      if (p['isCloseFriend'] == true) const _Tag(icon: Icons.star_rounded, label: 'Súper amigos', color: green),
                    ]),
                  ),
                errorLine(context),
                if (api.user.value != null && p['blockedAs'] != 'BLOCK')
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                    child: Row(children: [
                      Expanded(child: _followRow(p)),
                      if (p['store'] != null && p['isFriend'] != true) ...[
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            style: _compactButton,
                            onPressed: () => openChat(context, p['id'] as String, draft: 'Hola, te vi en Ventigo 👋'),
                            icon: const Icon(Icons.chat_bubble_outline_rounded, size: 20),
                            label: const Text('Mensaje'),
                          ),
                        ),
                      ],
                    ]),
                  ),
                if (p['store'] != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: Card(
                      margin: EdgeInsets.zero,
                      child: ListTile(
                        leading: const Icon(Icons.storefront_outlined),
                        title: Text('${(p['store'] as Json)['name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: const Text('Ver tienda'),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => StoreScreen(slug: '${(p['store'] as Json)['slug']}'))),
                      ),
                    ),
                  ),
                if (p['store'] != null)
                  ProfileTabs(
                    selected: _tab,
                    onSelect: (i) => setState(() => _tab = i),
                    tabs: const [(Icons.grid_on_rounded, 'Shorts', 0), (Icons.storefront_outlined, 'Tienda', 0)],
                  ),
                if (_tab == 1 && p['store'] != null)
                  StoreProducts(store: p['store'] as Json)
                else ...[
                  if (_videos.isEmpty) const Padding(padding: EdgeInsets.all(32), child: Text('Sin shorts publicados', textAlign: TextAlign.center)),
                  VideoGrid(videos: _videos),
                ],
              ]),
            ),
    );
  }

  Widget _followRow(Json p) => p['isFollowing'] == true
                        ? Row(children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                style: _compactButton,
                                onPressed: loading ? null : _follow,
                                icon: Icon(p['isFriend'] == true ? Icons.people_alt_rounded : Icons.check_rounded, size: 20),
                                label: Text(p['isFriend'] == true ? 'Amigos' : 'Siguiendo'),
                              ),
                            ),
                            if (p['isFriend'] == true) ...[
                              const SizedBox(width: 8),
                              Expanded(
                                child: FilledButton.icon(
                                  style: _compactButton,
                                  onPressed: () => openChat(context, p['id'] as String),
                                  icon: const Icon(Icons.chat_bubble_outline_rounded, size: 20),
                                  label: const Text('Mensaje'),
                                ),
                              ),
                            ],
                          ])
      : submit(p['followsMe'] == true ? 'Seguir también' : 'Seguir', _follow);
}

/// Seguidores y seguidos de un perfil, en dos pestañas, con buscador y Seguir/Siguiendo.
/// En mi propio perfil, además, puedo quitar seguidores.
class FollowListScreen extends StatelessWidget {
  const FollowListScreen({super.key, required this.username, required this.kind, required this.isMe});
  final String username, kind; // kind: followers | following
  final bool isMe;
  @override
  Widget build(BuildContext context) => DefaultTabController(
        length: 2,
        initialIndex: kind == 'following' ? 1 : 0,
        child: Scaffold(
          appBar: AppBar(
            title: Text('@$username'),
            bottom: const TabBar(labelColor: ink, indicatorColor: fucsia, tabs: [Tab(text: 'Seguidores'), Tab(text: 'Seguidos')]),
          ),
          body: TabBarView(children: [
            _FollowList(username: username, kind: 'followers', isMe: isMe),
            _FollowList(username: username, kind: 'following', isMe: isMe),
          ]),
        ),
      );
}

class _FollowList extends StatefulWidget {
  const _FollowList({required this.username, required this.kind, required this.isMe});
  final String username, kind;
  final bool isMe;
  @override
  State<_FollowList> createState() => _FollowListState();
}

class _FollowListState extends State<_FollowList> with Busy, AutomaticKeepAliveClientMixin {
  final _items = <Json>[];
  String? _cursor;
  bool _done = false;
  String _q = '';
  Timer? _debounce;

  @override
  bool get wantKeepAlive => true; // no recarga al cambiar de pestaña

  @override
  void initState() {
    super.initState();
    _more(reset: true);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  Future<void> _more({bool reset = false}) async {
    if (!reset && (loading || _done)) return; // una búsqueda nueva no espera a la anterior
    final q = _q;
    await run(() async {
      final r = await api.request('GET',
          '/users/${Uri.encodeComponent(widget.username)}/${widget.kind}?${Uri(queryParameters: {if (q.isNotEmpty) 'q': q, if (!reset && _cursor != null) 'cursor': _cursor}).query}') as Json;
      if (q != _q) return; // llegó tarde: ya se buscó otra cosa
      if (reset) _items.clear();
      _items.addAll((r['items'] as List).cast<Json>());
      _cursor = r['nextCursor'] as String?;
      _done = _cursor == null;
    });
  }

  void _search(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () {
      _q = v.trim();
      _done = false;
      _more(reset: true);
    });
  }

  Future<void> _toggleFollow(Json u) async {
    final on = u['isFollowing'] != true;
    setState(() => u['isFollowing'] = on);
    try {
      await api.request(on ? 'POST' : 'DELETE', '/users/${u['id']}/follow');
    } catch (e) {
      if (!mounted) return;
      setState(() => u['isFollowing'] = !on);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorText(e))));
    }
  }

  Future<void> _remove(Json u) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('¿Quitar seguidor?'),
        content: Text('@${u['username']} dejará de seguirte. No le avisaremos.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancelar')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Quitar', style: TextStyle(color: danger))),
        ],
      ),
    );
    if (ok != true) return;
    await run(() async {
      await api.request('DELETE', '/users/me/followers/${u['id']}');
      _items.remove(u);
    });
  }

  Widget? _actions(Json u) {
    if (u['isMe'] == true) return null;
    final following = u['isFollowing'] == true;
    final follow = following
        ? OutlinedButton(style: _compactButton, onPressed: () => _toggleFollow(u), child: const Text('Siguiendo'))
        : FilledButton(
            style: _compactButton.merge(FilledButton.styleFrom(backgroundColor: fucsia, foregroundColor: ink)),
            onPressed: () => withAccount(context, 'para seguir', () => _toggleFollow(u)),
            child: const Text('Seguir'));
    if (!(widget.isMe && widget.kind == 'followers')) return follow;
    // Mis seguidores: seguir de vuelta (si aún no) y quitar.
    return Row(mainAxisSize: MainAxisSize.min, children: [
      if (!following) ...[follow, const SizedBox(width: 6)],
      OutlinedButton(style: _compactButton, onPressed: () => _remove(u), child: const Text('Quitar')),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n.metrics.extentAfter < 400) _more();
        return false;
      },
      child: ListView(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: TextField(
            onChanged: _search,
            textInputAction: TextInputAction.search,
            decoration: const InputDecoration(hintText: 'Buscar', prefixIcon: Icon(Icons.search_rounded), isDense: true),
          ),
        ),
        Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: errorLine(context)),
        for (final u in _items)
          ListTile(
            leading: Avatar(user: u, size: 44),
            title: Text('${u['displayName'] ?? u['username']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text('@${u['username']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: muted)),
            trailing: _actions(u),
            onTap: () => openProfile(context, '${u['username']}'),
          ),
        if (loading)
          const Padding(padding: EdgeInsets.all(24), child: Center(child: VentigoLoader()))
        else if (_items.isEmpty && error == null)
          Padding(
            padding: const EdgeInsets.all(32),
            child: Text(
                _q.isNotEmpty
                    ? 'Nadie coincide con "$_q"'
                    : widget.kind == 'followers'
                        ? (widget.isMe ? 'Todavía no tienes seguidores' : 'Todavía no tiene seguidores')
                        : (widget.isMe ? 'Todavía no sigues a nadie' : 'Todavía no sigue a nadie'),
                textAlign: TextAlign.center,
                style: const TextStyle(color: muted)),
          ),
      ]),
    );
  }
}

/// Cabecera de perfil: foto al centro, nombre, biografía, enlace y las cifras en una barra.
class ProfileHeader extends StatelessWidget {
  const ProfileHeader({super.key, required this.profile, this.onAvatarTap, this.onListClosed});
  final Json profile;
  final VoidCallback? onAvatarTap;
  final VoidCallback? onListClosed; // al volver de seguidores/seguidos, para refrescar los números

  @override
  Widget build(BuildContext context) {
    final p = profile;
    Future<void> openList(String kind) async {
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => FollowListScreen(username: '${p['username']}', kind: kind, isMe: p['id'] == api.user.value?['id'])));
      onListClosed?.call();
    }

    Widget stat(Object? n, String label, {VoidCallback? onTap}) => Expanded(
          child: Semantics(
            label: '${n ?? 0} $label',
            button: onTap != null,
            excludeSemantics: true,
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Column(children: [
                    Text(compact((n as num?) ?? 0), style: display(18)),
                    Text(label, style: const TextStyle(fontSize: 12, color: muted)),
                  ]),
                ),
              ),
            ),
          ),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Column(children: [
        Semantics(
          button: onAvatarTap != null,
          label: onAvatarTap != null ? 'Cambiar foto de perfil' : null,
          child: GestureDetector(
            onTap: onAvatarTap,
            child: Stack(clipBehavior: Clip.none, children: [
              Container(
                padding: const EdgeInsets.all(3),
                decoration: const BoxDecoration(shape: BoxShape.circle, gradient: LinearGradient(colors: [fucsia, Color(0xFFE11D48), Color(0xFF7C3AED)])),
                child: Container(
                  padding: const EdgeInsets.all(3),
                  decoration: const BoxDecoration(shape: BoxShape.circle, color: paper),
                  child: Avatar(user: p, size: 96),
                ),
              ),
              if (onAvatarTap != null)
                Positioned(
                  right: 0,
                  bottom: 0,
                  child: Container(
                    decoration: BoxDecoration(color: ink, shape: BoxShape.circle, border: Border.all(color: paper, width: 2)),
                    padding: const EdgeInsets.all(2),
                    child: const Icon(Icons.add_rounded, color: Colors.white, size: 20),
                  ),
                ),
            ]),
          ),
        ),
        const SizedBox(height: 10),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Flexible(child: Text('${p['displayName'] ?? p['username']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: display(20))),
          if ((p['challengesDone'] as int? ?? 0) > 0) Padding(padding: const EdgeInsets.only(left: 8), child: levelBadge(p['level'])),
        ]),
        if ((p['bio'] as String?)?.isNotEmpty ?? false)
          Padding(padding: const EdgeInsets.only(top: 6), child: Text(p['bio'] as String, textAlign: TextAlign.center, style: const TextStyle(fontSize: 14, height: 1.35))),
        if ((p['website'] as String?)?.isNotEmpty ?? false)
          InkWell(
            onTap: () => launchUrl(Uri.parse(RegExp(r'^https?://').hasMatch(p['website'] as String) ? p['website'] as String : 'https://${p['website']}'), mode: LaunchMode.externalApplication),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.link_rounded, size: 18, color: fucsiaDark),
                const SizedBox(width: 4),
                Flexible(
                  child: Text((p['website'] as String).replaceFirst(RegExp(r'^https?://(www\.)?'), ''),
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: fucsiaDark, fontWeight: FontWeight.w700)),
                ),
              ]),
            ),
          ),
        const SizedBox(height: 10),
        DecoratedBox(
          decoration: const BoxDecoration(border: Border.symmetric(horizontal: BorderSide(color: line))),
          child: Row(children: [
            stat(p['videos'], 'shorts'),
            stat(p['followers'], 'seguidores', onTap: () => openList('followers')),
            stat(p['following'], 'seguidos', onTap: () => openList('following')),
          ]),
        ),
      ]),
    );
  }
}

/// Mi perfil: editar, avatar, publicar, estado de mis videos, notificaciones y bloqueos.
class MyProfileScreen extends StatefulWidget {
  const MyProfileScreen({super.key, required this.user});
  final Json user;
  @override
  State<MyProfileScreen> createState() => _MyProfileScreenState();
}

const videoStatus = {
  'PROCESSING': ('Revisando…', brandLime, inkDark),
  'PENDING_REVIEW': ('En revisión', brandLime, inkDark),
  'READY': ('Publicado', brandPurple, Colors.white),
  'REJECTED': ('Rechazado', Color(0xFFB3261E), Colors.white),
};

class _MyProfileScreenState extends State<MyProfileScreen> with Busy {
  final _picker = ImagePicker();
  Json? _profile;
  List<Json> _videos = [];
  int _toConfirm = 0, _tab = 0; // pagos por confirmar en mi tienda
  String? _status;

  @override
  void initState() {
    super.initState();
    _load();
    shortPublished.addListener(_onPublished);
  }

  @override
  void dispose() {
    shortPublished.removeListener(_onPublished);
    super.dispose();
  }

  /// El short recién publicado aparece arriba sin recargar la pantalla.
  void _onPublished() {
    final v = shortPublished.value;
    if (v != null && mounted && !_videos.any((x) => x['id'] == v['id'])) setState(() => _videos.insert(0, v));
  }

  Future<void> _load() => run(() async {
        final r = await Future.wait([
          api.request('GET', '/users/${Uri.encodeComponent((api.user.value?['username'] ?? widget.user['username']) as String)}'),
          api.request('GET', '/videos/mine'),
          if (hasRole(api.user.value ?? widget.user, ['SELLER'])) api.request('GET', '/orders/store'),
        ]);
        _profile = r[0] as Json;
        _videos = (r[1] as List).cast<Json>();
        _toConfirm = r.length > 2 ? (r[2] as List).where((o) => (o as Json)['status'] == 'PAYMENT_UNDER_REVIEW').length : 0;
      });

  Future<void> _changeAvatar() async {
    final img = await _picker.pickImage(source: ImageSource.gallery, maxWidth: 1024, imageQuality: 85);
    if (img == null) return;
    setState(() => _status = 'Subiendo avatar…');
    await run(() async {
      await api.setAvatar(img.path);
      await _load();
    });
    if (mounted) setState(() => _status = null);
  }

  Future<void> _edit() async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => EditProfileScreen(profile: {...widget.user, ...?api.user.value, ...?_profile}, onChangePhoto: _changeAvatar)),
    );
    if (mounted) await _load(); // también sin Guardar: la foto se guarda al momento de elegirla
  }

  Future<void> _delete(Json v) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('¿Eliminar este video?'),
        content: const Text('Se borra para siempre.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Eliminar')),
        ],
      ),
    );
    if (ok == true) {
      await run(() async {
        await api.request('DELETE', '/videos/${v['id']}');
        await _load();
      });
    }
  }

  // Botones grises de igual ancho (Editar perfil / Compartir perfil).
  Widget _grey(String label, VoidCallback? onPressed) => Expanded(
        child: FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: line,
            foregroundColor: ink,
            minimumSize: const Size.fromHeight(40),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
          ),
          onPressed: onPressed,
          child: FittedBox(fit: BoxFit.scaleDown, child: Text(label, maxLines: 1, softWrap: false)),
        ),
      );

  void _share() => showShareProfile(context, {...widget.user, ...?_profile});

  void _open(Widget screen) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));

  Future<void> _videoOptions(Json v) => showModalBottomSheet<void>(
        context: context,
        builder: (c) => SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(leading: const Icon(Icons.play_circle_outline_rounded), title: const Text('Ver'), onTap: () {
              Navigator.pop(c);
              openVideos(context, [v], 0);
            }),
            ListTile(leading: const Icon(Icons.delete_outline_rounded, color: danger), title: const Text('Eliminar', style: TextStyle(color: danger)), onTap: () {
              Navigator.pop(c);
              _delete(v);
            }),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final seller = hasRole(widget.user, ['SELLER']);
    final published = _videos.where((v) => v['status'] == 'READY').toList();
    final review = _videos.where((v) => v['status'] != 'READY').toList();
    final views = published.fold<int>(0, (s, v) => s + ((v['viewCount'] as num?)?.toInt() ?? 0));
    final store = _profile?['store'] as Json?;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(tooltip: 'Crear', icon: const Icon(Icons.add_box_outlined, size: 28), onPressed: () => showCreateSheet(context)),
        centerTitle: true,
        title: Text('${_profile?['username'] ?? widget.user['username']}', style: display(19)),
        actions: [
          IconButton(
            tooltip: 'Configuración y actividad',
            icon: const Icon(Icons.menu_rounded, size: 28),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => SettingsScreen(user: widget.user, onEditProfile: _edit))),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(children: [
          ProfileHeader(profile: _profile ?? widget.user, onAvatarTap: loading ? null : _changeAvatar, onListClosed: _load),
          if (_status != null) ...[const LinearProgressIndicator(), Padding(padding: const EdgeInsets.all(8), child: Text(_status!, textAlign: TextAlign.center))],
          Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: errorLine(context)),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Row(children: [
              _grey('Editar perfil', loading ? null : _edit),
              const SizedBox(width: 8),
              _grey('Compartir perfil', _share),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
            child: Material(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () async {
                  await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SellerScreen()));
                  _load();
                },
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
                  child: Row(children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(seller ? 'Mi tienda' : 'Vender en Ventigo', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 2),
                        Text(
                          !seller ? 'Abre tu tienda y vende siempre o en vivo' : _toConfirm > 0 ? '$_toConfirm ${_toConfirm == 1 ? 'pago' : 'pagos'} por confirmar' : '$views vistas en tus videos publicados',
                          style: TextStyle(color: _toConfirm > 0 ? fucsiaDark : muted, fontWeight: _toConfirm > 0 ? FontWeight.w700 : FontWeight.w400),
                        ),
                      ]),
                    ),
                    if (_toConfirm > 0) Badge(label: Text('$_toConfirm'), backgroundColor: fucsia, textColor: ink),
                    const Icon(Icons.chevron_right_rounded, color: muted),
                  ]),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
            child: Row(children: [
              _grey('Mis pedidos', () => _open(const BagScreen(orders: true))),
              const SizedBox(width: 8),
              _grey('Ganancias', () => _open(const EarningsScreen())),
              const SizedBox(width: 8),
              _grey('Publicidad', () => _open(const CreatorAdsScreen())),
            ]),
          ),
          ProfileTabs(
            selected: _tab,
            onSelect: (i) => setState(() => _tab = i),
            tabs: [
              (Icons.grid_on_rounded, 'Publicados', 0),
              (Icons.hourglass_top_rounded, 'En revisión', review.length),
              if (store != null) (Icons.storefront_outlined, 'Tienda', 0),
            ],
          ),
          if (_tab == 0) ...[
            if (published.isEmpty)
              _empty(Icons.slow_motion_video_rounded, 'Comparte tu primer short', 'Lo que publiques aparecerá aquí.', 'Crear', () => showCreateSheet(context)),
            VideoGrid(videos: published, onLongPress: _videoOptions),
          ] else if (_tab == 2 && store != null) ...[
            StoreProducts(store: store, mine: true),
          ] else ...[
            if (review.isEmpty) _empty(Icons.verified_outlined, 'Nada en revisión', 'Cuando subas un short, aquí verás si ya se aprobó.', null, null),
            for (final v in review)
              ListTile(
                leading: ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: SizedBox(width: 44, height: 58, child: _thumb(v, 44)),
                ),
                title: Text((v['caption'] as String?)?.isNotEmpty == true ? v['caption'] as String : 'Sin descripción', maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text([
                  if (v['limited'] == true) 'Visible solo en tu perfil y para seguidores',
                  if (v['reviewNote'] != null) 'Motivo: ${v['reviewNote']}',
                ].join('\n')),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  StatusChip(status: v['status'] as String),
                  IconButton(tooltip: 'Eliminar video', icon: const Icon(Icons.delete_outline), onPressed: loading ? null : () => _delete(v)),
                ]),
              ),
          ],
        ]),
      ),
    );
  }

  Widget _empty(IconData icon, String title, String body, String? action, VoidCallback? onAction) => Padding(
        padding: const EdgeInsets.fromLTRB(32, 40, 32, 32),
        child: Column(children: [
          Container(
            width: 76,
            height: 76,
            decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: ink, width: 2)),
            child: Icon(icon, size: 36),
          ),
          const SizedBox(height: 14),
          Text(title, style: display(20), textAlign: TextAlign.center),
          const SizedBox(height: 4),
          Text(body, style: const TextStyle(color: muted), textAlign: TextAlign.center),
          if (action != null) TextButton(onPressed: onAction, child: Text(action, style: const TextStyle(color: fucsiaDark, fontWeight: FontWeight.w700, fontSize: 15))),
        ]),
      );
}

/// Portada de video; sin miniatura, degradado con ícono de reproducir.
Widget _thumb(Json v, double width) {
  final fallback = DecoratedBox(
    decoration: BoxDecoration(gradient: gradientFor('${v['id']}')),
    child: const Center(child: Icon(Icons.play_arrow_rounded, color: Colors.white, size: 30)),
  );
  final url = v['thumbnailUrl'] as String?;
  // Mientras llega la portada (la de un short recién subido tarda unos segundos): recuadro gris que carga.
  const loading = ColoredBox(color: line, child: Center(child: SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2, color: muted))));
  return url == null ? fallback : AmbientImage(url, decodeWidth: width, fallback: fallback, loading: loading);
}

/// Configuración y actividad: todo lo de la cuenta en una lista con secciones y buscador.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.user, required this.onEditProfile});
  final Json user;
  final Future<void> Function() onEditProfile;
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _q = TextEditingController();

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    void push(Widget w) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => w));
    final mod = hasRole(widget.user, ['MODERATOR', 'ADMIN']);
    final sections = <(String, List<(IconData, String, String?, VoidCallback)>)>[
      ('Tu cuenta', [
        (Icons.account_circle_outlined, 'Editar perfil', 'Nombre, biografía y foto', () {
          Navigator.pop(context);
          widget.onEditProfile();
        }),
      ]),
      ('Cómo usas Ventigo', [
        (Icons.bookmark_border_rounded, 'Guardados', 'Videos y productos que marcaste', () => push(const SavedScreen())),
        (Icons.event_outlined, 'LIVE programados', 'Los tuyos y los de quienes sigues', () => push(const UpcomingLivesScreen())),
        (Icons.stars_rounded, 'Amigos y súper amigos', 'Quienes se siguen mutuamente contigo', () => push(const FriendsScreen())),
        (Icons.block_rounded, 'Bloqueados y silenciados', null, () => push(const BlocksScreen())),
      ]),
      ('Legal', [
        (Icons.description_outlined, 'Términos y condiciones', null, () => openLegal(context, 'terminos')),
        (Icons.lock_outline_rounded, 'Política de privacidad', null, () => openLegal(context, 'privacidad')),
        (Icons.groups_outlined, 'Normas de la comunidad', null, () => openLegal(context, 'normas')),
        (Icons.toll_outlined, 'Monedas, regalos y retos', 'Reglas de compra, regalos, retos y retiros', () => openLegal(context, 'monedas')),
        (Icons.menu_book_outlined, 'Libro de Reclamaciones', 'Registra un reclamo o una queja', () => openLegal(context, 'reclamaciones')),
      ]),
      ('Tus herramientas', [
        (Icons.storefront_outlined, hasRole(widget.user, ['SELLER']) ? 'Mi tienda' : 'Vender en Ventigo', 'Productos, pedidos y pagos', () => push(const SellerScreen())),
        (Icons.campaign_outlined, 'Publicidad para mí', 'Marcas que te ofrecen pagar por un LIVE', () => push(const CreatorAdsScreen())),
        (Icons.emoji_events_outlined, 'Retos', 'Tu nivel y los retos de Ventigo', () => push(const ChallengesScreen())),
        (Icons.payments_outlined, 'Mis ganancias', 'Regalos y retos de tus LIVE, y retiros', () => push(const EarningsScreen())),
        if (mod) (Icons.shield_outlined, 'Moderación', 'Videos, denuncias, tiendas y minutos', () => push(const ModerationScreen())),
      ]),
    ];
    final q = _q.text.trim().toLowerCase();
    return Scaffold(
      appBar: AppBar(centerTitle: true, title: const Text('Configuración y actividad')),
      body: ListView(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: TextField(
            controller: _q,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: 'Buscar',
              prefixIcon: const Icon(Icons.search_rounded),
              isDense: true,
              fillColor: line,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
            ),
          ),
        ),
        for (final (title, rows) in sections)
          if (rows.where((r) => q.isEmpty || r.$2.toLowerCase().contains(q)).toList() case final shown when shown.isNotEmpty) ...[
            Container(height: 8, color: line.withValues(alpha: 0.6)),
            Padding(padding: const EdgeInsets.fromLTRB(16, 14, 16, 4), child: Text(title, style: const TextStyle(color: muted, fontWeight: FontWeight.w600))),
            for (final (icon, label, sub, onTap) in shown)
              ListTile(
                leading: Icon(icon, size: 28, color: ink),
                title: Text(label, style: const TextStyle(fontSize: 16)),
                subtitle: sub == null ? null : Text(sub, style: const TextStyle(color: muted)),
                trailing: const Icon(Icons.chevron_right_rounded, color: muted),
                onTap: onTap,
              ),
          ],
        Container(height: 8, color: line.withValues(alpha: 0.6)),
        ListTile(
          leading: const Icon(Icons.logout_rounded, color: danger),
          title: const Text('Cerrar sesión', style: TextStyle(color: danger, fontSize: 16, fontWeight: FontWeight.w600)),
          onTap: () {
            Navigator.pop(context);
            api.logout();
          },
        ),
        ListTile(
          leading: const Icon(Icons.phonelink_erase_rounded, color: danger),
          title: const Text('Cerrar sesión en todos los dispositivos', style: TextStyle(color: danger, fontSize: 16)),
          onTap: () => _logoutEverywhere(context),
        ),
        ListTile(
          leading: const Icon(Icons.delete_forever_outlined, color: muted),
          title: const Text('Eliminar cuenta', style: TextStyle(color: muted)),
          onTap: () => _deleteAccount(context),
        ),
        const SizedBox(height: 24),
      ]),
    );
  }
}

/// Abre una página legal (términos, privacidad, normas, monedas) en el navegador.
Future<void> openLegal(BuildContext context, String page) async {
  if (!await launchUrl(legalUrl(page), mode: LaunchMode.externalApplication) && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No se pudo abrir la página')));
  }
}

Future<void> _logoutEverywhere(BuildContext context) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('¿Cerrar sesión en todos los dispositivos?'),
      content: const Text('Saldrás de la web y de los celulares donde entraste, incluido este.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
        TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Cerrar en todos')),
      ],
    ),
  );
  if (ok != true || !context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  final navigator = Navigator.of(context);
  try {
    await api.logoutAll();
    navigator.popUntil((r) => r.isFirst);
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(errorText(e))));
  }
}

/// Google Play exige poder eliminar la cuenta desde la app. Se confirma con la contraseña.
Future<void> _deleteAccount(BuildContext context) async {
  final ok = await showDialog<bool>(context: context, builder: (_) => const _DeleteAccountDialog());
  if (ok == true && context.mounted) {
    Navigator.of(context).popUntil((r) => r.isFirst);
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Tu cuenta fue eliminada')));
  }
}

class _DeleteAccountDialog extends StatefulWidget {
  const _DeleteAccountDialog();
  @override
  State<_DeleteAccountDialog> createState() => _DeleteAccountDialogState();
}

class _DeleteAccountDialogState extends State<_DeleteAccountDialog> {
  final _pass = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _pass.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await api.deleteAccount(_pass.text);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('¿Eliminar tu cuenta?'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Se borra tu perfil, tus videos dejan de verse y se cierran tu tienda y tus comunidades. '
              'Pierdes las monedas sin usar. Si registraste tu cuenta bancaria en Mis ganancias, te pagamos todos tus puntos '
              'aunque no lleguen al mínimo. No se puede deshacer.'),
          const SizedBox(height: 12),
          TextField(
            controller: _pass,
            obscureText: true,
            autofocus: true,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(labelText: 'Tu contraseña', errorText: _error, errorMaxLines: 3),
          ),
        ]),
        actions: [
          TextButton(onPressed: _busy ? null : () => Navigator.pop(context, false), child: const Text('Cancelar')),
          TextButton(
            onPressed: _busy || _pass.text.isEmpty ? null : _go,
            style: TextButton.styleFrom(foregroundColor: danger),
            child: Text(_busy ? 'Eliminando…' : 'Eliminar'),
          ),
        ],
      );
}

final _compactButton = ButtonStyle(
  minimumSize: const WidgetStatePropertyAll(Size(0, 40)),
  padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 12)),
  textStyle: const WidgetStatePropertyAll(TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
  iconSize: const WidgetStatePropertyAll(18),
);

class _Tag extends StatelessWidget {
  const _Tag({required this.icon, required this.label, this.color = ink});
  final IconData icon;
  final String label;
  final Color color;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(color: color == ink ? line : greenBg, borderRadius: BorderRadius.circular(999)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 4),
          Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color)),
        ]),
      );
}

/// Amigos (se siguen mutuamente). La estrella los pone o quita de mis súper amigos; no se les avisa.
class FriendsScreen extends StatefulWidget {
  const FriendsScreen({super.key});
  @override
  State<FriendsScreen> createState() => _FriendsScreenState();
}

class _FriendsScreenState extends State<FriendsScreen> with Busy {
  List<Json>? _friends;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() => run(() async {
        final r = await api.request('GET', '/users/me/friends') as List;
        if (mounted) setState(() => _friends = r.cast<Json>());
      });

  Future<void> _toggle(Json f) async {
    final on = f['isCloseFriend'] != true;
    setState(() => f['isCloseFriend'] = on); // se ve al instante; si falla se revierte
    try {
      await api.request(on ? 'PUT' : 'DELETE', '/users/me/close-friends/${f['id']}');
    } catch (e) {
      if (!mounted) return;
      setState(() => f['isCloseFriend'] = !on);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorText(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = _friends;
    final close = list?.where((f) => f['isCloseFriend'] == true).length ?? 0;
    return Scaffold(
      appBar: AppBar(centerTitle: true, title: const Text('Amigos')),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(children: [
          Container(
            margin: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: greenBg, borderRadius: BorderRadius.circular(16)),
            child: Row(children: [
              const AudienceBadge(size: 40),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Súper amigos: ${close == 1 ? '1 persona' : '$close personas'}. Toca la estrella para elegirlos. Puedes hacer LIVEs solo para ellos, o para todos tus amigos, y nadie se entera de quién está en tu lista.',
                  style: const TextStyle(fontSize: 14, height: 1.35),
                ),
              ),
            ]),
          ),
          if (list == null && loading) const Padding(padding: EdgeInsets.all(32), child: Center(child: VentigoLoader())),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: errorLine(context)),
          if (list != null && list.isEmpty)
            const Padding(
              padding: EdgeInsets.fromLTRB(32, 32, 32, 0),
              child: Column(children: [
                Icon(Icons.people_alt_outlined, size: 56, color: muted),
                SizedBox(height: 10),
                Text('Aún no tienes amigos', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                SizedBox(height: 4),
                Text('Cuando tú y otra persona se sigan mutuamente, aparecerá aquí.', textAlign: TextAlign.center, style: TextStyle(color: muted)),
              ]),
            ),
          for (final f in list ?? const <Json>[])
            ListTile(
              leading: Avatar(user: f, size: 48),
              title: Text('${f['displayName']}', style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text('@${f['username']}'),
              onTap: () => openProfile(context, f['username'] as String),
              trailing: IconButton(
                tooltip: f['isCloseFriend'] == true ? 'Quitar de súper amigos' : 'Agregar a súper amigos',
                isSelected: f['isCloseFriend'] == true,
                onPressed: () => _toggle(f),
                icon: const Icon(Icons.star_outline_rounded, size: 30, color: muted),
                selectedIcon: const Icon(Icons.stars_rounded, size: 32, color: green),
              ),
            ),
        ]),
      ),
    );
  }
}

/// Estado con texto (no solo color, §9.3).
class StatusChip extends StatelessWidget {
  const StatusChip({super.key, required this.status});
  final String status;
  @override
  Widget build(BuildContext context) {
    final (label, bg, fg) = videoStatus[status] ?? (status, Colors.grey, Colors.white);
    return Chip(label: Text(label, style: TextStyle(color: fg, fontSize: 12)), backgroundColor: bg, visualDensity: VisualDensity.compact);
  }
}

class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});
  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> with Busy {
  List<Json> _items = [];

  @override
  void initState() {
    super.initState();
    run(() async {
      _items = (((await api.request('GET', '/users/me/notifications')) as Json)['items'] as List).cast<Json>();
      await api.request('POST', '/users/me/notifications/read');
    });
  }

  static String _text(Json n) {
    final p = (n['payload'] as Map?) ?? {};
    return switch (n['type']) {
      'NEW_FOLLOWER' => '@${p['username']} empezó a seguirte',
      'COMMENT' => '@${p['username']} ${p['reply'] == true ? 'respondió tu comentario' : 'comentó tu video'}',
      'LIVE_STARTED' => switch (p['audience'] ?? (p['closeFriends'] == true ? 'CLOSE_FRIENDS' : null)) {
          'FRIENDS' => 'Empezó un LIVE para amigos: ${p['title'] ?? ''}',
          'CLOSE_FRIENDS' => 'Empezó un LIVE para súper amigos: ${p['title'] ?? ''}',
          _ => 'Empezó un LIVE: ${p['title'] ?? ''}',
        },
      'ORDER_UPDATED' => orderNotice('${p['status']}'),
      'SYSTEM' => switch (p['kind']) {
          'AD' => '${p['message']}',
          'LIVE_SCHEDULED' => '@${p['host']} programó un LIVE: ${p['title']}',
          'LIVE_REMINDER' when p['mine'] == true => 'Tu LIVE «${p['title']}» empieza en 10 minutos',
          'LIVE_REMINDER' => '@${p['host']} empieza pronto: ${p['title']}',
          'HOLD_EXPIRING' => 'Tu bolsa está por vencer: págala antes de que se libere',
          'PAY_EXPIRING' => 'Tu pedido está por vencer: sube tu comprobante',
          'COMMUNITY_PAYMENT_PENDING' => 'Tienes un pago de membresía por revisar en tu comunidad',
          'COMMUNITY_PAYMENT_CULQI' => 'Recibiste un pago de membresía con tarjeta o Yape',
          'COMMUNITY_PAYMENT_APPROVED' => 'Aprobaron tu pago: ya tienes acceso a la comunidad por 30 días',
          'COMMUNITY_PAYMENT_REJECTED' => 'Rechazaron tu pago de membresía${p['reason'] == null ? '' : ': ${p['reason']}'}',
          'STORE_INVITE' => 'Te invitaron a ${p['storeName'] ?? 'una tienda'} como ${p['role'] == 'ADMIN' ? 'administrador' : 'presentador'}. Acepta en Perfil › Mi tienda',
          'CHALLENGE_VOID' => 'Anulamos el reto «${p['text']}»: quitamos los puntos y devolvimos las monedas${p['reason'] == null ? '' : '. ${p['reason']}'}',
          'COINS_PAID' => '¡Listo! Ya tienes ${p['coins']} monedas más',
          'VIDEO_MUTED' => 'Tu video se publicó sin sonido porque tenía música con derechos (${p['song']})',
          'STORE_VERIFICATION' when p['status'] == 'APPROVED' => '¡Tu tienda fue aprobada! Ya puedes hacer LIVE de venta',
          'STORE_VERIFICATION' => 'Tu tienda no fue aprobada para vender en vivo${p['reason'] == null ? '' : ': ${p['reason']}'}',
          'WITHDRAWAL' when p['status'] == 'PAID' => '¡Te pagamos S/ ${p['amount']}! Revisa tu cuenta bancaria',
          'WITHDRAWAL' => 'Tu retiro de S/ ${p['amount']} fue rechazado${p['reason'] == null ? '' : ': ${p['reason']}'}. Los puntos volvieron a tu saldo',
          _ => 'Notificación',
        },
      'MODERATION' when p['decision'] == 'APPROVED' =>
        p['limited'] == true ? 'Tu video se publicó con alcance limitado (solo perfil y seguidores)' : 'Tu video fue aprobado y ya está publicado',
      'MODERATION' =>
        '${p['liveId'] != null ? (p['teamLive'] == true ? 'Cortamos el LIVE que presentabas' : p['team'] == true ? 'Cortamos un LIVE de tu tienda' : 'Cortamos tu LIVE') : p['productId'] != null ? 'Retiramos tu producto' : 'Tu video fue retirado'}: ${p['note'] ?? ''}'
            '${p['suspended'] == true ? '. Tu cuenta fue suspendida.' : p['strike'] == true ? '. Sumaste una falta: no puedes hacer LIVE por 90 días.' : ''}',
      _ => 'Notificación',
    };
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Notificaciones')),
        body: loading
            ? const Center(child: VentigoLoader())
            : ListView(children: [
                errorLine(context),
                if (_items.isEmpty) const Padding(padding: EdgeInsets.all(32), child: Text('Sin notificaciones', textAlign: TextAlign.center)),
                for (final n in _items)
                  ListTile(
                    leading: Icon(n['readAt'] == null ? Icons.circle : Icons.circle_outlined, size: 12, color: brandCoral),
                    title: Text(_text(n)),
                    subtitle: Text('${n['createdAt']}'.substring(0, 10)),
                    onTap: () => openNotice(context, n['type'], ((n['payload'] as Map?) ?? {}).cast<String, dynamic>()),
                  ),
              ]),
      );
}

class BlocksScreen extends StatefulWidget {
  const BlocksScreen({super.key});
  @override
  State<BlocksScreen> createState() => _BlocksScreenState();
}

class _BlocksScreenState extends State<BlocksScreen> with Busy {
  List<Json> _items = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() => run(() async => _items = ((await api.request('GET', '/users/me/blocks')) as List).cast<Json>());

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Bloqueados y silenciados')),
        body: ListView(children: [
          errorLine(context),
          if (!loading && _items.isEmpty) const Padding(padding: EdgeInsets.all(32), child: Text('No bloqueaste a nadie', textAlign: TextAlign.center)),
          for (final b in _items)
            ListTile(
              title: Text('@${(b['blocked'] as Json)['username']}'),
              subtitle: Text(b['kind'] == 'BLOCK' ? 'Bloqueado' : 'Silenciado'),
              trailing: TextButton(
                onPressed: loading
                    ? null
                    : () => run(() async {
                          await api.request('DELETE', '/users/${(b['blocked'] as Json)['id']}/block');
                          await _load();
                        }),
                child: Text(b['kind'] == 'BLOCK' ? 'Desbloquear' : 'Quitar'),
              ),
            ),
        ]),
      );
}

const reportReasons = {
  'COPYRIGHT': 'Derechos de autor (es mi obra)',
  'SEXUAL_CONTENT': 'Contenido sexual',
  'MINOR_SAFETY': 'Pone en riesgo a un menor',
  'VIOLENCE': 'Violencia o armas',
  'HATE': 'Odio o discriminación',
  'HARASSMENT': 'Acoso',
  'SCAM': 'Estafa o fraude',
  'ILLEGAL_GOODS': 'Venta de productos ilegales',
  'SPAM': 'Spam',
  'OTHER': 'Otro motivo',
};

/// Motivos y textos según qué se denuncia. En un LIVE o un producto, «derechos de autor» lo puede marcar
/// cualquiera (música de fondo, fotos copiadas); en un video es el aviso formal del titular.
Map<String, String> reportReasonsFor(String targetType) => switch (targetType) {
      'DIRECT_MESSAGE' => {...reportReasons}..remove('COPYRIGHT'),
      'LIVE' => {
          'COPYRIGHT': 'Música o contenido de otros (canciones, partidos, películas)',
          'ILLEGAL_GOODS': 'Vende réplicas o productos prohibidos',
          ...{...reportReasons}..remove('COPYRIGHT')..remove('ILLEGAL_GOODS'),
        },
      'PRODUCT' => {
          'ILLEGAL_GOODS': 'Réplica, marca falsificada o producto prohibido',
          'COPYRIGHT': 'Foto copiada de otra tienda o marca',
          'SCAM': 'Estafa o fraude',
          'SEXUAL_CONTENT': 'Contenido sexual',
          'OTHER': 'Otro motivo',
        },
      'CHALLENGE' => {'SCAM': 'No cumplió el reto', 'SEXUAL_CONTENT': 'Es sexual', 'VIOLENCE': 'Es peligroso o violento', 'HARASSMENT': 'Humilla a alguien', 'MINOR_SAFETY': 'Aparece un menor de edad', 'OTHER': 'Otro motivo'},
      _ => reportReasons,
    };

/// Denunciar un video, un mensaje ('DIRECT_MESSAGE'), un LIVE ('LIVE') o un producto ('PRODUCT').
Future<void> showReportSheet(BuildContext context, String id, {String targetType = 'VIDEO'}) async {
  final what = switch (targetType) { 'DIRECT_MESSAGE' => 'este mensaje', 'LIVE' => 'este LIVE', 'PRODUCT' => 'este producto', 'CHALLENGE' => 'este reto', _ => 'este video' };
  final reasons = reportReasonsFor(targetType);
  final reason = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (c) => ListView(shrinkWrap: true, children: [
      ListTile(title: Text('¿Por qué denuncias $what?', style: const TextStyle(fontWeight: FontWeight.w700))),
      for (final MapEntry(:key, :value) in reasons.entries) ListTile(title: Text(value), onTap: () => Navigator.pop(c, key)),
    ]),
  );
  if (reason == null || !context.mounted) return;
  await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ReportScreen(videoId: id, reason: reason, targetType: targetType, title: reasons[reason])));
}

/// Confirmación de la denuncia. Derechos de autor exige los datos del titular (aviso de retiro).
class ReportScreen extends StatefulWidget {
  const ReportScreen({super.key, required this.videoId, required this.reason, this.targetType = 'VIDEO', this.title});
  final String videoId, reason, targetType;
  final String? title;
  @override
  State<ReportScreen> createState() => _ReportScreenState();
}

class _ReportScreenState extends State<ReportScreen> with Busy {
  final _details = TextEditingController(), _name = TextEditingController(), _email = TextEditingController();
  final _work = TextEditingController(), _url = TextEditingController();
  bool _holder = false, _goodFaith = false;
  bool get _copyright => widget.reason == 'COPYRIGHT' && widget.targetType == 'VIDEO'; // aviso formal del titular

  Future<void> _send() => run(() async {
        final messenger = ScaffoldMessenger.of(context), nav = Navigator.of(context);
        await api.request('POST', '/reports', body: {
          'targetType': widget.targetType,
          'targetId': widget.videoId,
          'reason': widget.reason,
          if (_details.text.trim().isNotEmpty) 'details': _details.text.trim(),
          if (_copyright)
            'copyrightClaim': {
              'claimantName': _name.text.trim(),
              'contactEmail': _email.text.trim(),
              'workDescription': _work.text.trim(),
              if (_url.text.trim().isNotEmpty) 'originalUrl': _url.text.trim(),
              'isRightsHolder': _holder,
              'goodFaith': _goodFaith,
            },
        });
        messenger.showSnackBar(const SnackBar(content: Text('Gracias. Revisaremos la denuncia')));
        nav.pop();
      });

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.title ?? reportReasons[widget.reason]!)),
        body: ListView(padding: const EdgeInsets.all(24), children: [
          if (_copyright) ...[
            const Text('Solo el titular de los derechos o su representante puede presentar esta denuncia. '
                'Una denuncia falsa puede tener consecuencias legales.'),
            const SizedBox(height: 12),
            TextField(controller: _name, decoration: const InputDecoration(labelText: 'Nombre del titular o representante')),
            const SizedBox(height: 12),
            TextField(controller: _email, keyboardType: TextInputType.emailAddress, decoration: const InputDecoration(labelText: 'Correo de contacto')),
            const SizedBox(height: 12),
            TextField(controller: _work, maxLines: 3, decoration: const InputDecoration(labelText: 'Qué obra se infringe (mín. 10 caracteres)')),
            const SizedBox(height: 12),
            TextField(controller: _url, keyboardType: TextInputType.url, decoration: const InputDecoration(labelText: 'Enlace a la obra original (opcional)')),
            CheckboxListTile(
              value: _holder,
              onChanged: (v) => setState(() => _holder = v ?? false),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text('Soy el titular de los derechos o estoy autorizado a actuar en su nombre'),
            ),
            CheckboxListTile(
              value: _goodFaith,
              onChanged: (v) => setState(() => _goodFaith = v ?? false),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text('Declaro de buena fe que el uso no está autorizado y que la información es exacta'),
            ),
          ] else
            TextField(
              controller: _details,
              maxLength: 1000,
              maxLines: 4,
              decoration: InputDecoration(
                labelText: 'Detalles (opcional)',
                hintText: widget.reason == 'COPYRIGHT' && widget.targetType == 'LIVE'
                    ? 'Ej.: suena «Gasolina» de fondo'
                    : widget.reason == 'ILLEGAL_GOODS'
                        ? 'Ej.: dice ser de una marca pero es réplica'
                        : null,
              ),
            ),
          errorLine(context),
          const SizedBox(height: 16),
          submit('Enviar denuncia', _copyright && !(_holder && _goodFaith) ? null : _send),
        ]),
      );
}


/// Editar perfil a pantalla completa, como en las redes conocidas: foto arriba y campos con su nombre.
/// Se desplaza con el teclado abierto, así ningún campo queda tapado. Guardar se activa solo si hay cambios.
class EditProfileScreen extends StatefulWidget {
  const EditProfileScreen({super.key, required this.profile, required this.onChangePhoto});
  final Json profile;
  final Future<void> Function() onChangePhoto;
  @override
  State<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends State<EditProfileScreen> with Busy {
  late final _name = TextEditingController(text: '${widget.profile['displayName'] ?? ''}');
  late final _username = TextEditingController(text: '${widget.profile['username'] ?? ''}');
  late final _bio = TextEditingController(text: '${widget.profile['bio'] ?? ''}');
  late final _web = TextEditingController(text: '${widget.profile['website'] ?? ''}');
  final _form = GlobalKey<FormState>();

  @override
  void dispose() {
    _name.dispose();
    _username.dispose();
    _bio.dispose();
    _web.dispose();
    super.dispose();
  }

  bool get _changed =>
      _name.text.trim() != '${widget.profile['displayName'] ?? ''}' ||
      _username.text.trim() != '${widget.profile['username'] ?? ''}' ||
      _bio.text.trim() != '${widget.profile['bio'] ?? ''}' ||
      _web.text.trim() != '${widget.profile['website'] ?? ''}';

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final body = {
      'displayName': _name.text.trim(),
      'bio': _bio.text.trim(),
      if (_username.text.trim() != widget.profile['username']) 'username': _username.text.trim(),
      if (_web.text.trim() != '${widget.profile['website'] ?? ''}') 'website': _web.text.trim(),
    };
    await run(() async {
      try {
        final u = await api.request('PATCH', '/users/me', body: body) as Json;
        api.user.value = {...?api.user.value, ...u};
      } on ApiException catch (e) {
        if (e.status == 409) throw ApiException(409, 'Ese usuario ya está en uso. Prueba con otro.');
        rethrow;
      }
    });
    if (mounted && error == null) Navigator.pop(context, true);
  }

  Widget _label(String text) => Padding(padding: const EdgeInsets.only(bottom: 6), child: Text(text, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: muted)));

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          leading: IconButton(tooltip: 'Cerrar', icon: const Icon(Icons.close_rounded), onPressed: () => Navigator.pop(context)),
          title: const Text('Editar perfil'),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: TextButton(
                onPressed: loading || !_changed ? null : _save,
                child: Text('Guardar', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: loading || !_changed ? muted : fucsiaDark)),
              ),
            ),
          ],
        ),
        body: Form(
          key: _form,
          onChanged: () => setState(() {}),
          child: ListView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
            children: [
              Center(
                child: Column(children: [
                  ValueListenableBuilder(valueListenable: api.user, builder: (_, u, _) => Avatar(user: {...widget.profile, ...?u}, size: 96)),
                  TextButton(
                    onPressed: loading ? null : () => run(widget.onChangePhoto),
                    child: const Text('Cambiar foto', style: TextStyle(fontWeight: FontWeight.w700, color: fucsiaDark)),
                  ),
                ]),
              ),
              errorLine(context),
              const SizedBox(height: 8),
              _label('Nombre'),
              TextFormField(
                controller: _name,
                maxLength: 50,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(hintText: 'Cómo te verán los demás'),
                validator: (v) => (v ?? '').trim().isEmpty ? 'Escribe tu nombre' : null,
              ),
              const SizedBox(height: 4),
              _label('Usuario'),
              TextFormField(
                controller: _username,
                maxLength: 30,
                autocorrect: false,
                decoration: const InputDecoration(prefixText: '@', helperText: 'Letras, números, punto y guion bajo'),
                validator: (v) => RegExp(r'^[a-zA-Z0-9_.]{3,30}$').hasMatch((v ?? '').trim()) ? null : 'Entre 3 y 30 letras, números, punto o guion bajo',
              ),
              const SizedBox(height: 4),
              _label('Presentación'),
              TextFormField(
                controller: _bio,
                maxLength: 300,
                minLines: 3,
                maxLines: 6,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(hintText: 'Cuenta quién eres, qué vendes o cuándo haces LIVE'),
              ),
              const SizedBox(height: 4),
              _label('Enlace'),
              TextFormField(
                controller: _web,
                maxLength: 200,
                autocorrect: false,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(hintText: 'mitienda.com, tu Linktree o tu web', prefixIcon: Icon(Icons.link_rounded)),
                validator: (v) => (v ?? '').trim().isEmpty || RegExp(r'^(https?://)?[a-z0-9-]+(\.[a-z0-9-]+)+([/?#]\S*)?$', caseSensitive: false).hasMatch(v!.trim())
                    ? null
                    : 'Escribe un enlace válido, por ejemplo mitienda.com',
              ),
            ],
          ),
        ),
      );
}

/// Pestañas de ícono del perfil (Shorts, En revisión, Tienda). El tercer valor es un contador; 0 lo oculta.
class ProfileTabs extends StatelessWidget {
  const ProfileTabs({super.key, required this.tabs, required this.selected, required this.onSelect});
  final List<(IconData, String, int)> tabs;
  final int selected;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) => Row(children: [
        for (final (i, (icon, label, badge)) in tabs.indexed)
          Expanded(
            child: Semantics(
              selected: selected == i,
              button: true,
              label: label,
              excludeSemantics: true,
              child: InkWell(
                onTap: () => onSelect(i),
                child: Container(
                  height: 48,
                  decoration: BoxDecoration(border: Border(bottom: BorderSide(color: selected == i ? ink : line, width: selected == i ? 2 : 1))),
                  child: Badge(
                    isLabelVisible: badge > 0,
                    label: Text('$badge'),
                    backgroundColor: fucsia,
                    textColor: ink,
                    alignment: const AlignmentDirectional(0.25, -0.6),
                    child: Center(child: Icon(icon, size: 26, color: selected == i ? ink : muted)),
                  ),
                ),
              ),
            ),
          ),
      ]);
}

/// Productos de la tienda dentro del perfil. En mi perfil, sin productos, lleva a agregarlos.
class StoreProducts extends StatefulWidget {
  const StoreProducts({super.key, required this.store, this.mine = false});
  final Json store;
  final bool mine;
  @override
  State<StoreProducts> createState() => _StoreProductsState();
}

class _StoreProductsState extends State<StoreProducts> with Busy {
  List<Json>? _items;

  @override
  void initState() {
    super.initState();
    run(() async => _items = (((await api.request('GET', '/stores/${widget.store['slug']}')) as Json)['products'] as List).cast<Json>());
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    if (items == null) return Padding(padding: const EdgeInsets.all(32), child: Center(child: loading ? const VentigoLoader(size: 40) : errorLine(context)));
    final open = widget.mine
        ? () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SellerScreen()))
        : () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => StoreScreen(slug: widget.store['slug'] as String)));
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (items.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Text(widget.mine ? 'Tu tienda aún no tiene productos.' : 'Esta tienda aún no tiene productos.', textAlign: TextAlign.center, style: const TextStyle(color: muted)),
          ),
        GridView.count(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          crossAxisCount: 2,
          childAspectRatio: 0.6,
          crossAxisSpacing: 12,
          mainAxisSpacing: 12,
          children: [for (final p in items) ProductTile(product: p)],
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: open,
          icon: Icon(widget.mine ? Icons.add_rounded : Icons.storefront_outlined),
          label: Text(widget.mine ? (items.isEmpty ? 'Agregar producto' : 'Administrar mi tienda') : 'Ver tienda ${widget.store['name'] ?? ''}'.trim()),
        ),
      ]),
    );
  }
}

/// Enlace público del perfil: una página web que abre la app (sirve para el QR y para compartir).
String profileLink(String username) => '${apiUrl.replaceFirst(RegExp(r'/api/v1/?$'), '')}/u/${Uri.encodeComponent(username)}';

/// Enlace público a un short: abre su página web, y desde ahí el short en la app.
String videoLink(String id) => '${apiUrl.replaceFirst(RegExp(r'/api/v1/?$'), '')}/v/${Uri.encodeComponent(id)}';

/// Compartir perfil, como en Instagram: QR grande para escanear, compartir por cualquier app o copiar el enlace.
Future<void> showShareProfile(BuildContext context, Json profile) {
  final link = profileLink('${profile['username']}');
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (c) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(24), border: Border.all(color: line)),
            child: Column(children: [
              Semantics(
                label: 'Código QR de tu perfil',
                child: QrImageView(
                  data: link,
                  size: 220,
                  eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.circle, color: fucsiaDark),
                  dataModuleStyle: const QrDataModuleStyle(dataModuleShape: QrDataModuleShape.circle, color: ink),
                ),
              ),
              const SizedBox(height: 8),
              Text('@${profile['username']}', style: display(20).copyWith(color: fucsiaDark)),
            ]),
          ),
          const SizedBox(height: 8),
          const Text('Escanéalo con la cámara para abrir el perfil', style: TextStyle(color: muted)),
          const SizedBox(height: 16),
          Row(children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: () => SharePlus.instance.share(ShareParams(text: 'Sígueme en Ventigo: $link')),
                icon: const Icon(Icons.ios_share_rounded),
                label: const Text('Compartir'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: link));
                  if (c.mounted) Navigator.pop(c);
                  if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Enlace copiado')));
                },
                icon: const Icon(Icons.link_rounded),
                label: const Text('Copiar enlace'),
              ),
            ),
          ]),
        ]),
      ),
    ),
  );
}
