import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:video_player/video_player.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'api.dart';
import 'live.dart' show openLive;
import 'main.dart' show Busy;
import 'social.dart' show videoSrc;
import 'theme.dart';

typedef Json = Map<String, dynamic>;

const postCategories = {'GENERAL': 'General', 'QUESTION': 'Preguntas', 'PROGRESS': 'Avances', 'ANNOUNCEMENT': 'Anuncios'};
const eventKinds = {'LIVE': 'LIVE', 'CHALLENGE': 'Reto', 'MEETUP': 'Encuentro'};
const _months = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'];
String when(String iso) {
  final d = DateTime.parse(iso).toLocal();
  return '${d.day} ${_months[d.month - 1]} · ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

/// Insignia de nivel sobre el avatar (como en el diseño).
class LevelAvatar extends StatelessWidget {
  const LevelAvatar({super.key, required this.user, required this.level, this.size = 40});
  final Json user;
  final int level;
  final double size;
  @override
  Widget build(BuildContext context) => Stack(clipBehavior: Clip.none, children: [
        Avatar(user: user, size: size),
        Positioned(
          right: -4,
          bottom: -4,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
            decoration: BoxDecoration(color: ink, borderRadius: BorderRadius.circular(999), border: Border.all(color: paper, width: 2)),
            child: Text('$level', semanticsLabel: 'Nivel $level', style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w800)),
          ),
        ),
      ]);
}

// ======================= Lista =======================

class CommunitiesScreen extends StatefulWidget {
  const CommunitiesScreen({super.key, this.pickToPost = false});
  final bool pickToPost; // abierta desde "Crear": al elegir una comunidad se escribe la publicación
  @override
  State<CommunitiesScreen> createState() => _CommunitiesScreenState();
}

class _CommunitiesScreenState extends State<CommunitiesScreen> with Busy {
  List<Json> _mine = [], _discover = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() => run(() async {
        // Sin cuenta solo se descubre: "Mis comunidades" necesita sesión.
        final r = await Future.wait([api.user.value == null ? Future.value(const []) : api.request('GET', '/communities/mine'), api.request('GET', '/communities')]);
        _mine = (r[0] as List).cast<Json>();
        final mineIds = _mine.map((c) => c['id']).toSet();
        _discover = (r[1] as List).cast<Json>().where((c) => !mineIds.contains(c['id'])).toList();
      });

  Future<void> _open(Json c) async {
    final nav = Navigator.of(context);
    if (widget.pickToPost) {
      await nav.push(MaterialPageRoute(builder: (_) => NewPostScreen(communityId: c['id'] as String, staff: c['role'] != 'MEMBER')));
      return nav.pop();
    }
    await nav.push(MaterialPageRoute(builder: (_) => CommunityScreen(slug: c['slug'] as String)));
    _load();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.pickToPost ? '¿Dónde publicas?' : 'Comunidades'), actions: [
          if (!widget.pickToPost)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: IconButton.filled(
                tooltip: 'Crear comunidad',
                style: IconButton.styleFrom(backgroundColor: fucsia, foregroundColor: ink),
                icon: const Icon(Icons.group_add_rounded),
                onPressed: () async {
                  final c = await Navigator.of(context).push<Json>(MaterialPageRoute(builder: (_) => const CommunityForm()));
                  if (c != null) {
                    await _load();
                    if (mounted) _open(c);
                  }
                },
              ),
            ),
        ]),
        body: RefreshIndicator(
          onRefresh: _load,
          child: ListView(padding: EdgeInsets.fromLTRB(16, 0, 16, 24 + MediaQuery.paddingOf(context).bottom), children: [
            errorLine(context),
            if (_mine.isNotEmpty) ...[
              Text('Tus comunidades', style: display(18)),
              const SizedBox(height: 8),
              for (final c in _mine) _tile(c, mine: true),
              const SizedBox(height: 20),
            ],
            if (widget.pickToPost && _mine.isEmpty && !loading)
              const Padding(padding: EdgeInsets.all(24), child: Text('Únete a una comunidad para publicar en ella', textAlign: TextAlign.center, style: TextStyle(color: muted))),
            if (!widget.pickToPost) ...[
              Text('Descubrir', style: display(18)),
              const SizedBox(height: 4),
              const Text('Grupos para aprender, mostrar avances y conversar en vivo.', style: TextStyle(color: muted)),
              const SizedBox(height: 8),
              if (!loading && _discover.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Text('Aún no hay más comunidades. ¡Crea la primera!', textAlign: TextAlign.center, style: TextStyle(color: muted))),
              for (final c in _discover) _tile(c),
            ],
          ]),
        ),
      );

  Widget _tile(Json c, {bool mine = false}) => Card(
        margin: const EdgeInsets.only(bottom: 10),
        child: InkWell(
          borderRadius: card,
          onTap: () => _open(c),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: SizedBox(
                  width: 56,
                  height: 56,
                  child: c['coverUrl'] == null
                      ? TopicTile(seed: '${c['id']}', name: '${c['name']}')
                      : netImage(c['coverUrl'] as String, fit: BoxFit.cover),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${c['name']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text(
                    mine && c['active'] == false
                        ? 'Membresía vencida · toca para renovar'
                        : mine
                            ? 'Nivel ${c['level']} · ${c['memberCount']} miembros'
                            : '${c['memberCount']} miembros · ${priceLabel(c['price']).toLowerCase()}',
                    style: TextStyle(color: mine && c['active'] == false ? danger : muted, fontSize: 13),
                  ),
                ]),
              ),
              const Icon(Icons.chevron_right, color: muted),
            ]),
          ),
        ),
      );
}

class CommunityForm extends StatefulWidget {
  const CommunityForm({super.key});
  @override
  State<CommunityForm> createState() => _CommunityFormState();
}

class _CommunityFormState extends State<CommunityForm> with Busy {
  final _name = TextEditingController(), _desc = TextEditingController();
  XFile? _cover;
  bool _paid = false;

  Future<void> _save() => run(() async {
        final nav = Navigator.of(context);
        final cover = _cover == null ? null : await api.uploadMedia('cover', _cover!.path);
        final c = await api.request('POST', '/communities', body: {
          'name': _name.text.trim(),
          if (_desc.text.trim().isNotEmpty) 'description': _desc.text.trim(),
          'coverPublicId': ?cover,
        }) as Json;
        // De pago: se pide el precio y el Yape/Plin enseguida.
        if (_paid) await nav.push(MaterialPageRoute(builder: (_) => MembershipScreen(community: c, startPaid: true)));
        nav.pop(c);
      });

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Nueva comunidad')),
        body: ListView(padding: const EdgeInsets.all(20), children: [
          TextField(controller: _name, maxLength: 60, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Nombre')),
          TextField(controller: _desc, maxLength: 500, maxLines: 3, decoration: const InputDecoration(labelText: 'De qué trata')),
          OutlinedButton.icon(
            icon: const Icon(Icons.image_outlined),
            label: Text(_cover == null ? 'Agregar portada (opcional)' : 'Portada lista · cambiar'),
            onPressed: () async {
              final f = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1600, imageQuality: 85);
              if (f != null) setState(() => _cover = f);
            },
          ),
          const SizedBox(height: 16),
          SegmentedButton<bool>(
            segments: const [ButtonSegment(value: false, label: Text('Gratis')), ButtonSegment(value: true, label: Text('De pago mensual'))],
            selected: {_paid},
            onSelectionChanged: (s) => setState(() => _paid = s.first),
          ),
          const SizedBox(height: 8),
          Text(_paid ? 'Luego eliges el precio y dónde te pagan (Yape o Plin).' : 'Cualquiera puede unirse. Puedes ponerle precio más adelante.',
              style: const TextStyle(color: muted, fontSize: 13)),
          errorLine(context),
          const SizedBox(height: 20),
          submit('Crear comunidad', _name.text.trim().length < 3 ? null : _save),
        ]),
      );
}

// ======================= Grupo =======================

class CommunityScreen extends StatefulWidget {
  const CommunityScreen({super.key, required this.slug});
  final String slug;
  @override
  State<CommunityScreen> createState() => _CommunityScreenState();
}

class _CommunityScreenState extends State<CommunityScreen> with Busy {
  Json? _c;
  int _version = 0; // fuerza recarga de las pestañas al publicar

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() => run(() async {
        _c = await api.request('GET', '/communities/${widget.slug}') as Json;
        _version++;
      });

  Future<void> _pay() async {
    final c = await Navigator.of(context).push<Json>(MaterialPageRoute(builder: (_) => CommunityPayScreen(community: _c!)));
    if (c != null && mounted) setState(() => _c = c);
  }

  Future<void> _menu(String action) async {
    final nav = Navigator.of(context);
    switch (action) {
      case 'leave':
        return _join(false);
      case 'renew':
        return _pay();
      case 'membership':
        final c = await nav.push<Json>(MaterialPageRoute(builder: (_) => MembershipScreen(community: _c!)));
        if (c != null) _load();
      case 'payments':
        await nav.push(MaterialPageRoute(builder: (_) => CommunityPaymentsScreen(communityId: _c!['id'] as String)));
        _load();
    }
  }

  Future<void> _join(bool on) => run(() async {
        await api.request(on ? 'POST' : 'DELETE', '/communities/${_c!['id']}/join');
        _c = await api.request('GET', '/communities/${widget.slug}') as Json;
        _version++;
      });

  @override
  Widget build(BuildContext context) {
    final c = _c;
    if (c == null) return Scaffold(appBar: AppBar(), body: Center(child: loading ? const VentigoLoader() : errorLine(context)));
    final me = c['me'] as Json?;
    final staff = me != null && me['role'] != 'MEMBER';
    final inside = me != null && me['active'] != false; // miembro con acceso vigente
    final owner = me?['role'] == 'OWNER';
    final pendingPayments = (me?['pendingPayments'] as int?) ?? 0;
    final id = c['id'] as String;
    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          title: Text('${c['name']}'),
          actions: [
            if (owner && pendingPayments > 0)
              IconButton(
                tooltip: 'Pagos por revisar, $pendingPayments',
                icon: Badge(label: Text('$pendingPayments'), backgroundColor: fucsia, textColor: ink, child: const Icon(Icons.payments_outlined)),
                onPressed: () => _menu('payments'),
              ),
            if (me != null)
              PopupMenuButton<String>(
                tooltip: 'Más opciones',
                onSelected: _menu,
                itemBuilder: (_) => [
                  if (owner) PopupMenuItem(value: 'membership', child: Text('Precio y membresía · ${priceLabel(c['price'])}')),
                  if (owner && c['price'] != null) PopupMenuItem(value: 'payments', child: Text('Pagos por revisar ($pendingPayments)')),
                  if (!owner && c['price'] != null && me['paidUntil'] != null)
                    PopupMenuItem(value: 'renew', child: Text('Renovar membresía · vence el ${_day(me['paidUntil'] as String)}')),
                  if (!owner) const PopupMenuItem(value: 'leave', child: Text('Salir de la comunidad')),
                ],
              ),
          ],
          bottom: !inside
              ? null
              : const TabBar(
                  isScrollable: true,
                  tabAlignment: TabAlignment.start,
                  labelColor: ink,
                  unselectedLabelColor: muted,
                  indicatorColor: fucsia,
                  tabs: [Tab(text: 'Comunidad'), Tab(text: 'Clases'), Tab(text: 'Calendario'), Tab(text: 'Ranking')],
                ),
        ),
        floatingActionButton: !inside
            ? null
            : FloatingActionButton.extended(
                backgroundColor: ink,
                foregroundColor: Colors.white,
                icon: const Icon(Icons.edit_outlined),
                label: const Text('Publicar'),
                onPressed: () async {
                  final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => NewPostScreen(communityId: id, staff: staff)));
                  if (ok == true) setState(() => _version++);
                },
              ),
        body: !inside
            ? ListView(padding: const EdgeInsets.all(20), children: [
                c['coverUrl'] != null
                    ? ClipRRect(borderRadius: card, child: AspectRatio(aspectRatio: 2, child: netImage(c['coverUrl'] as String, fit: BoxFit.cover)))
                    : TopicTile(seed: '${c['id']}', name: '${c['name']}', size: 160, radius: 20, aspect: 2),
                const SizedBox(height: 16),
                Text('${c['name']}', style: display(26)),
                const SizedBox(height: 6),
                Text('${c['memberCount']} miembros · ${c['courses']} clases · ${priceLabel(c['price']).toLowerCase()}', style: const TextStyle(color: muted)),
                if (c['description'] != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text('${c['description']}')),
                const SizedBox(height: 12),
                Row(children: [Avatar(user: c['owner'] as Json, size: 32), const SizedBox(width: 8), Text('Creada por @${(c['owner'] as Json)['username']}', style: const TextStyle(color: muted))]),
                errorLine(context),
                const SizedBox(height: 24),
                if (me != null && !inside)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text('Tu membresía venció${me['paidUntil'] == null ? '' : ' el ${_day(me['paidUntil'] as String)}'}. Renueva para volver a entrar.',
                        style: const TextStyle(color: danger, fontWeight: FontWeight.w600)),
                  ),
                if (c['price'] == null)
                  submit('Unirme gratis', () => _join(true))
                else if (c['pendingPayment'] != null)
                  const _Info('Enviaste tu pago. El dueño lo está revisando y te avisaremos al aprobarlo.')
                else
                  submit(me == null ? 'Unirme por ${priceLabel(c['price'])}' : 'Renovar por ${priceLabel(c['price'])}', _pay),
              ])
            : TabBarView(key: ValueKey(_version), children: [
                _PostsTab(communityId: id, me: me),
                _CoursesTab(communityId: id, staff: staff, level: me['level'] as int),
                _EventsTab(communityId: id, staff: staff),
                _RankingTab(communityId: id),
              ]),
      ),
    );
  }
}

class _PostsTab extends StatefulWidget {
  const _PostsTab({required this.communityId, required this.me});
  final String communityId;
  final Json me;
  @override
  State<_PostsTab> createState() => _PostsTabState();
}

class _PostsTabState extends State<_PostsTab> with Busy {
  List<Json> _posts = [];
  String? _category, _cursor;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool more = false}) => run(() async {
        final q = [if (_category != null) 'category=$_category', if (more && _cursor != null) 'cursor=$_cursor'].join('&');
        final r = await api.request('GET', '/communities/${widget.communityId}/posts${q.isEmpty ? '' : '?$q'}') as Json;
        final items = (r['items'] as List).cast<Json>();
        _posts = more ? [..._posts, ...items] : items;
        _cursor = r['nextCursor'] as String?;
      });

  Future<void> _like(Json p) async {
    final on = p['likedByMe'] != true;
    setState(() {
      p['likedByMe'] = on;
      p['likeCount'] = (p['likeCount'] as int) + (on ? 1 : -1);
    });
    try {
      await api.request(on ? 'POST' : 'DELETE', '/posts/${p['id']}/like');
    } catch (e) {
      if (mounted) setState(() => p['likedByMe'] = !on);
    }
  }

  @override
  Widget build(BuildContext context) {
    final me = widget.me;
    final next = me['nextLevelAt'] as int?;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 96), children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: line)),
          child: Row(children: [
            LevelAvatar(user: api.user.value ?? const {}, level: me['level'] as int, size: 36),
            const SizedBox(width: 12),
            Expanded(
              child: Text(next == null ? 'Nivel ${me['level']} · el máximo' : 'Nivel ${me['level']} · ${me['points']} ${me['points'] == 1 ? 'punto' : 'puntos'}. Te faltan ${next - (me['points'] as int)} me gusta para subir',
                  style: const TextStyle(fontSize: 13)),
            ),
          ]),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 40,
          child: ListView(scrollDirection: Axis.horizontal, children: [
            for (final e in [const MapEntry<String?, String>(null, 'Todo'), ...postCategories.entries])
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text(e.value),
                  selected: _category == e.key,
                  onSelected: (_) {
                    _category = e.key;
                    _load();
                  },
                ),
              ),
          ]),
        ),
        errorLine(context),
        if (!loading && _posts.isEmpty) const Padding(padding: EdgeInsets.all(32), child: Text('Aún no hay publicaciones. ¡Escribe la primera!', textAlign: TextAlign.center, style: TextStyle(color: muted))),
        for (final p in _posts) _post(p),
        if (_cursor != null) TextButton(onPressed: loading ? null : () => _load(more: true), child: const Text('Ver más')),
      ]),
    );
  }

  Widget _post(Json p) {
    final a = p['author'] as Json;
    return Card(
      margin: const EdgeInsets.only(top: 12),
      child: InkWell(
        borderRadius: card,
        onTap: () async {
          await Navigator.of(context).push(MaterialPageRoute(builder: (_) => PostScreen(post: p, staff: widget.me['role'] != 'MEMBER')));
          _load();
        },
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              LevelAvatar(user: a, level: a['level'] as int? ?? 1, size: 34),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${a['displayName'] ?? a['username']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text('${postCategories[p['category']]} · ${when(p['createdAt'] as String)}', style: const TextStyle(color: muted, fontSize: 12)),
                ]),
              ),
              if (p['pinnedAt'] != null) const Icon(Icons.push_pin, size: 18, semanticLabel: 'Fijada'),
            ]),
            const SizedBox(height: 10),
            Text('${p['title']}', style: display(17)),
            const SizedBox(height: 4),
            Text('${p['body']}', maxLines: 4, overflow: TextOverflow.ellipsis),
            if (p['imageUrl'] != null) Padding(padding: const EdgeInsets.only(top: 10), child: ClipRRect(borderRadius: BorderRadius.circular(14), child: netImage(p['imageUrl'] as String))),
            const SizedBox(height: 6),
            Row(children: [
              IconButton(
                tooltip: p['likedByMe'] == true ? 'Quitar me gusta' : 'Me gusta',
                onPressed: () => _like(p),
                icon: Icon(p['likedByMe'] == true ? Icons.favorite : Icons.favorite_border, color: p['likedByMe'] == true ? fucsia : ink, size: 20),
              ),
              Text('${p['likeCount']}'),
              const SizedBox(width: 12),
              const Icon(Icons.chat_bubble_outline, size: 20),
              const SizedBox(width: 6),
              Text('${p['commentCount']}'),
            ]),
          ]),
        ),
      ),
    );
  }
}

class NewPostScreen extends StatefulWidget {
  const NewPostScreen({super.key, required this.communityId, this.staff = false});
  final String communityId;
  final bool staff;
  @override
  State<NewPostScreen> createState() => _NewPostScreenState();
}

class _NewPostScreenState extends State<NewPostScreen> with Busy {
  final _title = TextEditingController(), _body = TextEditingController();
  String _category = 'GENERAL';
  XFile? _image;

  Future<void> _save() => run(() async {
        final nav = Navigator.of(context);
        final img = _image == null ? null : await api.uploadMedia('cover', _image!.path);
        await api.request('POST', '/communities/${widget.communityId}/posts', body: {
          'title': _title.text.trim(),
          'body': _body.text.trim(),
          'category': _category,
          'imagePublicId': ?img,
        });
        nav.pop(true);
      });

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Nueva publicación')),
        body: ListView(padding: const EdgeInsets.all(20), children: [
          Wrap(spacing: 8, children: [
            for (final e in postCategories.entries)
              if (e.key != 'ANNOUNCEMENT' || widget.staff) ChoiceChip(label: Text(e.value), selected: _category == e.key, onSelected: (_) => setState(() => _category = e.key)),
          ]),
          const SizedBox(height: 12),
          TextField(controller: _title, maxLength: 120, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Título')),
          TextField(controller: _body, maxLength: 5000, maxLines: 6, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Escribe aquí')),
          OutlinedButton.icon(
            icon: const Icon(Icons.image_outlined),
            label: Text(_image == null ? 'Agregar foto (opcional)' : 'Foto lista · cambiar'),
            onPressed: () async {
              final f = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1600, imageQuality: 85);
              if (f != null) setState(() => _image = f);
            },
          ),
          errorLine(context),
          const SizedBox(height: 20),
          submit('Publicar', _title.text.trim().length < 3 || _body.text.trim().isEmpty ? null : _save),
        ]),
      );
}

class PostScreen extends StatefulWidget {
  const PostScreen({super.key, required this.post, this.staff = false});
  final Json post;
  final bool staff;
  @override
  State<PostScreen> createState() => _PostScreenState();
}

class _PostScreenState extends State<PostScreen> with Busy {
  final _text = TextEditingController();
  List<Json> _comments = [];

  @override
  void initState() {
    super.initState();
    run(() async => _comments = ((await api.request('GET', '/posts/${widget.post['id']}/comments')) as List).cast<Json>());
  }

  Future<void> _send() => run(() async {
        if (_text.text.trim().isEmpty) return;
        _comments.add(await api.request('POST', '/posts/${widget.post['id']}/comments', body: {'body': _text.text.trim()}) as Json);
        _text.clear();
      });

  @override
  Widget build(BuildContext context) {
    final p = widget.post, a = p['author'] as Json;
    final mine = a['id'] == api.user.value?['id'];
    return Scaffold(
      appBar: AppBar(actions: [
        if (widget.staff || mine)
          PopupMenuButton<String>(
            tooltip: 'Más opciones',
            onSelected: (v) => run(() async {
              final nav = Navigator.of(context);
              if (v == 'pin') await api.request('POST', '/posts/${p['id']}/pin');
              if (v == 'delete') await api.request('DELETE', '/posts/${p['id']}');
              nav.pop();
            }),
            itemBuilder: (_) => [
              if (widget.staff) PopupMenuItem(value: 'pin', child: Text(p['pinnedAt'] == null ? 'Fijar arriba' : 'Soltar')),
              const PopupMenuItem(value: 'delete', child: Text('Eliminar')),
            ],
          ),
      ]),
      body: Column(children: [
        Expanded(
          child: ListView(padding: const EdgeInsets.all(20), children: [
            Row(children: [
              LevelAvatar(user: a, level: a['level'] as int? ?? 1),
              const SizedBox(width: 12),
              Text('${a['displayName'] ?? a['username']}', style: const TextStyle(fontWeight: FontWeight.w700)),
            ]),
            const SizedBox(height: 14),
            Text('${p['title']}', style: display(22)),
            const SizedBox(height: 8),
            Text('${p['body']}', style: const TextStyle(height: 1.45)),
            if (p['imageUrl'] != null) Padding(padding: const EdgeInsets.only(top: 12), child: ClipRRect(borderRadius: card, child: netImage(p['imageUrl'] as String))),
            const Divider(height: 32),
            Text('Comentarios', style: display(17)),
            errorLine(context),
            if (!loading && _comments.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Text('Sin comentarios todavía', style: TextStyle(color: muted))),
            for (final c in _comments)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Avatar(user: c['author'] as Json, size: 34),
                title: Text('@${(c['author'] as Json)['username']}', style: const TextStyle(color: muted, fontSize: 13)),
                subtitle: Text('${c['body']}', style: const TextStyle(color: ink, fontSize: 15)),
              ),
          ]),
        ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 8, 8),
            child: Row(children: [
              Expanded(child: TextField(controller: _text, maxLength: 2000, decoration: const InputDecoration(hintText: 'Comenta…', counterText: '', isDense: true))),
              IconButton(tooltip: 'Enviar', onPressed: loading ? null : _send, icon: const Icon(Icons.send)),
            ]),
          ),
        ),
      ]),
    );
  }
}

// ======================= Clases =======================

class _CoursesTab extends StatefulWidget {
  const _CoursesTab({required this.communityId, required this.staff, required this.level});
  final String communityId;
  final bool staff;
  final int level;
  @override
  State<_CoursesTab> createState() => _CoursesTabState();
}

class _CoursesTabState extends State<_CoursesTab> with Busy {
  List<Json> _courses = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() => run(() async => _courses = ((await api.request('GET', '/communities/${widget.communityId}/courses')) as List).cast<Json>());

  Future<void> _newCourse() async {
    final title = TextEditingController(), desc = TextEditingController();
    var level = 1;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text('Nueva clase'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: title, maxLength: 120, decoration: const InputDecoration(labelText: 'Título')),
            TextField(controller: desc, maxLength: 1000, maxLines: 2, decoration: const InputDecoration(labelText: 'Descripción')),
            Row(children: [
              const Expanded(child: Text('Se abre en el nivel')),
              DropdownButton<int>(value: level, items: [for (var i = 1; i <= 9; i++) DropdownMenuItem(value: i, child: Text('$i'))], onChanged: (v) => set(() => level = v!)),
            ]),
          ]),
          actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')), TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Crear'))],
        ),
      ),
    );
    if (ok != true) return;
    await run(() async {
      await api.request('POST', '/communities/${widget.communityId}/courses', body: {'title': title.text.trim(), if (desc.text.trim().isNotEmpty) 'description': desc.text.trim(), 'minLevel': level});
      _courses = ((await api.request('GET', '/communities/${widget.communityId}/courses')) as List).cast<Json>();
    });
  }

  @override
  Widget build(BuildContext context) => RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 96), children: [
          if (widget.staff) OutlinedButton.icon(icon: const Icon(Icons.add), label: const Text('Nueva clase'), onPressed: _newCourse),
          errorLine(context),
          if (!loading && _courses.isEmpty) const Padding(padding: EdgeInsets.all(32), child: Text('Aún no hay clases', textAlign: TextAlign.center, style: TextStyle(color: muted))),
          for (final c in _courses)
            Card(
              margin: const EdgeInsets.only(top: 12),
              child: InkWell(
                borderRadius: card,
                onTap: c['locked'] == true
                    ? () => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Se abre al llegar al nivel ${c['minLevel']}. Sube participando en la comunidad')))
                    : () async {
                        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => CourseScreen(courseId: c['id'] as String, staff: widget.staff)));
                        _load();
                      },
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Expanded(child: Text('${c['title']}', style: display(17))),
                      if (c['locked'] == true) Row(children: [const Icon(Icons.lock_outline, size: 16, color: muted), Text(' Nivel ${c['minLevel']}', style: const TextStyle(color: muted, fontSize: 13))]),
                    ]),
                    if (c['description'] != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text('${c['description']}', style: const TextStyle(color: muted))),
                    const SizedBox(height: 10),
                    LinearProgressIndicator(
                      value: (c['lessons'] as int) == 0 ? 0 : (c['completed'] as int) / (c['lessons'] as int),
                      backgroundColor: line,
                      color: green,
                      minHeight: 6,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    const SizedBox(height: 6),
                    Text('${c['completed']} de ${c['lessons']} lecciones', style: const TextStyle(color: muted, fontSize: 12)),
                  ]),
                ),
              ),
            ),
        ]),
      );
}

class CourseScreen extends StatefulWidget {
  const CourseScreen({super.key, required this.courseId, this.staff = false});
  final String courseId;
  final bool staff;
  @override
  State<CourseScreen> createState() => _CourseScreenState();
}

class _CourseScreenState extends State<CourseScreen> with Busy {
  Json? _c;
  int _open = 0;
  VideoPlayerController? _player;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _player?.dispose();
    super.dispose();
  }

  Future<void> _load() => run(() async {
        _c = await api.request('GET', '/courses/${widget.courseId}') as Json;
        _play();
      });

  List<Json> get _lessons => ((_c?['lessons'] as List?) ?? const []).cast<Json>();

  Future<void> _play() async {
    _player?.dispose();
    _player = null;
    if (_lessons.isEmpty) return;
    final v = _lessons[_open]['video'] as Json?;
    if (v == null) return setState(() {});
    final p = _player = VideoPlayerController.networkUrl(Uri.parse(videoSrc(v['playbackUrl'] as String)));
    try {
      await p.initialize();
    } catch (_) {}
    if (mounted) setState(() {});
  }

  Future<void> _toggle(Json l) => run(() async {
        final on = l['completed'] != true;
        await api.request(on ? 'POST' : 'DELETE', '/lessons/${l['id']}/complete');
        l['completed'] = on;
      });

  Future<void> _addLesson() async {
    final mine = ((await api.request('GET', '/videos/mine')) as List).cast<Json>().where((v) => v['status'] == 'READY').toList();
    if (!mounted) return;
    final title = TextEditingController(), body = TextEditingController();
    String? videoId;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text('Nueva lección'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(controller: title, maxLength: 120, decoration: const InputDecoration(labelText: 'Título')),
              TextField(controller: body, maxLength: 5000, maxLines: 3, decoration: const InputDecoration(labelText: 'Contenido (opcional)')),
              DropdownButtonFormField<String?>(
                initialValue: videoId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Video (uno tuyo ya publicado)'),
                items: [
                  const DropdownMenuItem(value: null, child: Text('Sin video')),
                  for (final v in mine) DropdownMenuItem(value: v['id'] as String, child: Text('${(v['caption'] as String?)?.isNotEmpty == true ? v['caption'] : 'Video sin descripción'}', overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (v) => set(() => videoId = v),
              ),
            ]),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')), TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Agregar'))],
        ),
      ),
    );
    if (ok != true) return;
    await run(() async {
      await api.request('POST', '/courses/${widget.courseId}/lessons', body: {'title': title.text.trim(), if (body.text.trim().isNotEmpty) 'body': body.text.trim(), 'videoId': ?videoId});
      _c = await api.request('GET', '/courses/${widget.courseId}') as Json;
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = _c, lessons = _lessons, p = _player;
    final lesson = lessons.isEmpty ? null : lessons[_open];
    return Scaffold(
      appBar: AppBar(title: Text('${c?['title'] ?? 'Clase'}'), actions: [
        if (widget.staff) IconButton(tooltip: 'Agregar lección', icon: const Icon(Icons.add), onPressed: _addLesson),
      ]),
      body: c == null
          ? Center(child: loading ? const VentigoLoader() : errorLine(context))
          : ListView(padding: const EdgeInsets.all(16), children: [
              if (lesson?['video'] != null)
                ClipRRect(
                  borderRadius: card,
                  child: AspectRatio(
                    aspectRatio: p != null && p.value.isInitialized ? p.value.aspectRatio : 16 / 9,
                    child: p != null && p.value.isInitialized
                        ? GestureDetector(onTap: () => setState(() => p.value.isPlaying ? p.pause() : p.play()), child: Stack(fit: StackFit.expand, children: [
                              VideoPlayer(p),
                              if (!p.value.isPlaying) const Center(child: Icon(Icons.play_circle_fill, size: 64, color: Colors.white70)),
                            ]))
                        : const ColoredBox(color: ink, child: Center(child: VentigoLoader())),
                  ),
                ),
              if (lesson != null) ...[
                const SizedBox(height: 14),
                Text('${lesson['title']}', style: display(20)),
                if (lesson['body'] != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text('${lesson['body']}', style: const TextStyle(height: 1.45))),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  icon: Icon(lesson['completed'] == true ? Icons.check_circle : Icons.radio_button_unchecked, color: lesson['completed'] == true ? green : ink),
                  label: Text(lesson['completed'] == true ? 'Completada' : 'Marcar como completada'),
                  onPressed: loading ? null : () => _toggle(lesson),
                ),
              ],
              errorLine(context),
              const SizedBox(height: 16),
              Text('Lecciones', style: display(17)),
              if (lessons.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('Aún no hay lecciones', style: TextStyle(color: muted))),
              for (var i = 0; i < lessons.length; i++)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  selected: i == _open,
                  selectedColor: ink,
                  leading: Icon(lessons[i]['completed'] == true ? Icons.check_circle : Icons.play_circle_outline, color: lessons[i]['completed'] == true ? green : muted),
                  title: Text('${i + 1}. ${lessons[i]['title']}', style: TextStyle(fontWeight: i == _open ? FontWeight.w700 : FontWeight.w400)),
                  onTap: () {
                    setState(() => _open = i);
                    _play();
                  },
                ),
            ]),
    );
  }
}

// ======================= Calendario =======================

class _EventsTab extends StatefulWidget {
  const _EventsTab({required this.communityId, required this.staff});
  final String communityId;
  final bool staff;
  @override
  State<_EventsTab> createState() => _EventsTabState();
}

class _EventsTabState extends State<_EventsTab> with Busy {
  List<Json> _events = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() => run(() async => _events = ((await api.request('GET', '/communities/${widget.communityId}/events')) as List).cast<Json>());

  Future<void> _rsvp(Json e) => run(() async {
        final on = e['going'] != true;
        final r = await api.request(on ? 'POST' : 'DELETE', '/events/${e['id']}/rsvp') as Json;
        e['going'] = r['going'];
        e['rsvpCount'] = r['rsvpCount'];
      });

  Future<void> _newEvent() async {
    final title = TextEditingController();
    var kind = 'LIVE';
    final date = await showDatePicker(context: context, firstDate: DateTime.now(), lastDate: DateTime.now().add(const Duration(days: 365)));
    if (date == null || !mounted) return;
    final time = await showTimePicker(context: context, initialTime: const TimeOfDay(hour: 19, minute: 0));
    if (time == null || !mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text('Nuevo evento'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: title, maxLength: 120, decoration: const InputDecoration(labelText: 'Título')),
            Wrap(spacing: 8, children: [for (final e in eventKinds.entries) ChoiceChip(label: Text(e.value), selected: kind == e.key, onSelected: (_) => set(() => kind = e.key))]),
          ]),
          actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')), TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Crear'))],
        ),
      ),
    );
    if (ok != true) return;
    final starts = DateTime(date.year, date.month, date.day, time.hour, time.minute);
    await run(() async {
      await api.request('POST', '/communities/${widget.communityId}/events', body: {'title': title.text.trim(), 'kind': kind, 'startsAt': starts.toUtc().toIso8601String()});
      _events = ((await api.request('GET', '/communities/${widget.communityId}/events')) as List).cast<Json>();
    });
  }

  @override
  Widget build(BuildContext context) => RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 96), children: [
          if (widget.staff) OutlinedButton.icon(icon: const Icon(Icons.event), label: const Text('Nuevo evento'), onPressed: _newEvent),
          errorLine(context),
          if (!loading && _events.isEmpty) const Padding(padding: EdgeInsets.all(32), child: Text('No hay eventos próximos', textAlign: TextAlign.center, style: TextStyle(color: muted))),
          for (final e in _events)
            Card(
              margin: const EdgeInsets.only(top: 12),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(children: [
                  Container(
                    width: 56,
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    decoration: BoxDecoration(color: e['kind'] == 'LIVE' ? const Color(0xFFFFF1EC) : paper, borderRadius: BorderRadius.circular(14)),
                    child: Column(children: [
                      Text('${DateTime.parse(e['startsAt'] as String).toLocal().day}', style: display(20)),
                      Text(_months[DateTime.parse(e['startsAt'] as String).toLocal().month - 1], style: const TextStyle(color: muted, fontSize: 12)),
                    ]),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        if (e['kind'] == 'LIVE') const Padding(padding: EdgeInsets.only(right: 6), child: LiveBadge(small: true)),
                        Flexible(child: Text('${e['title']}', style: const TextStyle(fontWeight: FontWeight.w700))),
                      ]),
                      Text('${when(e['startsAt'] as String)} · ${e['rsvpCount']} van', style: const TextStyle(color: muted, fontSize: 13)),
                    ]),
                  ),
                  if (e['liveSessionId'] != null)
                    TextButton(onPressed: () => openLive(context, e['liveSessionId'] as String), child: const Text('Entrar'))
                  else
                    TextButton(onPressed: loading ? null : () => _rsvp(e), child: Text(e['going'] == true ? 'Voy ✓' : 'Voy')),
                ]),
              ),
            ),
        ]),
      );
}

// ======================= Ranking =======================

class _RankingTab extends StatefulWidget {
  const _RankingTab({required this.communityId});
  final String communityId;
  @override
  State<_RankingTab> createState() => _RankingTabState();
}

class _RankingTabState extends State<_RankingTab> with Busy {
  List<Json> _rows = [];

  @override
  void initState() {
    super.initState();
    run(() async => _rows = ((await api.request('GET', '/communities/${widget.communityId}/ranking')) as List).cast<Json>());
  }

  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 96), children: [
        const Text('Cada me gusta que recibes en tus publicaciones suma un punto. Con más nivel se abren más clases.', style: TextStyle(color: muted, fontSize: 13)),
        errorLine(context),
        const SizedBox(height: 8),
        for (final r in _rows)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: SizedBox(
              width: 72,
              child: Row(children: [
                SizedBox(width: 24, child: Text('${r['rank']}', style: display(17, color: (r['rank'] as int) <= 3 ? fucsiaDark : muted))),
                LevelAvatar(user: r, level: r['level'] as int, size: 38),
              ]),
            ),
            title: Text('${r['displayName'] ?? r['username']}', style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text('Nivel ${r['level']}${r['role'] == 'OWNER' ? ' · dueño' : ''}'),
            trailing: Text('${r['points']} pts', style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
      ]);
}

// ======================= Membresía de pago =======================

String priceLabel(Object? price) => price == null ? 'Gratis' : '${soles(price)}/mes';

String _day(String iso) {
  final d = DateTime.parse(iso).toLocal();
  return '${d.day} ${_months[d.month - 1]}';
}

/// Precio y medios de pago (solo el dueño). Sin precio = gratis.
class MembershipScreen extends StatefulWidget {
  const MembershipScreen({super.key, required this.community, this.startPaid = false});
  final Json community;
  final bool startPaid;
  @override
  State<MembershipScreen> createState() => _MembershipScreenState();
}

class _MembershipScreenState extends State<MembershipScreen> with Busy {
  late bool _paid = widget.startPaid || widget.community['price'] != null;
  late final _price = TextEditingController(text: widget.community['price'] == null ? '' : '${num.parse('${widget.community['price']}')}');
  late final _yape = TextEditingController(text: (widget.community['yapeNumber'] as String?) ?? '');
  late final _plin = TextEditingController(text: (widget.community['plinNumber'] as String?) ?? '');
  late bool _culqi = widget.community['culqi'] == true;
  final _pk = TextEditingController(), _sk = TextEditingController();

  bool get _valid =>
      !_paid || ((num.tryParse(_price.text.replaceAll(',', '.')) ?? 0) >= 1 && (_culqi || _yape.text.trim().isNotEmpty || _plin.text.trim().isNotEmpty));

  // La llave secreta va al servidor (se guarda cifrada) y no vuelve a mostrarse.
  Future<void> _connect(bool on) => run(() async {
        final path = '/communities/${widget.community['id']}/culqi';
        final c = on
            ? await api.request('PUT', path, body: {'publicKey': _pk.text.trim(), 'secretKey': _sk.text.trim()}) as Json
            : await api.request('DELETE', path) as Json;
        _sk.clear();
        setState(() => _culqi = c['culqi'] == true);
      });

  Future<void> _save() => run(() async {
        final nav = Navigator.of(context);
        final c = await api.request('PUT', '/communities/${widget.community['id']}/membership', body: {
          'price': _paid ? num.parse(_price.text.replaceAll(',', '.')) : null,
          'yapeNumber': _yape.text.trim().isEmpty ? null : _yape.text.trim(),
          'plinNumber': _plin.text.trim().isEmpty ? null : _plin.text.trim(),
        }) as Json;
        nav.pop(c);
      });

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Precio y membresía')),
        body: ListView(padding: const EdgeInsets.all(20), children: [
          SegmentedButton<bool>(
            segments: const [ButtonSegment(value: false, label: Text('Gratis')), ButtonSegment(value: true, label: Text('De pago mensual'))],
            selected: {_paid},
            onSelectionChanged: (s) => setState(() => _paid = s.first),
          ),
          const SizedBox(height: 16),
          if (_paid) ...[
            TextField(
              controller: _price,
              inputFormatters: moneyInput,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(labelText: 'Precio al mes', prefixText: 'S/ '),
            ),
            const SizedBox(height: 12),
            TextField(controller: _yape, keyboardType: TextInputType.phone, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Tu número de Yape')),
            const SizedBox(height: 12),
            TextField(controller: _plin, keyboardType: TextInputType.phone, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Tu número de Plin (opcional)')),
            const SizedBox(height: 12),
            _Info(
              'Cada miembro te paga directo a tu Yape o Plin y sube su comprobante. Tú lo apruebas y tiene 30 días de acceso; '
              'cuando vence, renueva. Quienes ya eran miembros siguen entrando sin pagar.',
            ),
            const SizedBox(height: 24),
            Text('Cobrar con tarjeta y Yape en la app', style: display(17)),
            const SizedBox(height: 6),
            if (_culqi) ...[
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.verified_rounded, color: green),
                title: const Text('Tu cuenta Culqi está conectada'),
                subtitle: const Text('El pago entra a tu Culqi y el acceso se activa al instante'),
                trailing: TextButton(onPressed: loading ? null : () => _connect(false), child: const Text('Quitar')),
              ),
            ] else ...[
              _Info('Con tu cuenta de Culqi, los miembros pagan con tarjeta o Yape sin salir de la app y entran al instante, sin que revises capturas. '
                  'Copia las llaves de tu CulqiPanel → Desarrollo → API Keys. Precio mínimo S/ 3.'),
              const SizedBox(height: 12),
              TextField(controller: _pk, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Llave pública (pk_…)')),
              const SizedBox(height: 12),
              TextField(controller: _sk, obscureText: true, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Llave secreta (sk_…)')),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: loading || !_pk.text.trim().startsWith('pk_') || !_sk.text.trim().startsWith('sk_') ? null : () => _connect(true),
                child: const Text('Conectar Culqi'),
              ),
            ],
            const SizedBox(height: 8),
            const Text('Ventigo cobra una comisión del 5% por cada pago hecho en la app.', style: TextStyle(color: muted, fontSize: 12)),
          ] else
            _Info('Cualquiera puede unirse con un toque.'),
          errorLine(context),
          const SizedBox(height: 20),
          submit('Guardar', _valid ? _save : null),
        ]),
      );
}

class _Info extends StatelessWidget {
  const _Info(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: line, borderRadius: BorderRadius.circular(12)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Icon(Icons.info_outline_rounded, size: 18, color: muted),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 13, color: muted, height: 1.35))),
        ]),
      );
}

/// Pagar la membresía: Yape/Plin al dueño + comprobante.
class CommunityPayScreen extends StatefulWidget {
  const CommunityPayScreen({super.key, required this.community});
  final Json community;
  @override
  State<CommunityPayScreen> createState() => _CommunityPayScreenState();
}

class _CommunityPayScreenState extends State<CommunityPayScreen> with Busy {
  late String _method = widget.community['yapeNumber'] != null ? 'YAPE' : 'PLIN';
  final _code = TextEditingController();
  XFile? _receipt;

  Future<void> _send() => run(() async {
        final nav = Navigator.of(context);
        final id = await api.uploadMedia('receipt', _receipt!.path);
        final c = await api.request('POST', '/communities/${widget.community['id']}/payments', body: {
          'method': _method,
          'receiptPublicId': id,
          if (_code.text.trim().isNotEmpty) 'operationCode': _code.text.trim(),
        }) as Json;
        nav.pop(c);
      });

  // Tarjeta o Yape con la cuenta Culqi del dueño: página segura de Culqi dentro de la app, acceso al instante.
  Future<void> _culqi() => run(() async {
        final nav = Navigator.of(context);
        final id = widget.community['id'] as String;
        final r = await api.request('POST', '/communities/$id/culqi/checkout') as Json;
        final paid = await nav.push<bool>(MaterialPageRoute(builder: (_) => CulqiPayScreen(url: r['url'] as String)));
        if (paid == true) nav.pop(await api.request('GET', '/communities/$id') as Json);
      });

  @override
  Widget build(BuildContext context) {
    final c = widget.community;
    final number = (_method == 'YAPE' ? c['yapeNumber'] : c['plinNumber']) as String?;
    final manual = c['yapeNumber'] != null || c['plinNumber'] != null;
    return Scaffold(
      appBar: AppBar(title: const Text('Unirme')),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        Text('${c['name']}', style: display(22)),
        const SizedBox(height: 4),
        Text('${priceLabel(c['price'])} · 30 días de acceso', style: const TextStyle(color: muted)),
        const SizedBox(height: 20),
        if (c['culqi'] == true) ...[
          submit('Pagar ${soles(c['price'])} con tarjeta o Yape', _culqi),
          const SizedBox(height: 6),
          const Text('Entras al instante. Pago seguro con Culqi.', textAlign: TextAlign.center, style: TextStyle(color: muted, fontSize: 13)),
          if (manual) ...[
            const SizedBox(height: 24),
            const Text('O paga directo al dueño y sube tu captura', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
          ],
        ],
        if (manual) ...[
        SegmentedButton<String>(
          segments: [
            if (c['yapeNumber'] != null) const ButtonSegment(value: 'YAPE', label: Text('Yape')),
            if (c['plinNumber'] != null) const ButtonSegment(value: 'PLIN', label: Text('Plin')),
          ],
          selected: {_method},
          onSelectionChanged: (s) => setState(() => _method = s.first),
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: Colors.white, borderRadius: card, border: Border.all(color: line)),
          child: Column(children: [
            Text('1. Paga ${soles(c['price'])} por ${_method == 'YAPE' ? 'Yape' : 'Plin'} a', style: const TextStyle(color: muted)),
            const SizedBox(height: 6),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              SelectableText(number ?? '', style: display(24)),
              IconButton(
                tooltip: 'Copiar número',
                icon: const Icon(Icons.copy_rounded, size: 20),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: number ?? ''));
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Número copiado')));
                },
              ),
            ]),
            Text('a nombre de @${(c['owner'] as Json)['username']}', style: const TextStyle(color: muted, fontSize: 13)),
          ]),
        ),
        const SizedBox(height: 16),
        const Text('2. Sube la captura del pago', style: TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          icon: Icon(_receipt == null ? Icons.add_photo_alternate_outlined : Icons.check_circle_rounded, color: _receipt == null ? null : green),
          label: Text(_receipt == null ? 'Elegir captura' : 'Captura lista · cambiar'),
          onPressed: () async {
            final f = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1600, imageQuality: 85);
            if (f != null) setState(() => _receipt = f);
          },
        ),
        TextField(controller: _code, decoration: const InputDecoration(labelText: 'Código de operación (opcional)')),
        const SizedBox(height: 12),
        _Info('El dueño revisa tu pago y te avisamos al aprobarlo. Ahí entras a la comunidad por 30 días.'),
        ],
        errorLine(context),
        if (manual) ...[
          const SizedBox(height: 20),
          submit('Enviar pago', _receipt == null ? null : _send),
        ],
      ]),
    );
  }
}

/// Pagos por revisar (dueño): ver la captura y aprobar o rechazar.
class CommunityPaymentsScreen extends StatefulWidget {
  const CommunityPaymentsScreen({super.key, required this.communityId});
  final String communityId;
  @override
  State<CommunityPaymentsScreen> createState() => _CommunityPaymentsScreenState();
}

class _CommunityPaymentsScreenState extends State<CommunityPaymentsScreen> with Busy {
  List<Json> _items = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() => run(() async {
        _items = ((await api.request('GET', '/communities/${widget.communityId}/payments')) as List).cast<Json>();
      });

  Future<void> _review(Json p, bool approve) async {
    String? reason;
    if (!approve) {
      final ctrl = TextEditingController();
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => StatefulBuilder(
          builder: (c, set) => AlertDialog(
            title: const Text('Rechazar pago'),
            content: TextField(controller: ctrl, maxLength: 300, onChanged: (_) => set(() {}), decoration: const InputDecoration(labelText: 'Motivo (lo verá la persona)')),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
              TextButton(onPressed: ctrl.text.trim().length < 3 ? null : () => Navigator.pop(c, true), child: const Text('Rechazar')),
            ],
          ),
        ),
      );
      if (ok != true) return;
      reason = ctrl.text.trim();
    }
    await run(() async {
      await api.request('POST', '/community-payments/${p['id']}/review', body: {'approve': approve, 'reason': ?reason});
      _items = ((await api.request('GET', '/communities/${widget.communityId}/payments')) as List).cast<Json>();
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Pagos por revisar')),
        body: RefreshIndicator(
          onRefresh: _load,
          child: ListView(padding: const EdgeInsets.all(16), children: [
            if (loading) const LinearProgressIndicator(),
            errorLine(context),
            if (!loading && _items.isEmpty) const Padding(padding: EdgeInsets.all(32), child: Text('No hay pagos por revisar', textAlign: TextAlign.center, style: TextStyle(color: muted))),
            for (final p in _items)
              Card(
                margin: const EdgeInsets.only(bottom: 12),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Row(children: [
                      Avatar(user: p['user'] as Json, size: 36),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text('@${(p['user'] as Json)['username']} · ${soles(p['amount'])} por ${p['method'] == 'YAPE' ? 'Yape' : 'Plin'}',
                            style: const TextStyle(fontWeight: FontWeight.w700)),
                      ),
                    ]),
                    if (p['providerRef'] != null)
                      Padding(padding: const EdgeInsets.only(top: 6), child: Text('Operación: ${'${p['providerRef']}'.split(':').last}', style: const TextStyle(color: muted))),
                    if (p['evidenceUrl'] != null)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: ClipRRect(borderRadius: BorderRadius.circular(12), child: Image.network(p['evidenceUrl'] as String, height: 260, fit: BoxFit.contain)),
                      ),
                    const Text('Revisa en tu Yape o Plin que el pago te llegó antes de aprobar.', style: TextStyle(color: muted, fontSize: 12)),
                    const SizedBox(height: 8),
                    Row(children: [
                      Expanded(child: OutlinedButton(onPressed: loading ? null : () => _review(p, false), child: const Text('Rechazar'))),
                      const SizedBox(width: 8),
                      Expanded(child: FilledButton(onPressed: loading ? null : () => _review(p, true), child: const Text('Aprobar'))),
                    ]),
                  ]),
                ),
              ),
          ]),
        ),
      );
}

/// Página de pago de Culqi (tarjeta, Yape y 3DS del banco) servida por el backend. Devuelve true si se pagó.
class CulqiPayScreen extends StatefulWidget {
  const CulqiPayScreen({super.key, required this.url});
  final String url;
  @override
  State<CulqiPayScreen> createState() => _CulqiPayScreenState();
}

class _CulqiPayScreenState extends State<CulqiPayScreen> {
  late final _web = WebViewController()
    ..setJavaScriptMode(JavaScriptMode.unrestricted)
    ..addJavaScriptChannel('TapzaPay', onMessageReceived: (m) {
      if (m.message == 'PAID' && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('¡Pago aprobado! Ya tienes acceso por 30 días')));
        Navigator.pop(context, true);
      }
    })
    ..loadRequest(Uri.parse(widget.url));

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Pago seguro')),
        body: WebViewWidget(controller: _web),
      );
}
