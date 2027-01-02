// Me gusta, No me gusta y Guardar, y la lista de lo guardado.
import 'dart:async';
import 'package:flutter/material.dart';
import 'api.dart';
import 'main.dart' show Busy;
import 'shop.dart' show showHoldSheet;
import 'social.dart' show ShortScreen, withAccount;
import 'theme.dart';

/// Los botones de Me gusta, No me gusta y Guardar de un video o producto. Con ellos se ordena «Para ti».
class MarkButtons extends StatefulWidget {
  const MarkButtons({super.key, required this.target, required this.id, required this.kinds, this.liked, this.onChanged});
  final String target, id; // video o product
  final List<String> kinds; // like, dislike, save
  final bool? liked; // el me gusta de un video tiene su propio botón: al encenderlo se apaga «No me gusta»
  final ValueChanged<Map>? onChanged;
  @override
  State<MarkButtons> createState() => _MarkButtonsState();
}

class _MarkButtonsState extends State<MarkButtons> {
  static const _field = {'like': 'liked', 'dislike': 'disliked', 'save': 'saved'};
  static const _look = {
    'like': (Icons.favorite_border_rounded, Icons.favorite_rounded, 'Me gusta'),
    'dislike': (Icons.thumb_down_alt_outlined, Icons.thumb_down_alt_rounded, 'No me gusta'),
    'save': (Icons.bookmark_border_rounded, Icons.bookmark_rounded, 'Guardar'),
  };
  Map _marks = {};
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (api.user.value != null) unawaited(_load());
  }

  @override
  void didUpdateWidget(MarkButtons old) {
    super.didUpdateWidget(old);
    if (widget.liked == true && old.liked == false) _marks = {..._marks, 'disliked': false};
  }

  Future<void> _load() async {
    try {
      final m = await api.request('GET', '/marks/${widget.target}/${widget.id}') as Map;
      if (mounted) setState(() => _marks = m);
    } catch (_) {} // quedan apagados; al tocarlos se intenta de nuevo
  }

  Future<void> _toggle(String kind) async {
    if (_busy) return;
    _busy = true;
    final on = _marks[_field[kind]] != true;
    try {
      final m = await api.request(on ? 'PUT' : 'DELETE', '/marks/${widget.target}/${widget.id}/$kind') as Map;
      if (!mounted) return;
      setState(() => _marks = m);
      widget.onChanged?.call(m);
      if (kind == 'dislike' && on) ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('Verás menos cosas como esta')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(errorText(e))));
    } finally {
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        for (final kind in widget.kinds)
          if (_look[kind]! case (final off, final on, final label))
            IconButton(
              tooltip: _marks[_field[kind]] == true ? 'Quitar ${label.toLowerCase()}' : label,
              isSelected: _marks[_field[kind]] == true,
              icon: Icon(off, color: ink),
              selectedIcon: Icon(on, color: fucsiaDark),
              onPressed: () => withAccount(context, 'para ${label.toLowerCase()}', () => _toggle(kind)),
            ),
      ]);
}

class SavedScreen extends StatefulWidget {
  const SavedScreen({super.key});
  @override
  State<SavedScreen> createState() => _SavedScreenState();
}

class _SavedScreenState extends State<SavedScreen> with Busy {
  List<Map<String, dynamic>> _videos = [], _products = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() => run(() async {
        final r = await api.request('GET', '/marks/saved') as Map;
        _videos = (r['videos'] as List).cast<Map<String, dynamic>>();
        _products = (r['products'] as List).cast<Map<String, dynamic>>();
      });

  Future<void> _openProduct(String id) => run(() async {
        final p = await api.request('GET', '/products/$id') as Map<String, dynamic>;
        if (mounted) await showHoldSheet(context, p);
      });

  Widget _empty(String text) => ListView(children: [Padding(padding: const EdgeInsets.all(32), child: Text(text, textAlign: TextAlign.center, style: const TextStyle(color: muted)))]);

  Widget _row(String? image, String title, String sub, VoidCallback onTap) => ListTile(
        leading: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: SizedBox(width: 48, height: 64, child: image == null ? const ColoredBox(color: line) : Image.network(image, fit: BoxFit.cover, errorBuilder: (_, _, _) => const ColoredBox(color: line))),
        ),
        title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: Text(sub),
        onTap: () async {
          onTap();
        },
      );

  @override
  Widget build(BuildContext context) => DefaultTabController(
        length: 2,
        child: Scaffold(
          appBar: AppBar(title: const Text('Guardados'), bottom: const TabBar(tabs: [Tab(text: 'Videos'), Tab(text: 'Productos')])),
          body: Column(children: [
            errorLine(context),
            if (loading) const LinearProgressIndicator(),
            Expanded(
              child: TabBarView(children: [
                _videos.isEmpty
                    ? _empty(loading ? '' : 'Aún no guardaste videos')
                    : ListView(children: [
                        for (final v in _videos)
                          _row(v['thumbnailUrl'] as String?, '${v['caption'] ?? 'Video'}', '@${(v['owner'] as Map)['username']}',
                              () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ShortScreen(id: v['id'] as String))).then((_) => _load())),
                      ]),
                _products.isEmpty
                    ? _empty(loading ? '' : 'Aún no guardaste productos')
                    : ListView(children: [
                        for (final p in _products)
                          _row(((p['images'] as List?) ?? const []).firstOrNull as String?, '${p['title']}', 'S/ ${p['price']} · ${(p['store'] as Map)['name']}', () => _openProduct(p['id'] as String)),
                      ]),
              ]),
            ),
          ]),
        ),
      );
}
