import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';
import 'api.dart';
import 'chat.dart';
import 'communities.dart';
import 'live.dart';
import 'main.dart' show Busy;
import 'moderation.dart';
import 'shop.dart';
import 'theme.dart';

typedef Json = Map<String, dynamic>;
typedef Loader = Future<Json> Function(String? cursor); // devuelve {items, nextCursor}

bool hasRole(Json? user, List<String> roles) => (user?['roles'] as List? ?? []).any(roles.contains);

/// Barra inferior con nombres: Inicio · Explorar · Comunidades · Separados · Perfil.
class Shell extends StatefulWidget {
  const Shell({super.key, required this.user});
  final Json user;
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int _tab = 0; // 0 Inicio, 1 Explorar, 2 Chat, 3 Comunidades, 4 Perfil

  @override
  void initState() {
    super.initState();
    refreshHolds();
    refreshChatUnread();
    startChatSocket();
  }

  @override
  void dispose() {
    stopChatSocket();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: homeOnShorts,
        builder: (context, shorts, _) {
          final dark = _tab == 0 && shorts; // sobre los shorts la barra es negra, como en las apps de video
          final fg = dark ? Colors.white : ink, dim = dark ? Colors.white60 : muted;
          return Scaffold(
            body: IndexedStack(index: _tab, children: [
              HomeScreen(visible: _tab == 0),
              const ExploreScreen(),
              ChatsScreen(active: _tab == 2),
              const CommunitiesScreen(),
              MyProfileScreen(user: widget.user),
            ]),
            bottomNavigationBar: Theme(
              data: Theme.of(context).copyWith(
                navigationBarTheme: Theme.of(context).navigationBarTheme.copyWith(
                      backgroundColor: dark ? Colors.black : Colors.white,
                      iconTheme: WidgetStateProperty.resolveWith((s) => IconThemeData(color: s.contains(WidgetState.selected) ? fg : dim)),
                    ),
              ),
              child: NavigationBar(
                labelBehavior: NavigationDestinationLabelBehavior.alwaysHide,
                height: 58,
                selectedIndex: _tab,
                onDestinationSelected: (i) => setState(() => _tab = i),
                destinations: [
                  const NavigationDestination(icon: Icon(Icons.home_outlined, size: 28), selectedIcon: Icon(Icons.home_rounded, size: 28), label: 'Inicio'),
                  const NavigationDestination(icon: Icon(Icons.search_rounded, size: 28), selectedIcon: Icon(Icons.manage_search_rounded, size: 30), label: 'Explorar'),
                  NavigationDestination(
                    icon: ValueListenableBuilder(
                      valueListenable: chatUnread,
                      builder: (_, n, _) => Badge(
                        isLabelVisible: n > 0,
                        label: Text('$n'),
                        backgroundColor: fucsia,
                        textColor: ink,
                        child: const Icon(Icons.chat_bubble_outline_rounded, size: 27),
                      ),
                    ),
                    selectedIcon: const Icon(Icons.chat_bubble_rounded, size: 27),
                    label: 'Chat',
                  ),
                  const NavigationDestination(icon: Icon(Icons.groups_outlined, size: 28), selectedIcon: Icon(Icons.groups_rounded, size: 28), label: 'Comunidades'),
                  NavigationDestination(
                    icon: ValueListenableBuilder(valueListenable: api.user, builder: (_, u, _) => Avatar(user: u ?? widget.user, size: 30)),
                    selectedIcon: Container(
                      padding: const EdgeInsets.all(2),
                      decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: fg, width: 2)),
                      child: ValueListenableBuilder(valueListenable: api.user, builder: (_, u, _) => Avatar(user: u ?? widget.user, size: 28)),
                    ),
                    label: 'Perfil',
                  ),
                ],
              ),
            ),
          );
        },
      );
}

/// true mientras el inicio muestra shorts (la barra inferior se vuelve negra).
final homeOnShorts = ValueNotifier<bool>(true);

/// Inicio: shorts a pantalla completa ("Siguiendo" y "Para ti") y "Compras" (LIVEs de venta).
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, this.visible = true});
  final bool visible; // si la pestaña no se ve, ningún short suena
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tab = 1; // 0 Siguiendo, 1 Para ti, 2 Compras

  static Loader _feed(String tab) => (cursor) async => await api.request('GET', '/feed?tab=$tab${cursor == null ? '' : '&cursor=$cursor'}') as Json;

  void _go(int i) {
    setState(() => _tab = i);
    homeOnShorts.value = i != 2;
  }

  @override
  Widget build(BuildContext context) {
    final shorts = _tab != 2;
    final fg = shorts ? Colors.white : ink, dim = shorts ? Colors.white70 : muted;
    const shadow = [Shadow(blurRadius: 6, color: Colors.black45)];
    return Scaffold(
      backgroundColor: shorts ? Colors.black : paper,
      body: Stack(children: [
        Positioned.fill(
          child: IndexedStack(index: _tab, children: [
            VideoFeed(load: _feed('following'), visible: widget.visible && _tab == 0, empty: 'Aquí verás los shorts de quienes sigues.\nEmpieza por "Para ti" y sigue a quien te guste.'),
            VideoFeed(load: _feed('for_you'), visible: widget.visible && _tab == 1, empty: 'Todavía no hay shorts publicados'),
            const SafeArea(child: Padding(padding: EdgeInsets.only(top: 56), child: ShopHome())),
          ]),
        ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: SafeArea(
          child: SizedBox(
            height: 56,
            child: Row(children: [
              const SizedBox(width: 8),
              LivesButton(dark: shorts),
              Expanded(
                child: Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      for (final (i, label) in [(0, 'Siguiendo'), (1, 'Para ti'), (2, 'Compras')])
                        Semantics(
                          selected: _tab == i,
                          button: true,
                          child: InkWell(
                            onTap: () => _go(i),
                            borderRadius: BorderRadius.circular(8),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                              child: Column(mainAxisSize: MainAxisSize.min, children: [
                                Text(label,
                                    style: TextStyle(
                                        color: _tab == i ? fg : dim, fontSize: 16, fontWeight: _tab == i ? FontWeight.w800 : FontWeight.w600, shadows: shorts ? shadow : null)),
                                const SizedBox(height: 4),
                                Container(width: 22, height: 3, decoration: BoxDecoration(color: _tab == i ? fg : Colors.transparent, borderRadius: BorderRadius.circular(2))),
                              ]),
                            ),
                          ),
                        ),
                    ]),
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Crear',
                icon: Icon(Icons.add_box_outlined, color: fg, size: 27, shadows: shorts ? shadow : null),
                onPressed: () => showCreateSheet(context),
              ),
              ValueListenableBuilder(
                valueListenable: holdsCount,
                builder: (_, n, _) => IconButton(
                  tooltip: n > 0 ? 'Carrito, $n' : 'Carrito',
                  icon: Badge(
                    isLabelVisible: n > 0,
                    label: Text('$n'),
                    backgroundColor: fucsia,
                    textColor: ink,
                    child: Icon(Icons.shopping_bag_outlined, color: fg, size: 27, shadows: shorts ? shadow : null),
                  ),
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const HoldsScreen(active: true))),
                ),
              ),
              const SizedBox(width: 4),
            ]),
          ),
          ),
        ),
      ]),
    );
  }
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
    builder: (c) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text('Crear', style: display(20)),
        const SizedBox(height: 10),
        const Divider(),
        _CreateRow(icon: Icons.slow_motion_video_rounded, label: 'Short', onTap: () => go(const CreateScreen(mode: CreateMode.video), full: true)),
        _CreateRow(icon: Icons.sensors_rounded, label: 'LIVE', onTap: () => go(const CreateScreen(), full: true)),
        if (seller) _CreateRow(icon: Icons.storefront_rounded, label: 'LIVE de venta', onTap: () => go(const CreateScreen(commerce: true), full: true)),
        _CreateRow(icon: Icons.forum_outlined, label: 'Publicación en comunidad', onTap: () => go(const CommunitiesScreen(pickToPost: true))),
        _CreateRow(icon: Icons.group_add_outlined, label: 'Comunidad', onTap: () => go(const CommunityForm())),
        _CreateRow(icon: Icons.sell_outlined, label: seller ? 'Producto' : 'Abrir mi tienda', onTap: () => go(const SellerScreen()), last: true),
        const SizedBox(height: 8),
      ]),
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


/// Elegir video, describirlo, declarar derechos y enviarlo a revisión.
Future<void> publishVideoFlow(BuildContext context, {ImageSource source = ImageSource.gallery}) async {
  final messenger = ScaffoldMessenger.of(context);
  final video = await ImagePicker().pickVideo(source: source, maxDuration: const Duration(minutes: 3));
  if (video == null || !context.mounted) return;
  final caption = await showDialog<String>(context: context, builder: (_) => const CaptionDialog());
  if (caption == null) return;
  messenger.showSnackBar(const SnackBar(content: Text('Subiendo short… puede tardar unos minutos'), duration: Duration(seconds: 3)));
  try {
    await api.publishVideo(video.path, caption: caption);
    messenger.showSnackBar(const SnackBar(content: Text('Short enviado. Lo revisaremos antes de publicarlo y te avisaremos')));
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(errorText(e))));
  }
}

/// Feed vertical por cursor. Con [initial] arranca desde una lista ya cargada (grilla de perfil o Explorar).
class VideoFeed extends StatefulWidget {
  const VideoFeed({super.key, this.load, this.initial, this.initialIndex = 0, this.empty = 'No hay shorts', this.visible = true});
  final Loader? load;
  final List<Json>? initial;
  final int initialIndex;
  final String empty;
  final bool visible; // oculto (otra pestaña): ningún short reproduce
  @override
  State<VideoFeed> createState() => _VideoFeedState();
}

class _VideoFeedState extends State<VideoFeed> {
  late final _items = <Json>[...?widget.initial];
  late final _pages = PageController(initialPage: widget.initialIndex);
  late int _current = widget.initialIndex;
  String? _cursor, _error;
  bool _done = false, _loading = false;

  @override
  void initState() {
    super.initState();
    _done = widget.load == null;
    if (_items.isEmpty) _more();
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  Future<void> _more() async {
    if (_loading || _done) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await widget.load!(_cursor);
      _items.addAll((r['items'] as List).cast<Json>());
      _cursor = r['nextCursor'] as String?;
      _done = _cursor == null;
    } catch (e) {
      _error = errorText(e);
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _refresh() async {
    setState(() {
      _items.clear();
      _cursor = null;
      _done = false;
    });
    await _more();
  }

  @override
  Widget build(BuildContext context) {
    if (_items.isEmpty) {
      return Center(
        child: _loading
            ? const TapzaLoader()
            : Padding(
                padding: const EdgeInsets.all(32),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.slow_motion_video_rounded, color: Colors.white38, size: 52),
                  const SizedBox(height: 10),
                  Text(_error ?? widget.empty, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70, fontSize: 15, height: 1.4)),
                  TextButton(onPressed: _refresh, child: const Text('Reintentar', style: TextStyle(color: Colors.white))),
                ]),
              ),
      );
    }
    return RefreshIndicator(
      onRefresh: _refresh,
      child: PageView.builder(
        controller: _pages,
        scrollDirection: Axis.vertical,
        itemCount: _items.length,
        onPageChanged: (i) {
          setState(() => _current = i);
          if (i >= _items.length - 3) _more(); // precarga antes de llegar al final
        },
        itemBuilder: (_, i) => VideoPage(key: ValueKey(_items[i]['id']), video: _items[i], active: widget.visible && i == _current),
      ),
    );
  }
}

/// Un short a pantalla completa: acciones a la derecha y autor con descripción abajo.
/// Solo el visible reproduce; los demás liberan el reproductor.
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
  late int _likes = (widget.video['likeCount'] as int?) ?? 0;
  late int _comments = (widget.video['commentCount'] as int?) ?? 0;
  bool _viewSent = false;

  @override
  void initState() {
    super.initState();
    if (widget.active) _start();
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

  Future<void> _start() async {
    final url = widget.video['playbackUrl'] as String?;
    if (url == null) return;
    final c = _c = VideoPlayerController.networkUrl(Uri.parse(url));
    try {
      await c.initialize();
    } catch (_) {
      return; // queda la portada; el error de red no rompe el feed
    }
    if (!mounted || _c != c) return c.dispose();
    await c.setLooping(true);
    await c.play();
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
    _c?.dispose();
    _c = null;
  }

  Future<void> _toggleLike() async {
    final on = !_liked;
    setState(() {
      _liked = on;
      _likes += on ? 1 : -1;
    });
    try {
      final r = await api.request(on ? 'POST' : 'DELETE', '/videos/${widget.video['id']}/like') as Json;
      if (mounted) setState(() => _likes = r['likeCount'] as int);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _liked = !on;
        _likes += on ? -1 : 1;
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorText(e))));
    }
  }

  Future<void> _openComments() async {
    final n = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      builder: (_) => CommentsSheet(videoId: widget.video['id'] as String, ownerId: (widget.video['owner'] as Json)['id'] as String),
    );
    if (n != null && mounted) setState(() => _comments = n);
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
    const shadow = [Shadow(blurRadius: 8, color: Colors.black54)];
    Widget rail(IconData icon, String label, VoidCallback? onTap, {Color color = Colors.white, required String tooltip}) => Semantics(
          button: true,
          label: tooltip,
          excludeSemantics: true,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
              child: Column(children: [
                Icon(icon, size: 34, color: color, shadows: shadow),
                if (label.isNotEmpty) Text(label, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700, shadows: shadow)),
              ]),
            ),
          ),
        );
    return GestureDetector(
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
        const IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, stops: [0, 0.15, 0.6, 1], colors: [Color(0x66000000), Colors.transparent, Colors.transparent, Color(0xAA000000)]),
            ),
          ),
        ),
        if (widget.actions)
          Positioned(
            right: 6,
            bottom: 12,
            child: Column(children: [
              Semantics(
                button: true,
                label: 'Perfil de ${owner['username']}',
                excludeSemantics: true,
                child: GestureDetector(
                  onTap: () => openProfile(context, owner['username'] as String),
                  child: Container(
                    padding: const EdgeInsets.all(2),
                    decoration: const BoxDecoration(shape: BoxShape.circle, color: Colors.white),
                    child: Avatar(user: owner, size: 46),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              rail(_liked ? Icons.favorite_rounded : Icons.favorite_border_rounded, compact(_likes), api.user.value == null ? null : _toggleLike,
                  color: _liked ? fucsia : Colors.white, tooltip: _liked ? 'Quitar me gusta, $_likes' : 'Me gusta, $_likes'),
              rail(Icons.mode_comment_rounded, compact(_comments), _openComments, tooltip: 'Comentarios, $_comments'),
              rail(Icons.more_horiz_rounded, '', _more, tooltip: 'Más opciones'),
            ]),
          ),
        Positioned(
          left: 14,
          right: widget.actions ? 84 : 14,
          bottom: 16,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            GestureDetector(
              onTap: () => openProfile(context, owner['username'] as String),
              child: Text('@${owner['username']}', style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800, shadows: shadow)),
            ),
            if (caption?.isNotEmpty ?? false)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(caption!, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 15, height: 1.3, shadows: shadow)),
              ),
          ]),
        ),
      ]),
    );
  }
}


/// Comentarios de un video. Devuelve el total al cerrar para actualizar el contador.
class CommentsSheet extends StatefulWidget {
  const CommentsSheet({super.key, required this.videoId, required this.ownerId});
  final String videoId, ownerId;
  @override
  State<CommentsSheet> createState() => _CommentsSheetState();
}

class _CommentsSheetState extends State<CommentsSheet> with Busy {
  final _text = TextEditingController();
  List<Json> _items = [];
  int? _count;

  @override
  void initState() {
    super.initState();
    run(() async => _items = (((await api.request('GET', '/videos/${widget.videoId}/comments')) as Json)['items'] as List).cast<Json>());
  }

  Future<void> _send() => run(() async {
        final body = _text.text.trim();
        if (body.isEmpty) return;
        final c = await api.request('POST', '/videos/${widget.videoId}/comments', body: {'body': body}) as Json;
        _text.clear();
        _items.insert(0, c);
        _count = (_count ?? _items.length);
      });

  Future<void> _remove(Json c) => run(() async {
        await api.request('DELETE', '/videos/comments/${c['id']}');
        _items.remove(c);
        _count = _items.length;
      });

  @override
  Widget build(BuildContext context) {
    final me = api.user.value?['id'];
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
            Text('Comentarios', style: display(20)),
            errorLine(context),
            Expanded(
              child: _items.isEmpty && !loading
                  ? const Center(child: Text('Sé la primera persona en comentar', style: TextStyle(color: muted)))
                  : ListView(children: [
                      for (final c in _items)
                        ListTile(
                          leading: Avatar(user: c['user'] as Json, size: 36),
                          title: Text('@${(c['user'] as Json)['username']}', style: const TextStyle(fontSize: 13, color: muted)),
                          subtitle: Text('${c['body']}', style: const TextStyle(color: ink, fontSize: 15)),
                          trailing: (c['user'] as Json)['id'] == me || widget.ownerId == me
                              ? IconButton(tooltip: 'Borrar comentario', icon: const Icon(Icons.delete_outline), onPressed: loading ? null : () => _remove(c))
                              : null,
                        ),
                    ]),
            ),
            if (api.user.value != null)
              SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
                  child: Row(children: [
                    Expanded(child: TextField(controller: _text, maxLength: 500, decoration: const InputDecoration(hintText: 'Escribe un comentario', counterText: '', isDense: true))),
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
    builder: (c) => Scaffold(
          backgroundColor: Colors.black,
          body: Stack(children: [
            Positioned.fill(child: VideoFeed(initial: videos, initialIndex: index)),
            SafeArea(child: IconButton(tooltip: 'Volver', icon: const Icon(Icons.arrow_back_rounded, color: Colors.white, size: 28, shadows: [Shadow(blurRadius: 8)]), onPressed: () => Navigator.pop(c))),
          ]),
        )));

/// Grilla de 3 columnas pegadas con el número de vistas.
class VideoGrid extends StatelessWidget {
  const VideoGrid({super.key, required this.videos, this.badge, this.onLongPress});
  final List<Json> videos;
  final Widget? Function(Json v)? badge;
  final void Function(Json v)? onLongPress;

  @override
  Widget build(BuildContext context) => GridView.builder(
        shrinkWrap: true,
        padding: EdgeInsets.zero,
        physics: const NeverScrollableScrollPhysics(),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, childAspectRatio: 3 / 4, crossAxisSpacing: 2, mainAxisSpacing: 2),
        itemCount: videos.length,
        itemBuilder: (context, i) {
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
        },
      );
}

/// 1234 → "1.2 mil", 4600000 → "4.6 mill.".
String compact(Object? n) {
  final v = (n as num?) ?? 0;
  String f(num x) => x.toStringAsFixed(x < 10 ? 1 : 0).replaceAll(RegExp(r'\.0$'), '');
  if (v >= 1000000) return '${f(v / 1000000)} mill.';
  if (v >= 1000) return '${f(v / 1000)} mil';
  return '$v';
}

class ExploreScreen extends StatefulWidget {
  const ExploreScreen({super.key});
  @override
  State<ExploreScreen> createState() => _ExploreScreenState();
}

class _ExploreScreenState extends State<ExploreScreen> {
  final _q = TextEditingController();
  List<Json> _categories = [], _videos = [], _users = [];
  String? _category, _error;
  bool _loading = true, _searching = false;

  @override
  void initState() {
    super.initState();
    api.request('GET', '/categories').then((c) {
      if (mounted) setState(() => _categories = (c as List).cast<Json>());
    }).catchError((_) {});
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final q = _q.text.trim();
      if (q.length >= 2) {
        final r = await api.request('GET', '/search?q=${Uri.encodeQueryComponent(q)}') as Json;
        _videos = (r['videos'] as List).cast<Json>();
        _users = (r['users'] as List).cast<Json>();
        _searching = true;
      } else {
        final r = await api.request('GET', '/explore${_category == null ? '' : '?categoryId=$_category'}') as Json;
        _videos = (r['items'] as List).cast<Json>();
        _users = [];
        _searching = false;
      }
    } catch (e) {
      _error = errorText(e);
    }
    if (mounted) setState(() => _loading = false);
  }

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
          child: ListView(children: [
            if (!_searching && _categories.isNotEmpty)
              SizedBox(
                height: 56,
                child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), children: [
                  for (final c in [<String, dynamic>{'id': null, 'name': 'Tendencias'}, ..._categories])
                    Padding(
                      padding: const EdgeInsets.all(4),
                      child: ChoiceChip(
                        label: Text(c['name'] as String),
                        selected: _category == c['id'],
                        onSelected: (_) {
                          _category = c['id'] as String?;
                          _load();
                        },
                      ),
                    ),
                ]),
              ),
            if (_loading) const LinearProgressIndicator(),
            if (_error != null)
              ListTile(title: Text(_error!), trailing: TextButton(onPressed: _load, child: const Text('Reintentar'))),
            for (final u in _users)
              ListTile(
                leading: Avatar(user: u, size: 44),
                title: Text('${u['displayName']}'),
                subtitle: Text('@${u['username']}'),
                onTap: () => openProfile(context, u['username'] as String),
              ),
            if (!_loading && _error == null && _videos.isEmpty && _users.isEmpty)
              Padding(
                padding: const EdgeInsets.all(32),
                child: Text(_searching ? 'Sin resultados' : 'Aún no hay tendencias', textAlign: TextAlign.center),
              ),
            VideoGrid(videos: _videos),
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
          ? Center(child: loading ? const TapzaLoader() : errorLine(context))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(children: [
                ProfileHeader(profile: p),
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
                      if ((p['store'] as Json?)?['whatsappNumber'] != null) ...[
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            style: _compactButton,
                            onPressed: () => openWhatsApp(context, (p['store'] as Json)['whatsappNumber'] as String, 'Hola, te vi en Tapza 👋'),
                            icon: const Icon(Icons.call_outlined, size: 20),
                            label: const Text('WhatsApp'),
                          ),
                        ),
                      ],
                    ]),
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

/// Cabecera de perfil: foto a la izquierda, cifras a la derecha, nombre y biografía debajo.
class ProfileHeader extends StatelessWidget {
  const ProfileHeader({super.key, required this.profile, this.onAvatarTap});
  final Json profile;
  final VoidCallback? onAvatarTap;

  @override
  Widget build(BuildContext context) {
    final p = profile;
    Widget stat(Object? n, String label) => Expanded(
          child: Semantics(
            label: '${n ?? 0} $label',
            excludeSemantics: true,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(children: [
                Text(compact((n as num?) ?? 0), style: display(16)),
                Text(label, style: const TextStyle(fontSize: 12, color: muted)),
              ]),
            ),
          ),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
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
                    padding: const EdgeInsets.all(2),
                    decoration: const BoxDecoration(shape: BoxShape.circle, color: paper),
                    child: Avatar(user: p, size: 68),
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
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(
                padding: const EdgeInsets.only(left: 6),
                child: Text('${p['displayName'] ?? p['username']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: display(16)),
              ),
              const SizedBox(height: 8),
              Row(children: [stat(p['videos'], 'shorts'), stat(p['followers'], 'seguidores'), stat(p['following'], 'seguidos')]),
            ]),
          ),
        ]),
        if ((p['bio'] as String?)?.isNotEmpty ?? false) Padding(padding: const EdgeInsets.only(top: 12), child: Text(p['bio'] as String, style: const TextStyle(fontSize: 14, height: 1.35))),
        if ((p['website'] as String?)?.isNotEmpty ?? false)
          InkWell(
            onTap: () => launchUrl(Uri.parse(RegExp(r'^https?://').hasMatch(p['website'] as String) ? p['website'] as String : 'https://${p['website']}'), mode: LaunchMode.externalApplication),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(children: [
                const Icon(Icons.link_rounded, size: 18, color: fucsiaDark),
                const SizedBox(width: 4),
                Flexible(
                  child: Text((p['website'] as String).replaceFirst(RegExp(r'^https?://(www\.)?'), ''),
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: fucsiaDark, fontWeight: FontWeight.w700)),
                ),
              ]),
            ),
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
  'PENDING_REVIEW': ('En revisión', brandLime, inkDark),
  'READY': ('Publicado', brandPurple, Colors.white),
  'REJECTED': ('Rechazado', Color(0xFFB3261E), Colors.white),
};

class _MyProfileScreenState extends State<MyProfileScreen> with Busy {
  final _picker = ImagePicker();
  Json? _profile;
  List<Json> _videos = [];
  int _unread = 0, _tab = 0;
  String? _status;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() => run(() async {
        final r = await Future.wait([
          api.request('GET', '/users/${Uri.encodeComponent((api.user.value?['username'] ?? widget.user['username']) as String)}'),
          api.request('GET', '/videos/mine'),
          api.request('GET', '/users/me/notifications'),
        ]);
        _profile = r[0] as Json;
        _videos = (r[1] as List).cast<Json>();
        _unread = (r[2] as Json)['unread'] as int;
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
            tooltip: _unread > 0 ? 'Notificaciones, $_unread sin leer' : 'Notificaciones',
            icon: Badge(isLabelVisible: _unread > 0, label: Text('$_unread'), backgroundColor: fucsia, textColor: ink, child: const Icon(Icons.favorite_border_rounded, size: 27)),
            onPressed: () async {
              await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const NotificationsScreen()));
              _load();
            },
          ),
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
          ProfileHeader(profile: _profile ?? widget.user, onAvatarTap: loading ? null : _changeAvatar),
          if (_status != null) ...[const LinearProgressIndicator(), Padding(padding: const EdgeInsets.all(8), child: Text(_status!, textAlign: TextAlign.center))],
          Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: errorLine(context)),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
            child: Material(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SellerScreen())),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
                  child: Row(children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(seller ? 'Mi tienda' : 'Vender en Tapza', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 2),
                        Text(seller ? '$views vistas en tus videos publicados' : 'Abre tu tienda y vende siempre o en vivo', style: const TextStyle(color: muted)),
                      ]),
                    ),
                    const Icon(Icons.chevron_right_rounded, color: muted),
                  ]),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
            child: Row(children: [
              _grey('Editar perfil', loading ? null : _edit),
              const SizedBox(width: 8),
              _grey('Compartir perfil', _share),
            ]),
          ),
          ProfileTabs(
            selected: _tab,
            onSelect: (i) => setState(() => _tab = i),
            tabs: [
              (Icons.grid_on_rounded, 'Shorts', 0),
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
  return url == null ? fallback : netImage(url, decodeWidth: width, fit: BoxFit.cover, fallback: fallback);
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
      ('Cómo usas Tapza', [
        (Icons.favorite_border_rounded, 'Notificaciones', null, () => push(const NotificationsScreen())),
        (Icons.stars_rounded, 'Amigos y súper amigos', 'Quienes se siguen mutuamente contigo', () => push(const FriendsScreen())),
        (Icons.shopping_bag_outlined, 'Carrito', 'Lo que agregaste o separaste en un LIVE', () => push(const HoldsScreen(active: true))),
        (Icons.receipt_long_outlined, 'Mis compras', null, () => push(const MyOrdersScreen())),
        (Icons.block_rounded, 'Bloqueados y silenciados', null, () => push(const BlocksScreen())),
      ]),
      ('Tus herramientas', [
        (Icons.storefront_outlined, hasRole(widget.user, ['SELLER']) ? 'Mi tienda' : 'Vender en Tapza', 'Productos, pedidos y pagos', () => push(const SellerScreen())),
        (Icons.groups_outlined, 'Comunidades', null, () => push(const CommunitiesScreen())),
        if (mod) (Icons.shield_outlined, 'Moderación', 'Revisión de videos y reportes', () => push(const ModerationScreen())),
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
        const SizedBox(height: 24),
      ]),
    );
  }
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
          if (list == null && loading) const Padding(padding: EdgeInsets.all(32), child: Center(child: TapzaLoader())),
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

class CaptionDialog extends StatefulWidget {
  const CaptionDialog({super.key});
  @override
  State<CaptionDialog> createState() => _CaptionDialogState();
}

class _CaptionDialogState extends State<CaptionDialog> {
  final _caption = TextEditingController();
  bool _rights = false;

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Descripción'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
                controller: _caption,
                maxLength: 500,
                maxLines: 3,
                decoration: const InputDecoration(hintText: 'Cuenta de qué trata (opcional)')),
            // El backend exige esta declaración (rightsConfirmed); se marca de forma consciente, nunca por defecto.
            CheckboxListTile(
              value: _rights,
              onChanged: (v) => setState(() => _rights = v ?? false),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text('El video, la música y las imágenes son míos o tengo permiso para usarlos, '
                  'y cumple los términos y las normas de comunidad'),
            ),
            const Text('Todo video pasa por revisión. Subir contenido ajeno puede retirar el video y suspender tu cuenta.',
                style: TextStyle(fontSize: 12)),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
          TextButton(
              onPressed: _rights ? () => Navigator.pop(context, _caption.text.trim()) : null, child: const Text('Enviar a revisión')),
        ],
      );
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
      'COMMENT' => '@${p['username']} comentó tu video',
      'LIVE_STARTED' => switch (p['audience'] ?? (p['closeFriends'] == true ? 'CLOSE_FRIENDS' : null)) {
          'FRIENDS' => 'Empezó un LIVE para amigos: ${p['title'] ?? ''}',
          'CLOSE_FRIENDS' => 'Empezó un LIVE para súper amigos: ${p['title'] ?? ''}',
          _ => 'Empezó un LIVE: ${p['title'] ?? ''}',
        },
      'ORDER_UPDATED' => orderNotice('${p['status']}'),
      'SYSTEM' => switch (p['kind']) {
          'COMMUNITY_PAYMENT_PENDING' => 'Tienes un pago de membresía por revisar en tu comunidad',
          'COMMUNITY_PAYMENT_APPROVED' => 'Aprobaron tu pago: ya tienes acceso a la comunidad por 30 días',
          'COMMUNITY_PAYMENT_REJECTED' => 'Rechazaron tu pago de membresía${p['reason'] == null ? '' : ': ${p['reason']}'}',
          _ => 'Notificación',
        },
      'MODERATION' when p['decision'] == 'APPROVED' =>
        p['limited'] == true ? 'Tu video se publicó con alcance limitado (solo perfil y seguidores)' : 'Tu video fue aprobado y ya está publicado',
      'MODERATION' => 'Tu video fue retirado: ${p['note'] ?? ''}${p['suspended'] == true ? '. Tu cuenta fue suspendida.' : ''}',
      _ => 'Notificación',
    };
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Notificaciones')),
        body: loading
            ? const Center(child: TapzaLoader())
            : ListView(children: [
                errorLine(context),
                if (_items.isEmpty) const Padding(padding: EdgeInsets.all(32), child: Text('Sin notificaciones', textAlign: TextAlign.center)),
                for (final n in _items)
                  ListTile(
                    leading: Icon(n['readAt'] == null ? Icons.circle : Icons.circle_outlined, size: 12, color: brandCoral),
                    title: Text(_text(n)),
                    subtitle: Text('${n['createdAt']}'.substring(0, 10)),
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

/// Denunciar un video o un mensaje del chat (targetType 'DIRECT_MESSAGE'; sin derechos de autor).
Future<void> showReportSheet(BuildContext context, String id, {String targetType = 'VIDEO'}) async {
  final video = targetType == 'VIDEO';
  final reason = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (c) => ListView(shrinkWrap: true, children: [
      ListTile(title: Text(video ? '¿Por qué denuncias este video?' : '¿Por qué denuncias este mensaje?', style: const TextStyle(fontWeight: FontWeight.w700))),
      for (final MapEntry(:key, :value) in reportReasons.entries)
        if (video || key != 'COPYRIGHT') ListTile(title: Text(value), onTap: () => Navigator.pop(c, key)),
    ]),
  );
  if (reason == null || !context.mounted) return;
  await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ReportScreen(videoId: id, reason: reason, targetType: targetType)));
}

/// Confirmación de la denuncia. Derechos de autor exige los datos del titular (aviso de retiro).
class ReportScreen extends StatefulWidget {
  const ReportScreen({super.key, required this.videoId, required this.reason, this.targetType = 'VIDEO'});
  final String videoId, reason, targetType;
  @override
  State<ReportScreen> createState() => _ReportScreenState();
}

class _ReportScreenState extends State<ReportScreen> with Busy {
  final _details = TextEditingController(), _name = TextEditingController(), _email = TextEditingController();
  final _work = TextEditingController(), _url = TextEditingController();
  bool _holder = false, _goodFaith = false;
  bool get _copyright => widget.reason == 'COPYRIGHT';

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
        appBar: AppBar(title: Text(reportReasons[widget.reason]!)),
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
            TextField(controller: _details, maxLength: 1000, maxLines: 4, decoration: const InputDecoration(labelText: 'Detalles (opcional)')),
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
    if (items == null) return Padding(padding: const EdgeInsets.all(32), child: Center(child: loading ? const TapzaLoader(size: 40) : errorLine(context)));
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

/// Enlace público del perfil: una página web que abre la app (sirve para el QR y para WhatsApp).
String profileLink(String username) => '${apiUrl.replaceFirst(RegExp(r'/api/v1/?$'), '')}/u/${Uri.encodeComponent(username)}';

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
                onPressed: () => SharePlus.instance.share(ShareParams(text: 'Sígueme en Tapza: $link')),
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
