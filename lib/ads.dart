// Publicidad: la marca ofrece un precio por un LIVE, el creador acepta o contraoferta una vez,
// y la marca deposita si no le alcanza. El servidor vuelve a validar todo.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:video_player/video_player.dart';

import 'api.dart';
import 'main.dart' show Busy, requireAccount;
import 'shop.dart' show showHoldSheet;
import 'theme.dart';

typedef Json = Map<String, dynamic>;

const minAd = 20, maxAd = 5000, maxDeposit = 50000;

/// Por qué no sirve ese monto en soles, o null. Sin decimales, sin negativos.
String? amountError(String text, {int min = minAd, int max = maxAd}) {
  final v = int.tryParse(text.trim());
  if (v == null) return 'Escribe un monto en soles, sin decimales';
  return v < min || v > max ? 'Debe estar entre S/ $min y S/ $max' : null;
}

/// Foto de la galería, revisada por sus bytes antes de mostrarla. null si se cancela.
Future<String?> pickPhoto() async {
  final f = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1600, imageQuality: 85);
  if (f == null) return null;
  final head = await File(f.path).openRead(0, 12).fold(<int>[], (a, c) => a..addAll(c));
  if (!isImageBytes(head)) throw ApiException(415, 'Ese archivo no es una imagen (JPG, PNG, WEBP o HEIC)');
  return f.path;
}

const _statusText = {
  'PENDING': 'Esperando respuesta',
  'COUNTERED': 'Pidió otro precio',
  'ACCEPTED': 'Trato cerrado',
  'REJECTED': 'No aceptado',
  'CANCELLED': 'Cancelado',
  'EXPIRED': 'Venció sin respuesta',
  'DELIVERED': 'Entregado, en revisión',
  'DISPUTED': 'En reclamo',
  'RUNNING': 'Publicado, contando vistas',
  'PAID': 'Pagado',
};

const _kinds = {'LIVE': 'LIVE', 'SHORT': 'Short', 'MENTION': 'Por interacción'};

/// Soles que se separan por creador (igual que en el servidor).
int reserveFor(Object? kind, int price, int hours) => kind == 'MENTION' ? price * 4 * hours : price;

/// Pide el motivo de un reclamo o rechazo; null si se cancela o es muy corto.
Future<String?> _askText(BuildContext context, String title, {int min = 10}) async {
  final c = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: _field(c, 'Qué pasó (mínimo $min letras)', maxLength: 300, lines: 3),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Volver')),
        TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Enviar')),
      ],
    ),
  );
  return ok == true && c.text.trim().length >= min ? c.text.trim() : null;
}

String _when(Object? iso) {
  final d = DateTime.tryParse('$iso')?.toLocal();
  if (d == null) return '';
  String two(int n) => '$n'.padLeft(2, '0');
  return '${d.day}/${d.month}/${d.year} ${two(d.hour)}:${two(d.minute)}';
}

Future<T?> _push<T>(BuildContext context, Widget screen) => Navigator.of(context).push<T>(MaterialPageRoute(builder: (_) => screen));

Widget _field(TextEditingController c, String label, {int? maxLength, int lines = 1, String? error, bool number = false, VoidCallback? onChanged}) => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: c,
        maxLength: maxLength,
        maxLines: lines,
        keyboardType: number ? TextInputType.number : null,
        inputFormatters: number ? intInput : null,
        onChanged: onChanged == null ? null : (_) => onChanged(),
        decoration: InputDecoration(labelText: label, errorText: error, prefixText: number ? 'S/ ' : null),
      ),
    );

// ---------- Marca ----------

class BrandAdsScreen extends StatefulWidget {
  const BrandAdsScreen({super.key});
  @override
  State<BrandAdsScreen> createState() => _BrandAdsState();
}

class _BrandAdsState extends State<BrandAdsScreen> with Busy {
  Json? _data;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() => run(() async => _data = await api.request('GET', '/ads/brand') as Json);

  Future<void> _open(Widget screen) async {
    await _push<void>(context, screen);
    if (mounted) await _load();
  }

  Future<void> _decide(Json offer, bool accept) async {
    await run(() async => api.request('POST', '/ads/offers/${offer['id']}/decide', body: {'accept': accept}));
    if (mounted && error == null) await _load();
  }

  Future<void> _review(Json offer, bool ok) async {
    final reason = ok ? null : await _askText(context, 'Reclamar');
    if (!ok && reason == null) return;
    await run(() async => api.request('POST', '/ads/offers/${offer['id']}/review', body: {'ok': ok, 'reason': ?reason}));
    if (mounted && error == null) await _load();
  }

  Future<void> _changes(Json offer) async {
    final note = await _askText(context, 'Pedir un cambio');
    if (note == null) return;
    await run(() async => api.request('POST', '/ads/offers/${offer['id']}/changes', body: {'note': note}));
    if (mounted && error == null) await _load();
  }

  Future<void> _stopPromo(Json p) async {
    await run(() async => api.request('POST', '/ads/promos/${p['id']}/stop'));
    if (mounted && error == null) await _load();
  }

  Widget _offer(Json c, Json o) {
    final d = _data!;
    final countered = o['status'] == 'COUNTERED';
    final missing = countered
        ? (reserveFor(c['kind'], o['counterPrice'] as int, c['liveHours'] as int) - (o['reserve'] as int) - (d['available'] as num)).ceil()
        : 0;
    final creator = o['creator'] as Json?, video = o['video'] as Json?;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Avatar(user: creator),
        title: Text('@${creator?['username'] ?? 'cuenta eliminada'}'),
        subtitle: Text([
          _statusText[o['status']] ?? '${o['status']}',
          if (countered) 'pide S/ ${o['counterPrice']}',
          if (o['liveAt'] != null) _when(o['liveAt']),
        ].join(' · ')),
        trailing: Text('S/ ${o['price']}', style: display(16)),
      ),
      if (countered) ...[
        if (missing > 0) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text('Para aceptar, deposita S/ $missing', style: const TextStyle(color: danger, fontWeight: FontWeight.w700))),
        FilledButton(
          onPressed: loading ? null : () => missing > 0 ? _open(DepositScreen(info: d['depositInfo'] as String?, amount: missing, offerId: '${o['id']}')) : _decide(o, true),
          child: Text(missing > 0 ? 'Depositar S/ $missing' : 'Aceptar S/ ${o['counterPrice']}'),
        ),
        TextButton(onPressed: loading ? null : () => _decide(o, false), child: const Text('Rechazar')),
      ],
      if (o['status'] == 'DELIVERED') ...[
        Text(c['perView'] == true ? 'Aprueba para publicarlo: paga S/ 30 cada 1.000 vistas, hasta S/ ${o['price']}.' : 'Se pagan ${soles((o['paidCents'] as int) / 100)}. Si no respondes en 48 h, se aprueba solo.', style: const TextStyle(color: muted)),
        const SizedBox(height: 8),
        if (video?['playbackUrl'] != null) ...[
          OutlinedButton.icon(icon: const Icon(Icons.play_circle_outline), label: const Text('Ver el short antes de publicarlo'), onPressed: () => showDialog<void>(context: context, builder: (_) => _ShortPreview('${video!['playbackUrl']}'))),
          if (o['changeNote'] == null) TextButton(onPressed: loading ? null : () => _changes(o), child: const Text('Pedir un cambio (solo uno)')),
        ],
        FilledButton(onPressed: loading ? null : () => _review(o, true), child: Text(c['kind'] == 'SHORT' ? 'Aprobar y publicar' : 'Aprobar y pagar')),
        TextButton(onPressed: loading ? null : () => _review(o, false), child: const Text('Reclamar')),
      ],
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    return Scaffold(
      appBar: AppBar(title: const Text('Publicidad'), actions: [IconButton(tooltip: '¿Cómo funciona?', icon: const Icon(Icons.help_outline), onPressed: () => _push<void>(context, const AdHelpScreen()))]),
      body: d == null
          ? Center(child: loading ? const VentigoLoader() : Padding(padding: const EdgeInsets.all(16), child: errorLine(context)))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.all(16), children: [
                Text('Saldo libre', style: const TextStyle(color: muted)),
                Text('S/ ${d['available']}', style: display(32)),
                Text('Depositado S/ ${d['deposited']} · en campañas S/ ${d['committed']} · pagado S/ ${d['spent']}', style: const TextStyle(color: muted)),
                errorLine(context),
                const SizedBox(height: 12),
                FilledButton(onPressed: () => _open(const NewCampaignScreen()), child: const Text('Crear campaña')),
                const SizedBox(height: 8),
                OutlinedButton(onPressed: () => _open(DepositScreen(info: d['depositInfo'] as String?)), child: const Text('Depositar')),
                const SizedBox(height: 8),
                OutlinedButton(onPressed: () => _open(const PromoteScreen()), child: const Text('Promocionar')),
                if ((d['available'] as num) >= 1) TextButton(onPressed: () => _open(RefundScreen(available: (d['available'] as num).floor())), child: const Text('Pedir mi saldo de vuelta')),
                for (final r in ((d['refunds'] ?? []) as List).cast<Json>())
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.undo_rounded, color: muted),
                    title: Text('Devolución de S/ ${r['amount']}'),
                    subtitle: Text(switch (r['status']) { 'PENDING' => 'En trámite', 'PAID' => 'Transferida · op. ${r['operation']}', _ => 'Rechazada: ${r['operation']}' }),
                  ),
                for (final p in ((d['promos'] ?? []) as List).cast<Json>())
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.trending_up_rounded, color: muted),
                    title: Text('Promoción · ${p['title']}'),
                    subtitle: Text('${p['views']} vistas · ${soles((p['spentCents'] as int) / 100)} de S/ ${p['budget']}${p['active'] == true ? '' : ' · terminada'}'),
                    trailing: p['active'] == true ? TextButton(onPressed: loading ? null : () => _stopPromo(p), child: const Text('Parar')) : null,
                  ),
                for (final x in (d['deposits'] as List).cast<Json>().where((x) => x['status'] != 'CONFIRMED'))
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(x['status'] == 'PENDING' ? Icons.schedule : Icons.error_outline, color: x['status'] == 'PENDING' ? muted : danger),
                    title: Text('Depósito de S/ ${x['amount']}'),
                    subtitle: Text(x['status'] == 'PENDING' ? 'En revisión, hasta 1 día hábil' : 'Rechazado: ${x['note'] ?? ''}'),
                  ),
                for (final c in (d['campaigns'] as List).cast<Json>())
                  Card(
                    margin: const EdgeInsets.only(top: 12),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Text('${c['productName']}', style: display(18)),
                        Text('${_kinds[c['kind']]}${c['kind'] == 'SHORT' ? '' : ' · ${c['liveHours']} h'} · ${c['kind'] == 'MENTION' ? 'hasta S/ ${c['price']} por anuncio' : 'ofreces S/ ${c['price']}'}', style: const TextStyle(color: muted)),
                        for (final o in (c['offers'] as List).cast<Json>()) _offer(c, o),
                      ]),
                    ),
                  ),
              ]),
            ),
    );
  }
}

class NewCampaignScreen extends StatefulWidget {
  const NewCampaignScreen({super.key});
  @override
  State<NewCampaignScreen> createState() => _NewCampaignState();
}

class _NewCampaignState extends State<NewCampaignScreen> with Busy {
  final _say = TextEditingController(), _show = TextEditingController();
  final _noSay = TextEditingController(), _price = TextEditingController(), _q = TextEditingController();
  final _photos = <String>[];
  final _creators = <String, Json>{};
  List<Json> _found = [];
  bool _sends = true, _tried = false, _auto = false, _perView = false;
  List<Json> _categories = [];
  Json? _picked;
  String? _niche;
  String _objective = 'SELL';
  int _times = 1;
  int _hours = 1, _autoCount = 3;
  String _kind = 'LIVE';

  @override
  void initState() {
    super.initState();
    api.request('GET', '/categories').then((c) {
      if (mounted) setState(() => _categories = (c as List).cast<Json>());
    }).catchError((_) {});
  }

  Future<void> _pickProduct() async {
    final p = await pickProduct(context);
    if (p != null && mounted) setState(() => _picked = p);
  }

  @override
  void dispose() {
    for (final c in [_say, _show, _noSay, _price, _q]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _search() async {
    final q = _q.text.trim();
    if (q.length < 2) return setState(() => _found = []);
    await run(() async {
      final r = await api.request('GET', '/search?q=${Uri.encodeQueryComponent(q)}') as Json;
      _found = (r['users'] as List).cast<Json>().where((u) => u['id'] != api.user.value?['id']).toList();
    });
  }

  String? get _productError => _picked == null ? 'Elige un producto de tu catálogo' : null;
  String? get _sayError => _say.text.trim().length < 10 ? 'Cuenta qué debe decir (mínimo 10 letras)' : null;

  Future<void> _send() async {
    setState(() => _tried = true);
    final missing = _productError ?? _sayError ?? amountError(_price.text) ??
        (!_auto && _creators.isEmpty ? 'Elige al menos un creador' : null);
    if (missing != null) return setState(() => error = missing);
    await run(() async {
      final ids = <String>[];
      for (final p in _photos) {
        ids.add(await api.uploadMedia('product', p));
      }
      await api.request('POST', '/ads/campaigns', body: {
        'productId': _picked!['id'],
        'objective': _objective,
        'times': _times,
        'perView': _kind == 'SHORT' && _perView,
        'niche': ?_niche,
        'say': _say.text.trim(),
        'show': _show.text.trim(),
        'noSay': _noSay.text.trim(),
        'sendsProduct': _sends,
        'kind': _kind,
        'photoIds': ids,
        'liveHours': _hours,
        'price': int.parse(_price.text),
        if (_auto) 'auto': _autoCount else 'creatorIds': _creators.keys.toList(),
      });
      if (mounted) Navigator.pop(context);
    });
  }

  @override
  Widget build(BuildContext context) {
    final each = int.tryParse(_price.text) ?? 0;
    return Scaffold(
      appBar: AppBar(title: const Text('Crear campaña')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Wrap(spacing: 8, children: [
          for (final k in _kinds.entries) ChoiceChip(label: Text(k.value), selected: _kind == k.key, onSelected: (_) => setState(() => _kind = k.key)),
        ]),
        if (_kind == 'MENTION')
          const Padding(padding: EdgeInsets.only(top: 8), child: Text('Cada anuncio en el LIVE paga S/ 5 + S/ 0,30 por persona mirando + S/ 1 por persona que separa tu producto, hasta tu tope. Máximo 4 por hora.', style: TextStyle(color: muted))),
        if (_kind == 'SHORT')
          const Padding(padding: EdgeInsets.only(top: 8), child: Text('El creador publica un short en 7 días.', style: TextStyle(color: muted))),
        const SizedBox(height: 12),
        Card(
          child: ListTile(
            leading: _picked == null ? const Icon(Icons.inventory_2_outlined) : netImage('${(_picked!['images'] as List).firstOrNull}', decodeWidth: 48, fit: BoxFit.cover),
            title: Text(_picked == null ? 'Elegir producto de mi catálogo' : '${_picked!['title']}'),
            subtitle: _picked == null ? null : Text(soles(_picked!['price'])),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: _pickProduct,
          ),
        ),
        if (_tried && _picked == null) Text(_productError!, style: const TextStyle(color: danger)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, children: [
          for (final g in const {'SELL': 'Vender', 'AWARENESS': 'Dar a conocer', 'LAUNCH': 'Lanzamiento'}.entries) ChoiceChip(label: Text(g.value), selected: _objective == g.key, onSelected: (_) => setState(() => _objective = g.key)),
        ]),
        const SizedBox(height: 12),
        _field(_say, 'Que diga', maxLength: 500, lines: 3, error: _tried ? _sayError : null),
        _field(_show, 'Que muestre (opcional)', maxLength: 300),
        _field(_noSay, 'Que NO diga (opcional)', maxLength: 300),
        Wrap(spacing: 8, children: [
          ChoiceChip(label: const Text('Yo envío el producto'), selected: _sends, onSelected: (_) => setState(() => _sends = true)),
          ChoiceChip(label: const Text('Ya lo tiene'), selected: !_sends, onSelected: (_) => setState(() => _sends = false)),
        ]),
        const SizedBox(height: 16),
        Text('Fotos (opcional; si no, se usan las del producto)', style: display(16)),
        Wrap(spacing: 8, children: [
          for (final p in _photos)
            InputChip(avatar: ClipOval(child: Image.file(File(p), width: 24, height: 24, fit: BoxFit.cover)), label: Text('Foto ${_photos.indexOf(p) + 1}'), onDeleted: () => setState(() => _photos.remove(p))),
          if (_photos.length < 3)
            ActionChip(
              avatar: const Icon(Icons.add_photo_alternate_outlined),
              label: const Text('Agregar foto'),
              onPressed: () => run(() async {
                final p = await pickPhoto();
                if (p != null) _photos.add(p);
              }),
            ),
        ]),
        const SizedBox(height: 16),
        if (_kind != 'SHORT') ...[
          Text('¿Cuánto dura el LIVE?', style: display(16)),
          Wrap(spacing: 8, children: [
            for (final h in [1, 2, 3]) ChoiceChip(label: Text(h == 3 ? '3 h o más' : '$h h'), selected: _hours == h, onSelected: (_) => setState(() => _hours = h)),
          ]),
          const SizedBox(height: 16),
        ],
        if (_kind == 'SHORT')
          Wrap(spacing: 8, children: [
            ChoiceChip(label: const Text('Precio fijo'), selected: !_perView, onSelected: (_) => setState(() => _perView = false)),
            ChoiceChip(label: const Text('Por vistas: S/ 30 cada 1.000'), selected: _perView, onSelected: (_) => setState(() => _perView = true)),
          ]),
        Text(_kind == 'SHORT' ? '¿Cuántos shorts por creador?' : '¿Cuántos LIVE por creador?', style: display(16)),
        Wrap(spacing: 8, children: [
          for (final n in [1, 2, 3, 5]) ChoiceChip(label: Text('$n'), selected: _times == n, onSelected: (_) => setState(() => _times = n)),
        ]),
        const SizedBox(height: 16),
        _field(_price, _kind == 'MENTION' ? 'Tope por cada anuncio' : _kind == 'SHORT' && _perView ? 'Tope por cada short' : 'Cuánto ofreces a cada creador', number: true, error: _tried || _price.text.isNotEmpty ? amountError(_price.text) : null, onChanged: () => setState(() {})),
        Text('Creadores', style: display(16)),
        Wrap(spacing: 8, children: [
          ChoiceChip(label: const Text('Los elijo yo'), selected: !_auto, onSelected: (_) => setState(() => _auto = false)),
          ChoiceChip(label: const Text('Que Ventigo busque'), selected: _auto, onSelected: (_) => setState(() => _auto = true)),
        ]),
        if (_auto && _categories.isNotEmpty)
          DropdownButtonFormField<String?>(
            initialValue: _niche,
            decoration: const InputDecoration(labelText: 'Nicho (opcional)'),
            items: [const DropdownMenuItem(value: null, child: Text('Cualquiera')), for (final c in _categories) DropdownMenuItem(value: c['id'] as String, child: Text('${c['name']}'))],
            onChanged: (v) => setState(() => _niche = v),
          ),
        if (_auto)
          Wrap(spacing: 8, children: [
            for (final n in [1, 3, 5, 10]) ChoiceChip(label: Text('$n'), selected: _autoCount == n, onSelected: (_) => setState(() => _autoCount = n)),
          ]),
        if (!_auto) ...[
        Wrap(spacing: 8, children: [
          for (final e in _creators.entries) InputChip(label: Text('@${e.value['username']}'), onDeleted: () => setState(() => _creators.remove(e.key))),
        ]),
        TextField(controller: _q, onChanged: (_) => _search(), decoration: const InputDecoration(labelText: 'Buscar por nombre o usuario', prefixIcon: Icon(Icons.search_rounded))),
        for (final u in _found.where((u) => !_creators.containsKey(u['id'])))
          ListTile(
            leading: Avatar(user: u),
            title: Text('@${u['username']}'),
            subtitle: _Stats('${u['id']}'),
            trailing: const Icon(Icons.add_circle_outline),
            onTap: _creators.length >= 10 ? null : () => setState(() => _creators['${u['id']}'] = u),
          ),
        ],
        const SizedBox(height: 12),
        if (each > 0 && (_auto || _creators.isNotEmpty))
          Text('Se separan ${_auto ? 'hasta ' : ''}S/ ${reserveFor(_kind, each, _hours) * _times * (_auto ? _autoCount : _creators.length)} de tu saldo. El creador recibe el 90 %.', style: const TextStyle(color: muted)),
        errorLine(context),
        const SizedBox(height: 12),
        submit('Enviar oferta', _send),
      ]),
    );
  }
}

class DepositScreen extends StatefulWidget {
  const DepositScreen({super.key, this.info, this.amount, this.offerId});
  final String? info, offerId;
  final int? amount;
  @override
  State<DepositScreen> createState() => _DepositState();
}

class _DepositState extends State<DepositScreen> with Busy {
  late final _amount = TextEditingController(text: widget.amount?.toString() ?? '');
  String? _photo;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final missing = amountError(_amount.text, min: widget.amount ?? 1, max: maxDeposit) ?? (_photo == null ? 'Sube la foto de la constancia' : null);
    if (missing != null) return setState(() => error = missing);
    await run(() async {
      final id = await api.uploadMedia('receipt', _photo!);
      await api.request('POST', '/ads/deposits', body: {'amount': int.parse(_amount.text), 'receiptPublicId': id, if (widget.offerId != null) 'offerId': widget.offerId});
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Enviado. Lo confirmamos en hasta 1 día hábil')));
        Navigator.pop(context);
      }
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Depositar')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          Text(widget.info ?? 'Pide a Ventigo los datos de la cuenta antes de transferir.'),
          const SizedBox(height: 16),
          _field(_amount, 'Monto transferido', number: true),
          if (_photo != null) Image.file(File(_photo!), height: 200, fit: BoxFit.contain),
          OutlinedButton.icon(
            icon: const Icon(Icons.receipt_long_outlined),
            label: Text(_photo == null ? 'Subir constancia' : 'Cambiar constancia'),
            onPressed: loading ? null : () => run(() async => _photo = await pickPhoto() ?? _photo),
          ),
          errorLine(context),
          const SizedBox(height: 12),
          submit('Enviar', _send),
        ]),
      );
}

// ---------- Creador ----------

class CreatorAdsScreen extends StatefulWidget {
  const CreatorAdsScreen({super.key});
  @override
  State<CreatorAdsScreen> createState() => _CreatorAdsState();
}

class _CreatorAdsState extends State<CreatorAdsScreen> with Busy {
  List<Json>? _offers;
  Json? _settings;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() => run(() async {
        _offers = (await api.request('GET', '/ads/offers/mine') as List).cast<Json>();
        _settings = await api.request('GET', '/ads/settings') as Json;
      });

  Future<void> _save(String key, Object value) async {
    final s = _settings!;
    final body = {'maxActive': s['maxActive'], 'receiving': s['receiving'], 'autoAds': s['autoAds'], key: value};
    await run(() async => _settings = await api.request('PUT', '/ads/settings', body: body) as Json);
  }

  Widget _agenda() {
    final s = _settings!;
    final next = [for (final o in _offers ?? <Json>[]) if (o['status'] == 'ACCEPTED') o]..sort((a, b) => '${a['liveAt']}'.compareTo('${b['liveAt']}'));
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: ExpansionTile(
        title: Text('Mi agenda · ${next.length} de ${s['maxActive']}', style: display(16)),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [
          for (final o in next) ListTile(contentPadding: EdgeInsets.zero, title: Text('${(o['campaign'] as Json)['productName']}'), subtitle: Text(_when(o['liveAt']))),
          if (next.isEmpty) const Text('No tienes nada agendado.', style: TextStyle(color: muted)),
          const SizedBox(height: 8),
          const Text('Campañas a la vez'),
          Wrap(spacing: 8, children: [for (final n in [1, 2, 3]) ChoiceChip(label: Text('$n'), selected: s['maxActive'] == n, onSelected: (_) => _save('maxActive', n))]),
          SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Recibir campañas nuevas'), value: s['receiving'] == true, onChanged: (v) => _save('receiving', v)),
          SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Anuncios automáticos en mis LIVE'), subtitle: const Text('30 segundos cada 15 minutos; ganas la mitad'), value: s['autoAds'] == true, onChanged: (v) => _save('autoAds', v)),
        ],
      ),
    );
  }

  /// Día y hora del LIVE; null si se cancela.
  Future<DateTime?> _pickWhen() async {
    final now = DateTime.now();
    final day = await showDatePicker(context: context, initialDate: now.add(const Duration(days: 1)), firstDate: now, lastDate: now.add(const Duration(days: 59)));
    if (day == null || !mounted) return null;
    final time = await showTimePicker(context: context, initialTime: const TimeOfDay(hour: 19, minute: 0));
    return time == null ? null : DateTime(day.year, day.month, day.day, time.hour, time.minute);
  }

  Future<void> _answer(Json o, String action, {int? price}) async {
    final needsDate = action != 'REJECT' && (o['campaign'] as Json)['kind'] != 'SHORT';
    final when = needsDate ? await _pickWhen() : null;
    if (needsDate && when == null) return;
    if (when != null && !when.isAfter(DateTime.now())) return setState(() => error = 'Elige una fecha y hora futura');
    await run(() async => api.request('POST', '/ads/offers/${o['id']}/answer',
        body: {'action': action, 'price': ?price, if (when != null) 'liveAt': when.toUtc().toIso8601String()}));
    if (mounted && error == null) await _load();
  }

  Future<void> _counter(Json o) async {
    final c = TextEditingController();
    final price = await showDialog<int>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) {
          final bad = amountError(c.text, min: (o['price'] as int) + 1);
          return AlertDialog(
            title: const Text('Tu precio'),
            content: _field(c, 'Cuánto pides', number: true, error: c.text.isEmpty ? null : bad, onChanged: () => set(() {})),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
              TextButton(onPressed: bad != null ? null : () => Navigator.pop(ctx, int.parse(c.text)), child: const Text('Continuar')),
            ],
          );
        },
      ),
    );
    if (price != null && mounted) await _answer(o, 'COUNTER', price: price);
  }

  Future<void> _send(Json o, String path, [Json? body]) async {
    Object? r;
    await run(() async => r = await api.request('POST', '/ads/offers/${o['id']}/$path', body: body));
    if (!mounted || error != null) return;
    if (path == 'mention') {
      final m = r as Json;
      final c = o['campaign'] as Json;
      await showDialog<void>(context: context, barrierDismissible: false, builder: (_) => _Countdown(campaign: c, note: '${m['viewers']} mirando · te quedan ${m['left']}'));
    }
    await _load();
  }

  Future<void> _deliverShort(Json o) async {
    final since = DateTime.parse('${(o['campaign'] as Json)['createdAt']}');
    List<Json> mine = [];
    await run(() async => mine = (await api.request('GET', '/videos/mine') as List).cast<Json>());
    if (!mounted || error != null) return;
    final valid = mine.where((v) => v['status'] == 'READY' && v['visibility'] == 'PRIVATE' && DateTime.parse('${v['createdAt']}').isAfter(since)).toList();
    if (valid.isEmpty) return setState(() => error = 'Sube el short como «Solo yo» y espera a que pase la revisión. Se publica cuando la marca lo apruebe');
    final id = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => ListView(shrinkWrap: true, children: [
        for (final v in valid) ListTile(leading: const Icon(Icons.play_circle_outline), title: Text('${v['caption'] ?? 'Sin descripción'}', maxLines: 2), onTap: () => Navigator.pop(ctx, '${v['id']}')),
      ]),
    );
    if (id != null && mounted) await _send(o, 'deliver', {'videoId': id});
  }

  Widget _card(Json o) {
    final c = o['campaign'] as Json, status = o['status'], kind = c['kind'];
    final price = (status == 'COUNTERED' ? o['counterPrice'] : o['price']) as int;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('${(o['store'] as Json?)?['name'] ?? 'Marca'} · ${c['productName']}', style: display(18)),
          Text([_statusText[status] ?? '$status', if (o['liveAt'] != null) _when(o['liveAt'])].join(' · '), style: const TextStyle(color: muted)),
          SizedBox(
            height: 96,
            child: ListView(scrollDirection: Axis.horizontal, children: [
              for (final p in (c['photos'] as List)) Padding(padding: const EdgeInsets.only(right: 8, top: 8), child: netImage('$p', decodeWidth: 88, fit: BoxFit.cover)),
            ]),
          ),
          if (o['changeNote'] != null && status == 'ACCEPTED') Text('La marca pide un cambio: ${o['changeNote']}', style: const TextStyle(color: danger, fontWeight: FontWeight.w700)),
          Text('Di: ${c['say']}'),
          if (c['show'] != null) Text('Muestra: ${c['show']}'),
          if (c['noSay'] != null) Text('No digas: ${c['noSay']}', style: const TextStyle(color: danger)),
          Text('${kind == 'SHORT' ? 'Un short' : 'LIVE de ${c['liveHours']} h${c['liveHours'] == 3 ? ' o más' : ''}'} · ${c['sendsProduct'] == true ? 'te envían el producto' : 'usas el que ya tienes'}'),
          const SizedBox(height: 8),
          Text(
              o['paidCents'] != null
                  ? 'Recibes ${soles(o['youGet'])}'
                  : kind == 'MENTION'
                      ? 'Hasta S/ $price por anuncio · recibes el 90 %'
                      : c['perView'] == true
                      ? 'S/ 30 cada 1.000 vistas, hasta S/ $price · recibes el 90 %'
                      : 'S/ $price · recibes ${soles(price * 0.9)}',
              style: display(16)),
          if (status == 'PENDING') ...[
            const SizedBox(height: 8),
            FilledButton(onPressed: loading ? null : () => _answer(o, 'ACCEPT'), child: Text(kind == 'SHORT' ? 'Aceptar' : 'Aceptar y agendar')),
            const SizedBox(height: 8),
            OutlinedButton(onPressed: loading ? null : () => _counter(o), child: const Text('Pedir otro precio')),
            TextButton(onPressed: loading ? null : () => _answer(o, 'REJECT'), child: const Text('No me interesa')),
          ],
          if (status == 'ACCEPTED') ...[
            const SizedBox(height: 8),
            if (kind == 'MENTION') ...[
              FilledButton(onPressed: loading ? null : () => _send(o, 'mention'), child: const Text('Anunciar ahora')),
              const SizedBox(height: 8),
              OutlinedButton(onPressed: loading ? null : () => _send(o, 'deliver', {}), child: const Text('Terminé, cobrar')),
            ] else
              FilledButton(
                onPressed: loading ? null : () => kind == 'SHORT' ? _deliverShort(o) : _send(o, 'deliver', {}),
                child: Text(kind == 'SHORT' ? 'Entregar mi short' : 'Ya hice el LIVE'),
              ),
            TextButton(
              onPressed: loading
                  ? null
                  : () async {
                      await run(() async => api.request('POST', '/ads/offers/${o['id']}/cancel'));
                      if (mounted && error == null) await _load();
                    },
              child: const Text('Cancelar (con 24 h de anticipación)'),
            ),
          ],
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Publicidad para mí'), actions: [IconButton(tooltip: '¿Cómo funciona?', icon: const Icon(Icons.help_outline), onPressed: () => _push<void>(context, const AdHelpScreen()))]),
        body: RefreshIndicator(
          onRefresh: _load,
          child: ListView(padding: const EdgeInsets.all(16), children: [
            errorLine(context),
            if (_offers == null && loading) const Center(child: VentigoLoader()),
            if (_settings != null) _agenda(),
            if (_offers?.isEmpty ?? false) const Text('Todavía no tienes ofertas de marcas.', style: TextStyle(color: muted)),
            for (final o in _offers ?? <Json>[]) _card(o),
          ]),
        ),
      );
}

// ---------- Administrador ----------

class AdDepositsScreen extends StatefulWidget {
  const AdDepositsScreen({super.key});
  @override
  State<AdDepositsScreen> createState() => _AdDepositsState();
}

class _AdDepositsState extends State<AdDepositsScreen> with Busy {
  List<Json> _rows = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() => run(() async => _rows = (await api.request('GET', '/admin/ad-deposits') as List).cast<Json>());

  Future<void> _resolve(Json d, bool ok) async {
    final reason = TextEditingController();
    final sure = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('${ok ? 'Confirmar' : 'Rechazar'} S/ ${d['amount']}'),
        content: ok ? const Text('Confirma solo si ya ves el dinero en la cuenta.') : _field(reason, 'Motivo (lo ve la marca)', maxLength: 300),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Volver')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: Text(ok ? 'Confirmar' : 'Rechazar')),
        ],
      ),
    );
    if (sure != true) return;
    if (!ok && reason.text.trim().length < 5) return setState(() => error = 'Escribe el motivo (mínimo 5 letras)');
    await run(() async => api.request('POST', '/admin/ad-deposits/${d['id']}/${ok ? 'confirm' : 'reject'}', body: ok ? null : {'reason': reason.text.trim()}));
    if (mounted && error == null) await _load();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Depósitos de publicidad')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          errorLine(context),
          if (_rows.isEmpty && !loading) const Text('No hay depósitos por revisar.', style: TextStyle(color: muted)),
          for (final d in _rows)
            Card(
              margin: const EdgeInsets.only(bottom: 12),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text('${d['storeName']} · S/ ${d['amount']}', style: display(18)),
                  Text(_when(d['createdAt']), style: const TextStyle(color: muted)),
                  // Constancia: no se guarda en el teléfono.
                  Image.network('${d['receiptUrl']}', height: 260, fit: BoxFit.contain),
                  FilledButton(onPressed: loading ? null : () => _resolve(d, true), child: const Text('Confirmar')),
                  TextButton(onPressed: loading ? null : () => _resolve(d, false), child: const Text('Rechazar')),
                ]),
              ),
            ),
        ]),
      );
}

class AdDisputesScreen extends StatefulWidget {
  const AdDisputesScreen({super.key});
  @override
  State<AdDisputesScreen> createState() => _AdDisputesState();
}

class _AdDisputesState extends State<AdDisputesScreen> with Busy {
  List<Json> _rows = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() => run(() async => _rows = (await api.request('GET', '/admin/ad-disputes') as List).cast<Json>());

  Future<void> _resolve(Json o, bool pay) async {
    await run(() async => api.request('POST', '/admin/ad-disputes/${o['id']}', body: {'pay': pay}));
    if (mounted && error == null) await _load();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Reclamos de publicidad')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          errorLine(context),
          if (_rows.isEmpty && !loading) const Text('No hay reclamos.', style: TextStyle(color: muted)),
          for (final o in _rows)
            Card(
              margin: const EdgeInsets.only(bottom: 12),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text('${(o['campaign'] as Json)['productName']} · @${(o['creator'] as Json?)?['username'] ?? '?'}', style: display(18)),
                  Text('${_kinds[(o['campaign'] as Json)['kind']]} · en juego ${soles((o['paidCents'] as int? ?? 0) / 100)}', style: const TextStyle(color: muted)),
                  Text('Reclamo: ${o['disputeReason']}'),
                  const SizedBox(height: 8),
                  FilledButton(onPressed: loading ? null : () => _resolve(o, true), child: const Text('Pagar al creador')),
                  TextButton(onPressed: loading ? null : () => _resolve(o, false), child: const Text('Devolver a la marca')),
                ]),
              ),
            ),
        ]),
      );
}

// ---------- Piezas ----------

/// Elige un producto a la venta del catálogo de la tienda.
Future<Json?> pickProduct(BuildContext context) async {
  List<Json> all;
  try {
    all = (await api.request('GET', '/products/mine') as List).cast<Json>().where((p) => p['status'] == 'ACTIVE').toList();
  } catch (e) {
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorText(e))));
    return null;
  }
  if (!context.mounted) return null;
  return showModalBottomSheet<Json>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.7),
      child: ListView(shrinkWrap: true, children: [
        if (all.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Text('No tienes productos a la venta todavía.')),
        for (final p in all)
          ListTile(leading: netImage('${(p['images'] as List).firstOrNull}', decodeWidth: 48, fit: BoxFit.cover), title: Text('${p['title']}'), subtitle: Text('${soles(p['price'])} · ${p['stock']} en stock'), onTap: () => Navigator.pop(ctx, p)),
      ]),
    ),
  );
}

/// Lo que la marca mira antes de elegir a un creador.
class _Stats extends StatefulWidget {
  const _Stats(this.userId);
  final String userId;
  @override
  State<_Stats> createState() => _StatsState();
}

class _StatsState extends State<_Stats> {
  late final _future = api.request('GET', '/ads/creators/${widget.userId}/stats');

  @override
  Widget build(BuildContext context) => FutureBuilder(
        future: _future,
        builder: (_, snap) {
          final s = snap.data as Json?;
          if (s == null) return const SizedBox.shrink();
          return Text('${s['followers']} seguidores · ${s['lives']} LIVE en 30 días · ${s['holdsPerLive']} separados por LIVE · ${s['done']} campañas cumplidas${s['viewers'] == null ? '' : ' · ${s['viewers']} mirando'}', style: const TextStyle(color: muted, fontSize: 12));
        },
      );
}

/// Guía de 30 segundos mientras el creador dice el anuncio.
class _Countdown extends StatefulWidget {
  const _Countdown({required this.campaign, required this.note});
  final Json campaign;
  final String note;
  @override
  State<_Countdown> createState() => _CountdownState();
}

class _CountdownState extends State<_Countdown> {
  int _left = 30;
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      setState(() => _left--);
      if (_left <= 0) t.cancel();
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.campaign;
    return AlertDialog(
      title: Text(_left > 0 ? 'Anuncio · $_left s' : '¡Listo!'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('0–5 s: qué es (${c['productName']})'),
        const Text('5–20 s: por qué vale la pena'),
        const Text('20–30 s: el precio y «toca Separar»'),
        const SizedBox(height: 8),
        Text('Di: ${c['say']}', style: const TextStyle(fontWeight: FontWeight.w700)),
        if (c['noSay'] != null) Text('No digas: ${c['noSay']}', style: const TextStyle(color: danger)),
        const SizedBox(height: 8),
        Text(widget.note, style: const TextStyle(color: muted)),
      ]),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(_left > 0 ? 'Cerrar' : 'Entendido'))],
    );
  }
}

/// El short todavía privado, para que la marca lo apruebe.
class _ShortPreview extends StatefulWidget {
  const _ShortPreview(this.url);
  final String url;
  @override
  State<_ShortPreview> createState() => _ShortPreviewState();
}

class _ShortPreviewState extends State<_ShortPreview> {
  late final _c = VideoPlayerController.networkUrl(Uri.parse(widget.url));
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _c.initialize().then((_) {
      if (!mounted) return;
      _c
        ..setLooping(true)
        ..play();
      setState(() {});
    }).catchError((_) {
      if (mounted) setState(() => _failed = true);
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        content: _failed
            ? const Text('No se pudo reproducir el video')
            : _c.value.isInitialized
                ? AspectRatio(aspectRatio: _c.value.aspectRatio, child: VideoPlayer(_c))
                : const SizedBox(height: 120, child: Center(child: VentigoLoader())),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cerrar'))],
      );
}

/// La publicidad que ve quien mira un LIVE. Pregunta cada 10 s; con un anuncio contratado o un anuncio solo.
class LiveAdCard extends StatefulWidget {
  const LiveAdCard({super.key, required this.liveId});
  final String liveId;
  @override
  State<LiveAdCard> createState() => _LiveAdCardState();
}

class _LiveAdCardState extends State<LiveAdCard> {
  Json? _ad;
  Timer? _timer;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 10), (_) => _load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = await api.request('GET', '/ads/live/${widget.liveId}') as Json;
      if (mounted) setState(() => _ad = r['ad'] as Json?);
    } catch (_) {
      // Sin publicidad si falla: el LIVE sigue igual.
    }
  }

  Future<void> _hold() async {
    if (api.user.value == null) return requireAccount(context, 'para separar');
    setState(() => _busy = true);
    try {
      final p = await api.request('GET', '/products/${_ad!['productId']}') as Json;
      if (mounted) await showHoldSheet(context, p, liveId: widget.liveId);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorText(e))));
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final ad = _ad;
    if (ad == null) return const SizedBox.shrink();
    final big = ad['big'] == true;
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18)),
      child: Row(children: [
        if (ad['image'] != null) Padding(padding: const EdgeInsets.only(right: 10), child: netImage('${ad['image']}', decodeWidth: big ? 72 : 44, fit: BoxFit.cover)),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Publicidad · ${ad['brand']}', style: const TextStyle(color: muted, fontSize: 11, fontWeight: FontWeight.w700)),
            Text('${ad['title']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
            Text(soles(ad['price']), style: display(big ? 18 : 15)),
          ]),
        ),
        FilledButton(onPressed: _busy || ad['stock'] == 0 ? null : _hold, style: FilledButton.styleFrom(minimumSize: const Size(96, 44)), child: Text(ad['stock'] == 0 ? 'Agotado' : 'Separar')),
      ]),
    );
  }
}

// ---------- Devolución y promoción ----------

class RefundScreen extends StatefulWidget {
  const RefundScreen({super.key, required this.available});
  final int available;
  @override
  State<RefundScreen> createState() => _RefundState();
}

class _RefundState extends State<RefundScreen> with Busy {
  late final _amount = TextEditingController(text: '${widget.available}');
  final _bank = TextEditingController(), _account = TextEditingController(), _holder = TextEditingController();

  @override
  void dispose() {
    for (final c in [_amount, _bank, _account, _holder]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _send() async {
    final missing = amountError(_amount.text, min: 1, max: widget.available) ??
        (_bank.text.trim().length < 2 ? 'Escribe el banco' : null) ??
        (RegExp(r'^[0-9 -]{8,30}$').hasMatch(_account.text.trim()) ? null : 'La cuenta o CCI son solo números (8 a 30)') ??
        (_holder.text.trim().length < 3 ? 'Escribe a nombre de quién está la cuenta' : null);
    if (missing != null) return setState(() => error = missing);
    await run(() async {
      await api.request('POST', '/ads/refunds', body: {'amount': int.parse(_amount.text), 'bank': _bank.text.trim(), 'account': _account.text.trim(), 'holder': _holder.text.trim()});
      if (mounted) Navigator.pop(context);
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Pedir mi saldo')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          Text('Saldo libre: S/ ${widget.available}', style: display(18)),
          const SizedBox(height: 12),
          _field(_amount, 'Cuánto quieres', number: true),
          _field(_bank, 'Banco', maxLength: 40),
          _field(_account, 'Cuenta o CCI', maxLength: 30),
          _field(_holder, 'A nombre de', maxLength: 80),
          errorLine(context),
          const SizedBox(height: 12),
          submit('Enviar', _send),
        ]),
      );
}

class PromoteScreen extends StatefulWidget {
  const PromoteScreen({super.key});
  @override
  State<PromoteScreen> createState() => _PromoteState();
}

class _PromoteState extends State<PromoteScreen> with Busy {
  final _budget = TextEditingController(text: '30');
  Json? _product;
  List<Json> _videos = [];
  String? _video;
  bool _shorts = false, _search = true, _live = false;

  @override
  void initState() {
    super.initState();
    run(() async => _videos = (await api.request('GET', '/ads/promotable') as List).cast<Json>());
  }

  @override
  void dispose() {
    _budget.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final missing = (_product == null ? 'Elige un producto' : null) ?? amountError(_budget.text, min: 10, max: 5000) ??
        (!_shorts && !_search && !_live ? 'Elige dónde quieres que salga' : null) ?? (_shorts && _video == null ? 'Elige el short' : null);
    if (missing != null) return setState(() => error = missing);
    await run(() async {
      await api.request('POST', '/ads/promos', body: {'productId': _product!['id'], 'videoId': ?_video, 'budget': int.parse(_budget.text), 'inShorts': _shorts, 'inSearch': _search, 'inLive': _live});
      if (mounted) Navigator.pop(context);
    });
  }

  @override
  Widget build(BuildContext context) {
    final budget = int.tryParse(_budget.text) ?? 0;
    return Scaffold(
      appBar: AppBar(title: const Text('Promocionar')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.inventory_2_outlined),
          title: Text(_product == null ? 'Elegir producto' : '${_product!['title']}'),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () async {
            final p = await pickProduct(context);
            if (p != null && mounted) setState(() => _product = p);
          },
        ),
        SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('En la búsqueda'), value: _search, onChanged: (v) => setState(() => _search = v)),
        SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('En shorts'), value: _shorts, onChanged: (v) => setState(() => _shorts = v)),
        if (_shorts)
          DropdownButtonFormField<String>(
            initialValue: _video,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Short'),
            items: [for (final v in _videos) DropdownMenuItem(value: v['id'] as String, child: Text('${v['caption'] ?? 'Sin descripción'}', overflow: TextOverflow.ellipsis))],
            onChanged: (v) => setState(() => _video = v),
          ),
        SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('En LIVE de otras personas'), value: _live, onChanged: (v) => setState(() => _live = v)),
        _field(_budget, 'Tope total', number: true, onChanged: () => setState(() {})),
        Text('S/ 15 cada 1.000 vistas: hasta ${budget * 200 ~/ 3} vistas. Pagas solo lo que se use.', style: const TextStyle(color: muted)),
        errorLine(context),
        const SizedBox(height: 12),
        submit('Promocionar', _send),
      ]),
    );
  }
}

/// Cómo funciona, para la marca y el creador.
class AdHelpScreen extends StatelessWidget {
  const AdHelpScreen({super.key});

  static const _sections = {
    'La marca': ['Deposita y sube la constancia.', 'Crea la campaña: producto, LIVE o short, y precio.', 'Elige creadores o deja que Ventigo busque.', 'Revisa en 48 horas; si no, se aprueba solo.', 'El saldo libre se puede pedir de vuelta.'],
    'El creador': ['Te llega la oferta: acepta, rechaza o pide otro precio.', 'Agenda tu LIVE. Máximo 3 campañas a la vez.', 'En el LIVE, quien mira ve «Publicidad» y el producto.', 'El short se sube como «Solo yo» y se publica al aprobarlo.', 'Cobras el 90 %; se retira tras 14 días.'],
    'Cuánto se paga': ['Por interacción: S/ 5 + S/ 0,30 por cuenta mirando + S/ 1 por persona que separa, hasta el tope.', 'Short por vistas: S/ 30 cada 1.000, hasta el tope, en 30 días.', 'Promocionar: S/ 15 cada 1.000 vistas; en un LIVE ajeno, la mitad es para quien transmite.'],
  };

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Cómo funciona')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          for (final s in _sections.entries) ...[
            Text(s.key, style: display(18)),
            for (final (i, text) in s.value.indexed) Padding(padding: const EdgeInsets.only(top: 6), child: Text('${i + 1}. $text')),
            const SizedBox(height: 20),
          ],
          const Text('Las condiciones completas están en Términos, sección Publicidad.', style: TextStyle(color: muted)),
        ]),
      );
}

class AdRefundsScreen extends StatefulWidget {
  const AdRefundsScreen({super.key});
  @override
  State<AdRefundsScreen> createState() => _AdRefundsState();
}

class _AdRefundsState extends State<AdRefundsScreen> with Busy {
  List<Json> _rows = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() => run(() async => _rows = (await api.request('GET', '/admin/ad-refunds') as List).cast<Json>());

  Future<void> _resolve(Json r, bool ok) async {
    final text = await _askText(context, ok ? 'N.º de operación' : 'Motivo del rechazo', min: 3);
    if (text == null) return;
    await run(() async => api.request('POST', '/admin/ad-refunds/${r['id']}', body: {'ok': ok, 'operation': text}));
    if (mounted && error == null) await _load();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Devoluciones de publicidad')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          errorLine(context),
          if (_rows.isEmpty && !loading) const Text('No hay devoluciones pendientes.', style: TextStyle(color: muted)),
          for (final r in _rows)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text('${r['storeName']} · S/ ${r['amount']}', style: display(18)),
                  SelectableText('${r['bank']} · ${r['account']}\n${r['holder']}'),
                  FilledButton(onPressed: loading ? null : () => _resolve(r, true), child: const Text('Ya transferí')),
                  TextButton(onPressed: loading ? null : () => _resolve(r, false), child: const Text('Rechazar')),
                ]),
              ),
            ),
        ]),
      );
}
