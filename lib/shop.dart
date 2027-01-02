import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';
import 'ads.dart' show BrandAdsScreen;
import 'api.dart';
import 'chat.dart' show openChat;
import 'branches.dart';
import 'filters.dart';
import 'live.dart';
import 'main.dart' show Busy;
import 'saved.dart' show MarkButtons;
import 'social.dart' show LiveRow, showReportSheet, withAccount;
import 'store.dart';
import 'team.dart' show roleTag, showStoreSwitcher, storeCan, TeamScreen;
import 'theme.dart';

typedef Json = Map<String, dynamic>;

/// Cantidad de separados vigentes (badge de la barra inferior).
final holdsCount = ValueNotifier<int>(0);

Future<List<Json>> refreshHolds() async {
  try {
    final groups = ((await api.request('GET', '/holds')) as List).cast<Json>();
    holdsCount.value = groups.fold(0, (s, g) => s + (g['holds'] as List).length);
    return groups;
  } catch (_) {
    return const [];
  }
}

String orderNotice(String status) => switch (status) {
      'PENDING_PAYMENT' => 'Hay un pedido esperando pago',
      'PAYMENT_UNDER_REVIEW' => 'Recibiste un comprobante para revisar',
      'PAID' => 'La tienda confirmó tu pago',
      'PROCESSING' => 'La tienda está preparando tu pedido',
      'SHIPPED' => 'Tu pedido va en camino o está listo para recoger',
      'FULFILLED' => 'Tu pedido fue entregado',
      'CANCELLED' => 'Un pedido fue cancelado',
      _ => 'Tu pedido cambió de estado',
    };

const orderStatus = {
  'PENDING_PAYMENT': ('Falta pagar', Color(0xFFFFF1EC), ink),
  'PAYMENT_UNDER_REVIEW': ('En revisión', Color(0xFFFFF7E0), ink),
  'PAID': ('Pagado', greenBg, green),
  'PROCESSING': ('Preparando', Color(0xFFFFF7E0), ink),
  'SHIPPED': ('En camino', Color(0xFFE8F0FE), blue),
  'FULFILLED': ('Entregado', greenBg, green),
  'CANCELLED': ('Cancelado', line, muted),
};

class OrderChip extends StatelessWidget {
  const OrderChip({super.key, required this.status});
  final String status;
  @override
  Widget build(BuildContext context) {
    final (label, bg, fg) = orderStatus[status] ?? (status, line, ink);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
      child: Text(label, style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: 12)),
    );
  }
}

/// Etiqueta del medio de pago: Yape morado, Plin turquesa, para distinguirlos de un vistazo.
class PayTag extends StatelessWidget {
  const PayTag({super.key, required this.method});
  final String? method;
  @override
  Widget build(BuildContext context) {
    final yape = method == 'YAPE';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: yape ? yapeColor : method == 'TRANSFER' ? line : plinColor, borderRadius: BorderRadius.circular(7)),
      child: Text(payLabels[method] ?? 'Plin', style: TextStyle(color: yape ? Colors.white : ink, fontWeight: FontWeight.w800, fontSize: 11)),
    );
  }
}

const paidStatuses = {'PAID', 'PROCESSING', 'SHIPPED', 'FULFILLED'};

/// Cuándo la tienda confirmó el pago (el comprobante revisado más reciente).
String? paidAt(Json o) => ((o['paymentAttempts'] as List?) ?? const []).cast<Json>().map((a) => a['reviewedAt'] as String?).nonNulls.firstOrNull;

/// Lo cobrado hoy por medio de pago: pedidos pagados cuyo comprobante se confirmó hoy (hora del teléfono).
/// Devuelve {'YAPE': (total, pedidos), 'PLIN': …, 'TRANSFER': …}.
Map<String, (num, int)> collectedToday(List<Json> orders, [DateTime? now]) {
  final today = DateUtils.dateOnly(now ?? DateTime.now());
  final out = {for (final m in payLabels.keys) m: (0 as num, 0)};
  for (final o in orders) {
    if (!paidStatuses.contains(o['status'])) continue;
    final at = DateTime.tryParse('${paidAt(o)}');
    if (at == null || DateUtils.dateOnly(at.toLocal()) != today) continue;
    final m = payLabels.containsKey(o['paymentMethod']) ? o['paymentMethod'] as String : 'PLIN';
    final (sum, n) = out[m]!;
    out[m] = (sum + (num.tryParse('${o['total']}') ?? 0), n + 1);
  }
  return out;
}

String left(DateTime until) {
  final d = until.difference(DateTime.now());
  if (d.isNegative) return 'vencido';
  return d.inMinutes >= 1 ? '${d.inMinutes} min' : '${d.inSeconds} s';
}

/// [decodeWidth]: ancho real en pantalla cuando [w] es infinito (celda de cuadrícula).
Widget productImage(Json p, {double? w, double? h, double radius = 14, double? decodeWidth}) {
  final imgs = (p['images'] as List?) ?? const [];
  final noPhoto = DecoratedBox(
    decoration: BoxDecoration(gradient: gradientFor('${p['id']}')),
    child: const Center(child: Icon(Icons.shopping_bag_rounded, color: Colors.white)),
  );
  return ClipRRect(
    borderRadius: BorderRadius.circular(radius),
    child: SizedBox(
      width: w,
      height: h,
      child: imgs.isEmpty
          ? noPhoto
          // Las miniaturas chicas se recortan; las fotos grandes se ven completas con su luz.
          : (w ?? h ?? 0) >= 120
              ? AmbientImage(imgs.first as String, decodeWidth: decodeWidth ?? w, fallback: noPhoto)
              : netImage(imgs.first as String, decodeWidth: decodeWidth ?? w, fit: BoxFit.cover, fallback: noPhoto),
    ),
  );
}

// ======================= Compras (Inicio) =======================

/// Catálogo de todas las tiendas, con búsqueda, y los LIVEs de venta al aire arriba.
class ShopHome extends StatefulWidget {
  const ShopHome({super.key});
  @override
  State<ShopHome> createState() => _ShopHomeState();
}

class _ShopHomeState extends State<ShopHome> with Busy {
  List<Json> _lives = [], _products = [];
  String? _cursor;
  bool _done = false;
  final _q = TextEditingController();
  Timer? _debounce;
  List<Json> _categories = [];
  String? _category;
  PlaceAndPrice _place = (district: null, min: '', max: '');
  bool get _filtering => _q.text.trim().isNotEmpty || _category != null || _place.district != null || _place.min.isNotEmpty || _place.max.isNotEmpty;
  String _path([String? cursor]) => productsPath({'q': _q.text, 'categoryId': _category, 'district': _place.district, 'minPrice': _place.min, 'maxPrice': _place.max, 'cursor': cursor});

  @override
  void initState() {
    super.initState();
    _load();
    fetchCategories().then((c) {
      if (mounted) setState(() => _categories = c);
    }, onError: (_) {});
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _q.dispose();
    super.dispose();
  }

  Future<void> _load() => run(() async {
        final path = _path();
        final r = await Future.wait([api.request('GET', '/lives?mode=COMMERCE'), api.request('GET', path)]);
        if (path != _path()) return; // cambió el filtro mientras cargaba
        _lives = (r[0] as List).cast<Json>();
        final page = r[1] as Json;
        _products = (page['items'] as List).cast<Json>();
        _cursor = page['nextCursor'] as String?;
        _done = _cursor == null;
      });

  Future<void> _more() async {
    if (loading || _done) return;
    final path = _path(_cursor);
    final page = await api.request('GET', path) as Json;
    if (!mounted || path != _path(_cursor)) return;
    setState(() {
      _products.addAll((page['items'] as List).cast<Json>());
      _cursor = page['nextCursor'] as String?;
      _done = _cursor == null;
    });
  }

  @override
  Widget build(BuildContext context) => RefreshIndicator(
        onRefresh: _load,
        child: NotificationListener<ScrollNotification>(
          onNotification: (n) {
            if (n.metrics.extentAfter < 400) _more();
            return false;
          },
          child: CustomScrollView(slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              sliver: SliverList.list(children: [
                TextField(
                  controller: _q,
                  textInputAction: TextInputAction.search,
                  onChanged: (_) {
                    _debounce?.cancel();
                    _debounce = Timer(const Duration(milliseconds: 400), _load);
                  },
                  decoration: InputDecoration(
                    hintText: 'Buscar productos',
                    prefixIcon: const Icon(Icons.search_rounded),
                    isDense: true,
                    filled: true,
                    fillColor: line,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                  ),
                ),
                const SizedBox(height: 8),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(children: [
                    ActionChip(
                      avatar: const Icon(Icons.tune_rounded, size: 18),
                      label: Text([
                        _place.district ?? 'Distrito',
                        if (_place.min.isNotEmpty && _place.max.isNotEmpty) 'S/ ${_place.min} a ${_place.max}'
                        else if (_place.min.isNotEmpty) 'desde S/ ${_place.min}'
                        else if (_place.max.isNotEmpty) 'hasta S/ ${_place.max}'
                        else 'precio',
                      ].join(' · ')),
                      onPressed: () async {
                        final picked = await showFilterSheet(context, _place);
                        if (picked == null || !mounted) return;
                        _place = picked;
                        await _load();
                      },
                    ),
                    if (_categories.isNotEmpty)
                      for (final c in [<String, dynamic>{'id': null, 'name': 'Todo'}, ..._categories])
                        Padding(
                          padding: const EdgeInsets.only(left: 8),
                          child: ChoiceChip(
                            label: Text('${c['name']}'),
                            selected: _category == c['id'],
                            onSelected: (_) {
                              _category = c['id'] as String?;
                              _load();
                            },
                          ),
                        ),
                  ]),
                ),
                errorLine(context),
                if (_lives.isNotEmpty && !_filtering) ...[
                  const SizedBox(height: 12),
                  Text('En vivo ahora', style: display(18)),
                  const SizedBox(height: 8),
                  LiveRow(lives: _lives, padding: EdgeInsets.zero),
                ],
                const SizedBox(height: 12),
                Text(_filtering ? 'Resultados' : 'Descubre', style: display(18)),
                if (!loading && _products.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 32),
                    child: Text('No encontramos productos. Prueba con otra palabra o cambia los filtros.', textAlign: TextAlign.center, style: TextStyle(color: muted)),
                  ),
              ]),
            ),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 24 + MediaQuery.paddingOf(context).bottom),
              sliver: SliverGrid.count(
                crossAxisCount: 2,
                childAspectRatio: 0.58,
                crossAxisSpacing: 12,
                mainAxisSpacing: 12,
                children: [for (final p in _products) ProductTile(product: p, showStore: true)],
              ),
            ),
          ]),
        ),
      );
}

/// Estrellas con promedio y cantidad ("4.8 (12)").
class Stars extends StatelessWidget {
  const Stars({super.key, required this.rating, this.size = 14});
  final Json? rating;
  final double size;
  @override
  Widget build(BuildContext context) {
    final count = (rating?['count'] as int?) ?? 0;
    if (count == 0) return const SizedBox.shrink();
    final avg = (rating!['average'] as num).toDouble();
    return Semantics(
      label: '${avg.toStringAsFixed(1)} de 5 estrellas, $count reseñas',
      excludeSemantics: true,
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.star_rounded, size: size + 2, color: const Color(0xFFF5A524)),
        const SizedBox(width: 2),
        Text('${avg.toStringAsFixed(1)} ($count)', style: TextStyle(fontSize: size - 1, color: muted, fontWeight: FontWeight.w600)),
      ]),
    );
  }
}

/// Tarjeta de producto del catálogo o de una tienda.
class ProductTile extends StatelessWidget {
  const ProductTile({super.key, required this.product, this.showStore = false});
  final Json product;
  final bool showStore;
  @override
  Widget build(BuildContext context) {
    final p = product, store = p['store'] as Json?;
    final soldOut = (p['stock'] as int? ?? 0) == 0;
    return InkWell(
      borderRadius: card,
      onTap: () => showHoldSheet(context, p),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: Stack(fit: StackFit.expand, children: [
            productImage(p, w: double.infinity, radius: 16, decodeWidth: MediaQuery.sizeOf(context).width / 2), // cuadrícula de 2
            if (soldOut)
              Positioned(
                left: 8,
                top: 8,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(8)),
                  child: const Text('Agotado', style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
                ),
              ),
          ]),
        ),
        const SizedBox(height: 8),
        Row(children: [Text(soles(p['price']), style: display(20)), const Spacer(), Stars(rating: p['rating'] as Json?, size: 12)]),
        Text('${p['title']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w500, fontSize: 14)),
        if (showStore && store != null) Text('${store['name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: muted, fontSize: 12)),
      ]),
    );
  }
}


// ======================= Separados =======================

class HoldsScreen extends StatefulWidget {
  const HoldsScreen({super.key, this.active = true});
  final bool active;
  @override
  State<HoldsScreen> createState() => _HoldsScreenState();
}

class _HoldsScreenState extends State<HoldsScreen> with Busy {
  List<Json> _groups = [];
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _load();
    _tick = Timer.periodic(const Duration(seconds: 15), (_) {
      if (!mounted) return;
      // Al vencer uno se recarga (el stock ya volvió a la tienda).
      final expired = _groups.any((g) => (g['holds'] as List).any((h) => DateTime.parse(h['expiresAt'] as String).isBefore(DateTime.now())));
      expired ? _load() : setState(() {});
    });
  }

  @override
  void didUpdateWidget(HoldsScreen old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) _load();
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _load() => run(() async => _groups = await refreshHolds());

  Future<void> _remove(Json h) => run(() async {
        await api.request('DELETE', '/holds/${h['id']}');
        _groups = await refreshHolds();
      });

  Future<void> _pay(Json g, String method) async {
    final store = g['store'] as Json;
    Json? delivery;
    if (offersDelivery(store)) {
      delivery = await Navigator.of(context).push<Json>(MaterialPageRoute(builder: (_) => DeliveryScreen(store: store, subtotal: g['total'])));
      if (delivery == null || !mounted) return;
    }
    final order = await Navigator.of(context).push<Json>(MaterialPageRoute(
        builder: (_) => PaymentScreen(storeId: store['id'] as String, branchId: (g['branch'] as Map?)?['id'] as String?, couponCode: _codes[collectorName(g)], method: method, preview: g, delivery: delivery)));
    if (order != null) await _load();
  }

  final _codes = <String, String>{}; // cupón escrito por grupo

  Future<void> _askCode(String key) async {
    final c = TextEditingController(text: _codes[key] ?? '');
    final code = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Cupón de la sucursal'),
        content: TextField(controller: c, autofocus: true, maxLength: 20, textCapitalization: TextCapitalization.characters, decoration: const InputDecoration(labelText: 'Código')),
        actions: [TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancelar')), FilledButton(onPressed: () => Navigator.pop(d, c.text.trim().toUpperCase()), child: const Text('Usar'))],
      ),
    );
    if (code != null && mounted) setState(() => code.isEmpty ? _codes.remove(key) : _codes[key] = code);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: RefreshIndicator(
          onRefresh: _load,
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), children: [
            const Text('Cada separado se guarda el tiempo que ves abajo. Pagas a cada tienda directo, sin pasar por Ventigo.', style: TextStyle(color: muted)),
            errorLine(context),
            if (loading && _groups.isEmpty) const Padding(padding: EdgeInsets.all(32), child: Center(child: VentigoLoader())),
            if (!loading && _groups.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 48),
                child: Column(children: [
                  Icon(Icons.shopping_bag_outlined, size: 48, color: muted),
                  SizedBox(height: 12),
                  Text('Aún no separas nada', textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.w700)),
                  SizedBox(height: 4),
                  Text('Lo que separes en un LIVE o en la Tienda aparece aquí hasta que venza.', textAlign: TextAlign.center, style: TextStyle(color: muted)),
                ]),
              ),
            for (final g in _groups) _group(g),
          ]),
        ),
      );

  Widget _group(Json g) {
    final store = g['store'] as Json, coupon = g['coupon'] as Json?;
    final name = collectorName(g), methods = methodsOf(g), code = _codes[name];
    return Card(
      margin: const EdgeInsets.only(top: 14),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(name, style: display(18)),
          for (final h in (g['holds'] as List).cast<Json>()) _hold(h),
          if (coupon != null)
            Container(
              margin: const EdgeInsets.only(top: 8),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: greenBg, borderRadius: BorderRadius.circular(12)),
              child: Text('Cupón ganado en el LIVE: ${coupon['percent']}% menos (no aplica a precios de oferta)',
                  style: const TextStyle(color: green, fontWeight: FontWeight.w600, fontSize: 13)),
            ),
          const Divider(height: 24),
          if (g['discount'] != '0') _row('Descuento', '− ${soles(g['discount'])}', color: green),
          _row('Total', soles(g['total']), big: true),
          if (g['hasCode'] == true)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: const Icon(Icons.confirmation_number_outlined, size: 18),
                label: Text(code == null ? 'Tengo un cupón' : 'Cupón $code · se descuenta al pagar'),
                onPressed: () => _askCode(name),
              ),
            ),
          const SizedBox(height: 12),
          for (final (i, m) in methods.indexed) ...[
            if (i > 0) const SizedBox(height: 8),
            if (i == 0)
              FilledButton(onPressed: loading ? null : () => _pay(g, m), child: Text('Pagar con ${payLabels[m]}'))
            else
              OutlinedButton(onPressed: loading ? null : () => _pay(g, m), child: Text('Pagar con ${payLabels[m]}')),
          ],
          if (methods.isEmpty && store['ownerId'] != null)
            OutlinedButton.icon(
              icon: const Icon(Icons.chat_bubble_outline_rounded),
              label: const Text('Coordinar el pago por el chat'),
              onPressed: () => openChat(context, store['ownerId'] as String, draft: 'Hola, separé productos de tu tienda en Ventigo y quiero pagar.'),
            ),
        ]),
      ),
    );
  }

  Widget _hold(Json h) {
    final p = h['product'] as Json, until = DateTime.parse(h['expiresAt'] as String);
    final urgent = until.difference(DateTime.now()).inMinutes < 5;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Row(children: [
        productImage(p, w: 64, h: 80),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${p['title']}', style: const TextStyle(fontWeight: FontWeight.w600)),
            if (h['option'] != null) Text('Talla ${h['option']}', style: const TextStyle(color: muted, fontSize: 13)),
            Row(children: [
              Text(soles(h['unitPrice']), style: display(16)),
              if (h['offerId'] != null) ...[
                const SizedBox(width: 6),
                Text(soles(p['price']), style: const TextStyle(color: muted, decoration: TextDecoration.lineThrough, fontSize: 13)),
              ],
            ]),
          ]),
        ),
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Row(children: [
            Icon(Icons.schedule, size: 14, color: urgent ? danger : green),
            const SizedBox(width: 4),
            Text(left(until), style: TextStyle(color: urgent ? danger : green, fontWeight: FontWeight.w600, fontSize: 12)),
          ]),
          IconButton(tooltip: 'Quitar ${p['title']}', icon: const Icon(Icons.close, size: 18), onPressed: loading ? null : () => _remove(h)),
        ]),
      ]),
    );
  }
}

Widget _row(String label, String value, {bool big = false, Color color = ink}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(children: [
        Text(label, style: TextStyle(color: big ? ink : muted, fontWeight: big ? FontWeight.w600 : FontWeight.w400)),
        const Spacer(),
        Text(value, style: big ? display(20) : TextStyle(color: color, fontWeight: FontWeight.w600)),
      ]),
    );

// ======================= Pago =======================

/// Crea el pedido (una vez, con clave de idempotencia) y guía el pago fuera de Ventigo:
/// copiar el número de la tienda, pagar en Yape/Plin y subir la captura.
class PaymentScreen extends StatefulWidget {
  const PaymentScreen({super.key, this.storeId, this.branchId, this.couponCode, this.method, this.preview, this.orderId, this.delivery});
  final String? storeId, branchId, couponCode, method, orderId;
  final Json? preview, delivery;
  @override
  State<PaymentScreen> createState() => _PaymentScreenState();
}

class _PaymentScreenState extends State<PaymentScreen> with Busy {
  final _key = newIdempotencyKey();
  final _code = TextEditingController();
  Json? _order;
  XFile? _receipt;

  @override
  void initState() {
    super.initState();
    run(() async {
      _order = widget.orderId != null
          ? await api.request('GET', '/orders/${widget.orderId}') as Json
          : await api.request('POST', '/orders', body: {'storeId': widget.storeId, 'branchId': ?widget.branchId, 'couponCode': ?widget.couponCode, 'method': widget.method, 'idempotencyKey': _key, 'delivery': ?widget.delivery}) as Json;
      refreshHolds();
    });
  }

  Future<void> _send() => run(() async {
        final id = await api.uploadMedia('receipt', _receipt!.path);
        _order = await api.request('POST', '/orders/${_order!['id']}/receipt', body: {
          'receiptPublicId': id,
          if (_code.text.trim().isNotEmpty) 'operationCode': _code.text.trim(),
        }) as Json;
      });

  @override
  Widget build(BuildContext context) {
    final o = _order;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.pop(context, _order);
      },
      child: Scaffold(
        appBar: AppBar(title: Text(o == null || o['status'] == 'PENDING_PAYMENT' ? 'Pagar' : 'Pedido')),
        body: o == null
            ? Center(
                child: loading
                    ? const Column(mainAxisSize: MainAxisSize.min, children: [VentigoLoader(), SizedBox(height: 12), Text('Preparando tu pedido…', style: TextStyle(color: muted))])
                    : Padding(padding: const EdgeInsets.all(24), child: errorLine(context)),
              )
            : o['status'] == 'PENDING_PAYMENT'
                ? _pay(o)
                : OrderDetail(order: o),
      ),
    );
  }

  Widget _pay(Json o) {
    final (:number, :name) = destinationOf(o);
    final transfer = o['paymentMethod'] == 'TRANSFER', app = payLabels[o['paymentMethod']] ?? 'Plin';
    final until = DateTime.tryParse('${o['reservationExpiresAt']}');
    return ListView(padding: const EdgeInsets.all(20), children: [
      Text('Paga ${soles(o['total'])} a ${collectorName(o)}', style: display(24)),
      const SizedBox(height: 8),
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: line)),
        child: const Text(
          'El pago se hace fuera de Ventigo, directo a la tienda. Ventigo no recibe ni guarda tu dinero. '
          'La tienda confirma tu pedido cuando revisa tu comprobante.',
          style: TextStyle(fontSize: 13, color: muted, height: 1.4),
        ),
      ),
      const SizedBox(height: 20),
      Text(transfer ? '1. Copia el número de cuenta' : '1. Copia el número de $app', style: const TextStyle(fontWeight: FontWeight.w700)),
      const SizedBox(height: 8),
      Card(
        child: ListTile(
          title: Text(number, style: display(transfer ? 18 : 22)),
          subtitle: Text(transfer ? name : 'A nombre de $name'),
          trailing: IconButton(
            tooltip: 'Copiar número',
            icon: const Icon(Icons.copy),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: number));
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Número copiado')));
            },
          ),
        ),
      ),
      if (o['payTo'] != null)
        const Padding(padding: EdgeInsets.only(top: 6), child: Text('Antes de pagar, revisa que el nombre coincida. Si sale otro, no pagues y escríbele a la tienda.', style: TextStyle(color: muted, fontSize: 12))),
      const SizedBox(height: 16),
      Text(transfer ? '2. Transfiere exactamente ${soles(o['total'])} desde tu banco' : '2. Paga exactamente ${soles(o['total'])} en tu app de $app', style: const TextStyle(fontWeight: FontWeight.w700)),
      const SizedBox(height: 16),
      const Text('3. Sube la captura del pago', style: TextStyle(fontWeight: FontWeight.w700)),
      const SizedBox(height: 8),
      OutlinedButton.icon(
        icon: Icon(_receipt == null ? Icons.add_photo_alternate_outlined : Icons.check_circle, color: _receipt == null ? ink : green),
        label: Text(_receipt == null ? 'Elegir captura' : 'Captura lista · cambiar'),
        onPressed: loading
            ? null
            : () async {
                final f = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1600, imageQuality: 85);
                if (f != null) setState(() => _receipt = f);
              },
      ),
      const SizedBox(height: 12),
      TextField(controller: _code, decoration: const InputDecoration(labelText: 'Número de operación (opcional)')),
      if (until != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text('Tienes ${left(until)} para enviar el comprobante.', style: const TextStyle(color: muted))),
      errorLine(context),
      const SizedBox(height: 20),
      submit('Enviar comprobante', _receipt == null ? null : _send),
    ]);
  }
}

/// Estado del pedido, entrega, coordinación con la tienda y reseñas.
class OrderDetail extends StatefulWidget {
  const OrderDetail({super.key, required this.order});
  final Json order;
  @override
  State<OrderDetail> createState() => _OrderDetailState();
}

class _OrderDetailState extends State<OrderDetail> {
  final _reviewed = <String>{};

  @override
  Widget build(BuildContext context) {
    final o = widget.order, store = o['store'] as Json, status = o['status'] as String;
    final pickup = o['deliveryMethod'] == 'PICKUP';
    final (title, body) = switch (status) {
      'PAYMENT_UNDER_REVIEW' => ('Comprobante enviado', 'La tienda revisará tu pago y te avisaremos cuando lo confirme.'),
      'PAID' => ('¡Pago confirmado!', o['deliveryMethod'] == null ? 'Coordina la entrega con la tienda por el chat.' : 'La tienda preparará tu pedido.'),
      'PROCESSING' => ('Preparando tu pedido', 'Te avisaremos cuando ${pickup ? 'esté listo para recoger' : 'salga'}.'),
      'SHIPPED' => (pickup ? 'Listo para recoger' : 'Tu pedido va en camino', pickup ? 'Acércate a recogerlo.' : 'Pronto llegará a tu dirección.'),
      'FULFILLED' => ('Pedido entregado', 'Gracias por comprar en Ventigo. Califica lo que compraste.'),
      'CANCELLED' => ('Pedido cancelado', 'Los productos volvieron a la tienda.'),
      _ => ('Falta pagar', 'Sube el comprobante para que la tienda confirme tu pedido.'),
    };
    final fee = num.tryParse('${o['shippingFee'] ?? 0}') ?? 0;
    return ListView(padding: const EdgeInsets.all(20), children: [
      Icon(status == 'CANCELLED' ? Icons.cancel_outlined : Icons.check_circle, size: 56, color: status == 'CANCELLED' ? muted : green),
      const SizedBox(height: 12),
      Text(title, textAlign: TextAlign.center, style: display(24)),
      const SizedBox(height: 6),
      Text(body, textAlign: TextAlign.center, style: const TextStyle(color: muted)),
      orderSteps(o),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [Expanded(child: Text(collectorName(o), style: display(17))), OrderChip(status: status)]),
            const SizedBox(height: 8),
            for (final i in (o['items'] as List).cast<Json>()) ...[
              _row('${i['titleSnapshot']}${i['option'] != null ? ' · ${i['option']}' : ''}', soles(i['lineTotal'])),
              if (status == 'FULFILLED')
                Align(
                  alignment: Alignment.centerLeft,
                  child: i['review'] != null || _reviewed.contains(i['id'])
                      ? Text(i['review'] == null ? 'Calificado' : 'Calificaste con ${(i['review'] as Json)['rating']} ★', style: const TextStyle(color: muted, fontSize: 12))
                      : TextButton.icon(
                          style: TextButton.styleFrom(padding: EdgeInsets.zero, visualDensity: VisualDensity.compact),
                          icon: const Icon(Icons.star_border_rounded, size: 18),
                          label: const Text('Calificar'),
                          onPressed: () async {
                            if (await showReviewDialog(context, i)) setState(() => _reviewed.add(i['id'] as String));
                          },
                        ),
                ),
            ],
            if (o['discount'] != '0') _row('Cupón', '− ${soles(o['discount'])}', color: green),
            if (fee > 0) _row(deliveryLabels[o['deliveryMethod']] ?? 'Envío', soles(o['shippingFee'])),
            const Divider(height: 20),
            _row('Total', soles(o['total']), big: true),
            deliveryInfo(o),
          ]),
        ),
      ),
      const SizedBox(height: 16),
      if (store['ownerId'] != null && store['ownerId'] != api.user.value?['id'] && status != 'CANCELLED')
        FilledButton.icon(
          icon: const Icon(Icons.chat_bubble_outline_rounded),
          label: const Text('Escribir a la tienda'),
          onPressed: () => openChat(context, store['ownerId'] as String, draft: 'Hola, te escribo por mi pedido de Ventigo (${(o['id'] as String).substring(0, 8)}).'),
        ),
    ]);
  }
}

class MyOrdersScreen extends StatefulWidget {
  const MyOrdersScreen({super.key});
  @override
  State<MyOrdersScreen> createState() => _MyOrdersScreenState();
}

class _MyOrdersScreenState extends State<MyOrdersScreen> with Busy {
  List<Json> _orders = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() => run(() async => _orders = ((await api.request('GET', '/orders')) as List).cast<Json>());

  @override
  Widget build(BuildContext context) => Scaffold(
        body: RefreshIndicator(
          onRefresh: _load,
          child: ListView(children: [
            errorLine(context),
            if (!loading && _orders.isEmpty) const Padding(padding: EdgeInsets.all(32), child: Text('Aún no compraste nada', textAlign: TextAlign.center, style: TextStyle(color: muted))),
            for (final o in _orders)
              ListTile(
                leading: PayTag(method: o['paymentMethod'] as String?),
                title: Text('${(o['store'] as Json)['name']}', style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text('${(o['items'] as List).length} producto(s) · ${soles(o['total'])}'),
                trailing: OrderChip(status: o['status'] as String),
                onTap: () async {
                  await Navigator.of(context).push(MaterialPageRoute(builder: (_) => PaymentScreen(orderId: o['id'] as String)));
                  _load();
                },
              ),
          ]),
        ),
      );
}

/// Bolsa: lo separado (30 min) y los pedidos, en un solo lugar.
class BagScreen extends StatelessWidget {
  const BagScreen({super.key, this.orders = false});
  final bool orders; // abrir en "Mis pedidos"
  @override
  Widget build(BuildContext context) => DefaultTabController(
        length: 2,
        initialIndex: orders ? 1 : 0,
        child: Scaffold(
          appBar: AppBar(
            title: const Text('Bolsa'),
            // Ley 32495: el enlace al Libro de Reclamaciones debe estar siempre visible donde se compra.
            actions: [
              IconButton(
                  tooltip: 'Libro de Reclamaciones',
                  icon: const Icon(Icons.menu_book_outlined),
                  onPressed: () => launchUrl(legalUrl('reclamaciones'), mode: LaunchMode.externalApplication)),
            ],
            bottom: TabBar(tabs: [
              Tab(child: ValueListenableBuilder(valueListenable: holdsCount, builder: (_, n, _) => Text(n > 0 ? 'Separados ($n)' : 'Separados'))),
              const Tab(text: 'Mis pedidos'),
            ]),
          ),
          body: const TabBarView(children: [HoldsScreen(), MyOrdersScreen()]),
        ),
      );
}

void openBag(BuildContext context, {bool orders = false}) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => BagScreen(orders: orders)));

// ======================= Separar (elegir talla) =======================

/// Hoja de producto con talla y botón Separar. Desde un LIVE pasa [liveId] para aplicar la oferta.
/// Tiempos que la tienda puede elegir para guardar lo separado en su LIVE (el backend acepta solo estos).
const holdChoices = [10, 15, 30, 60, 120, 1440];

/// «30 min», «1 h», «24 h».
String holdTime(int minutes) => minutes < 60 ? '$minutes min' : '${minutes ~/ 60} h';

/// [minutes]: cuánto se guarda lo separado (en un LIVE lo elige la tienda; fuera, 30 min).
Future<bool> showHoldSheet(BuildContext context, Json product, {String? liveId, Json? offer, int minutes = 30}) async {
  final ok = await showModalBottomSheet<bool>(context: context, isScrollControlled: true, builder: (_) => _HoldSheet(product: product, liveId: liveId, offer: offer, minutes: minutes));
  return ok == true;
}

class _HoldSheet extends StatefulWidget {
  const _HoldSheet({required this.product, this.liveId, this.offer, this.minutes = 30});
  final Json product;
  final String? liveId;
  final Json? offer;
  final int minutes;
  @override
  State<_HoldSheet> createState() => _HoldSheetState();
}

class _HoldSheetState extends State<_HoldSheet> with Busy {
  String? _option; // producto con tallas sueltas (sin variantes)
  late final List<(String, List<String>)> _groups = [
    for (final g in (widget.product['variantGroups'] as List?) ?? const []) ('${g['name']}', (g['values'] as List).cast<String>()),
  ];
  late final Map<String, int> _stock = {for (final v in (widget.product['variants'] as List?) ?? const []) '${v['label']}': v['stock'] as int};
  late final List<List<String>> _combos = variantCombos([for (final g in _groups) g.$2]);
  // Sucursales de donde puede salir. En un LIVE la decide quien transmite.
  late final List<Json> _branches = widget.liveId != null
      ? const []
      : [for (final b in (widget.product['branches'] ?? (widget.product['store'] as Map?)?['branches'] ?? const []) as List) Map<String, dynamic>.from(b as Map)];
  late String? _branch = (_branches.where((b) => _branchStock(b['id'], null) > 0).firstOrNull ?? _branches.firstOrNull)?['id'] as String?;
  int _branchStock(Object? id, String? label) => ((widget.product['branchStock'] as List?) ?? const [])
      .cast<Map>()
      .where((s) => s['branchId'] == id && (label == null || s['label'] == label))
      .fold(0, (n, s) => n + (s['stock'] as int));
  int _stockOf(String label) => _branch == null ? _stock[label] ?? 0 : _branchStock(_branch, label);
  late final List<String?> _pick = List.filled(_groups.length, null);
  int _photo = 0;

  String? get _chosen => _groups.isEmpty ? _option : (_pick.contains(null) ? null : _pick.join(' / '));

  // ¿Queda algún [value] del grupo [i] con lo ya elegido en los demás grupos?
  bool _inStock(int i, String value, List<String?> pick) => _combos.any((c) =>
      c[i] == value && _stockOf(c.join(' / ')) > 0 && [for (var j = 0; j < c.length; j++) j == i || pick[j] == null || pick[j] == c[j]].every((ok) => ok));

  // Lo agotado se puede tocar: la hoja dice "Agotado en Rojo / M" y el botón queda apagado.
  void _choose(int i, String value) => setState(() => _pick[i] = _pick[i] == value ? null : value);

  Future<void> _hold() => run(() async {
        final nav = Navigator.of(context), messenger = ScaffoldMessenger.of(context);
        final body = {'productId': widget.product['id'], if (_chosen != null) 'option': _chosen, 'branchId': ?_branch};
        await api.request('POST', widget.liveId == null ? '/holds' : '/lives/${widget.liveId}/hold', body: body);
        refreshHolds();
        messenger.showSnackBar(SnackBar(
            content: Text('Separado por ${holdTime(widget.minutes)}. ${widget.liveId == null ? 'Págalo en tu Bolsa' : 'Lo pagas al final en tu Bolsa'}')));
        nav.pop(true);
      });

  @override
  Widget build(BuildContext context) {
    final p = widget.product, options = ((p['options'] as List?) ?? const []).cast<String>();
    final images = ((p['images'] as List?) ?? const []).cast<String>();
    final offer = widget.offer, chosen = _chosen;
    final stock = _groups.isNotEmpty && chosen != null ? _stockOf(chosen) : _branch != null ? _branchStock(_branch, null) : p['stock'] as int? ?? 0;
    final sale = _branches.where((b) => b['id'] == _branch).firstOrNull?['salePercent'] as int? ?? 0;
    final price = livePrice(sale == 0 ? p : {...p, 'salePrice': ((num.tryParse('${p['price']}') ?? 0) * (100 - sale) / 100).toStringAsFixed(2)}, offer);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (images.length <= 1)
            productImage(p, h: images.isEmpty ? 160 : 340, decodeWidth: MediaQuery.sizeOf(context).width)
          else ...[
            SizedBox(
              height: 340,
              child: PageView.builder(
                itemCount: images.length,
                onPageChanged: (i) => setState(() => _photo = i),
                itemBuilder: (_, i) => Semantics(
                  label: 'Foto ${i + 1} de ${images.length}',
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: AmbientImage(images[i], decodeWidth: MediaQuery.sizeOf(context).width),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            ExcludeSemantics(
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                for (var i = 0; i < images.length; i++)
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    width: i == _photo ? 18 : 6,
                    height: 6,
                    decoration: BoxDecoration(color: i == _photo ? fucsiaDark : line, borderRadius: BorderRadius.circular(3)),
                  ),
              ]),
            ),
          ],
          const SizedBox(height: 12),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: Text('${p['title']}', style: display(20))),
            IconButton(
              tooltip: 'Denunciar producto',
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.flag_outlined, color: muted),
              onPressed: () => withAccount(context, 'para denunciar', () => showReportSheet(context, p['id'] as String, targetType: 'PRODUCT')),
            ),
          ]),
          const SizedBox(height: 4),
          Row(children: [
            Text(soles(price), style: display(22)),
            if (price != p['price']) ...[
              const SizedBox(width: 8),
              Text(soles(p['price']), style: const TextStyle(color: muted, decoration: TextDecoration.lineThrough)),
            ],
            const Spacer(),
            Stars(rating: p['rating'] as Json?),
            MarkButtons(target: 'product', id: p['id'] as String, kinds: const ['like', 'dislike', 'save']),
          ]),
          if ((p['description'] as String?)?.isNotEmpty ?? false)
            Padding(padding: const EdgeInsets.only(top: 6), child: Text('${p['description']}', style: const TextStyle(color: muted, fontSize: 14, height: 1.35))),
          if ((p['store'] as Map?)?['district'] != null)
            Padding(padding: const EdgeInsets.only(top: 6), child: Text('Se vende desde ${(p['store'] as Map)['district']}', style: const TextStyle(color: muted, fontSize: 13))),
          if (_branches.length > 1) ...[
            const SizedBox(height: 16),
            const Text('¿De qué sucursal?', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final b in _branches) ChoiceChip(label: Text('${b['name']}'), selected: _branch == b['id'], onSelected: (_) => setState(() => _branch = b['id'] as String)),
            ]),
            if (_branches.firstWhere((b) => b['id'] == _branch)['address'] case final String a)
              Padding(padding: const EdgeInsets.only(top: 6), child: Text(a, style: const TextStyle(color: muted, fontSize: 13))),
          ],
          for (var i = 0; i < _groups.length; i++) ...[
            const SizedBox(height: 16),
            Text(_pick[i] == null ? _groups[i].$1 : '${_groups[i].$1}: ${_pick[i]}', style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final v in _groups[i].$2)
                Builder(builder: (_) {
                  final ok = _inStock(i, v, _pick);
                  return ChoiceChip(
                    label: Text(v, style: TextStyle(decoration: ok ? null : TextDecoration.lineThrough, color: ok ? null : muted)),
                    tooltip: ok ? null : '$v agotado',
                    selected: _pick[i] == v,
                    onSelected: (_) => _choose(i, v),
                  );
                }),
            ]),
          ],
          if (_groups.isEmpty && options.isNotEmpty) ...[
            const SizedBox(height: 16),
            const Text('Talla', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, children: [
              for (final o in options) ChoiceChip(label: Text(o), selected: _option == o, onSelected: (_) => setState(() => _option = o)),
            ]),
          ],
          const SizedBox(height: 10),
          Text(
            stock > 0 ? 'Quedan $stock${_groups.isNotEmpty && chosen != null ? ' en $chosen' : ''}' : (chosen != null && _groups.isNotEmpty ? 'Agotado en $chosen' : 'Agotado'),
            style: TextStyle(color: stock > 0 ? muted : danger, fontSize: 13),
          ),
          if (stock > 0 && options.isNotEmpty && chosen == null)
            const Padding(padding: EdgeInsets.only(top: 6), child: Text('Elige una opción para separar', style: TextStyle(color: fucsiaDark, fontWeight: FontWeight.w700))),
          errorLine(context),
          const SizedBox(height: 16),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: fucsia, foregroundColor: ink),
            onPressed: loading || stock == 0 || (options.isNotEmpty && chosen == null) ? null : _hold,
            child: loading
                ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : Text('Separar ${holdTime(widget.minutes)}'),
          ),
          const SizedBox(height: 6),
          Text(widget.liveId == null ? 'Se reserva ${holdTime(widget.minutes)}. Pagas directo a la tienda.' : 'Nadie ve qué separaste. Pagas todo junto al final.',
              textAlign: TextAlign.center, style: const TextStyle(color: muted, fontSize: 12)),
          if (p['storeChat'] is Map && (p['storeChat'] as Map)['ownerId'] != null && (p['storeChat'] as Map)['ownerId'] != api.user.value?['id'])
            TextButton.icon(
              icon: const Icon(Icons.chat_bubble_outline_rounded, size: 18),
              label: const Text('Preguntar por el chat'),
              onPressed: () {
                final c = (p['storeChat'] as Map).cast<String, dynamic>();
                unawaited(api.request('POST', '/stores/${c['slug']}/tap', body: {'kind': 'whatsapp'}).then((_) {}, onError: (_) {}));
                openChat(context, c['ownerId'] as String, draft: fillTemplate(c['waTemplate'] as String?, p));
              },
            ),
          if (widget.liveId == null && p['store'] is Map)
            TextButton(
              onPressed: () {
                Navigator.pop(context);
                Navigator.of(context).push(MaterialPageRoute(builder: (_) => StoreScreen(slug: '${(p['store'] as Map)['slug']}')));
              },
              child: Text('Ver tienda: ${(p['store'] as Map)['name']}'),
            ),
        ]),
      ),
    );
  }
}

// ======================= Tienda pública =======================

// ======================= Vender =======================

/// Panel de la tienda: datos de cobro, productos y pedidos.
class SellerScreen extends StatefulWidget {
  const SellerScreen({super.key});
  @override
  State<SellerScreen> createState() => _SellerScreenState();
}

class _SellerScreenState extends State<SellerScreen> with Busy {
  Json? _store;
  List<Json> _products = [], _orders = [];
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Json? get _access => _store?['access'] as Json?;
  bool _can(String p) => storeCan(_access, p);
  /// Solo lleva algunas sucursales: cambia el stock de esas, no la tienda ni los productos.
  bool get _scoped => ((_access?['branchIds'] as List?) ?? const []).isNotEmpty;
  bool get _hasBranches => ((_store?['branches'] as List?) ?? const []).isNotEmpty;

  Future<void> _load() => run(() async {
        _store = await api.request('GET', '/stores/me') as Json?;
        if (_store == null) {
          // La tienda elegida ya no está (la quitaron del equipo) o nunca eligió: se toma la primera que tenga.
          final mine = await api.request('GET', '/stores/mine') as Json;
          final first = [...(mine['own'] as List), ...(mine['member'] as List).where((m) => (m as Json)['acceptedAt'] != null).map((m) => (m as Json)['store'])].firstOrNull as Json?;
          if (first != null && first['id'] != api.store.value) {
            await api.selectStore(first['id'] as String);
            _store = await api.request('GET', '/stores/me') as Json?;
          }
          _invites = (mine['member'] as List).where((m) => (m as Json)['acceptedAt'] == null).length;
        }
        if (_store != null) {
          final r = await Future.wait([api.request('GET', '/products/mine'), if (_can('ORDERS')) api.request('GET', '/orders/store')]);
          _products = (r[0] as List).cast<Json>();
          _orders = r.length > 1 ? (r[1] as List).cast<Json>() : [];
        }
        _loaded = true;
      });

  int _invites = 0;

  Future<void> _switchStore() async {
    final r = await showStoreSwitcher(context, current: _store?['id'] as String?);
    if (r == 'create' && mounted) {
      final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => const StoreForm(create: true)));
      if (saved == true) api.user.value = {...?api.user.value, ...await api.request('GET', '/auth/me') as Json};
      await _load();
    } else if (r != null) {
      await _load();
    }
  }

  Future<void> _editStore() async {
    final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => StoreForm(store: _store, create: _store == null)));
    if (saved == true) {
      // Abrir tienda agrega el rol de vendedor: se refresca la sesión.
      api.user.value = {...?api.user.value, ...await api.request('GET', '/auth/me') as Json};
      await _load();
    }
  }

  Future<void> _sendDocuments() async {
    final sent = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => StoreDocumentsScreen(store: _store!)));
    if (sent == true) await _load();
  }

  /// Estado de la verificación para vender en LIVE: qué falta, en revisión o por qué se rechazó.
  Widget _verificationBanner(Json s) {
    final sent = (s['documents'] as Map?)?['selfie'] == true;
    final rejected = s['verificationStatus'] == 'REJECTED';
    final (text, action) = rejected
        ? ('Tu tienda no fue aprobada para vender en vivo${s['verificationNote'] != null ? ': ${s['verificationNote']}' : '.'} Corrige tus documentos y vuelve a enviarlos.', 'Corregir documentos')
        : sent
            ? ('Estamos revisando tus documentos. Mientras tanto puedes subir productos y hacer LIVEs sociales.', null)
            : ('Para vender en LIVE, envía una selfie con tu DNI y fotos de tu negocio. Los revisamos y te avisamos.', 'Enviar documentos');
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: const Color(0xFFFFF7E0), borderRadius: BorderRadius.circular(14)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(text, style: const TextStyle(fontSize: 13)),
        if (action != null)
          Padding(padding: const EdgeInsets.only(top: 8), child: FilledButton(onPressed: _sendDocuments, child: Text(action))),
      ]),
    );
  }

  Future<void> _editProduct([Json? p]) async {
    final collections = {for (final x in _products) if (x['collection'] != null) '${x['collection']}'}.toList()..sort();
    final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => ProductForm(product: p, collections: collections, store: _store)));
    if (saved == true) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final s = _store;
    final review = _orders.where((o) => o['status'] == 'PAYMENT_UNDER_REVIEW').length;
    return Scaffold(
      appBar: AppBar(
        title: s == null
            ? const Text('Vender')
            : InkWell(
                onTap: _switchStore,
                child: Semantics(
                  button: true,
                  label: 'Tienda ${s['name']}. Cambiar de tienda',
                  child: ExcludeSemantics(
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Flexible(child: Text('${s['name']}', overflow: TextOverflow.ellipsis)),
                      const Icon(Icons.arrow_drop_down_rounded),
                    ]),
                  ),
                ),
              ),
        actions: [
          if (s != null && (_can('TEAM_LIVE') || _access?['role'] == 'OWNER'))
            IconButton(
              tooltip: 'Equipo',
              icon: const Icon(Icons.groups_outlined),
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => TeamScreen(storeName: '${s['name']}'))),
            ),
          if (s != null && (_access?['role'] == 'OWNER' || _can('MONEY')) && !_scoped)
            IconButton(
              tooltip: 'Publicidad',
              icon: const Icon(Icons.campaign_outlined),
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const BrandAdsScreen())),
            ),
          if (s != null && _access?['role'] != 'PRESENTER' && !_scoped) IconButton(tooltip: 'Editar tienda', icon: const Icon(Icons.edit_outlined), onPressed: _editStore),
        ],
      ),
      floatingActionButton: s == null || !_can('PRODUCTS') || _scoped
          ? null
          : FloatingActionButton.extended(
              backgroundColor: ink,
              foregroundColor: Colors.white,
              icon: const Icon(Icons.add),
              label: const Text('Agregar producto'),
              onPressed: () => _editProduct(),
            ),
      body: !_loaded
          ? Center(child: loading ? const VentigoLoader() : errorLine(context))
          : s == null
              ? ListView(padding: const EdgeInsets.all(24), children: [
                  Text('Vende en vivo', style: display(28)),
                  const SizedBox(height: 8),
                  const Text(
                    'Abre tu tienda y sube tus productos con tallas y precio. Te compran cuando quieran desde tu tienda '
                    'o en tus LIVE, eligen cómo recibirlo y te pagan directo a tu Yape o Plin.',
                    style: TextStyle(color: muted, height: 1.4),
                  ),
                  const SizedBox(height: 24),
                  FilledButton(onPressed: _editStore, child: const Text('Abrir mi tienda')),
                  if (_invites > 0) ...[
                    const SizedBox(height: 12),
                    OutlinedButton(onPressed: _switchStore, child: Text(_invites == 1 ? 'Te invitaron a una tienda' : 'Te invitaron a $_invites tiendas')),
                  ],
                ])
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 96), children: [
                    errorLine(context),
                    if (_access?['role'] != 'OWNER')
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Row(children: [
                          roleTag('${_access?['role']}'),
                          const SizedBox(width: 8),
                          Flexible(child: Text('Ayudas a @${(s['owner'] as Json?)?['username']}', style: const TextStyle(color: muted, fontSize: 13))),
                        ]),
                      ),
                    if (s['verificationStatus'] != 'APPROVED' && _access?['role'] == 'OWNER') _verificationBanner(s),
                    if (!offersDelivery(s) && !_hasBranches && _access?['role'] != 'PRESENTER')
                      Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(color: line, borderRadius: BorderRadius.circular(14)),
                        child: const Text('Configura tus entregas (recojo, delivery o envío) en ✏️ Editar tienda para que tus clientes elijan al pagar.',
                            style: TextStyle(fontSize: 13)),
                      ),
                    if (_can('ORDERS')) ...[
                    Row(children: [
                      Text('Por confirmar', style: display(20)),
                      const SizedBox(width: 8),
                      if (review > 0) Badge(label: Text('$review'), backgroundColor: fucsia, textColor: ink),
                    ]),
                    if (review == 0) const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('No tienes pagos por confirmar', style: TextStyle(color: muted))),
                    for (final o in _orders.where((o) => o['status'] == 'PAYMENT_UNDER_REVIEW')) storeOrderTile(context, o, _load),
                    TextButton(
                      onPressed: () async {
                        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => StoreOrdersScreen(orders: _orders)));
                        _load();
                      },
                      child: Text('Ver todos los pedidos (${_orders.length})'),
                    ),
                    ],
                    const SizedBox(height: 12),
                    if (_access?['role'] != 'PRESENTER') ...[
                      Row(children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            icon: const Icon(Icons.store_mall_directory_outlined),
                            label: const Text('Sucursales'),
                            onPressed: () async {
                              await Navigator.of(context).push(MaterialPageRoute(builder: (_) => BranchesScreen(access: _access)));
                              await _load();
                            },
                          ),
                        ),
                        if (_can('PAYMENTS') && !_scoped) ...[
                          const SizedBox(width: 8),
                          Expanded(
                            child: OutlinedButton.icon(
                              icon: const Icon(Icons.account_balance_wallet_outlined),
                              label: const Text('Pagos'),
                              onPressed: () async {
                                await Navigator.of(context).push(MaterialPageRoute(builder: (_) => PaymentsScreen(access: _access)));
                                await _load();
                              },
                            ),
                          ),
                        ],
                      ]),
                      const SizedBox(height: 8),
                    ],
                    if (_can('PRODUCTS') && !_scoped) Row(children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.palette_outlined),
                          label: const Text('Apariencia'),
                          onPressed: () async {
                            final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => AppearanceScreen(store: s, products: _products)));
                            if (saved == true) await _load();
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.tune),
                          label: const Text('Información'),
                          onPressed: () async {
                            final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => StoreInfoScreen(store: s, products: _products, onEditStore: _editStore)));
                            if (saved == true) await _load();
                          },
                        ),
                      ),
                    ]),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.storefront_outlined),
                      label: const Text('Ver mi tienda como cliente'),
                      onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => StoreScreen(slug: s['slug'] as String))),
                    ),
                    const SizedBox(height: 8),
                    if (_can('LIVE')) OutlinedButton.icon(
                      icon: const Icon(Icons.sensors),
                      label: const Text('Vender en vivo'),
                      onPressed: () => Navigator.of(context).push(MaterialPageRoute(fullscreenDialog: true, builder: (_) => const CreateScreen(commerce: true))),
                    ),
                    const SizedBox(height: 20),
                    Row(children: [
                      Expanded(child: Text('Productos (${_products.length})', style: display(20))),
                      if (_products.isNotEmpty && _can('PRODUCTS') && !_scoped) TextButton.icon(onPressed: () => _editProduct(), icon: const Icon(Icons.add_rounded), label: const Text('Agregar')),
                    ]),
                    if (_products.isEmpty && _can('PRODUCTS') && !_scoped)
                      Container(
                        margin: const EdgeInsets.only(top: 10),
                        padding: const EdgeInsets.all(18),
                        decoration: BoxDecoration(borderRadius: card, border: Border.all(color: line, width: 1.5)),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          const Icon(Icons.add_photo_alternate_outlined, size: 40, color: fucsiaDark),
                          const SizedBox(height: 8),
                          Text('Sube tu primer producto', textAlign: TextAlign.center, style: display(18)),
                          const SizedBox(height: 4),
                          const Text('Fotos, precio, stock y tallas. Aparece en tu tienda y lo puedes mostrar en tus LIVE.',
                              textAlign: TextAlign.center, style: TextStyle(color: muted, height: 1.35)),
                          const SizedBox(height: 14),
                          FilledButton.icon(onPressed: () => _editProduct(), icon: const Icon(Icons.add_rounded), label: const Text('Agregar producto')),
                        ]),
                      ),
                    for (final p in _products)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: productImage(p, w: 48, h: 60, radius: 10),
                        title: Text('${p['title']}'),
                        subtitle: Text('${soles(p['price'])} · stock ${p['stock']}${(p['options'] as List).isEmpty ? '' : ' · ${(p['options'] as List).length} opciones'}'),
                        trailing: p['status'] == 'ACTIVE' ? null : const Text('Oculto', style: TextStyle(color: muted)),
                        onTap: _can('PRODUCTS') ? () => _editProduct(p) : null,
                      ),
                  ]),
                ),
    );
  }
}

String ago(Object? iso) {
  final t = DateTime.tryParse('$iso');
  if (t == null) return '';
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'ahora';
  if (d.inHours < 1) return 'hace ${d.inMinutes} min';
  if (d.inDays < 1) return 'hace ${d.inHours} h';
  return d.inDays == 1 ? 'ayer' : 'hace ${d.inDays} días';
}

/// Fila de pedido para la tienda: comprador, monto, cuándo, con qué pagó y en qué estado está.
Widget storeOrderTile(BuildContext context, Json o, VoidCallback onBack) => ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text('@${(o['buyer'] as Json)['username']} · ${soles(o['total'])}', style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text([if (o['branch'] != null) '${(o['branch'] as Map)['name']}', '${(o['items'] as List).length} producto(s)', ago(o['createdAt'])].join(' · ')),
      trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
        PayTag(method: o['paymentMethod'] as String?),
        const SizedBox(height: 4),
        Text(orderStatus[o['status']]?.$1 ?? '${o['status']}', style: const TextStyle(fontSize: 12, color: muted)),
      ]),
      onTap: () async {
        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => StoreOrderScreen(order: o)));
        onBack();
      },
    );

/// Todos los pedidos de la tienda: lo cobrado hoy por Yape y por Plin, y filtros por estado y medio.
class StoreOrdersScreen extends StatefulWidget {
  const StoreOrdersScreen({super.key, required this.orders});
  final List<Json> orders;
  @override
  State<StoreOrdersScreen> createState() => _StoreOrdersScreenState();
}

class _StoreOrdersScreenState extends State<StoreOrdersScreen> with Busy {
  late List<Json> _orders = widget.orders;
  String? _status, _method, _branch; // null = todos

  static const _filters = [
    ('Por confirmar', {'PAYMENT_UNDER_REVIEW'}),
    ('Falta pagar', {'PENDING_PAYMENT'}),
    ('Pagados', {'PAID', 'PROCESSING'}),
    ('Enviados', {'SHIPPED'}),
    ('Entregados', {'FULFILLED'}),
    ('Cancelados', {'CANCELLED'}),
  ];

  Future<void> _load() => run(() async => _orders = ((await api.request('GET', '/orders/store')) as List).cast<Json>());

  @override
  Widget build(BuildContext context) {
    final today = collectedToday([for (final o in _orders) if (_branch == null || (o['branch'] as Map?)?['name'] == _branch) o]);
    final statuses = _filters.firstWhere((f) => f.$1 == _status, orElse: () => ('', const <String>{})).$2;
    final shown = _orders.where((o) => (statuses.isEmpty || statuses.contains(o['status'])) && (_method == null || o['paymentMethod'] == _method) && (_branch == null || (o['branch'] as Map?)?['name'] == _branch)).toList();
    final branches = {for (final o in _orders) if (o['branch'] != null) '${(o['branch'] as Map)['name']}'}.toList()..sort();
    Widget half(String m) => Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            PayTag(method: m),
            const SizedBox(height: 4),
            Text('${soles(today[m]!.$1)} · ${today[m]!.$2} ${today[m]!.$2 == 1 ? 'pedido' : 'pedidos'}', style: const TextStyle(fontWeight: FontWeight.w600)),
          ]),
        );
    Widget chip(String label, bool on, VoidCallback tap) => Padding(
          padding: const EdgeInsets.only(right: 6),
          child: ChoiceChip(label: Text(label), selected: on, onSelected: (_) => setState(tap)),
        );
    return Scaffold(
      appBar: AppBar(title: const Text('Pedidos')),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 24), children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_branch == null ? 'Cobrado hoy' : 'Cobrado hoy · $_branch', style: const TextStyle(color: muted, fontWeight: FontWeight.w700)),
                Text(soles(today.values.fold<num>(0, (n, x) => n + x.$1)), style: display(26)),
                const SizedBox(height: 8),
                Row(children: [half('YAPE'), half('PLIN')]),
                if (today['TRANSFER']!.$2 > 0) Padding(padding: const EdgeInsets.only(top: 8), child: Row(children: [half('TRANSFER')])),
                const SizedBox(height: 6),
                const Text('Solo suma pagos que ya confirmaste.', style: TextStyle(color: muted, fontSize: 12)),
              ]),
            ),
          ),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              chip('Todos', _status == null, () => _status = null),
              for (final (label, _) in _filters) chip(label, _status == label, () => _status = label),
            ]),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              const Text('Medio:', style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(width: 8),
              chip('Todos', _method == null, () => _method = null),
              for (final MapEntry(:key, :value) in payLabels.entries) chip(value, _method == key, () => _method = key),
            ]),
          ),
          if (branches.length > 1)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                const Text('Sucursal:', style: TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(width: 8),
                chip('Todas', _branch == null, () => _branch = null),
                for (final b in branches) chip(b, _branch == b, () => _branch = b),
              ]),
            ),
          errorLine(context),
          if (shown.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Text('No hay pedidos con ese filtro', textAlign: TextAlign.center, style: TextStyle(color: muted))),
          for (final o in shown) storeOrderTile(context, o, _load),
        ]),
      ),
    );
  }
}

/// Documentos para que el equipo verifique la tienda: selfie con DNI, fotos del negocio y RUC (opcional).
/// Son privados: solo los ve el equipo de Ventigo.
class StoreDocumentsScreen extends StatefulWidget {
  const StoreDocumentsScreen({super.key, required this.store});
  final Json store;
  @override
  State<StoreDocumentsScreen> createState() => _StoreDocumentsScreenState();
}

class _StoreDocumentsScreenState extends State<StoreDocumentsScreen> with Busy {
  late final _ruc = TextEditingController(text: widget.store['ruc'] as String? ?? '');
  XFile? _selfie;
  final _photos = <XFile>[];
  String? _status;

  Future<void> _takeSelfie() async {
    final f = await ImagePicker().pickImage(source: ImageSource.camera, preferredCameraDevice: CameraDevice.front, maxWidth: 1600, imageQuality: 85);
    if (f != null) setState(() => _selfie = f);
  }

  Future<void> _addPhotos() async {
    final room = 3 - _photos.length;
    final picked = room == 1
        ? [?await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1600, imageQuality: 85)]
        : await ImagePicker().pickMultiImage(maxWidth: 1600, imageQuality: 85, limit: room);
    if (picked.isNotEmpty) setState(() => _photos.addAll(picked.take(room)));
  }

  String? get _rucError {
    final r = _ruc.text.trim();
    return r.isEmpty || RegExp(r'^(10|20)\d{9}$').hasMatch(r) ? null : 'Son 11 dígitos y empieza en 10 o 20';
  }

  Future<void> _send() => run(() async {
        final nav = Navigator.of(context);
        setState(() => _status = 'Subiendo selfie…');
        final selfie = await api.uploadMedia('kyc', _selfie!.path);
        final photos = <String>[];
        for (final (i, p) in _photos.indexed) {
          setState(() => _status = 'Subiendo foto ${i + 1} de ${_photos.length}…');
          photos.add(await api.uploadMedia('kyc', p.path));
        }
        setState(() => _status = 'Enviando…');
        await api.request('PUT', '/stores/me/documents', body: {
          'selfiePublicId': selfie,
          'businessPhotoIds': photos,
          if (_ruc.text.trim().isNotEmpty) 'ruc': _ruc.text.trim(),
        });
        nav.pop(true);
      }).whenComplete(() {
        if (mounted) setState(() => _status = null);
      });

  Widget _thumb(XFile f, {VoidCallback? onRemove}) => Stack(children: [
        ClipRRect(borderRadius: BorderRadius.circular(12), child: Image.file(File(f.path), width: 96, height: 128, fit: BoxFit.cover, cacheWidth: 192)),
        if (onRemove != null)
          Positioned(
            right: 2,
            top: 2,
            child: IconButton.filled(
              tooltip: 'Quitar',
              style: IconButton.styleFrom(backgroundColor: Colors.black54, minimumSize: const Size(32, 32)),
              onPressed: onRemove,
              icon: const Icon(Icons.close_rounded, size: 16, color: Colors.white),
            ),
          ),
      ]);

  @override
  Widget build(BuildContext context) {
    final ready = _selfie != null && _photos.isNotEmpty && _rucError == null && !loading;
    final already = (widget.store['documents'] as Map?)?['selfie'] == true;
    return Scaffold(
      appBar: AppBar(title: const Text('Verificar mi tienda')),
      body: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 24), children: [
        const Text('Con esto comprobamos que tu tienda es real antes de que vendas en LIVE. Tus documentos son privados: solo los ve el equipo de Ventigo.',
            style: TextStyle(color: muted, height: 1.4)),
        if (already)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text('Ya enviaste documentos antes. Al enviar de nuevo, se reemplazan.', style: TextStyle(color: muted, fontSize: 13)),
          ),
        const SizedBox(height: 20),
        Text('1. Selfie con tu DNI', style: display(17)),
        const Text('Sostén tu DNI junto a tu cara. Que se lean tu nombre y tu foto del DNI.', style: TextStyle(color: muted, fontSize: 13)),
        const SizedBox(height: 10),
        Row(children: [
          if (_selfie != null) ...[_thumb(_selfie!), const SizedBox(width: 12)],
          OutlinedButton.icon(onPressed: loading ? null : _takeSelfie, icon: const Icon(Icons.photo_camera_front_outlined), label: Text(_selfie == null ? 'Tomar selfie' : 'Tomar otra')),
        ]),
        const SizedBox(height: 24),
        Text('2. Fotos de tu negocio', style: display(17)),
        const Text('De 1 a 3 fotos de tu local, almacén o tu mercadería real.', style: TextStyle(color: muted, fontSize: 13)),
        const SizedBox(height: 10),
        Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
          for (final p in _photos) _thumb(p, onRemove: loading ? null : () => setState(() => _photos.remove(p))),
          if (_photos.length < 3)
            OutlinedButton.icon(onPressed: loading ? null : _addPhotos, icon: const Icon(Icons.add_photo_alternate_outlined), label: const Text('Agregar fotos')),
        ]),
        const SizedBox(height: 24),
        Text('3. RUC (opcional)', style: display(17)),
        const Text('Solo si tienes un negocio formal. Si no, puedes vender como persona natural.', style: TextStyle(color: muted, fontSize: 13)),
        const SizedBox(height: 10),
        TextField(
          controller: _ruc,
          keyboardType: TextInputType.number,
          maxLength: 11,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(labelText: 'RUC', errorText: _rucError),
        ),
        errorLine(context),
        if (_status != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(_status!, style: const TextStyle(color: muted))),
        FilledButton(onPressed: ready ? _send : null, child: loading ? const Text('Enviando…') : const Text('Enviar para revisión')),
      ]),
    );
  }
}

class StoreForm extends StatefulWidget {
  const StoreForm({super.key, this.store, this.create = false});
  final Json? store;
  /// Abre una tienda nueva (otra empresa) en vez de editar la elegida.
  final bool create;
  @override
  State<StoreForm> createState() => _StoreFormState();
}

class _StoreFormState extends State<StoreForm> with Busy {
  late final _name = TextEditingController(text: '${widget.store?['name'] ?? ''}');
  late final _desc = TextEditingController(text: '${widget.store?['description'] ?? ''}');
  late final _yape = TextEditingController(text: '${widget.store?['yapeNumber'] ?? ''}');
  late final _plin = TextEditingController(text: '${widget.store?['plinNumber'] ?? ''}');
  late final _pickup = TextEditingController(text: '${widget.store?['pickupAddress'] ?? ''}');
  late final _deliveryFee = TextEditingController(text: '${widget.store?['deliveryFee'] ?? ''}');
  late final _deliveryArea = TextEditingController(text: '${widget.store?['deliveryArea'] ?? ''}');
  late final _shippingFee = TextEditingController(text: '${widget.store?['shippingFee'] ?? ''}');
  late bool _offersPickup = widget.store?['pickupAddress'] != null, _offersDelivery = widget.store?['deliveryFee'] != null;
  late bool _offersShipping = widget.store?['shippingFee'] != null;
  late String? _district = widget.store?['district'] as String?;
  late final bool _canPay = widget.create || storeCan(widget.store?['access'] as Json?, 'PAYMENTS');

  Future<void> _save() => run(() async {
        final nav = Navigator.of(context);
        String? v(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();
        // La gente escribe "987 654 321", "+51 987-654-321" o "S/ 5,00": se limpia antes de enviar.
        String? phone(TextEditingController c) => v(c)?.replaceAll(RegExp(r'[^\d+]'), '');
        String? fee(TextEditingController c) => v(c)?.replaceAll(',', '.').replaceAll(RegExp(r'[^\d.]'), '');
        final saved = await api.request(widget.create ? 'POST' : 'PUT', widget.create ? '/stores' : '/stores/me', body: {
          'name': _name.text.trim(),
          if (v(_desc) != null) 'description': v(_desc),
          if (_district != null || widget.store?['district'] != null) 'district': _district,
          if (phone(_yape) != null) 'yapeNumber': phone(_yape),
          if (phone(_plin) != null) 'plinNumber': phone(_plin),
          'pickupAddress': _offersPickup ? v(_pickup) : null,
          'deliveryFee': _offersDelivery ? (fee(_deliveryFee) ?? '0') : null,
          'deliveryArea': _offersDelivery ? v(_deliveryArea) : null,
          'shippingFee': _offersShipping ? (fee(_shippingFee) ?? '0') : null,
        }) as Json;
        if (widget.create) await api.selectStore(saved['id'] as String); // se sigue trabajando con la tienda nueva
        nav.pop(true);
      });

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.create ? 'Abrir tienda' : 'Editar tienda')),
        body: ListView(padding: const EdgeInsets.all(20), children: [
          TextField(controller: _name, maxLength: 60, decoration: const InputDecoration(labelText: 'Nombre de la tienda')),
          const SizedBox(height: 8),
          TextField(controller: _desc, maxLength: 300, maxLines: 2, decoration: const InputDecoration(labelText: 'Qué vendes (opcional)')),
          const SizedBox(height: 8),
          districtField(_district, (v) => _district = v, label: 'Distrito (tus clientes filtran por él)'),
          const SizedBox(height: 16),
          const Text('Cómo te pagan', style: TextStyle(fontWeight: FontWeight.w700)),
          const Text('El dinero va directo a tu cuenta. Ventigo no cobra por ti.', style: TextStyle(color: muted, fontSize: 13)),
          const SizedBox(height: 12),
          // Sin permiso de cobros (administrador), Yape y Plin se ven pero no se cambian.
          TextField(controller: _yape, enabled: _canPay, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'Celular de Yape')),
          const SizedBox(height: 12),
          TextField(controller: _plin, enabled: _canPay, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'Celular de Plin (opcional)')),
          if (!_canPay) const Padding(padding: EdgeInsets.only(top: 6), child: Text('Solo la dueña o quien tenga permiso de cobros cambia Yape y Plin.', style: TextStyle(color: muted, fontSize: 12))),
          const SizedBox(height: 12),
          const SizedBox(height: 20),
          const Text('Entregas', style: TextStyle(fontWeight: FontWeight.w700)),
          const Text('Lo que actives podrá elegirlo tu cliente al pagar. El costo se suma al pedido.', style: TextStyle(color: muted, fontSize: 13)),
          SwitchListTile(contentPadding: EdgeInsets.zero, value: _offersPickup, onChanged: (v) => setState(() => _offersPickup = v), title: const Text('Recojo en tienda')),
          if (_offersPickup)
            TextField(controller: _pickup, maxLength: 200, decoration: const InputDecoration(labelText: 'Dirección de recojo', helperText: 'Solo la ve quien te compra')),
          SwitchListTile(contentPadding: EdgeInsets.zero, value: _offersDelivery, onChanged: (v) => setState(() => _offersDelivery = v), title: const Text('Delivery')),
          if (_offersDelivery)
            Row(children: [
              Expanded(child: TextField(controller: _deliveryFee, inputFormatters: moneyInput, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Costo (S/)', hintText: '0 = gratis'))),
              const SizedBox(width: 12),
              Expanded(flex: 2, child: TextField(controller: _deliveryArea, maxLength: 120, decoration: const InputDecoration(labelText: 'Zona', hintText: 'Lima Metropolitana'))),
            ]),
          SwitchListTile(contentPadding: EdgeInsets.zero, value: _offersShipping, onChanged: (v) => setState(() => _offersShipping = v), title: const Text('Envío a provincia (agencia)')),
          if (_offersShipping)
            TextField(controller: _shippingFee, inputFormatters: moneyInput, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Costo del envío (S/)', hintText: '0 = gratis')),
          errorLine(context),
          const SizedBox(height: 20),
          submit(widget.store == null ? 'Abrir mi tienda' : 'Guardar', () async {
            await _save();
            // El error queda al final del formulario: también se avisa abajo, donde se ve con el teclado abierto.
            if (context.mounted && error != null) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error!)));
          }),
        ]),
      );
}

/// Combinaciones de los grupos de variantes, en el mismo orden que el servidor. Su etiqueta: valores unidos con " / ".
List<List<String>> variantCombos(List<List<String>> groups) =>
    groups.fold([<String>[]], (acc, g) => [for (final a in acc) for (final v in g) [...a, v]]);

/// Un grupo de variantes mientras se edita: nombre (Color, Talla…), sus valores y el campo para agregar uno.
class _Group {
  _Group(String name, [List<String>? values]) : name = TextEditingController(text: name), values = values ?? [];
  final TextEditingController name, input = TextEditingController();
  final List<String> values;
  void dispose() {
    name.dispose();
    input.dispose();
  }
}

class ProductForm extends StatefulWidget {
  const ProductForm({super.key, this.product, this.collections = const [], this.store});
  final Json? product;
  /// Tienda elegida, con sus sucursales. Sin ella (desde un LIVE) se pide al abrir.
  final Json? store;
  /// Pestañas que la tienda ya usa, para elegir con un toque.
  final List<String> collections;
  @override
  State<ProductForm> createState() => _ProductFormState();
}

class _ProductFormState extends State<ProductForm> with Busy {
  static const _maxPhotos = 6;
  late final _title = TextEditingController(text: '${widget.product?['title'] ?? ''}');
  late final _desc = TextEditingController(text: '${widget.product?['description'] ?? ''}');
  late final _collection = TextEditingController(text: '${widget.product?['collection'] ?? ''}');
  late final _price = TextEditingController(text: '${widget.product?['price'] ?? ''}');
  late final _stock = TextEditingController(text: '${widget.product?['stock'] ?? '1'}');
  late bool _active = widget.product == null || widget.product!['status'] == 'ACTIVE';
  late String? _category = widget.product?['categoryId'] as String?;
  List<Json> _categories = [];
  // Fotos en orden (la primera es la portada): String = ya guardada, XFile = nueva.
  late final List<Object> _photos = [...((widget.product?['images'] as List?) ?? const []).cast<String>()];
  // Un producto viejo con tallas sueltas entra como el grupo "Talla".
  late final List<_Group> _groups = [
    for (final g in (widget.product?['variantGroups'] as List?) ?? const []) _Group('${g['name']}', (g['values'] as List).cast<String>().toList()),
    if (widget.product?['variantGroups'] == null && ((widget.product?['options'] as List?) ?? const []).isNotEmpty)
      _Group('Talla', (widget.product!['options'] as List).cast<String>().toList()),
  ];
  late final Map<String, TextEditingController> _stocks = {
    for (final v in (widget.product?['variants'] as List?) ?? const []) '${v['label']}': TextEditingController(text: '${v['stock']}'),
  };

  late Json? _store = widget.store;
  List<Json> get _branches => ((_store?['branches'] as List?) ?? const []).cast<Json>();
  bool get _scoped => (((_store?['access'] as Map?)?['branchIds'] as List?) ?? const []).isNotEmpty;
  // Stock de cada sucursal, por «sucursal|combinación» (combinación vacía = sin variantes).
  late final Map<String, TextEditingController> _branchStocks = {
    for (final s in ((widget.product?['branchStock'] as List?) ?? const []).cast<Map>()) '${s['branchId']}|${s['label']}': TextEditingController(text: '${s['stock']}'),
  };
  TextEditingController _branchStockOf(Object? id, String label) => _branchStocks.putIfAbsent('$id|$label', () => TextEditingController(text: '0'));
  int _labelTotal(String label) => _branches.isEmpty
      ? int.tryParse((label.isEmpty ? _stock : _stockOf(label)).text.trim()) ?? 0
      : _branches.fold(0, (n, b) => n + (int.tryParse(_branchStockOf(b['id'], label).text.trim()) ?? 0));

  @override
  void initState() {
    super.initState();
    fetchCategories().then((c) {
      if (mounted) setState(() => _categories = c);
    }, onError: (_) {});
    if (_store == null) {
      api.request('GET', '/stores/me').then((s) {
        if (mounted) setState(() => _store = s as Json?);
      }, onError: (_) {});
    }
  }

  @override
  void dispose() {
    for (final c in [_title, _desc, _collection, _price, _stock, ..._stocks.values, ..._branchStocks.values]) {
      c.dispose();
    }
    for (final g in _groups) {
      g.dispose();
    }
    super.dispose();
  }

  List<_Group> get _filled => _groups.where((g) => g.values.isNotEmpty).toList();
  List<String> get _labels => _filled.isEmpty ? const [] : variantCombos([for (final g in _filled) g.values]).map((c) => c.join(' / ')).toList();
  TextEditingController _stockOf(String label) => _stocks.putIfAbsent(label, () => TextEditingController(text: '0'));
  int get _total => _labels.fold(0, (n, l) => n + _labelTotal(l));

  Future<void> _addPhotos() async {
    final room = _maxPhotos - _photos.length;
    final picked = room == 1
        ? [?await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1600, imageQuality: 85)]
        : await ImagePicker().pickMultiImage(maxWidth: 1600, imageQuality: 85, limit: room);
    if (picked.isNotEmpty) setState(() => _photos.addAll(picked.take(room)));
  }

  void _addValue(_Group g) {
    final values = g.input.text.split(',').map((v) => v.trim()).where((v) => v.isNotEmpty && !g.values.contains(v));
    setState(() {
      g.values.addAll(values.take(12 - g.values.length));
      g.input.clear();
    });
  }

  Future<void> _save() async {
    for (final g in _groups) {
      if (g.input.text.trim().isNotEmpty) _addValue(g); // lo que quedó escrito sin tocar "Agregar"
    }
    if (_filled.any((g) => g.name.text.trim().isEmpty)) {
      setState(() => error = 'Ponle nombre a cada variante, por ejemplo Color o Talla');
      return;
    }
    if (_labels.length > 100) {
      setState(() => error = 'Son ${_labels.length} combinaciones; el máximo es 100. Quita algún color o talla');
      return;
    }
    await run(() async {
      final nav = Navigator.of(context);
      final branchStock = [
        for (final b in _branches)
          for (final l in _labels.isEmpty ? const [''] : _labels) {'branchId': b['id'], if (l.isNotEmpty) 'label': l, 'stock': int.tryParse(_branchStockOf(b['id'], l).text.trim()) ?? 0},
      ];
      if (_scoped) {
        await api.request('PATCH', '/products/${widget.product!['id']}', body: {'branchStock': branchStock});
        return nav.pop(true);
      }
      final photos = await Future.wait(_photos.map((x) async => x is XFile ? await api.uploadMedia('product', x.path) : x as String));
      final labels = _labels;
      final body = {
        'title': _title.text.trim(),
        if (_desc.text.trim().isNotEmpty) 'description': _desc.text.trim(),
        // Solo si hay o hubo pestaña: un servidor sin este campo no rechaza el producto.
        if (_collection.text.trim().isNotEmpty || widget.product?['collection'] != null) 'collection': _collection.text.trim().isEmpty ? null : _collection.text.trim(),
        if (_category != null || widget.product?['categoryId'] != null) 'categoryId': _category,
        'price': _price.text.trim().replaceAll(',', '.'),
        'stock': labels.isEmpty ? _labelTotal('') : _total,
        if (branchStock.isNotEmpty) 'branchStock': branchStock,
        'options': <String>[],
        'variantGroups': [for (final g in _filled) {'name': g.name.text.trim(), 'values': g.values}],
        if (labels.isNotEmpty) 'variants': [for (final l in labels) {'label': l, 'stock': _labelTotal(l)}],
        'photos': photos,
        'status': _active ? 'ACTIVE' : 'DRAFT',
      };
      final p = widget.product;
      await api.request(p == null ? 'POST' : 'PATCH', p == null ? '/products' : '/products/${p['id']}', body: body);
      nav.pop(true);
    });
  }

  Widget _photo(int i) {
    final x = _photos[i];
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Semantics(
        button: true,
        label: i == 0 ? 'Foto de portada' : 'Foto ${i + 1}. Toca para ponerla de portada',
        child: GestureDetector(
          onTap: i == 0 ? null : () => setState(() => _photos.insert(0, _photos.removeAt(i))),
          child: Stack(children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: SizedBox(
                width: 84,
                height: 108,
                child: x is XFile ? Image.file(File(x.path), fit: BoxFit.cover, cacheWidth: 252) : netImage(x as String, decodeWidth: 84, fit: BoxFit.cover),
              ),
            ),
            if (i == 0)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  decoration: const BoxDecoration(color: fucsiaDark, borderRadius: BorderRadius.vertical(bottom: Radius.circular(12))),
                  child: const Text('Portada', textAlign: TextAlign.center, style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800)),
                ),
              ),
            Positioned(
              top: 2,
              right: 2,
              child: IconButton.filled(
                tooltip: 'Quitar foto',
                visualDensity: VisualDensity.compact,
                style: IconButton.styleFrom(backgroundColor: Colors.black54, foregroundColor: Colors.white, minimumSize: const Size(28, 28), padding: EdgeInsets.zero),
                iconSize: 16,
                onPressed: () => setState(() => _photos.removeAt(i)),
                icon: const Icon(Icons.close_rounded),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _groupCard(_Group g) => Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.fromLTRB(14, 6, 6, 12),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), border: Border.all(color: line, width: 1.5)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: TextField(
                controller: g.name,
                maxLength: 20,
                textCapitalization: TextCapitalization.sentences,
                style: const TextStyle(fontWeight: FontWeight.w700),
                decoration: const InputDecoration(hintText: 'Nombre: Color, Talla, Modelo…', counterText: '', border: InputBorder.none, filled: false),
              ),
            ),
            IconButton(tooltip: 'Quitar variante', icon: const Icon(Icons.delete_outline_rounded, color: muted), onPressed: () {
              setState(() => _groups.remove(g));
              WidgetsBinding.instance.addPostFrameCallback((_) => g.dispose()); // después de que su TextField se desmonte
            }),
          ]),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final v in g.values) InputChip(label: Text(v), onDeleted: () => setState(() => g.values.remove(v)), deleteButtonTooltipMessage: 'Quitar $v'),
          ]),
          if (g.values.length < 12)
            Padding(
              padding: const EdgeInsets.only(top: 8, right: 8),
              child: TextField(
                controller: g.input,
                maxLength: 20,
                textCapitalization: TextCapitalization.sentences,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _addValue(g),
                decoration: InputDecoration(
                  hintText: g.name.text.toLowerCase().contains('talla') ? 'S, M, L' : 'Rojo, Azul…',
                  counterText: '',
                  isDense: true,
                  suffixIcon: TextButton(onPressed: () => _addValue(g), child: const Text('Agregar')),
                ),
              ),
            ),
        ]),
      );

  Widget _stockField(String label, TextEditingController c, {String? semantics}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(children: [
          Expanded(child: Text(label, style: const TextStyle(fontSize: 15))),
          SizedBox(
            width: 96,
            child: Semantics(
              label: 'Stock de ${semantics ?? label}',
              child: TextField(
                controller: c,
                keyboardType: TextInputType.number,
                textAlign: TextAlign.center,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(isDense: true, hintText: '0'),
              ),
            ),
          ),
        ]),
      );

  /// Cuánto tiene cada sucursal, por combinación si el producto tiene variantes.
  List<Widget> _branchStockFields(List<String> labels) => [
        const SizedBox(height: 16),
        Row(children: [
          Expanded(child: Text('Stock por sucursal', style: display(16))),
          Text('Total: ${labels.isEmpty ? _labelTotal('') : _total}', style: const TextStyle(fontWeight: FontWeight.w700)),
        ]),
        for (final l in labels.isEmpty ? const [''] : labels) ...[
          if (l.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 10), child: Text(l, style: const TextStyle(fontWeight: FontWeight.w700))),
          for (final b in _branches) _stockField('${b['name']}', _branchStockOf(b['id'], l), semantics: '${l.isEmpty ? '' : '$l en '}${b['name']}'),
        ],
      ];

  @override
  Widget build(BuildContext context) {
    final labels = _labels;
    if (_scoped) {
      return Scaffold(
        appBar: AppBar(title: const Text('Stock')),
        body: ListView(padding: const EdgeInsets.all(20), children: [
          Text(_title.text, style: display(20)),
          const Text('Llevas algunas sucursales: cambias el stock de las tuyas.', style: TextStyle(color: muted, fontSize: 13)),
          ..._branchStockFields(labels),
          errorLine(context),
          const SizedBox(height: 12),
          submit('Guardar', widget.product == null ? null : _save),
        ]),
      );
    }
    return Scaffold(
      appBar: AppBar(title: Text(widget.product == null ? 'Nuevo producto' : 'Editar producto')),
      body: ListView(keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, padding: const EdgeInsets.all(20), children: [
        Text('Fotos', style: display(18)),
        const SizedBox(height: 8),
        SizedBox(
          height: 108,
          child: ListView(scrollDirection: Axis.horizontal, children: [
            for (var i = 0; i < _photos.length; i++) _photo(i),
            if (_photos.length < _maxPhotos)
              Semantics(
                button: true,
                label: 'Agregar fotos',
                excludeSemantics: true,
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: _addPhotos,
                  child: Container(
                    width: 84,
                    decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), border: Border.all(color: fucsiaDark, width: 1.5)),
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                      const Icon(Icons.add_photo_alternate_outlined, color: fucsiaDark),
                      const SizedBox(height: 4),
                      Text('${_photos.length}/$_maxPhotos', style: const TextStyle(color: fucsiaDark, fontWeight: FontWeight.w700, fontSize: 12)),
                    ]),
                  ),
                ),
              ),
          ]),
        ),
        const SizedBox(height: 6),
        Text(_photos.length < 2 ? 'Sube hasta 6: de frente, de espalda, de cerca, puesta…' : 'Toca una foto para ponerla de portada.',
            style: const TextStyle(color: muted, fontSize: 12)),
        const SizedBox(height: 16),
        TextField(controller: _title, maxLength: 80, decoration: const InputDecoration(labelText: 'Nombre')),
        TextField(controller: _desc, maxLength: 1000, maxLines: 3, decoration: const InputDecoration(labelText: 'Descripción (opcional)')),
        TextField(
          controller: _collection,
          maxLength: 30,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(labelText: 'Pestaña en tu tienda (opcional)', hintText: 'Casacas, Polos, Joggers…', helperText: 'Agrupa tus productos en pestañas en la página de tu tienda'),
          onChanged: (_) => setState(() {}),
        ),
        if (widget.collections.isNotEmpty)
          Wrap(spacing: 6, children: [
            for (final c in widget.collections)
              ChoiceChip(label: Text(c), selected: _collection.text.trim() == c, onSelected: (_) => setState(() => _collection.text = c)),
          ]),
        const SizedBox(height: 8),
        if (_categories.isNotEmpty)
          DropdownButtonFormField<String?>(
            initialValue: _category,
            decoration: const InputDecoration(labelText: 'Categoría'),
            items: [const DropdownMenuItem(value: null, child: Text('Sin categoría')), for (final c in _categories) DropdownMenuItem(value: c['id'] as String, child: Text('${c['name']}'))],
            onChanged: (v) => setState(() => _category = v),
          ),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(child: TextField(controller: _price, inputFormatters: moneyInput, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Precio (S/)'))),
          if (labels.isEmpty && _branches.isEmpty) ...[
            const SizedBox(width: 12),
            Expanded(child: TextField(controller: _stock, inputFormatters: intInput, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Stock'))),
          ],
        ]),
        const SizedBox(height: 20),
        Text('Variantes', style: display(18)),
        const Text('¿Viene en varios colores, tallas o modelos? Cada combinación lleva su propio stock.', style: TextStyle(color: muted, fontSize: 13)),
        const SizedBox(height: 10),
        for (final g in _groups) _groupCard(g),
        if (_groups.length < 3)
          Wrap(spacing: 8, children: [
            for (final name in ['Color', 'Talla', 'Otra'])
              if (!_groups.any((g) => g.name.text == name))
                ActionChip(
                  avatar: const Icon(Icons.add_rounded, size: 18),
                  label: Text(name),
                  onPressed: () => setState(() => _groups.add(_Group(name == 'Otra' ? '' : name))),
                ),
          ]),
        if (_branches.isNotEmpty) ..._branchStockFields(labels),
        if (labels.isNotEmpty && _branches.isEmpty) ...[
          const SizedBox(height: 16),
          Row(children: [
            Expanded(child: Text('Stock por combinación', style: display(16))),
            Text('Total: $_total', style: const TextStyle(fontWeight: FontWeight.w700)),
          ]),
          const SizedBox(height: 4),
          for (final l in labels) _stockField(l, _stockOf(l)),
        ],
        SwitchListTile(contentPadding: EdgeInsets.zero, value: _active, onChanged: (v) => setState(() => _active = v), title: const Text('Visible en mi tienda')),
        errorLine(context),
        const SizedBox(height: 12),
        submit('Guardar', _save),
      ]),
    );
  }
}

/// Pedido visto por la tienda: revisar el comprobante, confirmar o rechazar, y marcar entregado.
class StoreOrderScreen extends StatefulWidget {
  const StoreOrderScreen({super.key, required this.order});
  final Json order;
  @override
  State<StoreOrderScreen> createState() => _StoreOrderScreenState();
}

class _StoreOrderScreenState extends State<StoreOrderScreen> with Busy {
  late Json _o = widget.order;

  Future<void> _act(String path, [Map<String, dynamic>? body]) => run(() async => _o = await api.request('POST', '/orders/${_o['id']}/$path', body: body) as Json);

  // Rechazar exige un motivo: el comprador lo ve y puede subir otro comprobante.
  Future<void> _reject() async {
    final reason = TextEditingController(text: 'No encontré el pago');
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text('Rechazar comprobante'),
          content: TextField(controller: reason, maxLength: 300, onChanged: (_) => set(() {}), decoration: const InputDecoration(labelText: 'Motivo (lo verá el comprador)')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
            FilledButton(onPressed: reason.text.trim().length < 3 ? null : () => Navigator.pop(c, true), child: const Text('Rechazar')),
          ],
        ),
      ),
    );
    if (ok == true) await _act('review', {'approve': false, 'reason': reason.text.trim()});
  }

  // Enviado: código de seguimiento opcional (agencia o motorizado).
  Future<void> _ship() async {
    if (_o['deliveryMethod'] == 'PICKUP') return _act('status', {'status': 'SHIPPED'});
    final code = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Marcar como enviado'),
        content: TextField(controller: code, maxLength: 80, decoration: const InputDecoration(labelText: 'Código de seguimiento (opcional)', hintText: 'Olva, Shalom…')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Enviado')),
        ],
      ),
    );
    if (ok == true) await _act('status', {'status': 'SHIPPED', if (code.text.trim().isNotEmpty) 'trackingCode': code.text.trim()});
  }

  @override
  Widget build(BuildContext context) {
    final o = _o, status = o['status'] as String;
    final attempt = ((o['paymentAttempts'] as List?) ?? const []).cast<Json>().firstOrNull;
    return Scaffold(
      appBar: AppBar(title: const Text('Pedido')),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        Row(children: [Text('@${(o['buyer'] as Json)['username']}', style: display(20)), const Spacer(), OrderChip(status: status)]),
        const SizedBox(height: 8),
        Row(children: [
          PayTag(method: o['paymentMethod'] as String?),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              paidStatuses.contains(status)
                  ? 'Pagado con ${payLabels[o['paymentMethod']] ?? 'Plin'}${paidAt(o) == null ? '' : ' · confirmado ${ago(paidAt(o))}'}'
                  : 'Paga con ${payLabels[o['paymentMethod']] ?? 'Plin'}',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ]),
        if (o['branch'] != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text('Sucursal ${(o['branch'] as Map)['name']}', style: const TextStyle(color: muted))),
        const SizedBox(height: 12),
        for (final i in (o['items'] as List).cast<Json>()) _row('${i['titleSnapshot']}${i['option'] != null ? ' · ${i['option']}' : ''}', soles(i['lineTotal'])),
        if (o['discount'] != '0') _row('Cupón', '− ${soles(o['discount'])}', color: green),
        const Divider(height: 20),
        if ((num.tryParse('${o['shippingFee'] ?? 0}') ?? 0) > 0) _row(deliveryLabels[o['deliveryMethod']] ?? 'Envío', soles(o['shippingFee'])),
        _row('Debe pagarte', soles(o['total']), big: true),
        deliveryInfo(o),
        orderSteps(o),
        if (attempt?['evidenceUrl'] != null) ...[
          const SizedBox(height: 16),
          const Text('Comprobante', style: TextStyle(fontWeight: FontWeight.w700)),
          if (attempt?['externalReference'] != null) Text('Operación: ${'${attempt!['externalReference']}'.split(':').last}', style: const TextStyle(color: muted)),
          const SizedBox(height: 8),
          ClipRRect(borderRadius: BorderRadius.circular(14), child: Image.network(attempt!['evidenceUrl'] as String, errorBuilder: (_, _, _) => const Text('No se pudo cargar la imagen'))),
          const SizedBox(height: 6),
          const Text('Confirma solo si el dinero ya está en tu cuenta. Una captura se puede falsificar.', style: TextStyle(color: muted, fontSize: 12)),
        ],
        errorLine(context),
        const SizedBox(height: 16),
        if (status == 'PAYMENT_UNDER_REVIEW') ...[
          submit('Confirmar pago recibido', () => _act('review', {'approve': true})),
          const SizedBox(height: 8),
          OutlinedButton(onPressed: loading ? null : _reject, child: const Text('No recibí el pago')),
        ],
        if (status == 'PAID') submit('Empezar a preparar', () => _act('status', {'status': 'PROCESSING'})),
        if (status == 'PROCESSING') submit(o['deliveryMethod'] == 'PICKUP' ? 'Listo para recoger' : 'Marcar como enviado', _ship),
        if (status == 'SHIPPED') submit('Marcar como entregado', () => _act('status', {'status': 'FULFILLED'})),
        if (status == 'PAID' || status == 'PROCESSING') ...[
          const SizedBox(height: 8),
          OutlinedButton(onPressed: loading ? null : () => _act('status', {'status': 'FULFILLED'}), child: const Text('Ya lo entregué')),
        ],
        if (status == 'PENDING_PAYMENT') OutlinedButton(onPressed: loading ? null : () => _act('cancel'), child: const Text('Cancelar pedido')),
      ]),
    );
  }
}

// ======================= Entrega =======================

/// Última dirección usada (para no escribirla otra vez).
Json? _lastAddress;

bool offersDelivery(Json store) => store['pickupAddress'] != null || store['deliveryFee'] != null || store['shippingFee'] != null;

const deliveryLabels = {'PICKUP': 'Recojo en tienda', 'DELIVERY': 'Delivery', 'SHIPPING': 'Envío a provincia'};

/// Departamento → provincia → [código, distrito]. Se pide una vez y queda para toda la sesión.
@visibleForTesting
Json? ubigeoTree;

/// Elegir cómo recibir el pedido. Devuelve {method, address?} y el costo, o null si se cancela.
class DeliveryScreen extends StatefulWidget {
  const DeliveryScreen({super.key, required this.store, required this.subtotal});
  final Json store;
  final Object? subtotal;
  @override
  State<DeliveryScreen> createState() => _DeliveryScreenState();
}

class _DeliveryScreenState extends State<DeliveryScreen> {
  late final Map<String, Object?> _fees = {
    if (widget.store['pickupAddress'] != null) 'PICKUP': '0',
    if (widget.store['deliveryFee'] != null) 'DELIVERY': widget.store['deliveryFee'],
    if (widget.store['shippingFee'] != null) 'SHIPPING': widget.store['shippingFee'],
  };
  late String _method = _fees.keys.first;
  final _name = TextEditingController(), _phone = TextEditingController(), _line = TextEditingController();
  final _ref = TextEditingController();
  String? _dep, _prov, _ubigeo;
  int? _agencyId;
  List<Json>? _agencies; // las 5 más cercanas al distrito elegido

  @override
  void initState() {
    super.initState();
    _fill(_lastAddress);
    if (_lastAddress == null) {
      // La dirección del último pedido con envío.
      api.request('GET', '/orders').then((r) {
        final a = (r as List).cast<Json>().map((o) => o['shippingAddress']).whereType<Map>().firstOrNull;
        if (a != null && mounted && _line.text.isEmpty) setState(() => _fill(a.cast<String, dynamic>()));
      }).catchError((_) {});
    }
    _loadPlaces();
  }

  Future<void> _loadPlaces() async {
    try {
      ubigeoTree ??= await api.request('GET', '/ubigeo') as Json;
      if (mounted) setState(() => _place(_ubigeo));
      await _loadAgencies();
    } catch (_) {
      if (mounted) setState(() => _error = 'No se pudo cargar la lista de distritos. Vuelve a entrar.');
    }
  }

  /// Las tres listas a partir del código del distrito.
  void _place(String? code) {
    for (final MapEntry(key: dep, value: provinces) in (ubigeoTree ?? {}).entries) {
      for (final MapEntry(key: prov, value: list) in (provinces as Map).entries) {
        if (!(list as List).any((d) => d[0] == code)) continue;
        _dep = dep;
        _prov = prov as String;
        _ubigeo = code;
      }
    }
  }

  Future<void> _loadAgencies() async {
    final code = _ubigeo;
    if (_method != 'SHIPPING' || code == null) return;
    try {
      final list = (await api.request('GET', '/agencies?ubigeo=$code') as List).cast<Json>();
      if (!mounted || code != _ubigeo) return;
      setState(() {
        _agencies = list;
        if (!list.any((a) => a['id'] == _agencyId)) _agencyId = null;
      });
    } catch (_) {
      if (mounted) setState(() => _error = 'No se pudieron cargar las agencias. Elige otra vez tu distrito.');
    }
  }

  void _fill(Json? a) {
    if (a == null) return;
    _name.text = '${a['name'] ?? ''}';
    _phone.text = '${a['phone'] ?? ''}';
    _line.text = '${a['line'] ?? ''}';
    _ubigeo = a['ubigeo'] as String?;
    _agencyId = a['agencyId'] as int?;
    _place(_ubigeo);
    _loadAgencies();
    _ref.text = '${a['reference'] ?? ''}';
  }

  bool get _needsAddress => _method != 'PICKUP';
  String get _cleanPhone => _phone.text.replaceAll(RegExp(r'[\s-]'), '');
  String? _error;

  /// Lo primero que falta, en palabras. null = todo listo.
  String? get _missing {
    if (!_needsAddress) return null;
    if (_name.text.trim().length < 2) return 'Escribe quién recibe el pedido';
    if (!RegExp(r'^\+?\d{9,15}$').hasMatch(_cleanPhone)) return 'Escribe un celular válido, por ejemplo 987 654 321';
    if (_line.text.trim().length < 5) return 'Escribe la dirección con calle y número';
    if (_ubigeo == null) return 'Elige departamento, provincia y distrito';
    if (_method == 'SHIPPING' && _agencyId == null) return 'Elige la agencia Shalom';
    return null;
  }

  void _done() {
    final missing = _missing;
    if (missing != null) return setState(() => _error = missing);
    final address = _needsAddress
        ? {
            'name': _name.text.trim(),
            'phone': _cleanPhone,
            'line': _line.text.trim(),
            'ubigeo': _ubigeo,
            if (_method == 'SHIPPING') 'agencyId': _agencyId,
            if (_ref.text.trim().isNotEmpty) 'reference': _ref.text.trim(),
          }
        : null;
    if (address != null) _lastAddress = address;
    Navigator.pop(context, {'method': _method, 'address': ?address});
  }

  Widget _pick(String label, String? value, Map<String, String> items, void Function(String?) set) => Padding(
        padding: const EdgeInsets.only(top: 10),
        child: DropdownButtonFormField<String>(
          key: ValueKey('$label $value ${items.length}'),
          initialValue: items.containsKey(value) ? value : null,
          isExpanded: true,
          menuMaxHeight: 360,
          decoration: InputDecoration(labelText: label, isDense: true),
          items: [for (final MapEntry(:key, :value) in items.entries) DropdownMenuItem(value: key, child: Text(value))],
          onChanged: (v) {
            setState(() {
              set(v);
              _error = null;
            });
            _loadAgencies();
          },
        ),
      );

  @override
  Widget build(BuildContext context) {
    final s = widget.store;
    final fee = num.parse('${_fees[_method]}');
    Widget field(TextEditingController c, String label, {TextInputType? type}) => Padding(
          padding: const EdgeInsets.only(top: 10),
          child: TextField(controller: c, keyboardType: type, onChanged: (_) => setState(() => _error = null), decoration: InputDecoration(labelText: label, isDense: true)),
        );
    return Scaffold(
      appBar: AppBar(title: const Text('¿Cómo lo recibes?')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        RadioGroup<String>(
          groupValue: _method,
          onChanged: (v) {
            setState(() {
              _method = v!;
              _error = null;
            });
            _loadAgencies();
          },
          child: Column(children: [
        for (final MapEntry(key: m, value: f) in _fees.entries)
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: RadioListTile<String>(
              value: m,
              title: Text(deliveryLabels[m]!, style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(switch (m) {
                'PICKUP' => 'Gratis · ${s['pickupAddress']}',
                'DELIVERY' => '${num.parse('$f') == 0 ? 'Gratis' : soles(f)}${s['deliveryArea'] == null ? '' : ' · ${s['deliveryArea']}'}',
                _ => '${num.parse('$f') == 0 ? 'Gratis' : soles(f)} · por agencia',
              }),
            ),
          ),
          ]),
        ),
        if (_needsAddress) ...[
          const SizedBox(height: 8),
          const Text('Dirección de entrega', style: TextStyle(fontWeight: FontWeight.w700)),
          field(_name, 'Quién recibe'),
          field(_phone, 'Celular', type: TextInputType.phone),
          field(_line, 'Dirección (calle, número, dpto.)'),
          _pick('Departamento', _dep, {for (final d in (ubigeoTree ?? {}).keys) d: d}, (v) {
            _dep = v;
            _prov = _ubigeo = null;
            _agencies = null;
          }),
          _pick('Provincia', _prov, {for (final p in ((ubigeoTree?[_dep] ?? {}) as Map).keys) p as String: p}, (v) {
            _prov = v;
            _ubigeo = null;
            _agencies = null;
          }),
          _pick('Distrito', _ubigeo, {for (final d in (ubigeoTree?[_dep]?[_prov] ?? []) as List) d[0] as String: d[1] as String}, (v) {
            _ubigeo = v;
            _agencies = null;
          }),
          field(_ref, 'Referencia (opcional)'),
          if (_method == 'SHIPPING') ...[
            const SizedBox(height: 14),
            const Text('Courier: Shalom · recoges en la agencia', style: TextStyle(fontWeight: FontWeight.w700)),
            if (_agencies == null)
              Padding(padding: const EdgeInsets.only(top: 6), child: Text(_ubigeo == null ? 'Elige tu distrito para ver las agencias cercanas.' : 'Buscando agencias…', style: const TextStyle(color: muted, fontSize: 13)))
            else
              RadioGroup<int>(
                groupValue: _agencyId,
                onChanged: (v) => setState(() {
                  _agencyId = v;
                  _error = null;
                }),
                child: Column(children: [
                  for (final a in _agencies!)
                    RadioListTile<int>(
                      contentPadding: EdgeInsets.zero,
                      value: a['id'] as int,
                      title: Text('${a['name']}'),
                      subtitle: Text('${a['sameDistrict'] == true ? 'En tu distrito' : 'A ${a['km']} km'} · ${a['address']}'),
                    ),
                ]),
              ),
          ],
          const SizedBox(height: 6),
          const Text('Solo la tienda verá tu dirección, para enviarte el pedido.', style: TextStyle(color: muted, fontSize: 12)),
        ],
        const Divider(height: 28),
        _row('Productos', soles(widget.subtotal)),
        _row(deliveryLabels[_method]!, fee == 0 ? 'Gratis' : soles(fee)),
        const SizedBox(height: 16),
        if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 12), child: Semantics(liveRegion: true, child: Text(_error!, style: const TextStyle(color: danger, fontWeight: FontWeight.w600)))),
        FilledButton(onPressed: _done, child: const Text('Continuar al pago')),
      ]),
    );
  }
}

/// Dirección, forma de entrega y seguimiento de un pedido.
Widget deliveryInfo(Json o) {
  final method = o['deliveryMethod'] as String?;
  if (method == null) return const SizedBox.shrink();
  final a = (o['shippingAddress'] as Map?)?.cast<String, dynamic>();
  final store = o['store'] as Json?;
  return Container(
    margin: const EdgeInsets.only(top: 12),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(color: line, borderRadius: BorderRadius.circular(12)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Icon(switch (method) { 'PICKUP' => Icons.storefront_outlined, 'DELIVERY' => Icons.delivery_dining_outlined, _ => Icons.local_shipping_outlined }, size: 18),
        const SizedBox(width: 6),
        Text(deliveryLabels[method]!, style: const TextStyle(fontWeight: FontWeight.w700)),
      ]),
      const SizedBox(height: 4),
      if (method == 'PICKUP' && store?['pickupAddress'] != null) Text('Recoge en: ${store!['pickupAddress']}', style: const TextStyle(fontSize: 13)),
      if (a != null)
        Text('${a['name']} · ${a['phone']}\n${a['line']}, ${a['district']}, ${a['city']}${a['reference'] == null ? '' : '\nRef.: ${a['reference']}'}${a['agency'] == null ? '' : '\nRecoge en agencia ${a['courier']}: ${a['agency']}'}',
            style: const TextStyle(fontSize: 13, height: 1.35)),
      if (o['trackingCode'] != null) Padding(padding: const EdgeInsets.only(top: 6), child: SelectableText('Seguimiento: ${o['trackingCode']}', style: const TextStyle(fontWeight: FontWeight.w600))),
    ]),
  );
}

/// Pasos del pedido una vez pagado.
Widget orderSteps(Json o) {
  final status = o['status'] as String;
  const flow = ['PAID', 'PROCESSING', 'SHIPPED', 'FULFILLED'];
  final at = flow.indexOf(status);
  if (at < 0) return const SizedBox.shrink();
  final labels = ['Pagado', 'Preparando', o['deliveryMethod'] == 'PICKUP' ? 'Listo para recoger' : 'En camino', 'Entregado'];
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Row(children: [
      for (var i = 0; i < flow.length; i++) ...[
        Expanded(
          child: Column(children: [
            Icon(i <= at ? Icons.check_circle_rounded : Icons.radio_button_unchecked, color: i <= at ? green : muted, size: 22),
            const SizedBox(height: 4),
            Text(labels[i], textAlign: TextAlign.center, style: TextStyle(fontSize: 11, color: i <= at ? ink : muted, fontWeight: i == at ? FontWeight.w700 : FontWeight.w400)),
          ]),
        ),
      ],
    ]),
  );
}

/// Calificar un producto entregado.
Future<bool> showReviewDialog(BuildContext context, Json item) async {
  var rating = 0;
  final comment = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => AlertDialog(
        title: Text('${item['titleSnapshot']}', maxLines: 2, overflow: TextOverflow.ellipsis),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            for (var i = 1; i <= 5; i++)
              IconButton(
                tooltip: '$i estrella${i == 1 ? '' : 's'}',
                icon: Icon(i <= rating ? Icons.star_rounded : Icons.star_border_rounded, size: 34, color: const Color(0xFFF5A524)),
                onPressed: () => set(() => rating = i),
              ),
          ]),
          TextField(controller: comment, maxLength: 500, maxLines: 3, decoration: const InputDecoration(labelText: '¿Qué te pareció? (opcional)')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
          FilledButton(onPressed: rating == 0 ? null : () => Navigator.pop(c, true), child: const Text('Publicar')),
        ],
      ),
    ),
  );
  if (ok != true || !context.mounted) return false;
  try {
    await api.request('POST', '/reviews', body: {'orderItemId': item['id'], 'rating': rating, if (comment.text.trim().isNotEmpty) 'comment': comment.text.trim()});
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('¡Gracias por tu reseña!')));
    return true;
  } catch (e) {
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorText(e))));
    return false;
  }
}

/// Reseñas de una tienda.
class StoreReviewsScreen extends StatefulWidget {
  const StoreReviewsScreen({super.key, required this.store});
  final Json store;
  @override
  State<StoreReviewsScreen> createState() => _StoreReviewsScreenState();
}

class _StoreReviewsScreenState extends State<StoreReviewsScreen> with Busy {
  List<Json> _items = [];

  @override
  void initState() {
    super.initState();
    run(() async => _items = ((await api.request('GET', '/stores/${widget.store['slug']}/reviews')) as List).cast<Json>());
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Reseñas')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          Row(children: [Text('${widget.store['name']}', style: display(20)), const Spacer(), Stars(rating: widget.store['rating'] as Json?, size: 16)]),
          errorLine(context),
          if (!loading && _items.isEmpty) const Padding(padding: EdgeInsets.all(32), child: Text('Todavía no hay reseñas', textAlign: TextAlign.center, style: TextStyle(color: muted))),
          for (final r in _items)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Avatar(user: r['buyer'] as Json, size: 36),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Text('@${(r['buyer'] as Json)['username']}', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                      const Spacer(),
                      for (var i = 1; i <= 5; i++) Icon(i <= (r['rating'] as int) ? Icons.star_rounded : Icons.star_border_rounded, size: 14, color: const Color(0xFFF5A524)),
                    ]),
                    Text('${(r['product'] as Json)['title']}', style: const TextStyle(color: muted, fontSize: 12)),
                    if (r['comment'] != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text('${r['comment']}')),
                  ]),
                ),
              ]),
            ),
        ]),
      );
}
