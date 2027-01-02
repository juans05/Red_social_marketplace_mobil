import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'api.dart';
import 'main.dart' show Busy, requireAccount;
import 'package:socket_io_client/socket_io_client.dart' as io;
import 'social.dart' show openProfile, showReportSheet;
import 'theme.dart';

typedef Json = Map<String, dynamic>;

/// Chats con mensajes sin leer (globo de la pestaña Chat).
final chatUnread = ValueNotifier<int>(0);

/// La conversación que está en pantalla: su push no necesita avisar.
String? visibleChatId;
Future<void> refreshChatUnread() async {
  try {
    chatUnread.value = ((await api.request('GET', '/chats/unread')) as Json)['chats'] as int;
  } catch (_) {}
}

/// Mensajes nuevos en tiempo real: {conversationId, message}. Lo escuchan la lista y la conversación abierta.
final chatEvents = StreamController<Json>.broadcast();
io.Socket? _socket;
Timer? _retry;

/// Conecta el socket del chat. Si el servidor lo rechaza (sesión vencida), renueva la sesión y reintenta.
void startChatSocket() {
  stopChatSocket();
  final s = _socket = chatSocket();
  s.on('message', (d) {
    chatEvents.add((d as Map).cast<String, dynamic>());
    refreshChatUnread();
  });
  s.onConnect((_) => refreshChatUnread()); // lo que llegó mientras estaba desconectado
  s.on('unauthorized', (_) {
    if (_socket != s) return;
    _retry = Timer(const Duration(seconds: 5), () async {
      await refreshChatUnread(); // petición con sesión: renueva el token si venció
      if (_socket == s && api.user.value != null) startChatSocket();
    });
  });
}

void stopChatSocket() {
  _retry?.cancel();
  _socket?.dispose();
  _socket = null;
}

String _when(String iso) {
  final t = DateTime.parse(iso).toLocal(), now = DateTime.now();
  String two(int n) => n.toString().padLeft(2, '0');
  if (t.year == now.year && t.month == now.month && t.day == now.day) return '${two(t.hour)}:${two(t.minute)}';
  return '${two(t.day)}/${two(t.month)}';
}

/// Abre (o crea) el chat con un amigo.
Future<void> openChat(BuildContext context, String userId, {String? draft}) async {
  if (api.user.value == null) return requireAccount(context, 'para escribir');
  final nav = Navigator.of(context), messenger = ScaffoldMessenger.of(context);
  try {
    final c = await api.request('POST', '/chats', body: {'userId': userId}) as Json;
    await nav.push(MaterialPageRoute(builder: (_) => ChatScreen(id: c['id'] as String, other: c['other'] as Json, draft: draft)));
    refreshChatUnread();
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(errorText(e))));
  }
}

/// Lista de chats, del más reciente al más antiguo.
class ChatsScreen extends StatefulWidget {
  const ChatsScreen({super.key, this.active = true});
  final bool active; // solo consulta mientras la pestaña se ve
  @override
  State<ChatsScreen> createState() => _ChatsScreenState();
}

class _ChatsScreenState extends State<ChatsScreen> with Busy {
  List<Json>? _chats;
  Timer? _poll;
  late final StreamSubscription<Json> _sub = chatEvents.stream.listen((_) {
    if (widget.active) _load(quiet: true);
  });

  @override
  void initState() {
    super.initState();
    _sub;
    if (widget.active) _start();
  }

  @override
  void didUpdateWidget(ChatsScreen old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) _start();
    if (!widget.active) _poll?.cancel();
  }

  void _start() {
    _load();
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(seconds: 30), (_) => _load(quiet: true));
  }

  @override
  void dispose() {
    _poll?.cancel();
    _sub.cancel();
    super.dispose();
  }

  Future<void> _load({bool quiet = false}) async {
    Future<void> go() async {
      final r = (await api.request('GET', '/chats') as List).cast<Json>();
      if (!mounted) return;
      setState(() => _chats = r);
      chatUnread.value = r.where((c) => (c['unread'] as int? ?? 0) > 0).length;
    }

    if (quiet) return go().catchError((_) {});
    return run(go);
  }

  Future<void> _newChat() async {
    final friend = await showModalBottomSheet<Json>(context: context, backgroundColor: Colors.white, isScrollControlled: true, builder: (_) => const _FriendPicker());
    if (friend != null && mounted) {
      await openChat(context, friend['id'] as String);
      _load(quiet: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final chats = _chats;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Chats'),
        actions: [IconButton(tooltip: 'Nuevo chat', icon: const Icon(Icons.edit_square, size: 26), onPressed: _newChat), const SizedBox(width: 4)],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(children: [
          if (chats == null && loading) const Padding(padding: EdgeInsets.all(40), child: Center(child: VentigoLoader())),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: errorLine(context)),
          if (chats != null && chats.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(32, 60, 32, 0),
              child: Column(children: [
                Container(
                  width: 84,
                  height: 84,
                  decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: ink, width: 2)),
                  child: const Icon(Icons.chat_bubble_outline_rounded, size: 38),
                ),
                const SizedBox(height: 16),
                Text('Tus mensajes', style: display(22)),
                const SizedBox(height: 6),
                const Text('Aquí verás tus conversaciones con tiendas y amigos.', textAlign: TextAlign.center, style: TextStyle(color: muted)),
                const SizedBox(height: 16),
                FilledButton.icon(onPressed: _newChat, icon: const Icon(Icons.edit_square), label: const Text('Escribir a un amigo')),
              ]),
            ),
          for (final c in chats ?? const <Json>[]) _tile(c),
        ]),
      ),
    );
  }

  Widget _tile(Json c) {
    final other = c['other'] as Json?, last = c['lastMessage'] as Json?, unread = (c['unread'] as int?) ?? 0;
    final mine = last?['senderId'] == api.user.value?['id'];
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      leading: Avatar(user: other, size: 54),
      title: Text('${other?['displayName'] ?? 'Cuenta no disponible'}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: unread > 0 ? FontWeight.w800 : FontWeight.w600)),
      subtitle: Text(
        last == null ? '' : '${mine ? 'Tú: ' : ''}${last['body']} · ${_when(last['createdAt'] as String)}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: unread > 0 ? ink : muted, fontWeight: unread > 0 ? FontWeight.w600 : FontWeight.normal),
      ),
      trailing: unread > 0
          ? Semantics(label: '$unread sin leer', child: Container(width: 12, height: 12, decoration: const BoxDecoration(color: fucsia, shape: BoxShape.circle)))
          : null,
      onTap: other == null
          ? null
          : () async {
              await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatScreen(id: c['id'] as String, other: other)));
              _load(quiet: true);
            },
    );
  }
}

class _FriendPicker extends StatefulWidget {
  const _FriendPicker();
  @override
  State<_FriendPicker> createState() => _FriendPickerState();
}

class _FriendPickerState extends State<_FriendPicker> {
  List<Json>? _friends;
  final _q = TextEditingController();

  @override
  void initState() {
    super.initState();
    api.request('GET', '/users/me/friends').then((r) {
      if (mounted) setState(() => _friends = (r as List).cast<Json>());
    }).catchError((_) {
      if (mounted) setState(() => _friends = []);
    });
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = _q.text.trim().toLowerCase();
    final list = _friends?.where((f) => q.isEmpty || '${f['displayName']} ${f['username']}'.toLowerCase().contains(q)).toList();
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.75),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('Nuevo chat', style: display(20)),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: TextField(
              controller: _q,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                hintText: 'Buscar amigos',
                prefixIcon: const Icon(Icons.search_rounded),
                isDense: true,
                fillColor: line,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
              ),
            ),
          ),
          if (list == null) const Padding(padding: EdgeInsets.all(24), child: VentigoLoader()),
          if (list != null && list.isEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Text(_friends!.isEmpty ? 'Aún no tienes amigos. Cuando tú y otra persona se sigan, podrán escribirse.' : 'Sin resultados',
                  textAlign: TextAlign.center, style: const TextStyle(color: muted)),
            ),
          if (list != null)
            Flexible(
              child: ListView(shrinkWrap: true, children: [
                for (final f in list)
                  ListTile(
                    leading: Avatar(user: f, size: 46),
                    title: Text('${f['displayName']}', style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text('@${f['username']}'),
                    trailing: f['isCloseFriend'] == true ? const AudienceBadge(size: 22) : null,
                    onTap: () => Navigator.pop(context, f),
                  ),
              ]),
            ),
        ]),
      ),
    );
  }
}

/// Conversación 1 a 1. Los mensajes llegan por el socket; además consulta cada 20 s por si se cortó.
class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key, required this.id, required this.other, this.draft});
  final String id;
  final String? draft; // mensaje que llega escrito
  final Json other;
  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _items = <Json>[]; // del más nuevo al más antiguo
  late final _text = TextEditingController(text: widget.draft);
  Timer? _poll;
  StreamSubscription<Json>? _sub;
  bool _canWrite = true, _hasMore = false, _sending = false, _loaded = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    visibleChatId = widget.id;
    _latest();
    _poll = Timer.periodic(const Duration(seconds: 20), (_) => _latest());
    // Volver a pedir (y no solo insertar) marca la conversación como leída.
    _sub = chatEvents.stream.where((e) => e['conversationId'] == widget.id).listen((_) => _latest().then((_) => refreshChatUnread()));
  }

  @override
  void dispose() {
    if (visibleChatId == widget.id) visibleChatId = null;
    _poll?.cancel();
    _sub?.cancel();
    _text.dispose();
    super.dispose();
  }

  void _merge(List<Json> page) {
    final ids = _items.map((m) => m['id']).toSet();
    _items
      ..addAll(page.where((m) => !ids.contains(m['id'])))
      ..sort((a, b) => (b['createdAt'] as String).compareTo(a['createdAt'] as String));
  }

  Future<void> _latest() async {
    try {
      final r = await api.request('GET', '/chats/${widget.id}/messages') as Json;
      if (!mounted) return;
      setState(() {
        _merge((r['items'] as List).cast<Json>());
        _canWrite = r['canWrite'] == true;
        if (!_loaded) _hasMore = r['hasMore'] == true;
        _loaded = true;
        _error = null;
      });
    } catch (e) {
      if (mounted && !_loaded) setState(() => _error = errorText(e));
    }
  }

  Future<void> _older() async {
    final r = await api.request('GET', '/chats/${widget.id}/messages?before=${_items.last['id']}') as Json;
    if (!mounted) return;
    setState(() {
      _merge((r['items'] as List).cast<Json>());
      _hasMore = r['hasMore'] == true;
    });
  }

  Future<void> _send() async {
    final text = _text.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      final m = await api.request('POST', '/chats/${widget.id}/messages', body: {'body': text}) as Json;
      _text.clear();
      if (mounted) setState(() => _merge([m]));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorText(e))));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  // Mantener presionado un mensaje recibido: copiar o denunciar.
  void _options(Json m) => showModalBottomSheet<void>(
        context: context,
        builder: (c) => SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(
              leading: const Icon(Icons.copy_rounded),
              title: const Text('Copiar'),
              onTap: () {
                Navigator.pop(c);
                Clipboard.setData(ClipboardData(text: m['body'] as String));
              },
            ),
            ListTile(
              leading: const Icon(Icons.flag_outlined, color: danger),
              title: const Text('Denunciar mensaje', style: TextStyle(color: danger)),
              subtitle: const Text('Solo lo verá el equipo de moderación. Para dejar de recibir mensajes, bloquea a la persona desde su perfil.'),
              onTap: () {
                Navigator.pop(c);
                showReportSheet(context, m['id'] as String, targetType: 'DIRECT_MESSAGE');
              },
            ),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final o = widget.other, me = api.user.value?['id'];
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: InkWell(
          onTap: () => openProfile(context, o['username'] as String),
          child: Row(children: [
            Avatar(user: o, size: 38),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${o['displayName']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                Text('@${o['username']}', style: const TextStyle(fontSize: 12, color: muted)),
              ]),
            ),
          ]),
        ),
      ),
      body: Column(children: [
        Expanded(
          child: !_loaded
              ? Center(child: _error == null ? const VentigoLoader() : Text(_error!, style: const TextStyle(color: muted)))
              : _items.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(32),
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          Avatar(user: o, size: 88),
                          const SizedBox(height: 12),
                          Text('${o['displayName']}', style: display(20)),
                          const SizedBox(height: 4),
                          const Text('Escribe tu primer mensaje.', style: TextStyle(color: muted)),
                        ]),
                      ),
                    )
                  : ListView.builder(
                      reverse: true,
                      padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
                      itemCount: _items.length + (_hasMore ? 1 : 0),
                      itemBuilder: (_, i) {
                        if (i == _items.length) return Center(child: TextButton(onPressed: _older, child: const Text('Ver mensajes anteriores')));
                        final m = _items[i];
                        final mine = m['senderId'] == me;
                        return GestureDetector(
                          onLongPress: mine ? null : () => _options(m),
                          child: _Bubble(text: m['body'] as String, time: _when(m['createdAt'] as String), mine: mine),
                        );
                      },
                    ),
        ),
        if (!_canWrite)
          Container(
            width: double.infinity,
            color: line,
            padding: const EdgeInsets.all(12),
            child: const Text('Ya no pueden escribirse.', textAlign: TextAlign.center, style: TextStyle(color: muted)),
          )
        else
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 8, 8),
              child: Row(children: [
                Expanded(
                  child: TextField(
                    controller: _text,
                    minLines: 1,
                    maxLines: 4,
                    maxLength: 1000,
                    textCapitalization: TextCapitalization.sentences,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      hintText: 'Mensaje…',
                      counterText: '',
                      isDense: true,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: const BorderSide(color: line)),
                      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: const BorderSide(color: line)),
                      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: const BorderSide(color: ink)),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                IconButton.filled(
                  tooltip: 'Enviar',
                  style: IconButton.styleFrom(backgroundColor: fucsia, foregroundColor: ink, disabledBackgroundColor: line),
                  onPressed: _text.text.trim().isEmpty || _sending ? null : _send,
                  icon: const Icon(Icons.send_rounded),
                ),
              ]),
            ),
          ),
      ]),
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.text, required this.time, required this.mine});
  final String text, time;
  final bool mine;
  @override
  Widget build(BuildContext context) => Align(
        alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.75),
          child: Container(
            margin: const EdgeInsets.symmetric(vertical: 3),
            padding: const EdgeInsets.fromLTRB(14, 9, 14, 7),
            decoration: BoxDecoration(
              color: mine ? ink : Colors.white,
              border: mine ? null : Border.all(color: line),
              borderRadius: BorderRadius.only(
                topLeft: const Radius.circular(20),
                topRight: const Radius.circular(20),
                bottomLeft: Radius.circular(mine ? 20 : 6),
                bottomRight: Radius.circular(mine ? 6 : 20),
              ),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
              Align(alignment: Alignment.centerLeft, widthFactor: 1, child: Text(text, style: TextStyle(color: mine ? Colors.white : ink, fontSize: 15, height: 1.3))),
              const SizedBox(height: 2),
              Text(time, style: TextStyle(color: mine ? Colors.white60 : muted, fontSize: 11)),
            ]),
          ),
        ),
      );
}
