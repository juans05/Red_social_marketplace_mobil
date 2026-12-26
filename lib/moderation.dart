import 'package:flutter/material.dart';
import 'ads.dart' show AdDepositsScreen, AdDisputesScreen, AdRefundsScreen;
import 'api.dart';
import 'challenges.dart' show PlatformChallengeForm, ReportedChallenges;
import 'live.dart' show LiveViewerScreen;
import 'earnings.dart' show AdminWithdrawalsScreen;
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
  List<Json> _queue = [], _messages = [], _lives = [], _products = [];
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
        _lives = ((await api.request('GET', '/moderation/reports/LIVE')) as List).cast<Json>();
        _products = ((await api.request('GET', '/moderation/reports/PRODUCT')) as List).cast<Json>();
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

  /// Solo admin: carga manual de monedas, auditada.
  Future<void> _coins() async {
    final user = TextEditingController(), coins = TextEditingController(text: '100'), note = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(builder: (c, set) {
        final n = int.tryParse(coins.text.trim()) ?? 0;
        final valid = user.text.trim().length >= 3 && n != 0 && n.abs() <= 100000 && note.text.trim().length >= 3;
        return AlertDialog(
          title: const Text('Monedas'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(controller: user, onChanged: (_) => set(() {}), decoration: const InputDecoration(labelText: 'Usuario (@nombre)')),
              TextField(controller: coins, keyboardType: const TextInputType.numberWithOptions(signed: true), onChanged: (_) => set(() {}), decoration: const InputDecoration(labelText: 'Monedas (negativo para quitar)')),
              TextField(controller: note, maxLength: 300, onChanged: (_) => set(() {}), decoration: const InputDecoration(labelText: 'Motivo (queda en el registro)')),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
            FilledButton(onPressed: valid ? () => Navigator.pop(c, true) : null, child: const Text('Guardar')),
          ],
        );
      }),
    );
    if (ok != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final r = await api.request('POST', '/admin/coins', body: {'username': user.text.trim(), 'coins': int.parse(coins.text.trim()), 'note': note.text.trim()}) as Json;
      messenger.showSnackBar(SnackBar(content: Text('Listo. Ahora tiene ${r['coins']} monedas')));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(errorText(e))));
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

  /// LIVE o producto denunciado: cortar/retirar (suma strike: 90 días sin LIVE) o descartar.
  Future<void> _resolveListing(String type, Json t, bool remove) async {
    final reports = (t['reports'] as List).cast<Json>();
    final messenger = ScaffoldMessenger.of(context);
    String? note;
    if (remove) {
      final c = TextEditingController(text: switch (reports.first['reason']) {
        'COPYRIGHT' => type == 'LIVE' ? 'Música o contenido con derechos de autor en el LIVE' : 'Foto copiada de otra tienda o marca',
        'ILLEGAL_GOODS' => 'Réplica o producto prohibido',
        _ => '',
      });
      note = await showDialog<String>(
        context: context,
        builder: (d) => AlertDialog(
          title: Text(type == 'LIVE' ? 'Cortar LIVE' : 'Retirar producto'),
          content: TextField(controller: c, maxLength: 500, maxLines: 3, decoration: const InputDecoration(labelText: 'Motivo que verá la tienda (mín. 5 letras)')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancelar')),
            FilledButton(onPressed: () => c.text.trim().length >= 5 ? Navigator.pop(d, c.text.trim()) : null, child: const Text('Confirmar')),
          ],
        ),
      );
      if (note == null) return;
    }
    try {
      final r = await api.request('POST', '/moderation/reports/$type/${t['id']}/resolve',
          body: {'remove': remove, if (remove) 'reason': reports.first['reason'], if (remove) 'note': note}) as Json;
      messenger.showSnackBar(SnackBar(
          content: Text(!remove
              ? 'Denuncia descartada'
              : r['ownerSuspended'] == true
                  ? 'Hecho. La cuenta quedó suspendida'
                  : 'Hecho. Strike sumado: 90 días sin LIVE')));
      _load();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(errorText(e))));
    }
  }

  Widget _listing(String type, Json t) {
    final owner = t['owner'] as Json, reports = (t['reports'] as List).cast<Json>();
    final live = type == 'LIVE', onAir = live && t['status'] == 'LIVE';
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            if (t['image'] != null) ...[ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.network('${t['image']}', width: 44, height: 52, fit: BoxFit.cover, cacheWidth: 88)), const SizedBox(width: 10)],
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${t['title']}', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                Text([
                  '@${owner['username']}',
                  if (t['storeName'] != null) '${t['storeName']}',
                  if (live) onAir ? 'EN VIVO' : 'terminado',
                  if (!live && t['status'] != 'ACTIVE') 'ya no está a la venta',
                  if ((t['ownerStrikes'] as int) > 0) '${t['ownerStrikes']} strike(s)',
                ].join(' · '), style: const TextStyle(color: muted, fontSize: 13)),
              ]),
            ),
            // Moderación revisa un LIVE a la vez: sin deslizar a otros.
            if (onAir) TextButton(onPressed: () => Navigator.of(context).push(MaterialPageRoute(fullscreenDialog: true, builder: (_) => LiveViewerScreen(liveId: t['id'] as String))), child: const Text('Ver')),
          ]),
          const SizedBox(height: 6),
          Text(
            reports.map((r) => '${reportReasonsFor(type)[r['reason']] ?? r['reason']}${r['details'] == null ? '' : ': ${r['details']}'}').join('\n'),
            style: const TextStyle(color: Colors.black54, fontSize: 13),
          ),
          Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            TextButton(onPressed: () => _resolveListing(type, t, false), child: const Text('Descartar')),
            FilledButton(onPressed: () => _resolveListing(type, t, true), child: Text(live ? (onAir ? 'Cortar LIVE y strike' : 'Sumar strike') : 'Retirar y strike')),
          ]),
        ]),
      ),
    );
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
            if (hasRole(api.user.value, ['ADMIN'])) ...[
              ListTile(
                leading: const Icon(Icons.storefront_outlined),
                title: const Text('Tiendas por aprobar', style: TextStyle(fontWeight: FontWeight.w700)),
                subtitle: const Text('Activa el LIVE de venta de una tienda nueva'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AdminStoresScreen())),
              ),
              ListTile(
                leading: const Icon(Icons.timer_outlined),
                title: const Text('Minutos de LIVE', style: TextStyle(fontWeight: FontWeight.w700)),
                subtitle: const Text('Saldo de cada tienda y asignar minutos'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AdminStoresScreen(minutes: true))),
              ),
              ListTile(
                leading: const Icon(Icons.payments_outlined),
                title: const Text('Retiros', style: TextStyle(fontWeight: FontWeight.w700)),
                subtitle: const Text('Pagar las ganancias de quienes transmiten'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AdminWithdrawalsScreen())),
              ),
              ListTile(
                leading: const Icon(Icons.toll_outlined),
                title: const Text('Monedas', style: TextStyle(fontWeight: FontWeight.w700)),
                subtitle: const Text('Cargar o quitar monedas a una persona (correcciones y cortesías)'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: _coins,
              ),
              ListTile(
                leading: const Icon(Icons.emoji_events_outlined),
                title: const Text('Nuevo reto de Ventigo', style: TextStyle(fontWeight: FontWeight.w700)),
                subtitle: const Text('Premio según cuánta gente mire. Se cierran desde Retos'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PlatformChallengeForm())),
              ),
            ],
            if (hasRole(api.user.value, ['ADMIN']))
              ListTile(
                leading: const Icon(Icons.undo_rounded),
                title: const Text('Devoluciones de publicidad', style: TextStyle(fontWeight: FontWeight.w700)),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AdRefundsScreen())),
              ),
            if (hasRole(api.user.value, ['ADMIN']))
              ListTile(
                leading: const Icon(Icons.account_balance_outlined),
                title: const Text('Depósitos de publicidad', style: TextStyle(fontWeight: FontWeight.w700)),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AdDepositsScreen())),
              ),
            if (hasRole(api.user.value, ['ADMIN']))
              ListTile(
                leading: const Icon(Icons.gavel_rounded),
                title: const Text('Reclamos de publicidad', style: TextStyle(fontWeight: FontWeight.w700)),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AdDisputesScreen())),
              ),
            ListTile(
              leading: const Icon(Icons.flag_outlined),
              title: const Text('Retos denunciados', style: TextStyle(fontWeight: FontWeight.w700)),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ReportedChallenges())),
            ),
            const Divider(height: 1),
            if (_lives.isNotEmpty || _products.isNotEmpty) ...[
              const Padding(padding: EdgeInsets.fromLTRB(16, 16, 16, 4), child: Text('LIVE y productos denunciados', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
              for (final t in _lives) _listing('LIVE', t),
              for (final t in _products) _listing('PRODUCT', t),
              const Divider(height: 32),
            ],
            if (_messages.isNotEmpty) ...[
              const Padding(padding: EdgeInsets.fromLTRB(16, 16, 16, 4), child: Text('Mensajes denunciados', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
              for (final m in _messages) _message(m),
              const Divider(height: 32),
              const Padding(padding: EdgeInsets.fromLTRB(16, 0, 16, 4), child: Text('Videos', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
            ],
            if (!loading && error == null && _queue.isEmpty)
              const Padding(padding: EdgeInsets.all(32), child: Text('No hay videos por revisar', textAlign: TextAlign.center)),
            for (final v in _queue)
              ListTile(
                leading: SizedBox(
                    width: 40,
                    child: v['thumbnailUrl'] == null ? const Icon(Icons.movie) : Image.network(v['thumbnailUrl'] as String, fit: BoxFit.cover)),
                title: Text('@${(v['owner'] as Json)['username']} · ${v['caption'] ?? 'sin descripción'}', maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text([
                  if (v['status'] == 'READY') 'Ya publicado',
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
            submit(v['status'] == 'READY' ? 'Está bien (marcar revisado)' : 'Aprobar', () => _approve(false)),
            const SizedBox(height: 8),
            OutlinedButton(
                onPressed: loading ? null : () => _approve(true),
                child: const Text('Limitar (solo perfil y seguidores)')),
            const SizedBox(height: 8),
            TextButton(
              onPressed: loading ? null : _reject,
              style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
              child: Text(v['status'] == 'READY' ? 'Bloquear y retirar' : 'Rechazar y retirar'),
            ),
          ]),
        ),
      ]),
    );
  }
}

/// Solo admin: aprobar tiendas para vender en LIVE y asignar minutos de LIVE (todo queda auditado).
class AdminStoresScreen extends StatefulWidget {
  const AdminStoresScreen({super.key, this.minutes = false});
  final bool minutes; // false: tiendas por aprobar; true: saldo de minutos de las aprobadas
  @override
  State<AdminStoresScreen> createState() => _AdminStoresScreenState();
}

class _AdminStoresScreenState extends State<AdminStoresScreen> with Busy {
  List<Json> _stores = [];
  final _q = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() =>
      run(() async => _stores = ((await api.request('GET', '/admin/stores?status=${widget.minutes ? 'APPROVED' : 'PENDING'}')) as List).cast<Json>());

  /// Pide un texto de al menos 3 letras (motivo) y, si [minutes], también los minutos.
  Future<(String, int)?> _ask(String title, String action, {bool minutes = false, String label = 'Motivo (queda en el registro)'}) {
    final note = TextEditingController(), mins = TextEditingController(text: minutes ? '120' : '');
    return showDialog<(String, int)>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) {
          final n = int.tryParse(mins.text.trim()) ?? 0;
          final ok = note.text.trim().length >= 3 && (!minutes || (n != 0 && n.abs() <= 6000));
          return AlertDialog(
            title: Text(title),
            content: Column(mainAxisSize: MainAxisSize.min, children: [
              if (minutes) TextField(controller: mins, keyboardType: const TextInputType.numberWithOptions(signed: true), onChanged: (_) => set(() {}), decoration: const InputDecoration(labelText: 'Minutos a agregar (negativo para quitar)')),
              TextField(controller: note, maxLength: 300, onChanged: (_) => set(() {}), decoration: InputDecoration(labelText: label)),
            ]),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancelar')),
              FilledButton(onPressed: ok ? () => Navigator.pop(c, (note.text.trim(), n)) : null, child: Text(action)),
            ],
          );
        },
      ),
    );
  }

  Future<void> _verify(Json s, bool approve) async {
    final r = await _ask(approve ? 'Aprobar ${s['name']}' : 'Rechazar ${s['name']}', approve ? 'Aprobar' : 'Rechazar',
        label: approve ? 'Nota (queda en el registro)' : 'Motivo: qué debe corregir (la tienda lo verá)');
    if (r == null) return;
    await run(() async => api.request('PUT', '/admin/stores/${s['id']}/verification', body: {'status': approve ? 'APPROVED' : 'REJECTED', 'reason': r.$1}));
    _load();
  }

  Future<void> _grant(Json s) async {
    final r = await _ask('Minutos para ${s['name']}', 'Asignar', minutes: true);
    if (r == null) return;
    await run(() async => api.request('POST', '/admin/credits', body: {'userId': (s['owner'] as Json)['id'], 'seconds': r.$2 * 60, 'note': r.$1}));
    _load();
  }

  /// Lo que hay que revisar antes de aprobar: quién es la dueña, su selfie con DNI, fotos del negocio y RUC.
  List<Widget> _documents(Json s) {
    final owner = s['owner'] as Json;
    final birth = DateTime.tryParse('${owner['birthDate']}');
    final age = birth == null ? null : (DateTime.now().difference(birth).inDays / 365.25).floor();
    final docs = (s['documents'] as Map?) ?? const {};
    // Las imágenes pasan por el servidor con la sesión del admin: no hay enlaces que se puedan copiar.
    String url(int n) => '$apiUrl/admin/stores/${s['id']}/documents/$n';
    return [
      const Divider(height: 24),
      Text('Dueña o dueño: ${owner['displayName']}${age != null ? ' · $age años' : ''}', style: const TextStyle(fontWeight: FontWeight.w600)),
      Text(s['ruc'] != null ? 'RUC ${s['ruc']}' : 'Sin RUC (persona natural)', style: const TextStyle(fontSize: 13)),
      const Text('Compara la cara con la foto del DNI y que el nombre coincida.', style: TextStyle(color: muted, fontSize: 12)),
      const SizedBox(height: 8),
      SizedBox(
        height: 132,
        child: ListView(scrollDirection: Axis.horizontal, children: [
          if (docs['selfie'] == true) _doc(url(0), 'Selfie con DNI'),
          for (var i = 1; i <= (docs['businessPhotos'] as int? ?? 0); i++) _doc(url(i), 'Negocio $i'),
        ]),
      ),
    ];
  }

  Map<String, String> get _auth => {'Authorization': 'Bearer ${api.accessToken ?? ''}'};

  Widget _doc(String url, String label) => Padding(
        padding: const EdgeInsets.only(right: 8),
        child: Semantics(
          button: true,
          label: 'Ver $label',
          child: InkWell(
            onTap: () => showDialog<void>(
              context: context,
              builder: (c) => Dialog.fullscreen(
                backgroundColor: Colors.black,
                child: Stack(children: [
                  InteractiveViewer(maxScale: 5, child: Center(child: Image.network(url, headers: _auth))),
                  SafeArea(child: IconButton(tooltip: 'Cerrar', onPressed: () => Navigator.pop(c), icon: const Icon(Icons.close_rounded, color: Colors.white))),
                ]),
              ),
            ),
            child: Column(children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Image.network(url, headers: _auth, width: 84, height: 112, fit: BoxFit.cover, cacheWidth: 168,
                    errorBuilder: (_, _, _) => Container(width: 84, height: 112, color: line, child: const Icon(Icons.broken_image_outlined))),
              ),
              const SizedBox(height: 2),
              Text(label, style: const TextStyle(fontSize: 11, color: muted)),
            ]),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final q = _q.text.trim().toLowerCase();
    final shown = _stores.where((s) => q.isEmpty || '${s['name']} ${(s['owner'] as Json)['username']}'.toLowerCase().contains(q)).toList();
    return Scaffold(
      appBar: AppBar(title: Text(widget.minutes ? 'Minutos de LIVE' : 'Tiendas por aprobar')),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 24), children: [
          if (widget.minutes) TextField(controller: _q, onChanged: (_) => setState(() {}), decoration: const InputDecoration(hintText: 'Buscar tienda', prefixIcon: Icon(Icons.search_rounded), isDense: true)),
          if (loading) const LinearProgressIndicator(),
          errorLine(context),
          if (!loading && shown.isEmpty)
            Padding(padding: const EdgeInsets.all(32), child: Text(widget.minutes ? 'No hay tiendas aprobadas' : 'No hay tiendas por aprobar', textAlign: TextAlign.center, style: const TextStyle(color: muted))),
          for (final s in shown)
            Card(
              margin: const EdgeInsets.only(top: 12),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text('${s['name']}', style: display(18)),
                  Text('@${(s['owner'] as Json)['username']} · ${(s['_count'] as Json)['products']} productos · desde ${'${s['createdAt']}'.substring(0, 10)}', style: const TextStyle(color: muted)),
                  Text([if (s['yapeNumber'] != null) 'Yape ${s['yapeNumber']}', if (s['plinNumber'] != null) 'Plin ${s['plinNumber']}'].join(' · ').ifEmpty('Sin Yape ni Plin'),
                      style: const TextStyle(fontSize: 13)),
                  Text('Saldo: ${((s['balanceSeconds'] as num) / 60).floor()} min de LIVE', style: const TextStyle(fontWeight: FontWeight.w700)),
                  if (!widget.minutes) ..._documents(s),
                  const SizedBox(height: 10),
                  if (widget.minutes)
                    FilledButton(onPressed: loading ? null : () => _grant(s), child: const Text('Asignar minutos'))
                  else
                    Row(children: [
                      Expanded(child: FilledButton(onPressed: loading || (s['documents'] as Map?)?['selfie'] != true ? null : () => _verify(s, true), child: const Text('Aprobar'))),
                      const SizedBox(width: 8),
                      Expanded(child: OutlinedButton(onPressed: loading ? null : () => _verify(s, false), child: const Text('Rechazar'))),
                    ]),
                ]),
              ),
            ),
        ]),
      ),
    );
  }
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}
