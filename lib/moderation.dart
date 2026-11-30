import 'package:flutter/material.dart';
import 'api.dart';
import 'main.dart' show Busy;
import 'social.dart';
import 'theme.dart';

/// Cola de revisión para MODERATOR/ADMIN. El backend exige sesión con MFA: aquí se guía para activarlo.
class ModerationScreen extends StatefulWidget {
  const ModerationScreen({super.key});
  @override
  State<ModerationScreen> createState() => _ModerationScreenState();
}

class _ModerationScreenState extends State<ModerationScreen> with Busy {
  List<Json> _queue = [], _messages = [];
  String? _code;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    _code = null;
    await run(() async {
      try {
        _queue = ((await api.request('GET', '/moderation/videos')) as List).cast<Json>();
        _messages = ((await api.request('GET', '/moderation/messages')) as List).cast<Json>();
      } on ApiException catch (e) {
        _code = e.code;
        rethrow;
      }
    });
  }

  Future<void> _enableMfa() async {
    try {
      final pass = TextEditingController();
      final go = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Confirma que eres tú'),
          content: TextField(controller: pass, obscureText: true, autofocus: true, decoration: const InputDecoration(labelText: 'Contraseña actual')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
            TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Continuar')),
          ],
        ),
      );
      if (go != true) return;
      final s = await api.request('POST', '/auth/mfa/setup', body: {'password': pass.text}) as Json;
      if (!mounted) return;
      final code = TextEditingController();
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Activar MFA'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('En tu app autenticadora (Google Authenticator, Authy…) agrega una cuenta con esta clave:'),
            const SizedBox(height: 8),
            SelectableText('${s['secret']}', style: const TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.w700)),
            TextField(
                controller: code,
                keyboardType: TextInputType.number,
                maxLength: 6,
                decoration: const InputDecoration(labelText: 'Código de 6 dígitos', counterText: '')),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
            TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Activar')),
          ],
        ),
      );
      if (ok != true) return;
      await api.request('POST', '/auth/mfa/enable', body: {'code': code.text.trim()});
      // La sesión actual no tiene MFA: hay que volver a entrar con el código.
      await api.logout();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorText(e))));
    }
  }

  Future<void> _resolve(Json m, bool remove) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final r = await api.request('POST', '/moderation/messages/${m['id']}/${remove ? 'remove' : 'dismiss'}') as Json;
      messenger.showSnackBar(SnackBar(
          content: Text(!remove ? 'Denuncia descartada' : r['senderSuspended'] == true ? 'Mensaje borrado. La cuenta quedó suspendida' : 'Mensaje borrado y strike sumado')));
      _load();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(errorText(e))));
    }
  }

  Widget _message(Json m) {
    final sender = m['sender'] as Json, reports = (m['reports'] as List).cast<Json>();
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('@${sender['username']}${(m['senderStrikes'] as int) > 0 ? ' · ${m['senderStrikes']} strike(s)' : ''}', style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text('${m['body']}'),
          const SizedBox(height: 6),
          Text(
            reports.map((r) => '${reportReasons[r['reason']] ?? r['reason']}${r['details'] == null ? '' : ': ${r['details']}'}').join('\n'),
            style: const TextStyle(color: Colors.black54, fontSize: 13),
          ),
          Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            TextButton(onPressed: () => _resolve(m, false), child: const Text('Descartar')),
            FilledButton(onPressed: () => _resolve(m, true), child: const Text('Borrar y sumar strike')),
          ]),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Moderación'), actions: [
          IconButton(tooltip: 'Actualizar', icon: const Icon(Icons.refresh), onPressed: loading ? null : _load),
        ]),
        body: RefreshIndicator(
          onRefresh: _load,
          child: ListView(children: [
            if (loading) const LinearProgressIndicator(),
            Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: errorLine(context)),
            if (_code == 'MFA_ENROLLMENT_REQUIRED')
              Padding(padding: const EdgeInsets.all(16), child: FilledButton(onPressed: _enableMfa, child: const Text('Activar MFA'))),
            if (_code == 'MFA_SESSION_REQUIRED')
              Padding(padding: const EdgeInsets.all(16), child: FilledButton(onPressed: api.logout, child: const Text('Volver a entrar con mi código'))),
            if (_messages.isNotEmpty) ...[
              const Padding(padding: EdgeInsets.fromLTRB(16, 16, 16, 4), child: Text('Mensajes denunciados', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
              for (final m in _messages) _message(m),
              const Divider(height: 32),
              const Padding(padding: EdgeInsets.fromLTRB(16, 0, 16, 4), child: Text('Videos', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
            ],
            if (!loading && error == null && _queue.isEmpty)
              const Padding(padding: EdgeInsets.all(32), child: Text('No hay videos pendientes', textAlign: TextAlign.center)),
            for (final v in _queue)
              ListTile(
                leading: SizedBox(
                    width: 40,
                    child: v['thumbnailUrl'] == null ? const Icon(Icons.movie) : Image.network(v['thumbnailUrl'] as String, fit: BoxFit.cover)),
                title: Text('@${(v['owner'] as Json)['username']} · ${v['caption'] ?? 'sin descripción'}', maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text([
                  if ((v['reports'] as List).isNotEmpty) '${(v['reports'] as List).length} denuncia(s)',
                  ...(v['reviewFlags'] as List).map((f) => '$f'),
                  if ((v['ownerStrikes'] as int) > 0) 'Autor con ${v['ownerStrikes']} strike(s)',
                ].join(' · ')),
                trailing: (v['reports'] as List).isNotEmpty ? const Icon(Icons.flag, color: brandCoral, semanticLabel: 'Denunciado') : null,
                onTap: () async {
                  final done = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => ReviewScreen(video: v)));
                  if (done == true) _load();
                },
              ),
          ]),
        ),
      );
}

class ReviewScreen extends StatefulWidget {
  const ReviewScreen({super.key, required this.video});
  final Json video;
  @override
  State<ReviewScreen> createState() => _ReviewScreenState();
}

class _ReviewScreenState extends State<ReviewScreen> with Busy {
  Json get v => widget.video;

  Future<void> _approve(bool limited) => run(() async {
        final nav = Navigator.of(context);
        await api.request('POST', '/moderation/videos/${v['id']}/approve', body: {'limited': limited});
        nav.pop(true);
      });

  Future<void> _reject() async {
    String reason = (v['reports'] as List).isNotEmpty ? '${(v['reports'] as List).first['reason']}' : 'OTHER';
    bool strike = true;
    final note = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text('Rechazar y retirar'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              DropdownButtonFormField<String>(
                initialValue: reason,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Norma infringida'),
                items: [for (final e in reportReasons.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                onChanged: (r) => set(() => reason = r ?? reason),
              ),
              const SizedBox(height: 12),
              TextField(controller: note, maxLines: 3, maxLength: 500, decoration: const InputDecoration(labelText: 'Motivo que verá el autor')),
              CheckboxListTile(
                value: strike,
                onChanged: (s) => set(() => strike = s ?? true),
                contentPadding: EdgeInsets.zero,
                title: const Text('Sumar strike (3 en 90 días suspenden la cuenta)'),
              ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
            TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Rechazar')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    await run(() async {
      final nav = Navigator.of(context);
      await api.request('POST', '/moderation/videos/${v['id']}/reject', body: {'reason': reason, 'note': note.text.trim(), 'strike': strike});
      nav.pop(true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final reports = (v['reports'] as List).cast<Json>();
    return Scaffold(
      appBar: AppBar(title: Text('@${(v['owner'] as Json)['username']}')),
      body: ListView(children: [
        AspectRatio(aspectRatio: 9 / 16, child: VideoPage(video: {...v, 'owner': v['owner']}, active: true, actions: false)),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('${v['caption'] ?? 'Sin descripción'}'),
            const SizedBox(height: 8),
            Wrap(spacing: 6, children: [
              for (final f in v['reviewFlags'] as List) Chip(label: Text('$f'), backgroundColor: brandLime),
              if (v['rightsDeclaredAt'] != null) const Chip(label: Text('Declaró derechos')),
              Chip(label: Text('Strikes del autor: ${v['ownerStrikes']}')),
            ]),
            for (final r in reports)
              Card(
                child: ListTile(
                  title: Text(reportReasons[r['reason']] ?? '${r['reason']}'),
                  subtitle: Text([
                    if (r['details'] != null) '${r['details']}',
                    if (r['copyrightClaim'] case final Map c)
                      'Titular: ${c['claimantName']} (${c['contactEmail']})\nObra: ${c['workDescription']}${c['originalUrl'] != null ? '\nOriginal: ${c['originalUrl']}' : ''}',
                  ].join('\n')),
                ),
              ),
            errorLine(context),
            const SizedBox(height: 16),
            submit('Aprobar', () => _approve(false)),
            const SizedBox(height: 8),
            OutlinedButton(
                onPressed: loading ? null : () => _approve(true),
                child: const Text('Aprobar limitado (solo perfil y seguidores)')),
            const SizedBox(height: 8),
            TextButton(
              onPressed: loading ? null : _reject,
              style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
              child: const Text('Rechazar y retirar'),
            ),
          ]),
        ),
      ]),
    );
  }
}
