import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'api.dart';
import 'main.dart' show Busy, requireAccount;
import 'social.dart' show reportReasons, showReportSheet, withAccount;
import 'theme.dart';

typedef Json = Map<String, dynamic>;

String challengeTitle(Json c) => switch (c['status']) {
      'PENDING' => '@${(c['launcher'] as Map?)?['username'] ?? 'alguien'} lanzó un reto',
      'ACCEPTED' => c['platform'] != null ? 'Reto de Ventigo en curso' : 'Reto en curso',
      'DONE' => '¡Reto cumplido!',
      'REJECTED' => 'Reto no aceptado: las monedas volvieron',
      'EXPIRED' => c['platform'] != null ? 'Se acabó el tiempo del reto' : 'Nadie respondió el reto: las monedas volvieron',
      _ => c['platform'] != null ? 'Reto sin cumplir' : 'Reto sin cumplir: las monedas volvieron',
    };

/// Cuánto va ganando quien hace un reto de Ventigo según la gente que lo mira.
String tierLine(List tiers, int viewers) {
  final t = tiers.cast<Map>();
  final won = t.where((x) => viewers >= (x['viewers'] as num)).lastOrNull, next = t.where((x) => viewers < (x['viewers'] as num)).firstOrNull;
  final left = next == null ? 0 : (next['viewers'] as num).toInt() - viewers;
  if (won == null) return 'Faltan $left mirando para ganar S/ ${next!['soles']}';
  return 'Ya ganas S/ ${won['soles']}${next == null ? '' : ' · faltan $left para S/ ${next['soles']}'}';
}

String levelText(Object? level) => switch (level) { 2 => 'Pide 100 seguidores y nivel 2', 3 => 'Pide 1000 seguidores y nivel 4', _ => 'Para todos' };

/// Nivel de quien cumple retos. Sin retos cumplidos no se muestra.
Widget levelBadge(Object? level) => Semantics(
      label: 'Nivel $level en retos',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(color: ink, borderRadius: BorderRadius.circular(999)),
        child: Text('🎯 Nivel $level', style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800)),
      ),
    );

/// El reto del LIVE, encima del video: lo ve todo el mundo; quien transmite tiene los botones para responder y cerrarlo.
class ChallengeCard extends StatefulWidget {
  const ChallengeCard({super.key, required this.challenge, required this.isHost});
  final Json challenge;
  final bool isHost;
  @override
  State<ChallengeCard> createState() => _ChallengeCardState();
}

class _ChallengeCardState extends State<ChallengeCard> with Busy {
  Json get _c => widget.challenge;

  // La tarjeta cambia con el aviso del socket; aquí solo se muestra lo que haya fallado.
  Future<void> _post(String path, Json body, [String? done]) async {
    final messenger = ScaffoldMessenger.of(context);
    await run(() async {
      await api.request('POST', '/challenges/${_c['id']}/$path', body: body);
      if (done != null) messenger.showSnackBar(SnackBar(content: Text(done)));
    });
    if (error != null) {
      messenger.showSnackBar(SnackBar(content: Text(error!)));
      if (mounted) setState(() => error = null);
    }
  }

  Future<void> _finish(bool done) async {
    final pot = _c['pot'] as int? ?? 0;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(done ? '¿Cumpliste el reto?' : '¿Te rindes?'),
        content: Text(done
            ? 'Todos lo están viendo. Si alguien denuncia que no lo hiciste, el equipo puede anularlo durante 14 días.'
            : pot > 0 ? 'Las $pot monedas vuelven a quienes las pusieron.' : 'No ganas este premio y tu cupo se cierra.'),
        actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Todavía no')), FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(done ? 'Sí, cumplido' : 'Me rindo'))],
      ),
    );
    if (ok == true && mounted) await _post('finish', {'done': done});
  }

  Widget _btn(String label, VoidCallback onTap, {bool primary = true}) {
    final style = primary
        ? FilledButton.styleFrom(backgroundColor: fucsia, foregroundColor: ink, minimumSize: const Size(0, 44), padding: const EdgeInsets.symmetric(horizontal: 14))
        : OutlinedButton.styleFrom(foregroundColor: ink, minimumSize: const Size(0, 44), padding: const EdgeInsets.symmetric(horizontal: 14));
    final onPressed = loading ? null : onTap;
    return Padding(padding: const EdgeInsets.only(right: 8), child: primary ? FilledButton(style: style, onPressed: onPressed, child: Text(label)) : OutlinedButton(style: style, onPressed: onPressed, child: Text(label)));
  }

  @override
  Widget build(BuildContext context) {
    final c = _c, status = c['status'], platform = c['platform'] as Map?;
    final until = DateTime.tryParse('${c['expiresAt']}');
    final left = until?.difference(DateTime.now());
    final clock = left == null || left.isNegative ? null : '${left.inMinutes}:${(left.inSeconds % 60).toString().padLeft(2, '0')}';
    final actions = <Widget>[
      if (widget.isHost && status == 'PENDING') ...[_btn('Aceptar', () => _post('answer', {'accept': true})), _btn('No, gracias', () => _post('answer', {'accept': false}), primary: false)],
      if (widget.isHost && status == 'ACCEPTED') ...[_btn('Cumplido', () => _finish(true)), _btn('Me rindo', () => _finish(false), primary: false)],
      if (!widget.isHost && status == 'ACCEPTED' && platform == null)
        for (final n in [10, 50]) _btn('+$n', () => api.user.value == null ? requireAccount(context, 'para sumar al reto') : _post('stakes', {'coins': n}, 'Sumaste $n monedas al reto'), primary: n == 50),
    ];
    return Semantics(
      liveRegion: true,
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: Colors.white, borderRadius: card),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text('🎯 ${challengeTitle(c)}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13))),
            if (clock != null) Text(clock, style: const TextStyle(fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()])),
            if (!widget.isHost && status == 'DONE')
              IconButton(
                tooltip: 'Denunciar: no lo cumplió',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.flag_outlined, color: muted, size: 20),
                onPressed: () => withAccount(context, 'para denunciar', () => showReportSheet(context, c['id'] as String, targetType: 'CHALLENGE')),
              ),
          ]),
          const SizedBox(height: 2),
          Text('${c['text']}', style: display(18)),
          const SizedBox(height: 4),
          Text(
            platform != null
                ? '${c['viewers'] ?? 0} mirando${status == 'ACCEPTED' ? ' · ${tierLine(platform['tiers'] as List, c['viewers'] as int? ?? 0)}' : ''}'
                : status == 'DONE'
                    ? 'Se ganó el pozo de ${c['pot']} monedas'
                    : '🪙 ${c['pot']} en el pozo',
            style: const TextStyle(color: muted, fontWeight: FontWeight.w600, fontSize: 13),
          ),
          if (actions.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 10), child: Row(children: actions)),
        ]),
      ),
    );
  }
}

/// Hoja para lanzar un reto. Como los regalos: muestra el saldo, sin precios ni dónde comprar (regla de Google Play).
Future<void> showChallengeSheet(BuildContext context, String liveId, String? host) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (c) => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, 12 + MediaQuery.viewInsetsOf(c).bottom),
          child: FutureBuilder(
            future: _wallet ??= api.request('GET', '/wallet/me'),
            builder: (c, s) => s.hasError
                ? Padding(padding: const EdgeInsets.all(24), child: Text(errorText(s.error!)))
                : s.data == null
                    ? const Padding(padding: EdgeInsets.all(32), child: LinearProgressIndicator())
                    : SingleChildScrollView(child: LaunchForm(liveId: liveId, host: host, coins: (s.data as Json)['coins'] as int? ?? 0, onDone: (_) => Navigator.pop(c))),
          ),
        ),
      ),
    ).whenComplete(() => _wallet = null);
Future<dynamic>? _wallet; // una sola consulta por hoja, aunque el teclado la redibuje

class LaunchForm extends StatefulWidget {
  const LaunchForm({super.key, required this.liveId, required this.host, required this.coins, required this.onDone});
  final String liveId;
  final String? host;
  final int coins;
  final void Function(Json) onDone;
  @override
  State<LaunchForm> createState() => _LaunchFormState();
}

class _LaunchFormState extends State<LaunchForm> with Busy {
  final _text = TextEditingController();
  int _coins = 50;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _launch() => run(() async => widget.onDone(await api.request('POST', '/lives/${widget.liveId}/challenges', body: {'text': _text.text.trim(), 'coins': _coins}) as Json));

  @override
  Widget build(BuildContext context) {
    final missing = _coins - widget.coins;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Text(widget.host == null ? 'Lanzar un reto' : 'Reta a @${widget.host}', style: display(18))),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(color: line, borderRadius: BorderRadius.circular(999)),
          child: Text('🪙 ${widget.coins}', style: const TextStyle(fontWeight: FontWeight.w700)),
        ),
      ]),
      const SizedBox(height: 12),
      TextField(controller: _text, maxLength: 100, textCapitalization: TextCapitalization.sentences, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: '¿Qué reto?', hintText: 'Modela la casaca roja bailando')),
      const Text('Monedas para el pozo', style: TextStyle(fontWeight: FontWeight.w700)),
      const SizedBox(height: 6),
      Wrap(spacing: 8, children: [for (final n in const [50, 100, 200, 500]) ChoiceChip(label: Text('$n'), selected: _coins == n, onSelected: (_) => setState(() => _coins = n))]),
      const SizedBox(height: 10),
      const Text('Si no acepta en 2 minutos, se rinde o termina el LIVE, tus monedas vuelven. Nada peligroso, sexual ni humillante.', style: TextStyle(color: muted, fontSize: 12)),
      errorLine(context),
      const SizedBox(height: 12),
      if (missing > 0) Padding(padding: const EdgeInsets.only(bottom: 6), child: Text('Te faltan $missing monedas', textAlign: TextAlign.center, style: const TextStyle(color: muted))),
      submit('Lanzar por $_coins monedas', missing > 0 || _text.text.trim().length < 5 ? null : _launch),
    ]);
  }
}

// ======================= Retos de Ventigo =======================

/// Mi nivel y los retos que publica Ventigo. Con [liveId] (transmitiendo) se puede empezar el que ya se tomó.
class ChallengesScreen extends StatefulWidget {
  const ChallengesScreen({super.key, this.liveId});
  final String? liveId;
  @override
  State<ChallengesScreen> createState() => _ChallengesScreenState();
}

class _ChallengesScreenState extends State<ChallengesScreen> with Busy {
  List<Json>? _list;
  Json? _me;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() => run(() async {
        final r = await Future.wait([api.request('GET', '/challenges/ventigo'), api.request('GET', '/challenges/me')]);
        _list = (r[0] as List).cast<Json>();
        _me = r[1] as Json;
      });

  Future<void> _take(Json p) => run(() async => _list = ((await api.request('POST', '/challenges/ventigo/${p['id']}/take')) as List).cast<Json>());

  Future<void> _start(Json p) => run(() async {
        final nav = Navigator.of(context);
        await api.request('POST', '/challenges/${(p['mine'] as Map)['id']}/start', body: {'liveId': widget.liveId});
        nav.pop(true);
      });

  Future<void> _closePlatform(Json p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('¿Cerrar este reto?'),
        content: const Text('Nadie más lo toma. Quien ya lo está haciendo en su LIVE lo termina.'),
        actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')), FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Cerrar reto'))],
      ),
    );
    if (ok != true || !mounted) return;
    await run(() async => api.request('POST', '/admin/challenges/${p['id']}/close'));
    if (error == null) await _load();
  }

  Widget _card(Json p) {
    final mine = p['mine'] as Map?, slots = p['slotsLeft'] as int? ?? 0;
    final ends = DateTime.parse(p['endsAt'] as String).toLocal();
    final state = switch (mine?['status']) {
      'TAKEN' => widget.liveId == null ? 'Es tuyo: empieza un LIVE para todos y ábrelo con el botón ⋯' : null,
      'ACCEPTED' => 'Lo estás haciendo ahora',
      'DONE' => 'Cumplido con ${mine!['viewers']} mirando: ganaste ${mine['prizePoints']} puntos',
      'GAVE_UP' => 'Te rendiste',
      'VOIDED' => 'Lo anulamos',
      'EXPIRED' => 'Se venció',
      _ => p['open'] != true ? 'Cerrado' : p['locked'] != null ? levelText(p['level']) : slots == 0 ? 'Sin cupos' : null,
    };
    return Card(
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('${p['title']}', style: display(18)),
          const SizedBox(height: 4),
          Text('${p['description']}', style: const TextStyle(height: 1.35)),
          const SizedBox(height: 10),
          for (final t in (p['tiers'] as List).cast<Map>())
            Row(children: [Text('${t['viewers']} personas mirando'), const Spacer(), Text('S/ ${t['soles']}', style: const TextStyle(fontWeight: FontWeight.w800, color: green))]),
          const SizedBox(height: 8),
          Text('${levelText(p['level'])} · $slots ${slots == 1 ? 'cupo' : 'cupos'} · hasta el ${ends.day}/${ends.month}', style: const TextStyle(color: muted, fontSize: 13)),
          const SizedBox(height: 10),
          if (state != null)
            Text(state, style: const TextStyle(fontWeight: FontWeight.w600))
          else if (mine != null)
            submit('Empezar ahora (30 min)', () => _start(p))
          else
            submit('Tomar el reto', () => _take(p)),
          if (p['open'] == true && ((api.user.value?['roles'] as List?)?.contains('ADMIN') ?? false))
            TextButton(onPressed: loading ? null : () => _closePlatform(p), child: const Text('Cerrar (equipo Ventigo)', style: TextStyle(color: danger))),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final list = _list, me = _me;
    return Scaffold(
      appBar: AppBar(title: const Text('Retos')),
      body: list == null
          ? Center(child: loading ? const CircularProgressIndicator() : errorLine(context))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
                if (me != null)
                  Row(children: [
                    levelBadge(me['level']),
                    const SizedBox(width: 10),
                    Expanded(child: Text('${me['done']} ${me['done'] == 1 ? 'reto cumplido' : 'retos cumplidos'}${_next(me['done'] as int)}', style: const TextStyle(color: muted, fontSize: 13))),
                  ]),
                const SizedBox(height: 8),
                const Text('Para que te reten en vivo, enciende «Acepto retos» en los ajustes de tu LIVE. Ganas puntos por el pozo si lo cumples.', style: TextStyle(height: 1.35)),
                errorLine(context),
                const SizedBox(height: 16),
                Text('Retos de Ventigo', style: display(20)),
                const Text('El premio depende de cuánta gente mire tu LIVE al menos 1 minuto. Cuentan las cuentas con correo verificado.', style: TextStyle(color: muted, fontSize: 13)),
                if (list.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 32), child: Text('Ahora no hay retos abiertos', textAlign: TextAlign.center, style: TextStyle(color: muted))),
                for (final p in list) _card(p),
              ]),
            ),
    );
  }

  static String _next(int done) {
    final n = const [3, 10, 25, 50].where((x) => x > done).firstOrNull;
    return n == null ? ' · nivel máximo' : ' · ${n - done} más para subir';
  }
}

// ======================= Equipo de Ventigo =======================

/// Admin: publicar un reto con premio por escalones de gente mirando.
class PlatformChallengeForm extends StatefulWidget {
  const PlatformChallengeForm({super.key});
  @override
  State<PlatformChallengeForm> createState() => _PlatformChallengeFormState();
}

class _PlatformChallengeFormState extends State<PlatformChallengeForm> with Busy {
  final _title = TextEditingController(), _desc = TextEditingController(), _slots = TextEditingController(text: '10');
  final _tiers = [for (final (v, s) in [('100', '5'), ('500', '20'), ('1000', '50')]) (viewers: TextEditingController(text: v), soles: TextEditingController(text: s))];
  int _level = 1;
  DateTime _ends = DateTime.now().add(const Duration(days: 7));

  List<Map<String, int>> get _filled => [
        for (final t in _tiers)
          if (int.tryParse(t.viewers.text) case final int v when v > 0)
            if (int.tryParse(t.soles.text) case final int s when s > 0) {'viewers': v, 'soles': s},
      ];
  int get _max => _filled.fold(0, (m, t) => t['soles']! > m ? t['soles']! : m) * (int.tryParse(_slots.text) ?? 0);

  Future<void> _save() => run(() async {
        final nav = Navigator.of(context);
        await api.request('POST', '/admin/challenges', body: {
          'title': _title.text.trim(), 'description': _desc.text.trim(), 'level': _level, 'tiers': _filled, 'slots': int.tryParse(_slots.text) ?? 0,
          'endsAt': _ends.toUtc().toIso8601String(),
        });
        nav.pop(true);
      });

  Widget _number(TextEditingController c, String label) => TextField(
      controller: c, keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.digitsOnly], onChanged: (_) => setState(() {}), decoration: InputDecoration(labelText: label, isDense: true));

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Nuevo reto de Ventigo')),
        body: ListView(padding: const EdgeInsets.all(20), children: [
          TextField(controller: _title, maxLength: 100, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Título')),
          TextField(controller: _desc, maxLength: 500, maxLines: 3, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Qué hay que hacer')),
          const Text('Nivel', style: TextStyle(fontWeight: FontWeight.w700)),
          Wrap(spacing: 8, children: [for (final (n, l) in const [(1, 'Para todos'), (2, '100 seg. y nivel 2'), (3, '1000 seg. y nivel 4')]) ChoiceChip(label: Text(l), selected: _level == n, onSelected: (_) => setState(() => _level = n))]),
          const SizedBox(height: 16),
          const Text('Premio según cuánta gente mire', style: TextStyle(fontWeight: FontWeight.w700)),
          for (final t in _tiers)
            Padding(padding: const EdgeInsets.only(top: 8), child: Row(children: [Expanded(child: _number(t.viewers, 'Personas')), const SizedBox(width: 12), Expanded(child: _number(t.soles, 'Premio (S/)'))])),
          const SizedBox(height: 16),
          _number(_slots, 'Cupos'),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Fecha límite'),
            subtitle: Text('${_ends.day}/${_ends.month}/${_ends.year}'),
            trailing: const Icon(Icons.event_rounded),
            onTap: () async {
              final d = await showDatePicker(context: context, initialDate: _ends, firstDate: DateTime.now().add(const Duration(days: 1)), lastDate: DateTime.now().add(const Duration(days: 365)));
              if (d != null) setState(() => _ends = DateTime(d.year, d.month, d.day, 23, 59));
            },
          ),
          Text('Como máximo pagas S/ $_max', style: const TextStyle(fontWeight: FontWeight.w700)),
          errorLine(context),
          const SizedBox(height: 16),
          submit('Publicar reto', _title.text.trim().length < 5 || _desc.text.trim().length < 5 || _filled.isEmpty || _max == 0 ? null : _save),
        ]),
      );
}

/// Moderación: retos denunciados. Anular quita los puntos y devuelve las monedas.
class ReportedChallenges extends StatefulWidget {
  const ReportedChallenges({super.key});
  @override
  State<ReportedChallenges> createState() => _ReportedChallengesState();
}

class _ReportedChallengesState extends State<ReportedChallenges> with Busy {
  List<Json>? _list;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() => run(() async => _list = ((await api.request('GET', '/moderation/challenges')) as List).cast<Json>());

  Future<void> _resolve(Json c, bool cancel) async {
    final note = TextEditingController(text: cancel ? 'No hizo el reto' : 'Revisado: el reto está bien');
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(cancel ? 'Anular reto' : 'Descartar denuncia'),
        content: TextField(controller: note, maxLength: 300, decoration: const InputDecoration(labelText: 'Motivo')),
        actions: [TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancelar')), FilledButton(onPressed: () => Navigator.pop(d, true), child: Text(cancel ? 'Anular' : 'Descartar'))],
      ),
    );
    if (ok != true || !mounted) return;
    await run(() async => api.request('POST', '/moderation/challenges/${c['id']}/resolve', body: {'cancel': cancel, 'note': note.text.trim()}));
    if (error == null) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final list = _list, admin = (api.user.value?['roles'] as List?)?.contains('ADMIN') ?? false;
    return Scaffold(
      appBar: AppBar(title: const Text('Retos denunciados')),
      body: list == null
          ? Center(child: loading ? const CircularProgressIndicator() : errorLine(context))
          : ListView(padding: const EdgeInsets.all(16), children: [
              errorLine(context),
              if (list.isEmpty) const Padding(padding: EdgeInsets.all(32), child: Text('No hay retos denunciados', textAlign: TextAlign.center, style: TextStyle(color: muted))),
              for (final c in list)
                Card(
                  margin: const EdgeInsets.only(bottom: 12),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${c['text']}', style: display(16)),
                      Text('@${(c['host'] as Map)['username']} · pozo de ${c['pot']} monedas · ${c['prizePoints'] ?? 0} puntos', style: const TextStyle(color: muted, fontSize: 13)),
                      for (final r in (c['reports'] as List).cast<Map>())
                        Text('• @${(r['reporter'] as Map)['username']}: ${reportReasons[r['reason']] ?? r['reason']}${r['details'] == null ? '' : ' — ${r['details']}'}'),
                      if (admin)
                        Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                          TextButton(onPressed: loading ? null : () => _resolve(c, false), child: const Text('Descartar')),
                          if (c['voidable'] == true) FilledButton(onPressed: loading ? null : () => _resolve(c, true), child: const Text('Anular y devolver')),
                        ]),
                    ]),
                  ),
                ),
            ]),
    );
  }
}
