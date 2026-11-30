import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:video_player/video_player.dart';
import 'api.dart';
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
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    refreshHolds();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: IndexedStack(index: _tab, children: [
          const HomeScreen(),
          const ExploreScreen(),
          const CommunitiesScreen(),
          HoldsScreen(active: _tab == 3),
          MyProfileScreen(user: widget.user),
        ]),
        bottomNavigationBar: ValueListenableBuilder(
          valueListenable: holdsCount,
          builder: (_, n, _) => NavigationBar(
            labelBehavior: NavigationDestinationLabelBehavior.alwaysHide,
            height: 58,
            selectedIndex: _tab,
            onDestinationSelected: (i) {
              setState(() => _tab = i);
              if (i == 3) refreshHolds();
            },
            destinations: [
              const NavigationDestination(icon: Icon(Icons.home_outlined, size: 28), selectedIcon: Icon(Icons.home_rounded, size: 28), label: 'Inicio'),
              const NavigationDestination(icon: Icon(Icons.search_rounded, size: 28), selectedIcon: Icon(Icons.manage_search_rounded, size: 30), label: 'Explorar'),
              const NavigationDestination(icon: Icon(Icons.groups_outlined, size: 28), selectedIcon: Icon(Icons.groups_rounded, size: 28), label: 'Comunidades'),
              NavigationDestination(
                icon: Badge(isLabelVisible: n > 0, label: Text('$n'), backgroundColor: coral, textColor: ink, child: const Icon(Icons.shopping_bag_outlined, size: 28)),
                selectedIcon: Badge(isLabelVisible: n > 0, label: Text('$n'), backgroundColor: coral, textColor: ink, child: const Icon(Icons.shopping_bag_rounded, size: 28)),
                label: 'Separados',
              ),
              NavigationDestination(
                icon: ValueListenableBuilder(valueListenable: api.user, builder: (_, u, _) => Avatar(user: u ?? widget.user, size: 30)),
                selectedIcon: Container(
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: ink, width: 2)),
                  child: ValueListenableBuilder(valueListenable: api.user, builder: (_, u, _) => Avatar(user: u ?? widget.user, size: 28)),
                ),
                label: 'Perfil',
              ),
            ],
          ),
        ),
      );
}

/// Inicio: "Siguiendo" (videos y LIVEs de la gente) y "Compras" (LIVEs de venta). "Crear" abre las opciones de publicar.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  bool _shop = false;

  // Siguiendo; si aún no sigue a nadie, lo reciente de la comunidad para que el inicio nunca quede vacío.
  static Future<Json> _feed(String? cursor) async {
    final c = cursor == null ? '' : '&cursor=$cursor';
    if (cursor == null || !cursor.startsWith('fy:')) {
      final r = await api.request('GET', '/feed?tab=following${cursor == null ? '' : c}') as Json;
      if ((r['items'] as List).isNotEmpty || cursor != null) return r;
    }
    final r = await api.request('GET', '/feed?tab=for_you${cursor == null ? '' : '&cursor=${cursor.replaceFirst('fy:', '')}'}') as Json;
    return {'items': r['items'], 'nextCursor': r['nextCursor'] == null ? null : 'fy:${r['nextCursor']}'};
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          titleSpacing: 16,
          title: Row(children: [
            Text('liveza', style: display(24, weight: FontWeight.w800)),
            // En teléfonos angostos se achica en vez de cortar el texto.
            Expanded(
              child: Align(
                alignment: Alignment.centerRight,
                child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(999), border: Border.all(color: line)),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    for (final (label, shop) in [('Siguiendo', false), ('Compras', true)])
                      Semantics(
                        selected: _shop == shop,
                        button: true,
                        child: Material(
                          color: _shop == shop ? ink : Colors.transparent,
                          shape: const StadiumBorder(),
                          child: InkWell(
                            customBorder: const StadiumBorder(),
                            onTap: () => setState(() => _shop = shop),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                              child: Text(label, maxLines: 1, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: _shop == shop ? Colors.white : muted)),
                            ),
                          ),
                        ),
                      ),
                  ]),
                ),
              ),
              ),
            ),
          ]),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: IconButton.filled(
                tooltip: 'Crear',
                style: IconButton.styleFrom(backgroundColor: coral, foregroundColor: ink),
                icon: const Icon(Icons.add_rounded, size: 26),
                onPressed: () => showCreateSheet(context),
              ),
            ),
          ],
        ),
        body: IndexedStack(index: _shop ? 1 : 0, children: [
          Column(children: [
            const LiveStrip(),
            Expanded(child: VideoFeed(load: _feed, empty: 'Todavía no hay videos publicados')),
          ]),
          const ShopHome(),
        ]),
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
    builder: (c) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text('Crear', style: display(20)),
        const SizedBox(height: 10),
        const Divider(),
        _CreateRow(icon: Icons.slow_motion_video_rounded, label: 'Video', onTap: () => go(const CreateScreen(mode: CreateMode.video), full: true)),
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
  messenger.showSnackBar(const SnackBar(content: Text('Subiendo video… puede tardar unos minutos'), duration: Duration(seconds: 3)));
  try {
    await api.publishVideo(video.path, caption: caption);
    messenger.showSnackBar(const SnackBar(content: Text('Video enviado. Lo revisaremos antes de publicarlo y te avisaremos')));
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(errorText(e))));
  }
}

/// Feed vertical por cursor. Con [initial] arranca desde una lista ya cargada (grilla de perfil o Explorar).
class VideoFeed extends StatefulWidget {
  const VideoFeed({super.key, this.load, this.initial, this.initialIndex = 0, this.empty = 'No hay videos'});
  final Loader? load;
  final List<Json>? initial;
  final int initialIndex;
  final String empty;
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
            ? const CircularProgressIndicator()
            : Column(mainAxisSize: MainAxisSize.min, children: [
                Text(_error ?? widget.empty, textAlign: TextAlign.center, style: const TextStyle(color: muted)),
                TextButton(onPressed: _refresh, child: const Text('Reintentar')),
              ]),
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
        itemBuilder: (_, i) => VideoPage(key: ValueKey(_items[i]['id']), video: _items[i], active: i == _current),
      ),
    );
  }
}

/// Un video dentro de su marco (no a pantalla completa): autor arriba, acciones en fila abajo.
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

  @override
  Widget build(BuildContext context) {
    final v = widget.video, owner = v['owner'] as Json, c = _c;
    final thumb = v['thumbnailUrl'] as String?;
    final caption = v['caption'] as String?;
    Widget action(IconData icon, String label, VoidCallback? onTap, {Color color = ink, String? tooltip}) => Semantics(
          button: true,
          label: tooltip ?? label,
          child: InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(icon, size: 24, color: color),
                if (label.isNotEmpty) ...[const SizedBox(width: 6), Text(label, style: const TextStyle(fontWeight: FontWeight.w600))],
              ]),
            ),
          ),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        InkWell(
          onTap: () => openProfile(context, owner['username'] as String),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(children: [
              Avatar(user: owner, size: 36),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${owner['displayName'] ?? owner['username']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text('@${owner['username']}', style: const TextStyle(color: muted, fontSize: 13)),
                ]),
              ),
            ]),
          ),
        ),
        Expanded(
          child: GestureDetector(
            onTap: () {
              if (c == null || !c.value.isInitialized) return;
              c.value.isPlaying ? c.pause() : c.play();
              setState(() {});
            },
            onDoubleTap: api.user.value == null || _liked ? null : _toggleLike,
            child: ClipRRect(
              borderRadius: card,
              child: Stack(fit: StackFit.expand, children: [
                const ColoredBox(color: ink),
                if (c != null && c.value.isInitialized)
                  FittedBox(fit: BoxFit.cover, clipBehavior: Clip.hardEdge, child: SizedBox(width: c.value.size.width, height: c.value.size.height, child: VideoPlayer(c)))
                else if (thumb != null)
                  Image.network(thumb, fit: BoxFit.cover, errorBuilder: (_, _, _) => const SizedBox()),
                if (c != null && c.value.isInitialized && !c.value.isPlaying)
                  const Center(child: Icon(Icons.play_arrow_rounded, size: 72, color: Colors.white70, semanticLabel: 'En pausa')),
              ]),
            ),
          ),
        ),
        if (caption?.isNotEmpty ?? false)
          Padding(padding: const EdgeInsets.only(top: 10), child: Text(caption!, maxLines: 2, overflow: TextOverflow.ellipsis)),
        if (widget.actions)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Row(children: [
              action(_liked ? Icons.favorite : Icons.favorite_border, '$_likes', api.user.value == null ? null : _toggleLike,
                  color: _liked ? coral : ink, tooltip: _liked ? 'Quitar me gusta, $_likes' : 'Me gusta, $_likes'),
              action(Icons.chat_bubble_outline, '$_comments', _openComments, tooltip: 'Comentarios, $_comments'),
              const Spacer(),
              action(Icons.flag_outlined, '', api.user.value == null ? null : () => showReportSheet(context, v['id'] as String), tooltip: 'Denunciar'),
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
    builder: (_) => Scaffold(appBar: AppBar(), body: VideoFeed(initial: videos, initialIndex: index))));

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
                _thumb(v),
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
              hintText: 'Buscar personas, videos o #etiquetas',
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
      appBar: AppBar(title: Text('@${widget.username}'), actions: [
        if (p != null && api.user.value != null)
          PopupMenuButton<String?>(
            tooltip: 'Más opciones',
            onSelected: _block,
            itemBuilder: (_) => [
              if (p['isFriend'] == true)
                PopupMenuItem(value: 'CLOSE', child: Text(p['isCloseFriend'] == true ? 'Quitar de súper amigos' : 'Agregar a súper amigos')),
              ...p['blockedAs'] == null
                  ? const [PopupMenuItem(value: 'MUTE', child: Text('Silenciar')), PopupMenuItem(value: 'BLOCK', child: Text('Bloquear'))]
                  : [PopupMenuItem(value: null, child: Text(p['blockedAs'] == 'BLOCK' ? 'Desbloquear' : 'Dejar de silenciar'))],
            ],
          ),
      ]),
      body: p == null
          ? Center(child: loading ? const CircularProgressIndicator() : errorLine(context))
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
                    child: p['isFollowing'] == true
                        ? OutlinedButton.icon(
                            onPressed: loading ? null : _follow,
                            icon: Icon(p['isFriend'] == true ? Icons.people_alt_rounded : Icons.check_rounded, size: 20),
                            label: Text(p['isFriend'] == true ? 'Amigos' : 'Siguiendo'),
                          )
                        : submit(p['followsMe'] == true ? 'Seguir también' : 'Seguir', _follow),
                  ),
                if (_videos.isEmpty) const Padding(padding: EdgeInsets.all(32), child: Text('Sin videos publicados', textAlign: TextAlign.center)),
                VideoGrid(videos: _videos),
              ]),
            ),
    );
  }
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
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${n ?? 0}', style: display(20)),
              Text(label, style: const TextStyle(fontSize: 13, color: muted)),
            ]),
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
                  decoration: const BoxDecoration(shape: BoxShape.circle, gradient: LinearGradient(colors: [coral, Color(0xFFE11D48), Color(0xFF7C3AED)])),
                  child: Container(
                    padding: const EdgeInsets.all(2),
                    decoration: const BoxDecoration(shape: BoxShape.circle, color: cream),
                    child: Avatar(user: p, size: 80),
                  ),
                ),
                if (onAvatarTap != null)
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: Container(
                      decoration: BoxDecoration(color: ink, shape: BoxShape.circle, border: Border.all(color: cream, width: 2)),
                      padding: const EdgeInsets.all(2),
                      child: const Icon(Icons.add_rounded, color: Colors.white, size: 20),
                    ),
                  ),
              ]),
            ),
          ),
          const SizedBox(width: 20),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${p['displayName'] ?? p['username']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: display(18)),
              const SizedBox(height: 8),
              Row(children: [stat(p['videos'], 'videos'), stat(p['followers'], 'seguidores'), stat(p['following'], 'seguidos')]),
            ]),
          ),
        ]),
        if ((p['bio'] as String?)?.isNotEmpty ?? false) Padding(padding: const EdgeInsets.only(top: 12), child: Text(p['bio'] as String, style: const TextStyle(fontSize: 15, height: 1.35))),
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
          api.request('GET', '/users/${Uri.encodeComponent(widget.user['username'] as String)}'),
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
    final name = TextEditingController(text: '${_profile?['displayName'] ?? ''}');
    final bio = TextEditingController(text: '${_profile?['bio'] ?? ''}');
    final save = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Editar perfil'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: name, maxLength: 50, decoration: const InputDecoration(labelText: 'Nombre')),
          TextField(controller: bio, maxLength: 300, maxLines: 3, decoration: const InputDecoration(labelText: 'Biografía')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Guardar')),
        ],
      ),
    );
    if (save != true) return;
    await run(() async {
      final u = await api.request('PATCH', '/users/me', body: {'displayName': name.text.trim(), 'bio': bio.text.trim()}) as Json;
      api.user.value = {...?api.user.value, ...u};
      await _load();
    });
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
            textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
          ),
          onPressed: onPressed,
          child: Text(label),
        ),
      );

  Future<void> _share() async {
    final u = _profile?['username'] ?? widget.user['username'];
    await Clipboard.setData(ClipboardData(text: 'Sígueme en LIVEZA: @$u'));
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Copiado. Pégalo donde quieras compartirlo')));
  }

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
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(tooltip: 'Crear', icon: const Icon(Icons.add_box_outlined, size: 28), onPressed: () => showCreateSheet(context)),
        centerTitle: true,
        title: Text('${_profile?['username'] ?? widget.user['username']}', style: display(19)),
        actions: [
          IconButton(
            tooltip: _unread > 0 ? 'Notificaciones, $_unread sin leer' : 'Notificaciones',
            icon: Badge(isLabelVisible: _unread > 0, label: Text('$_unread'), backgroundColor: coral, textColor: ink, child: const Icon(Icons.favorite_border_rounded, size: 27)),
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
                        Text(seller ? 'Mi tienda' : 'Vender en LIVEZA', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 2),
                        Text(seller ? '$views vistas en tus videos publicados' : 'Abre tu tienda y vende en tus LIVE', style: const TextStyle(color: muted)),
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
          Row(children: [
            for (final (i, icon, label) in [(0, Icons.grid_on_rounded, 'Publicados'), (1, Icons.hourglass_top_rounded, 'En revisión')])
              Expanded(
                child: Semantics(
                  selected: _tab == i,
                  button: true,
                  label: label,
                  excludeSemantics: true,
                  child: InkWell(
                    onTap: () => setState(() => _tab = i),
                    child: Container(
                      height: 48,
                      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: _tab == i ? ink : line, width: _tab == i ? 2 : 1))),
                      child: Badge(
                        isLabelVisible: i == 1 && review.isNotEmpty,
                        label: Text('${review.length}'),
                        backgroundColor: coral,
                        textColor: ink,
                        alignment: const AlignmentDirectional(0.25, -0.6),
                        child: Center(child: Icon(icon, size: 26, color: _tab == i ? ink : muted)),
                      ),
                    ),
                  ),
                ),
              ),
          ]),
          if (_tab == 0) ...[
            if (published.isEmpty)
              _empty(Icons.slow_motion_video_rounded, 'Comparte tu primer video', 'Lo que publiques aparecerá aquí.', 'Crear', () => showCreateSheet(context)),
            VideoGrid(videos: published, onLongPress: _videoOptions),
          ] else ...[
            if (review.isEmpty) _empty(Icons.verified_outlined, 'Nada en revisión', 'Cuando subas un video, aquí verás si ya se aprobó.', null, null),
            for (final v in review)
              ListTile(
                leading: ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: SizedBox(width: 44, height: 58, child: _thumb(v)),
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
          if (action != null) TextButton(onPressed: onAction, child: Text(action, style: const TextStyle(color: Color(0xFFD9431F), fontWeight: FontWeight.w700, fontSize: 15))),
        ]),
      );
}

/// Portada de video; sin miniatura, degradado con ícono de reproducir.
Widget _thumb(Json v) {
  final fallback = DecoratedBox(
    decoration: BoxDecoration(gradient: gradientFor('${v['id']}')),
    child: const Center(child: Icon(Icons.play_arrow_rounded, color: Colors.white, size: 30)),
  );
  final url = v['thumbnailUrl'] as String?;
  return url == null ? fallback : Image.network(url, fit: BoxFit.cover, errorBuilder: (_, _, _) => fallback);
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
      ('Cómo usas LIVEZA', [
        (Icons.favorite_border_rounded, 'Notificaciones', null, () => push(const NotificationsScreen())),
        (Icons.stars_rounded, 'Amigos y súper amigos', 'Quienes se siguen mutuamente contigo', () => push(const FriendsScreen())),
        (Icons.receipt_long_outlined, 'Mis compras', null, () => push(const MyOrdersScreen())),
        (Icons.block_rounded, 'Bloqueados y silenciados', null, () => push(const BlocksScreen())),
      ]),
      ('Tus herramientas', [
        (Icons.storefront_outlined, hasRole(widget.user, ['SELLER']) ? 'Mi tienda' : 'Vender en LIVEZA', 'Productos, pedidos y pagos', () => push(const SellerScreen())),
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
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 5),
          Text(label, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: color)),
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
          if (list == null && loading) const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator())),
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
            ? const Center(child: CircularProgressIndicator())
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

Future<void> showReportSheet(BuildContext context, String videoId) async {
  final reason = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (c) => ListView(shrinkWrap: true, children: [
      const ListTile(title: Text('¿Por qué denuncias este video?', style: TextStyle(fontWeight: FontWeight.w700))),
      for (final MapEntry(:key, :value) in reportReasons.entries) ListTile(title: Text(value), onTap: () => Navigator.pop(c, key)),
    ]),
  );
  if (reason == null || !context.mounted) return;
  await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ReportScreen(videoId: videoId, reason: reason)));
}

/// Confirmación de la denuncia. Derechos de autor exige los datos del titular (aviso de retiro).
class ReportScreen extends StatefulWidget {
  const ReportScreen({super.key, required this.videoId, required this.reason});
  final String videoId, reason;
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
          'targetType': 'VIDEO',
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
