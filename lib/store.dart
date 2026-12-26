// Página de la tienda: lo que ve el comprador (StoreScreen) y lo que configura la vendedora
// (AppearanceScreen e StoreInfoScreen). El servidor ya manda solo lo que la vendedora dejó encendido.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show consolidateHttpClientResponseBytes;
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_color_utilities/material_color_utilities.dart' show QuantizerCelebi, Score;
import 'api.dart';
import 'live.dart' show openLive;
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
Widget storeLogo(Json s, {double size = 88, Widget? local}) {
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

  bool _mine(Json s) => (s['owner'] as Json?)?['id'] == api.user.value?['id'];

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
    final products = ((s['products'] as List?) ?? const []).cast<Json>().map((p) => {...p, 'storeChat': _chat, 'branches': s['branches']}).toList();
    final shown = _tab == null ? products : products.where((p) => p['collection'] == _tab).toList();
    final featured = ((s['featured'] as List?) ?? const []).cast<Json>().map((p) => {...p, 'storeChat': _chat, 'branches': s['branches']}).toList();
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
          if (s['district'] != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text('${s['district']}', style: const TextStyle(color: muted, fontSize: 13))),
          if (s['description'] != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text('${s['description']}', style: const TextStyle(height: 1.4))),
          const SizedBox(height: 12),
          Row(children: [
            // La dueña no se sigue a sí misma: ve su tienda como la ven los demás, sin ese botón.
            if (!_mine(s))
              Expanded(
                child: FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: _following ? Colors.white : color, foregroundColor: _following ? ink : Colors.white, side: _following ? const BorderSide(color: line, width: 1.5) : null),
                  onPressed: () => withAccount(context, 'para seguir a esta tienda', _follow),
                  child: Text(_following ? 'Siguiendo' : 'Seguir'),
                ),
              ),
            if (s['whatsappNumber'] != null) ...[
              if (!_mine(s)) const SizedBox(width: 10),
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
            onTap: () => openLive(context, s['live'] as String),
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

// ---------- Colores del logo ----------

/// Hasta 3 colores principales de un logo (de más a menos usado), sin blancos.
/// Usa el mismo cuantizador que Material para su color dinámico.
Future<List<Color>> paletteFromPixels(List<int> argb) async {
  final result = await QuantizerCelebi().quantize(argb, 64);
  final counts = Map.of(result.colorToCount)..removeWhere((c, _) => _isWhite(c) || (c >> 24) & 0xFF < 128);
  final picked = Score.score(counts, desired: 3, fallbackColorARGB: 0).where((c) => c != 0).toList();
  // Un logo negro o gris no pasa el filtro de color de Score: se completa con los más usados.
  for (final c in (counts.entries.toList()..sort((a, b) => b.value - a.value)).map((e) => e.key)) {
    if (picked.length >= 3) break;
    if (!picked.contains(c)) picked.add(c);
  }
  int usage(int c) => counts[c] ?? 0;
  picked.sort((a, b) => usage(b) - usage(a));
  return [for (final c in picked.take(3)) Color(c | 0xFF000000)];
}

bool _isWhite(int c) => ((c >> 16) & 0xFF) > 235 && ((c >> 8) & 0xFF) > 235 && (c & 0xFF) > 235;

/// Colores de una imagen (archivo nuevo o URL guardada), leída en 64 px para que sea instantáneo.
Future<List<Color>> logoPalette(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes, targetWidth: 64);
  final image = (await codec.getNextFrame()).image;
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  if (data == null) return const [];
  final px = <int>[];
  for (var i = 0; i + 3 < data.lengthInBytes; i += 4) {
    px.add((data.getUint8(i + 3) << 24) | (data.getUint8(i) << 16) | (data.getUint8(i + 1) << 8) | data.getUint8(i + 2));
  }
  return paletteFromPixels(px);
}

// ---------- Apariencia (la vendedora) ----------

const suggestedColors = [
  ('Fucsia', '#D6006A'), ('Morado', '#7C3AED'), ('Azul', '#2563EB'), ('Turquesa', '#0F766E'),
  ('Verde', '#15803D'), ('Naranja', '#C2410C'), ('Rojo', '#B91C1C'), ('Negro', '#17121C'),
];

class AppearanceScreen extends StatefulWidget {
  const AppearanceScreen({super.key, required this.store, required this.products});
  final Json store;
  final List<Json> products;
  @override
  State<AppearanceScreen> createState() => _AppearanceScreenState();
}

class _AppearanceScreenState extends State<AppearanceScreen> with Busy {
  XFile? _logo, _cover; // fotos nuevas, aún sin subir
  bool _noLogo = false, _noCover = false;
  late String _color = (widget.store['themeColor'] as String?) ?? '#D6006A';
  late final List<String> _featured = ((widget.store['featuredProductIds'] as List?) ?? const []).cast<String>().where((id) => widget.products.any((p) => p['id'] == id)).toList();
  late final _hexField = TextEditingController(text: _color.substring(1));
  List<Color> _fromLogo = const [];

  @override
  void initState() {
    super.initState();
    final url = widget.store['logoUrl'] as String?;
    if (url != null) unawaited(_paletteFromUrl(url));
  }

  @override
  void dispose() {
    _hexField.dispose();
    super.dispose();
  }

  Future<void> _paletteFromUrl(String url) async {
    try {
      final req = await HttpClient().getUrl(Uri.parse(url));
      final res = await req.close();
      final bytes = await consolidateHttpClientResponseBytes(res);
      final colors = await logoPalette(bytes);
      if (mounted) setState(() => _fromLogo = colors);
    } catch (_) {} // sin colores del logo: quedan los sugeridos y el código
  }

  Future<void> _pick(bool logo) async {
    final f = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: logo ? 800 : 1600, imageQuality: 85);
    if (f == null) return;
    setState(() => logo ? (_logo = f, _noLogo = false) : (_cover = f, _noCover = false));
    if (logo) {
      final colors = await logoPalette(await f.readAsBytes());
      if (mounted) setState(() => _fromLogo = colors);
    }
  }

  void _setColor(String hex) => setState(() {
        _color = hex.toUpperCase();
        if (_hexField.text.toUpperCase() != _color.substring(1)) _hexField.text = _color.substring(1);
      });

  Json get _preview => {
        ...widget.store,
        'themeColor': readableHex(_color),
        if (_noLogo) 'logoUrl': null,
        if (_noCover) 'coverUrl': null,
      };

  Future<void> _wheel() async {
    var hsv = HSVColor.fromColor(storeColor({'themeColor': _color}));
    final picked = await showDialog<String>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) {
          final color = hsv.toColor();
          Widget slider(String label, double v, double max, ValueChanged<double> on) => Row(children: [
                SizedBox(width: 72, child: Text(label, style: const TextStyle(fontSize: 13))),
                Expanded(child: Slider(value: v, max: max, onChanged: (x) => set(() => on(x)))),
              ]);
          return AlertDialog(
            title: const Text('Elige tu color'),
            content: Column(mainAxisSize: MainAxisSize.min, children: [
              Container(height: 64, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(14))),
              const SizedBox(height: 12),
              slider('Tono', hsv.hue, 360, (x) => hsv = hsv.withHue(x)),
              slider('Intensidad', hsv.saturation, 1, (x) => hsv = hsv.withSaturation(x)),
              slider('Brillo', hsv.value, 1, (x) => hsv = hsv.withValue(x)),
              Text(hexOf(color), style: const TextStyle(color: muted)),
            ]),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancelar')),
              FilledButton(onPressed: () => Navigator.pop(c, hexOf(color)), child: const Text('Usar este color')),
            ],
          );
        },
      ),
    );
    if (picked != null) _setColor(picked);
  }

  Future<void> _chooseFeatured() async {
    final chosen = [..._featured];
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.7,
          builder: (c, scroll) => ListView(controller: scroll, children: [
            Padding(padding: const EdgeInsets.all(16), child: Text('Elige hasta 3 destacados (${chosen.length}/3)', style: display(18))),
            for (final p in widget.products.where((p) => p['status'] == 'ACTIVE'))
              CheckboxListTile(
                value: chosen.contains(p['id']),
                secondary: productImage(p, w: 40, h: 52, radius: 8),
                title: Text('${p['title']}'),
                subtitle: Text(soles(p['price'])),
                onChanged: (on) => set(() {
                  if (on == true && chosen.length < 3) chosen.add(p['id'] as String);
                  if (on == false) chosen.remove(p['id']);
                }),
              ),
            Padding(padding: const EdgeInsets.all(16), child: FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Listo'))),
          ]),
        ),
      ),
    );
    setState(() => _featured
      ..clear()
      ..addAll(chosen));
  }

  Future<void> _save() => run(() async {
        final nav = Navigator.of(context), messenger = ScaffoldMessenger.of(context);
        final logo = _logo == null ? null : await api.uploadMedia('avatar', _logo!.path);
        final cover = _cover == null ? null : await api.uploadMedia('cover', _cover!.path);
        final saved = await api.request('PUT', '/stores/me/appearance', body: {
          if (logo != null) 'logoPublicId': logo else if (_noLogo) 'logoPublicId': null,
          if (cover != null) 'coverPublicId': cover else if (_noCover) 'coverPublicId': null,
          'themeColor': _color,
          'featuredProductIds': _featured,
        }) as Json;
        if (saved['themeColor'] != _color) {
          messenger.showSnackBar(SnackBar(content: Text('Guardamos ${saved['themeColor']}, un poco más oscuro, para que se lea la letra blanca')));
        }
        nav.pop(true);
      });

  Widget _swatch(String hex, String name) {
    final on = _color == hex.toUpperCase();
    final c = storeColor({'themeColor': hex.toUpperCase()});
    return Semantics(
      button: true,
      selected: on,
      label: name,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => _setColor(hex),
        child: Container(
          height: 52,
          decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(14), border: on ? Border.all(color: Colors.white, width: 3) : null, boxShadow: on ? [BoxShadow(color: c, spreadRadius: 2)] : null),
          child: on ? const Icon(Icons.check, color: Colors.white) : null,
        ),
      ),
    );
  }

  Widget _grid(List<Widget> children) => GridView.count(
        crossAxisCount: 4,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: 12,
        crossAxisSpacing: 12,
        childAspectRatio: 1.4,
        children: children,
      );

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    final shown = readableHex(_color);
    final width = MediaQuery.sizeOf(context).width - 32;
    final logoLocal = _logo == null ? null : Image.file(File(_logo!.path), fit: BoxFit.cover);
    final coverLocal = _cover == null ? null : Image.file(File(_cover!.path), fit: BoxFit.cover, width: width, height: width * 9 / 16);
    final byId = {for (final p in widget.products) p['id']: p};
    return Scaffold(
      appBar: AppBar(title: const Text('Apariencia'), actions: [
        Padding(padding: const EdgeInsets.only(right: 8), child: FilledButton(onPressed: loading ? null : _save, child: const Text('Guardar'))),
      ]),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
        errorLine(context),
        const Text('ASÍ TE VEN LOS COMPRADORES', style: TextStyle(color: muted, fontSize: 12, fontWeight: FontWeight.w600, letterSpacing: 0.5)),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: DecoratedBox(
            decoration: BoxDecoration(border: Border.all(color: line), borderRadius: BorderRadius.circular(16)),
            child: Stack(clipBehavior: Clip.none, children: [
              Column(children: [
                storeCover(preview, width, local: coverLocal),
                const SizedBox(height: 44),
              ]),
              Positioned(
                left: 12,
                right: 12,
                bottom: 6,
                child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  storeLogo(preview, size: 64, local: logoLocal),
                  const SizedBox(width: 10),
                  Expanded(child: Text('${widget.store['name']}', style: display(17, weight: FontWeight.w800))),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    decoration: BoxDecoration(color: storeColor(preview), borderRadius: BorderRadius.circular(999)),
                    child: const Text('Seguir', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12)),
                  ),
                ]),
              ),
            ]),
          ),
        ),
        const SizedBox(height: 20),
        Text('Portada', style: display(16)),
        const Text('Una foto horizontal: tu local, tu mercadería o tu marca.', style: TextStyle(color: muted, fontSize: 13)),
        Row(children: [
          TextButton.icon(onPressed: () => _pick(false), icon: const Icon(Icons.add_photo_alternate_outlined), label: Text(_cover != null || (!_noCover && widget.store['coverUrl'] != null) ? 'Cambiar portada' : 'Subir portada')),
          if (_cover != null || (!_noCover && widget.store['coverUrl'] != null)) TextButton(onPressed: () => setState(() => (_cover = null, _noCover = true)), child: const Text('Quitar')),
        ]),
        const SizedBox(height: 8),
        Text('Logo', style: display(16)),
        Row(children: [
          TextButton.icon(onPressed: () => _pick(true), icon: const Icon(Icons.image_outlined), label: Text(_logo != null || (!_noLogo && widget.store['logoUrl'] != null) ? 'Cambiar logo' : 'Subir logo')),
          if (_logo != null || (!_noLogo && widget.store['logoUrl'] != null)) TextButton(onPressed: () => setState(() => (_logo = null, _noLogo = true)), child: const Text('Quitar')),
        ]),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: Text('Color de tu tienda', style: display(16))),
          Text(shown, style: const TextStyle(color: muted, fontSize: 13)),
        ]),
        const SizedBox(height: 8),
        if (_fromLogo.isNotEmpty) ...[
          const Text('Sacados de tu logo', style: TextStyle(color: muted, fontSize: 13, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          _grid([for (var i = 0; i < _fromLogo.length; i++) _swatch(hexOf(_fromLogo[i]), 'Color ${i + 1} del logo')]),
          const SizedBox(height: 12),
        ],
        const Text('Sugeridos', style: TextStyle(color: muted, fontSize: 13, fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        _grid([for (final (name, hex) in suggestedColors) _swatch(hex, name)]),
        const SizedBox(height: 12),
        const Text('Otro color', style: TextStyle(color: muted, fontSize: 13, fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        Row(children: [
          InkWell(
            onTap: _wheel,
            borderRadius: BorderRadius.circular(14),
            child: Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(color: storeColor({'themeColor': _color}), borderRadius: BorderRadius.circular(14), border: Border.all(color: line, width: 1.5)),
              child: const Icon(Icons.palette_outlined, color: Colors.white, semanticLabel: 'Rueda de colores'),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(
              controller: _hexField,
              maxLength: 6,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(prefixText: '# ', labelText: 'Código de tu marca', hintText: 'FF7A00', counterText: ''),
              onChanged: (v) {
                if (RegExp(r'^[0-9A-Fa-f]{6}$').hasMatch(v)) _setColor('#$v');
              },
            ),
          ),
        ]),
        const SizedBox(height: 6),
        const Text('Pinta tus botones, tu insignia y tus precios destacados. «Separar» sigue siendo fucsia.', style: TextStyle(color: muted, fontSize: 12)),
        if (shown != _color)
          Container(
            margin: const EdgeInsets.only(top: 10),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: const Color(0xFFFFF6D6), borderRadius: BorderRadius.circular(12)),
            child: Text('Ese color es muy claro para letra blanca. Usaremos $shown, un poco más oscuro, para que se lea.', style: const TextStyle(color: Color(0xFF5C3D00), fontSize: 13)),
          ),
        const SizedBox(height: 20),
        Row(children: [
          Expanded(child: Text('Destacados', style: display(16))),
          Text('${_featured.length} de 3', style: const TextStyle(color: muted, fontSize: 13)),
        ]),
        for (final id in _featured)
          if (byId[id] case final p?)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: productImage(p, w: 40, h: 52, radius: 8),
              title: Text('${p['title']}'),
              subtitle: Text(soles(p['price'])),
              trailing: IconButton(tooltip: 'Quitar de destacados', icon: const Icon(Icons.close), onPressed: () => setState(() => _featured.remove(id))),
            ),
        TextButton.icon(onPressed: widget.products.isEmpty ? null : _chooseFeatured, icon: const Icon(Icons.star_outline), label: const Text('Elegir destacados')),
      ]),
    );
  }
}

// ---------- Información (la vendedora) ----------

const _showLabels = {
  'badges': ('Insignias', 'Ventas, confirma pagos rápido, antigüedad'),
  'live': ('Aviso de EN VIVO', 'Cuando transmites, sale arriba de tu tienda'),
  'featured': ('Destacados', 'Tus 3 productos fijados'),
  'faq': ('Preguntas rápidas', 'Respuestas al instante'),
  'hours': ('Horario', 'Y el aviso «Abierto ahora»'),
  'followers': ('Número de seguidores', 'Junto a tus reseñas'),
  'owner': ('Atendida por @tuusuario', 'Enlaza tu perfil personal. Tus amigos nunca se muestran'),
};
const _autoFaqs = {'delivery': '¿Hacen delivery?', 'payment': '¿Cómo pago?', 'returns': '¿Puedo cambiar?', 'hours': '¿Cuándo atienden?'};
const _returnPhrases = ['Cambio de talla hasta 7 días, con etiqueta.', 'Las ofertas no tienen cambio.', 'Sin devolución por cambio de opinión.', 'Si llega fallado, lo cambiamos o te devolvemos el dinero.'];

class StoreInfoScreen extends StatefulWidget {
  const StoreInfoScreen({super.key, required this.store, required this.products, required this.onEditStore});
  final Json store;
  final List<Json> products;
  final Future<void> Function() onEditStore;
  @override
  State<StoreInfoScreen> createState() => _StoreInfoScreenState();
}

class _StoreInfoScreenState extends State<StoreInfoScreen> with Busy {
  late final Json _p = (widget.store['profile'] as Json?) ?? const {};
  late final Map<String, bool> _show = {for (final k in _showLabels.keys) k: ((_p['show'] as Json?)?[k] as bool?) ?? k != 'owner'};
  late List<int> _days = (((_p['hours'] as Json?)?['days'] as List?) ?? const [0, 1, 2, 3, 4, 5]).cast<int>().toList();
  late String _open = ((_p['hours'] as Json?)?['open'] as String?) ?? '09:00', _close = ((_p['hours'] as Json?)?['close'] as String?) ?? '19:00';
  late bool _hasHours = _p['hours'] != null;
  late final _returns = TextEditingController(text: (_p['returns'] as String?) ?? '');
  late final _template = TextEditingController(text: (_p['waTemplate'] as String?) ?? '');
  late final Set<String> _faqOff = {...((_p['faqOff'] as List?) ?? const []).cast<String>()};
  late final List<({String q, String a})> _faqs = [for (final f in ((_p['faqs'] as List?) ?? const []).cast<Json>()) (q: '${f['q']}', a: '${f['a']}')];
  late final Set<String> _hidden = {...(((_p['tabs'] as Json?)?['hidden'] as List?) ?? const []).cast<String>()};
  late final List<String> _tabs = () {
    final names = {for (final p in widget.products) if (p['collection'] != null) '${p['collection']}'};
    final order = (((_p['tabs'] as Json?)?['order'] as List?) ?? const []).cast<String>().where(names.contains).toList();
    return [...order, ...(names.difference(order.toSet()).toList()..sort())];
  }();

  int get _faqCount => _autoFaqs.length - _faqOff.length + _faqs.length;

  @override
  void dispose() {
    _returns.dispose();
    _template.dispose();
    super.dispose();
  }

  Future<void> _time(bool open) async {
    final cur = open ? _open : _close;
    final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: int.parse(cur.substring(0, 2)), minute: int.parse(cur.substring(3))));
    if (t == null) return;
    final v = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    setState(() => open ? _open = v : _close = v);
  }

  Future<void> _editFaq([int? i]) async {
    final q = TextEditingController(text: i == null ? '' : _faqs[i].q), a = TextEditingController(text: i == null ? '' : _faqs[i].a);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(i == null ? 'Tu pregunta' : 'Editar pregunta'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: q, maxLength: 60, decoration: const InputDecoration(labelText: 'Pregunta', hintText: '¿Venden por mayor?')),
          TextField(controller: a, maxLength: 200, maxLines: 3, decoration: const InputDecoration(labelText: 'Respuesta', hintText: 'Sí, desde 6 prendas.')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(c, q.text.trim().isNotEmpty && a.text.trim().isNotEmpty), child: const Text('Guardar')),
        ],
      ),
    );
    if (ok == true) setState(() => i == null ? _faqs.add((q: q.text.trim(), a: a.text.trim())) : _faqs[i] = (q: q.text.trim(), a: a.text.trim()));
    q.dispose();
    a.dispose();
  }

  Future<void> _save() => run(() async {
        final nav = Navigator.of(context);
        String? v(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();
        await api.request('PUT', '/stores/me/profile', body: {
          'show': _show,
          'hours': _hasHours ? {'days': _days, 'open': _open, 'close': _close} : null,
          'returns': v(_returns),
          'faqOff': _faqOff.toList(),
          'faqs': [for (final f in _faqs) {'q': f.q, 'a': f.a}],
          'tabs': {'order': _tabs, 'hidden': _hidden.where(_tabs.contains).toList()},
          'waTemplate': v(_template),
        });
        nav.pop(true);
      });

  Widget _title(String t, [String? hint]) => Padding(
        padding: const EdgeInsets.only(top: 24, bottom: 6),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(t, style: display(18)),
          if (hint != null) Text(hint, style: const TextStyle(color: muted, fontSize: 13)),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final taps = widget.store['taps7d'] as Json?;
    return Scaffold(
      appBar: AppBar(title: const Text('Información'), actions: [
        Padding(padding: const EdgeInsets.only(right: 8), child: FilledButton(onPressed: loading ? null : _save, child: const Text('Guardar'))),
      ]),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 40), children: [
        errorLine(context),
        if (taps != null)
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: const Color(0xFFF7F2F5), borderRadius: BorderRadius.circular(14)),
            child: Text('Últimos 7 días: ${taps['faq']} toques en tus preguntas · ${taps['whatsapp']} te escribieron por WhatsApp', style: const TextStyle(fontSize: 13)),
          ),
        _title('Qué se muestra en tu tienda', 'Apaga lo que no quieras que vean.'),
        for (final e in _showLabels.entries)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _show[e.key]!,
            title: Text(e.value.$1),
            subtitle: Text(e.value.$2),
            onChanged: (on) => setState(() => _show[e.key] = on),
          ),
        const Text('Las insignias las calcula Ventigo: puedes ocultarlas, pero no cambiar los números.', style: TextStyle(color: muted, fontSize: 12)),
        _title('Pagos y entrega'),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.payments_outlined),
          title: const Text('Yape, Plin, delivery, envío y recojo'),
          subtitle: const Text('Se editan en «Editar tienda»'),
          trailing: const Icon(Icons.chevron_right),
          onTap: widget.onEditStore,
        ),
        _title('Horario'),
        SwitchListTile(contentPadding: EdgeInsets.zero, value: _hasHours, title: const Text('Mostrar mi horario'), onChanged: (on) => setState(() => _hasHours = on)),
        if (_hasHours) ...[
          Wrap(spacing: 6, children: [
            for (var d = 0; d < 7; d++)
              FilterChip(
                label: Text(['L', 'M', 'M', 'J', 'V', 'S', 'D'][d]),
                tooltip: ['Lunes', 'Martes', 'Miércoles', 'Jueves', 'Viernes', 'Sábado', 'Domingo'][d],
                selected: _days.contains(d),
                showCheckmark: false,
                onSelected: (on) => setState(() => on ? _days = [..._days, d] : _days = _days.where((x) => x != d).toList()),
              ),
          ]),
          Row(children: [
            Expanded(child: OutlinedButton(onPressed: () => _time(true), child: Text('Abre ${hourLabel(_open)}'))),
            const SizedBox(width: 10),
            Expanded(child: OutlinedButton(onPressed: () => _time(false), child: Text('Cierra ${hourLabel(_close)}'))),
          ]),
        ],
        _title('Cambios y devoluciones', 'Tu texto no reemplaza los derechos del comprador: el Libro de Reclamaciones sigue disponible.'),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final f in _returnPhrases)
            ActionChip(
              label: Text('+ $f', style: const TextStyle(fontSize: 12)),
              onPressed: () => setState(() => _returns.text = '${_returns.text.trim()} $f'.trim()),
            ),
        ]),
        const SizedBox(height: 8),
        TextField(controller: _returns, maxLength: 200, maxLines: 3, decoration: const InputDecoration(labelText: 'Tu política de cambios')),
        _title('Preguntas rápidas', '$_faqCount de 6. Las automáticas se arman con tus datos: si los cambias, la respuesta cambia sola.'),
        for (final e in _autoFaqs.entries)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: !_faqOff.contains(e.key),
            title: Text(e.value),
            subtitle: const Text('Automática', style: TextStyle(color: green, fontSize: 12)),
            onChanged: (on) {
              if (on && _faqCount >= 6) return;
              setState(() => on ? _faqOff.remove(e.key) : _faqOff.add(e.key));
            },
          ),
        for (var i = 0; i < _faqs.length; i++)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(_faqs[i].q),
            subtitle: Text(_faqs[i].a, maxLines: 2, overflow: TextOverflow.ellipsis),
            onTap: () => _editFaq(i),
            trailing: IconButton(tooltip: 'Quitar pregunta', icon: const Icon(Icons.close), onPressed: () => setState(() => _faqs.removeAt(i))),
          ),
        OutlinedButton.icon(onPressed: _faqCount >= 6 ? null : () => _editFaq(), icon: const Icon(Icons.add), label: const Text('Agregar tu propia pregunta')),
        _title('Pestañas de productos', _tabs.isEmpty ? 'Ponle una «Pestaña en tu tienda» a tus productos (Casacas, Polos…) y aparecen aquí.' : 'Arrastra para ordenar; apaga las que no quieras mostrar.'),
        if (_tabs.isNotEmpty)
          ReorderableListView(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            onReorder: (a, b) => setState(() => _tabs.insert(b > a ? b - 1 : b, _tabs.removeAt(a))),
            children: [
              for (var i = 0; i < _tabs.length; i++)
                ListTile(
                  key: ValueKey(_tabs[i]),
                  contentPadding: EdgeInsets.zero,
                  leading: ReorderableDragStartListener(index: i, child: const Icon(Icons.drag_indicator, semanticLabel: 'Mover')),
                  title: Text(_tabs[i]),
                  subtitle: Text('${widget.products.where((p) => p['collection'] == _tabs[i]).length} productos'),
                  trailing: Switch(value: !_hidden.contains(_tabs[i]), onChanged: (on) => setState(() => on ? _hidden.remove(_tabs[i]) : _hidden.add(_tabs[i]))),
                ),
            ],
          ),
        _title('WhatsApp'),
        TextField(
          controller: _template,
          maxLength: 160,
          maxLines: 2,
          decoration: const InputDecoration(labelText: 'Mensaje que te llega escrito', hintText: 'Hola, vi en Ventigo [producto] a [precio]. ¿Está disponible?', helperText: '[producto] y [precio] se llenan solos'),
        ),
        const Text('Tip: activa «Mensaje de bienvenida» y «Mensaje de ausencia» en WhatsApp Business (Herramientas para la empresa) para responder solo fuera de tu horario.',
            style: TextStyle(color: muted, fontSize: 12, height: 1.4)),
      ]),
    );
  }
}
