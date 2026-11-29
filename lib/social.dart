import 'package:flutter/material.dart';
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
            selectedIndex: _tab,
            onDestinationSelected: (i) {
              setState(() => _tab = i);
              if (i == 3) refreshHolds();
            },
            destinations: [
              const NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Inicio'),
              const NavigationDestination(icon: Icon(Icons.search), label: 'Explorar'),
              const NavigationDestination(icon: Icon(Icons.groups_outlined), selectedIcon: Icon(Icons.groups), label: 'Comunidad', tooltip: 'Comunidades'),
              NavigationDestination(
                icon: Badge(isLabelVisible: n > 0, label: Text('$n'), backgroundColor: coral, textColor: ink, child: const Icon(Icons.shopping_bag_outlined)),
                selectedIcon: Badge(isLabelVisible: n > 0, label: Text('$n'), backgroundColor: coral, textColor: ink, child: const Icon(Icons.shopping_bag)),
                label: 'Separados',
              ),
              const NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: 'Perfil'),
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

/// Opciones de "Crear": subir un video, hacer un LIVE o publicar en una comunidad.
Future<void> showCreateSheet(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 8), child: Align(alignment: Alignment.centerLeft, child: Text('Crear', style: display(22)))),
          ListTile(
            leading: const Icon(Icons.video_library_outlined),
            title: const Text('Subir un video'),
            subtitle: const Text('Comparte lo que haces. No tienes que vender nada'),
            onTap: () {
              Navigator.pop(c);
              publishVideoFlow(context);
            },
          ),
          ListTile(
            leading: const Icon(Icons.sensors),
            title: const Text('Hacer un LIVE'),
            subtitle: const Text('Conversa en vivo o vende con tu tienda'),
            onTap: () {
              Navigator.pop(c);
              Navigator.of(context).push(MaterialPageRoute(builder: (_) => const GoLiveScreen()));
            },
          ),
          ListTile(
            leading: const Icon(Icons.forum_outlined),
            title: const Text('Publicar en una comunidad'),
            onTap: () {
              Navigator.pop(c);
              Navigator.of(context).push(MaterialPageRoute(builder: (_) => const CommunitiesScreen(pickToPost: true)));
            },
          ),
          const SizedBox(height: 12),
        ]),
      ),
    );

/// Elegir video, describirlo, declarar derechos y enviarlo a revisión.
Future<void> publishVideoFlow(BuildContext context) async {
  final messenger = ScaffoldMessenger.of(context);
  final video = await ImagePicker().pickVideo(source: ImageSource.gallery, maxDuration: const Duration(minutes: 3));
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

/// Grilla 3 columnas de portadas 9:16.
class VideoGrid extends StatelessWidget {
  const VideoGrid({super.key, required this.videos, this.badge});
  final List<Json> videos;
  final Widget? Function(Json v)? badge;

  @override
  Widget build(BuildContext context) => GridView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, childAspectRatio: 9 / 16, crossAxisSpacing: 2, mainAxisSpacing: 2),
        itemCount: videos.length,
        itemBuilder: (context, i) {
          final v = videos[i];
          return Semantics(
            button: true,
            label: 'Video: ${v['caption'] ?? 'sin descripción'}',
            child: InkWell(
              onTap: () => openVideos(context, videos, i),
              child: Stack(fit: StackFit.expand, children: [
                ColoredBox(color: inkDark.withValues(alpha: 0.1)),
                if (v['thumbnailUrl'] != null)
                  Image.network(v['thumbnailUrl'] as String, fit: BoxFit.cover, errorBuilder: (_, _, _) => const SizedBox()),
                if (badge?.call(v) case final b?) Positioned(left: 4, top: 4, child: b),
                Positioned(
                  left: 4,
                  bottom: 4,
                  child: Row(children: [
                    const Icon(Icons.play_arrow, size: 16, color: Colors.white),
                    Text('${v['viewCount'] ?? 0}', style: const TextStyle(color: Colors.white, fontSize: 12, shadows: [Shadow(blurRadius: 4)])),
                  ]),
                ),
              ]),
            ),
          );
        },
      );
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
              prefixIcon: const Icon(Icons.search),
              isDense: true,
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
                leading: CircleAvatar(
                    backgroundColor: brandPurple,
                    foregroundImage: u['avatarUrl'] == null ? null : NetworkImage(u['avatarUrl'] as String),
                    child: const Icon(Icons.person, color: Colors.white)),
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
            itemBuilder: (_) => p['blockedAs'] == null
                ? const [PopupMenuItem(value: 'MUTE', child: Text('Silenciar')), PopupMenuItem(value: 'BLOCK', child: Text('Bloquear'))]
                : [PopupMenuItem(value: null, child: Text(p['blockedAs'] == 'BLOCK' ? 'Desbloquear' : 'Dejar de silenciar'))],
          ),
      ]),
      body: p == null
          ? Center(child: loading ? const CircularProgressIndicator() : errorLine(context))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(children: [
                ProfileHeader(profile: p),
                errorLine(context),
                if (api.user.value != null && p['blockedAs'] != 'BLOCK')
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
                    child: p['isFollowing'] == true
                        ? OutlinedButton(onPressed: loading ? null : _follow, child: const Text('Siguiendo'))
                        : submit('Seguir', _follow),
                  ),
                if (_videos.isEmpty) const Padding(padding: EdgeInsets.all(32), child: Text('Sin videos publicados', textAlign: TextAlign.center)),
                VideoGrid(videos: _videos),
              ]),
            ),
    );
  }
}

class ProfileHeader extends StatelessWidget {
  const ProfileHeader({super.key, required this.profile, this.onAvatarTap});
  final Json profile;
  final VoidCallback? onAvatarTap;

  @override
  Widget build(BuildContext context) {
    final p = profile, avatar = p['avatarUrl'] as String?;
    Widget stat(String n, String label) => Expanded(
        child: Column(children: [Text(n, style: Theme.of(context).textTheme.titleLarge), Text(label)]));
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(children: [
        Semantics(
          button: onAvatarTap != null,
          label: onAvatarTap != null ? 'Cambiar foto de perfil' : 'Foto de perfil',
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onAvatarTap,
            child: CircleAvatar(
              radius: 44,
              backgroundColor: brandPurple,
              foregroundImage: avatar == null ? null : NetworkImage(avatar),
              child: Icon(onAvatarTap != null ? Icons.add_a_photo : Icons.person, color: Colors.white),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text('${p['displayName']}', style: Theme.of(context).textTheme.titleLarge),
        Text('@${p['username']}'),
        if ((p['bio'] as String?)?.isNotEmpty ?? false) Padding(padding: const EdgeInsets.only(top: 8), child: Text(p['bio'] as String, textAlign: TextAlign.center)),
        if (p['followers'] != null) ...[
          const SizedBox(height: 12),
          Row(children: [stat('${p['videos']}', 'Videos'), stat('${p['followers']}', 'Seguidores'), stat('${p['following']}', 'Siguiendo')]),
        ],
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
  int _unread = 0;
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

  Future<void> _publishVideo() async {
    final video = await _picker.pickVideo(source: ImageSource.gallery, maxDuration: const Duration(minutes: 3));
    if (video == null || !mounted) return;
    final caption = await showDialog<String>(context: context, builder: (_) => const CaptionDialog());
    if (caption == null) return; // canceló
    setState(() => _status = 'Subiendo video… puede tardar unos minutos');
    await run(() async {
      await api.publishVideo(video.path, caption: caption);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Video enviado. Lo revisaremos antes de publicarlo y te avisaremos el resultado')));
      }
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

  @override
  Widget build(BuildContext context) {
    final mod = hasRole(widget.user, ['MODERATOR', 'ADMIN']);
    return Scaffold(
      appBar: AppBar(title: const Text('Mi perfil'), actions: [
        IconButton(
          tooltip: _unread > 0 ? 'Notificaciones, $_unread sin leer' : 'Notificaciones',
          icon: Badge(isLabelVisible: _unread > 0, label: Text('$_unread'), child: const Icon(Icons.notifications_outlined)),
          onPressed: () async {
            await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const NotificationsScreen()));
            _load();
          },
        ),
        PopupMenuButton<String>(
          tooltip: 'Más opciones',
          onSelected: (v) => switch (v) {
            'edit' => _edit(),
            'blocks' => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const BlocksScreen())),
            'orders' => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const MyOrdersScreen())),
            'mod' => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ModerationScreen())),
            _ => api.logout(),
          },
          itemBuilder: (_) => [
            const PopupMenuItem(value: 'edit', child: Text('Editar perfil')),
            const PopupMenuItem(value: 'orders', child: Text('Mis compras')),
            if (mod) const PopupMenuItem(value: 'mod', child: Text('Moderación')),
            const PopupMenuItem(value: 'blocks', child: Text('Bloqueados y silenciados')),
            const PopupMenuItem(value: 'logout', child: Text('Cerrar sesión')),
          ],
        ),
      ]),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(children: [
          ProfileHeader(profile: _profile ?? widget.user, onAvatarTap: loading ? null : _changeAvatar),
          if (_status != null) ...[const LinearProgressIndicator(), Text(_status!, textAlign: TextAlign.center)],
          errorLine(context),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Row(children: [
              Expanded(child: submit('Subir video', _publishVideo)),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.sensors, size: 20),
                  label: const Text('Hacer LIVE'),
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const GoLiveScreen())),
                ),
              ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: OutlinedButton.icon(
              icon: const Icon(Icons.storefront_outlined, size: 20),
              label: Text(hasRole(widget.user, ['SELLER']) ? 'Mi tienda' : 'Vender en LIVEZA'),
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SellerScreen())),
            ),
          ),
          for (final v in _videos)
            ListTile(
              leading: SizedBox(
                width: 40,
                child: v['thumbnailUrl'] == null ? const Icon(Icons.movie) : Image.network(v['thumbnailUrl'] as String, fit: BoxFit.cover, errorBuilder: (_, _, _) => const Icon(Icons.movie)),
              ),
              title: Text((v['caption'] as String?)?.isNotEmpty == true ? v['caption'] as String : 'Sin descripción', maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text([
                if (v['limited'] == true) 'Visible solo en tu perfil y para seguidores',
                if (v['reviewNote'] != null) 'Motivo: ${v['reviewNote']}',
                if (v['status'] == 'READY') '${v['viewCount']} vistas · ${v['likeCount']} me gusta',
              ].join('\n')),
              isThreeLine: v['reviewNote'] != null,
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                StatusChip(status: v['status'] as String),
                IconButton(tooltip: 'Eliminar video', icon: const Icon(Icons.delete_outline), onPressed: loading ? null : () => _delete(v)),
              ]),
              onTap: v['status'] == 'READY' ? () => openVideos(context, [v], 0) : null,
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
      'LIVE_STARTED' => 'Empezó un LIVE: ${p['title'] ?? ''}',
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
