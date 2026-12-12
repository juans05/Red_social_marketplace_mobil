// Página de la tienda: lo que ve el comprador (StoreScreen) y lo que configura la vendedora
// (AppearanceScreen e StoreInfoScreen). El servidor ya manda solo lo que la vendedora dejó encendido.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'api.dart';
import 'live.dart' show LiveViewerScreen;
import 'main.dart' show Busy;
import 'shop.dart';
import 'social.dart' show withAccount;
import 'theme.dart';

// ---------- Ayudas (con pruebas en test/store_test.dart) ----------

final _hex = RegExp(r'^#[0-9A-Fa-f]{6}$');

/// Color de la tienda (ya legible con letra blanca) o el fucsia de Ventigo.
Color storeColor(Json s) {
  final h = s['themeColor'];
  return h is String && _hex.hasMatch(h) ? Color(int.parse('FF${h.substring(1)}', radix: 16)) : fucsiaDark;
}

double _channel(int v) {
  final c = v / 255;
  return c <= 0.03928 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
}

double _contrast(List<int> rgb) => 1.05 / (0.2126 * _channel(rgb[0]) + 0.7152 * _channel(rgb[1]) + 0.0722 * _channel(rgb[2]) + 0.05);

/// Lo mismo que hace el servidor: oscurece el color hasta que la letra blanca se lea (4.5:1). Sirve para avisar antes de guardar.
String readableHex(String hex) {
  var rgb = [for (final i in [1, 3, 5]) int.parse(hex.substring(i, i + 2), radix: 16)];
  for (var k = 0; k < 40 && _contrast(rgb) < 4.5; k++) {
    rgb = [for (final v in rgb) (v * 0.95).round()];
  }
  return '#${rgb.map((v) => v.toRadixString(16).padLeft(2, '0')).join().toUpperCase()}';
}

String hexOf(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

/// Mensaje que llega escrito al abrir WhatsApp. La plantilla de la tienda usa [producto] y [precio].
String fillTemplate(String? template, Json? product) {
  const greet = 'Hola, vi tu tienda en Ventigo';
  if (product == null) return template == null || template.contains('[producto]') || template.contains('[precio]') ? greet : template;
  final name = '«${product['title']}»', price = soles(product['price']);
  return template == null ? 'Hola, vi en Ventigo $name a $price. ¿Está disponible?' : template.replaceAll('[producto]', name).replaceAll('[precio]', price);
}

const _days = ['lun', 'mar', 'mié', 'jue', 'vie', 'sáb', 'dom'];
String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

/// "Lun a sáb", "Lun, mié y vie" o "Todos los días" (0 = lunes).
String daysLabel(List<int> days) {
  final d = [...days]..sort();
  if (d.length == 7) return 'Todos los días';
  final consecutive = d.length > 2 && d.last - d.first == d.length - 1;
  if (consecutive) return _cap('${_days[d.first]} a ${_days[d.last]}');
  final names = [for (final i in d) _days[i]];
  return _cap(names.length < 2 ? names.join() : '${names.sublist(0, names.length - 1).join(', ')} y ${names.last}');
}

/// "9 am", "7:30 pm".
String hourLabel(String hhmm) {
  final h = int.parse(hhmm.substring(0, 2)), m = hhmm.substring(3);
  final h12 = h % 12 == 0 ? 12 : h % 12;
  return '$h12${m == '00' ? '' : ':$m'} ${h < 12 ? 'am' : 'pm'}';
}

/// ¿Está abierta ahora, en hora de Lima (UTC-5, sin cambio de hora)? Y cuándo cierra o abre.
({bool open, String label}) openNow(Json hours, DateTime nowUtc) {
  final lima = nowUtc.toUtc().subtract(const Duration(hours: 5));
  final days = (hours['days'] as List).cast<int>();
  final open = hours['open'] as String, close = hours['close'] as String;
  final now = '${lima.hour.toString().padLeft(2, '0')}:${lima.minute.toString().padLeft(2, '0')}';
  final today = lima.weekday - 1;
  if (days.contains(today) && now.compareTo(open) >= 0 && now.compareTo(close) < 0) return (open: true, label: 'Abierto ahora · cierra ${hourLabel(close)}');
  if (days.contains(today) && now.compareTo(open) < 0) return (open: false, label: 'Cerrado · abre hoy ${hourLabel(open)}');
  for (var i = 1; i <= 7; i++) {
    final d = (today + i) % 7;
    if (days.contains(d)) return (open: false, label: 'Cerrado · abre ${i == 1 ? 'mañana' : _days[d]} ${hourLabel(open)}');
  }
  return (open: false, label: 'Cerrado');
}

const _months = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'set', 'oct', 'nov', 'dic'];
String _since(String ym) => '${_months[int.parse(ym.substring(5, 7)) - 1]} ${ym.substring(0, 4)}';

/// Cuenta un toque (pregunta rápida o WhatsApp). Solo informativo: sin esperar y sin avisar si falla.
void _tap(String slug, String kind) => unawaited(api.request('POST', '/stores/$slug/tap', body: {'kind': kind}).then((_) {}, onError: (_) {}));

String _initials(String name) {
  final w = name.trim().split(RegExp(r'\s+')).where((x) => x.isNotEmpty).toList();
  return (w.length > 1 ? '${w[0][0]}${w[1][0]}' : (w.isEmpty ? '?' : w[0].substring(0, math.min(2, w[0].length)))).toUpperCase();
}

/// Logo redondo con el borde del color de la tienda; sin logo, sus iniciales sobre su color.
Widget storeLogo(Json s, {double size = 88, String? localPath, Widget? local}) {
  final color = storeColor(s);
  final url = s['logoUrl'] as String?;
  final initials = Container(
    color: color,
    alignment: Alignment.center,
    child: Text(_initials('${s['name'] ?? ''}'), style: display(size * 0.34, color: Colors.white, weight: FontWeight.w800)),
  );
  return Container(
    width: size,
    height: size,
    padding: const EdgeInsets.all(3),
    decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.white, border: Border.all(color: color, width: 3)),
    child: ClipOval(child: local ?? (url == null ? initials : netImage(url, decodeWidth: size, fit: BoxFit.cover, fallback: initials))),
  );
}

/// Portada 16:9; sin portada, un fondo claro de su color.
Widget storeCover(Json s, double width, {Widget? local}) {
  final url = s['coverUrl'] as String?;
  final tint = ColoredBox(color: Color.alphaBlend(storeColor(s).withValues(alpha: 0.14), Colors.white));
  return SizedBox(
    width: width,
    height: width * 9 / 16,
    child: local ?? (url == null ? tint : netImage(url, decodeWidth: width, fit: BoxFit.cover, fallback: tint)),
  );
}

// ---------- Lo que ve el comprador ----------

class StoreScreen extends StatefulWidget {
  const StoreScreen({super.key, required this.slug});
  final String slug;
  @override
  State<StoreScreen> createState() => _StoreScreenState();
}

class _StoreScreenState extends State<StoreScreen> with Busy {
  Json? _s;
  String? _tab; // pestaña elegida; null = Todo
  String? _faq; // pregunta abierta
  bool _following = false;

  @override
  void initState() {
    super.initState();
    run(() async {
      _s = await api.request('GET', '/stores/${widget.slug}') as Json;
      _following = _s!['following'] == true;
    });
  }

  Json get _chat => {'slug': _s!['slug'], 'whatsappNumber': _s!['whatsappNumber'], 'waTemplate': (_s!['profile'] as Json?)?['waTemplate']};

  void _whatsApp([Json? product]) {
    _tap(widget.slug, 'whatsapp');
    openWhatsApp(context, _s!['whatsappNumber'] as String?, fillTemplate((_s!['profile'] as Json?)?['waTemplate'] as String?, product));
  }

  Future<void> _follow() async {
    final on = !_following;
    setState(() => _following = on);
    try {
      await api.request(on ? 'POST' : 'DELETE', '/users/${(_s!['owner'] as Json)['id']}/follow');
    } catch (_) {
      if (mounted) setState(() => _following = !on);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    return Scaffold(
      appBar: AppBar(title: Text(s == null ? 'Tienda' : '${s['name']}')),
      floatingActionButton: ValueListenableBuilder(
        valueListenable: holdsCount,
        builder: (_, n, _) => n == 0
            ? const SizedBox.shrink()
            : FloatingActionButton.extended(
                backgroundColor: ink,
                foregroundColor: Colors.white,
                icon: const Icon(Icons.shopping_bag_outlined),
                label: Text('Bolsa ($n)'),
                onPressed: () => openBag(context),
              ),
      ),
      body: s == null ? Center(child: loading ? const VentigoLoader() : errorLine(context)) : _page(context, s),
    );
  }

  Widget _page(BuildContext context, Json s) {
    final color = storeColor(s);
    final width = MediaQuery.sizeOf(context).width;
    final products = ((s['products'] as List?) ?? const []).cast<Json>().map((p) => {...p, 'storeChat': _chat}).toList();
    final shown = _tab == null ? products : products.where((p) => p['collection'] == _tab).toList();
    final featured = ((s['featured'] as List?) ?? const []).cast<Json>().map((p) => {...p, 'storeChat': _chat}).toList();
    final collections = ((s['collections'] as List?) ?? const []).cast<Json>();
    final rating = s['rating'] as Json?;
    final reviews = rating?['count'] as int? ?? 0;
    return CustomScrollView(slivers: [
      SliverToBoxAdapter(
        child: Stack(clipBehavior: Clip.none, children: [
          storeCover(s, width),
          Positioned(left: 16, bottom: -44, child: storeLogo(s)),
        ]),
      ),
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(16, 52, 16, 0),
        sliver: SliverList.list(children: [
          Row(children: [
            Flexible(child: Text('${s['name']}', style: display(26, weight: FontWeight.w800))),
            if ((s['badges'] as Json?)?['verified'] == true) ...[
              const SizedBox(width: 6),
              Icon(Icons.verified, color: color, size: 22, semanticLabel: 'Tienda verificada'),
            ],
          ]),
          const SizedBox(height: 4),
          Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 6, children: [
            InkWell(
              onTap: reviews == 0 ? null : () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => StoreReviewsScreen(store: s))),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text(
                  reviews == 0 ? 'Tienda nueva · sin reseñas' : '★ ${(rating!['average'] as num).toStringAsFixed(1)} · $reviews reseña${reviews == 1 ? '' : 's'}',
                  style: const TextStyle(color: muted, fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ),
            ),
            if (s['followers'] != null) Text('· ${s['followers']} seguidores', style: const TextStyle(color: muted, fontSize: 13)),
          ]),
          if (s['badges'] is Json) _badges(s['badges'] as Json),
          if ((s['owner'] as Json?)?['username'] != null)
            Padding(padding: const EdgeInsets.only(top: 6), child: Text('Atendida por @${(s['owner'] as Json)['username']}', style: const TextStyle(color: muted, fontSize: 13))),
          if (s['description'] != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text('${s['description']}', style: const TextStyle(height: 1.4))),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: FilledButton(
                style: FilledButton.styleFrom(backgroundColor: _following ? Colors.white : color, foregroundColor: _following ? ink : Colors.white, side: _following ? const BorderSide(color: line, width: 1.5) : null),
                onPressed: () => withAccount(context, 'para seguir a esta tienda', _follow),
                child: Text(_following ? 'Siguiendo' : 'Seguir'),
              ),
            ),
            if (s['whatsappNumber'] != null) ...[
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.chat, color: whatsapp, size: 18),
                  label: const Text('WhatsApp'),
                  onPressed: _whatsApp,
                ),
              ),
            ],
          ]),
          if (s['live'] != null) _liveCard(context, s, color),
          _infoCard(s),
          if (s['faq'] is List && (s['faq'] as List).isNotEmpty) _faqs(s, color),
          if (featured.isNotEmpty) ...[
            const SizedBox(height: 22),
            Row(children: [Icon(Icons.star_rounded, color: color), const SizedBox(width: 6), Text('Destacados', style: display(19))]),
            const SizedBox(height: 10),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (var i = 0; i < 3; i++) ...[
                if (i > 0) const SizedBox(width: 10),
                Expanded(child: i < featured.length ? _featuredTile(featured[i], color, (width - 52) / 3) : const SizedBox()),
              ],
            ]),
          ],
          const SizedBox(height: 22),
          Text('Todos los productos', style: display(19)),
          if (collections.isNotEmpty)
            SizedBox(
              height: 52,
              child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(vertical: 8), children: [
                _tabChip('Todo ${products.length}', _tab == null, () => setState(() => _tab = null)),
                for (final c in collections) _tabChip('${c['name']} ${c['count']}', _tab == c['name'], () => setState(() => _tab = c['name'] as String)),
              ]),
            ),
          const SizedBox(height: 8),
          if (shown.isEmpty) const Padding(padding: EdgeInsets.all(32), child: Text('Sin productos por ahora', textAlign: TextAlign.center, style: TextStyle(color: muted))),
        ]),
      ),
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 96),
        sliver: SliverGrid.count(
          crossAxisCount: 2,
          childAspectRatio: 0.6,
          crossAxisSpacing: 12,
          mainAxisSpacing: 12,
          children: [for (final p in shown) ProductTile(product: p)],
        ),
      ),
    ]);
  }

  Widget _badges(Json b) {
    Widget chip(String text, {bool good = true}) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(color: good ? greenBg : const Color(0xFFF7F2F5), borderRadius: BorderRadius.circular(999)),
          child: Text(text, style: TextStyle(color: good ? green : muted, fontSize: 12, fontWeight: FontWeight.w600)),
        );
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Wrap(spacing: 6, runSpacing: 6, children: [
        if (b['sales'] != null) chip('${b['sales']} ventas'),
        if (b['fastPay'] == true) chip('Confirma pagos rápido'),
        if (b['since'] != null) chip('Vende desde ${_since(b['since'] as String)}', good: false),
      ]),
    );
  }

  Widget _liveCard(BuildContext context, Json s, Color color) => Padding(
        padding: const EdgeInsets.only(top: 16),
        child: Material(
          color: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: color, width: 1.5)),
          child: ListTile(
            leading: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(color: fucsia, borderRadius: BorderRadius.circular(6)),
              child: const Text('EN VIVO', style: TextStyle(color: ink, fontWeight: FontWeight.w800, fontSize: 12)),
            ),
            title: const Text('Está vendiendo en vivo ahora', style: TextStyle(fontWeight: FontWeight.w700)),
            trailing: const Text('Entrar ›', style: TextStyle(fontWeight: FontWeight.w700)),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => LiveViewerScreen(liveId: s['live'] as String))),
          ),
        ),
      );

  Widget _infoCard(Json s) {
    final profile = (s['profile'] as Json?) ?? const {};
    final pays = ((s['pays'] as List?) ?? const []).cast<String>();
    final delivery = [
      if (s['deliveryFee'] != null) 'Delivery ${s['deliveryArea'] ?? ''} ${num.parse('${s['deliveryFee']}') == 0 ? 'gratis' : soles(s['deliveryFee'])}'.replaceAll('  ', ' '),
      if (s['shippingFee'] != null) 'Envío a provincia${num.parse('${s['shippingFee']}') == 0 ? ' gratis' : ' ${soles(s['shippingFee'])}'}',
      if (s['pickup'] == true) 'Recojo en tienda',
    ];
    final hours = profile['hours'] as Json?;
    final now = hours == null ? null : openNow(hours, DateTime.now());
    final rows = <(String, Widget)>[
      if (pays.isNotEmpty) ('Pagos', Wrap(spacing: 6, children: [for (final m in pays) PayTag(method: m)])),
      if (delivery.isNotEmpty) ('Entrega', Text(delivery.join(' · '), style: const TextStyle(fontSize: 13, height: 1.4))),
      if (hours != null)
        (
          'Horario',
          Text.rich(TextSpan(style: const TextStyle(fontSize: 13, height: 1.4), children: [
            TextSpan(text: '${daysLabel((hours['days'] as List).cast<int>())} ${hourLabel('${hours['open']}')}–${hourLabel('${hours['close']}')}\n'),
            TextSpan(text: now!.label, style: TextStyle(color: now.open ? green : muted, fontWeight: FontWeight.w700)),
          ])),
        ),
      if (profile['returns'] != null) ('Cambios', Text('${profile['returns']}', style: const TextStyle(fontSize: 13, height: 1.4))),
    ];
    if (rows.isEmpty) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      decoration: BoxDecoration(color: const Color(0xFFF7F2F5), borderRadius: BorderRadius.circular(16)),
      child: Column(children: [
        for (var i = 0; i < rows.length; i++)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 12),
            decoration: BoxDecoration(border: i == rows.length - 1 ? null : const Border(bottom: BorderSide(color: Color(0xFFEADDE5)))),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 80, child: Text(rows[i].$1, style: const TextStyle(color: muted, fontSize: 13))),
              Expanded(child: rows[i].$2),
            ]),
          ),
      ]),
    );
  }

  Widget _faqs(Json s, Color color) {
    final faqs = (s['faq'] as List).cast<Json>();
    final open = faqs.where((f) => f['id'] == _faq).firstOrNull;
    return Padding(
      padding: const EdgeInsets.only(top: 22),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Preguntas rápidas', style: display(19)),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final f in faqs)
            ChoiceChip(
              label: Text('${f['q']}'),
              selected: f['id'] == _faq,
              selectedColor: Color.alphaBlend(color.withValues(alpha: 0.12), Colors.white),
              side: BorderSide(color: f['id'] == _faq ? color : line, width: 1.5),
              showCheckmark: false,
              onSelected: (_) {
                if (f['id'] != _faq) _tap(widget.slug, 'faq:${f['id']}');
                setState(() => _faq = f['id'] == _faq ? null : f['id'] as String);
              },
            ),
        ]),
        if (open != null)
          Container(
            margin: const EdgeInsets.only(top: 10),
            padding: const EdgeInsets.all(12),
            decoration: const BoxDecoration(
              color: Color(0xFFF7F2F5),
              borderRadius: BorderRadius.only(topLeft: Radius.circular(14), topRight: Radius.circular(14), bottomRight: Radius.circular(14), bottomLeft: Radius.circular(4)),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${s['name']} · respuesta automática', style: const TextStyle(color: muted, fontSize: 11, fontWeight: FontWeight.w600)),
              const SizedBox(height: 2),
              Text('${open['a']}', style: const TextStyle(height: 1.4)),
            ]),
          ),
        if (open != null && s['whatsappNumber'] != null)
          TextButton(onPressed: _whatsApp, child: const Text('¿No es lo que buscabas? Escríbele por WhatsApp')),
      ]),
    );
  }

  Widget _featuredTile(Json p, Color color, double w) => InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => showHoldSheet(context, p),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          productImage(p, w: w, h: w * 4 / 3, radius: 12),
          const SizedBox(height: 4),
          Text('${p['title']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          Text(soles(p['price']), style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: color)),
        ]),
      );

  Widget _tabChip(String label, bool on, VoidCallback onTap) => Padding(
        padding: const EdgeInsets.only(right: 8),
        child: ChoiceChip(
          label: Text(label),
          selected: on,
          showCheckmark: false,
          selectedColor: ink,
          labelStyle: TextStyle(color: on ? Colors.white : ink, fontWeight: FontWeight.w600),
          side: BorderSide(color: on ? ink : line, width: 1.5),
          onSelected: (_) => onTap(),
        ),
      );
}
