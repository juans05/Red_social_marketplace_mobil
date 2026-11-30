import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';
import 'api.dart';
import 'live.dart';
import 'main.dart' show Busy;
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
      'FULFILLED' => 'Tu pedido fue entregado',
      'CANCELLED' => 'Un pedido fue cancelado',
      _ => 'Tu pedido cambió de estado',
    };

const orderStatus = {
  'PENDING_PAYMENT': ('Falta pagar', Color(0xFFFFF1EC), ink),
  'PAYMENT_UNDER_REVIEW': ('En revisión', Color(0xFFFFF7E0), ink),
  'PAID': ('Pagado', greenBg, green),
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

String left(DateTime until) {
  final d = until.difference(DateTime.now());
  if (d.isNegative) return 'vencido';
  return d.inMinutes >= 1 ? '${d.inMinutes} min' : '${d.inSeconds} s';
}

Widget productImage(Json p, {double? w, double? h, double radius = 14}) {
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
          : Image.network(imgs.first as String, fit: BoxFit.cover, errorBuilder: (_, _, _) => noPhoto),
    ),
  );
}

Future<void> openWhatsApp(BuildContext context, String? number, String text) async {
  if (number == null || number.isEmpty) return;
  final n = number.replaceAll(RegExp(r'\D'), '');
  final uri = Uri.parse('https://wa.me/${n.length == 9 ? '51$n' : n}?text=${Uri.encodeComponent(text)}');
  if (!await launchUrl(uri, mode: LaunchMode.externalApplication) && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No se pudo abrir WhatsApp')));
  }
}

// ======================= Compras (Inicio) =======================

/// LIVEs de venta al aire y acceso a las tiendas.
class ShopHome extends StatefulWidget {
  const ShopHome({super.key});
  @override
  State<ShopHome> createState() => _ShopHomeState();
}

class _ShopHomeState extends State<ShopHome> with Busy {
  List<Json> _lives = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() => run(() async => _lives = ((await api.request('GET', '/lives?mode=COMMERCE')) as List).cast<Json>());

  @override
  Widget build(BuildContext context) => RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
          Text('Comprar en vivo', style: display(22)),
          const SizedBox(height: 4),
          const Text('Separa lo que te guste y paga todo junto al final.', style: TextStyle(color: muted)),
          errorLine(context),
          const SizedBox(height: 12),
          if (!loading && _lives.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text('Ahora no hay tiendas en vivo. Vuelve más tarde o sigue a tus tiendas para enterarte cuando empiecen.',
                    textAlign: TextAlign.center, style: TextStyle(color: muted)),
              ),
            ),
          for (final l in _lives) LiveCard(live: l),
        ]),
      );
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
    final order = await Navigator.of(context).push<Json>(MaterialPageRoute(
        builder: (_) => PaymentScreen(storeId: store['id'] as String, method: method, preview: g)));
    if (order != null) await _load();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Separados')),
        body: RefreshIndicator(
          onRefresh: _load,
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 24), children: [
            Text('Se guardan 30 minutos. Pagas a cada tienda directo por Yape o Plin.', style: const TextStyle(color: muted)),
            errorLine(context),
            if (loading && _groups.isEmpty) const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator())),
            if (!loading && _groups.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 48),
                child: Column(children: [
                  Icon(Icons.shopping_bag_outlined, size: 48, color: muted),
                  SizedBox(height: 12),
                  Text('No tienes nada separado', textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.w700)),
                  SizedBox(height: 4),
                  Text('En un LIVE de venta toca "Separar" y lo verás aquí.', textAlign: TextAlign.center, style: TextStyle(color: muted)),
                ]),
              ),
            for (final g in _groups) _group(g),
          ]),
        ),
      );

  Widget _group(Json g) {
    final store = g['store'] as Json, coupon = g['coupon'] as Json?;
    return Card(
      margin: const EdgeInsets.only(top: 14),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('${store['name']}', style: display(18)),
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
          const SizedBox(height: 12),
          if (store['yapeNumber'] != null) FilledButton(onPressed: loading ? null : () => _pay(g, 'YAPE'), child: const Text('Pagar con Yape')),
          if (store['plinNumber'] != null) ...[
            const SizedBox(height: 8),
            OutlinedButton(onPressed: loading ? null : () => _pay(g, 'PLIN'), child: const Text('Pagar con Plin')),
          ],
          if (store['yapeNumber'] == null && store['plinNumber'] == null)
            OutlinedButton.icon(
              icon: const Icon(Icons.chat, color: whatsapp),
              label: const Text('Coordinar el pago por WhatsApp'),
              onPressed: () => openWhatsApp(context, store['whatsappNumber'] as String?, 'Hola, separé productos en LIVEZA y quiero pagar.'),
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

/// Crea el pedido (una vez, con clave de idempotencia) y guía el pago fuera de LIVEZA:
/// copiar el número de la tienda, pagar en Yape/Plin y subir la captura.
class PaymentScreen extends StatefulWidget {
  const PaymentScreen({super.key, this.storeId, this.method, this.preview, this.orderId});
  final String? storeId, method, orderId;
  final Json? preview;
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
          : await api.request('POST', '/orders', body: {'storeId': widget.storeId, 'method': widget.method, 'idempotencyKey': _key}) as Json;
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
        appBar: AppBar(title: const Text('Pagar')),
        body: o == null
            ? Center(
                child: loading
                    ? const Column(mainAxisSize: MainAxisSize.min, children: [CircularProgressIndicator(), SizedBox(height: 12), Text('Preparando tu pedido…', style: TextStyle(color: muted))])
                    : Padding(padding: const EdgeInsets.all(24), child: errorLine(context)),
              )
            : o['status'] == 'PENDING_PAYMENT'
                ? _pay(o)
                : OrderDetail(order: o),
      ),
    );
  }

  Widget _pay(Json o) {
    final store = o['store'] as Json;
    final yape = o['paymentMethod'] == 'YAPE';
    final number = (yape ? store['yapeNumber'] : store['plinNumber']) as String? ?? '';
    final until = DateTime.tryParse('${o['reservationExpiresAt']}');
    return ListView(padding: const EdgeInsets.all(20), children: [
      Text('Paga ${soles(o['total'])} a ${store['name']}', style: display(24)),
      const SizedBox(height: 8),
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: line)),
        child: const Text(
          'El pago se hace fuera de LIVEZA, directo a la tienda. LIVEZA no recibe ni guarda tu dinero. '
          'La tienda confirma tu pedido cuando revisa tu comprobante.',
          style: TextStyle(fontSize: 13, color: muted, height: 1.4),
        ),
      ),
      const SizedBox(height: 20),
      Text('1. Copia el número de ${yape ? 'Yape' : 'Plin'}', style: const TextStyle(fontWeight: FontWeight.w700)),
      const SizedBox(height: 8),
      Card(
        child: ListTile(
          title: Text(number, style: display(22)),
          subtitle: Text('${store['name']}'),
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
      const SizedBox(height: 16),
      Text('2. Paga exactamente ${soles(o['total'])} en tu app de ${yape ? 'Yape' : 'Plin'}', style: const TextStyle(fontWeight: FontWeight.w700)),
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

/// Estado del pedido y coordinación con la tienda.
class OrderDetail extends StatelessWidget {
  const OrderDetail({super.key, required this.order});
  final Json order;
  @override
  Widget build(BuildContext context) {
    final o = order, store = o['store'] as Json, status = o['status'] as String;
    final (title, body) = switch (status) {
      'PAYMENT_UNDER_REVIEW' => ('Comprobante enviado', 'La tienda revisará tu pago y te avisaremos cuando lo confirme.'),
      'PAID' => ('¡Pago confirmado!', 'Coordina la entrega con la tienda por WhatsApp.'),
      'FULFILLED' => ('Pedido entregado', 'Gracias por comprar en LIVEZA.'),
      'CANCELLED' => ('Pedido cancelado', 'Los productos volvieron a la tienda.'),
      _ => ('Falta pagar', 'Sube el comprobante para que la tienda confirme tu pedido.'),
    };
    return ListView(padding: const EdgeInsets.all(20), children: [
      Icon(status == 'CANCELLED' ? Icons.cancel_outlined : Icons.check_circle, size: 56, color: status == 'CANCELLED' ? muted : green),
      const SizedBox(height: 12),
      Text(title, textAlign: TextAlign.center, style: display(24)),
      const SizedBox(height: 6),
      Text(body, textAlign: TextAlign.center, style: const TextStyle(color: muted)),
      const SizedBox(height: 20),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [Text('${store['name']}', style: display(17)), const Spacer(), OrderChip(status: status)]),
            const SizedBox(height: 8),
            for (final i in (o['items'] as List).cast<Json>())
              _row('${i['titleSnapshot']}${i['option'] != null ? ' · ${i['option']}' : ''}', soles(i['lineTotal'])),
            if (o['discount'] != '0') _row('Cupón', '− ${soles(o['discount'])}', color: green),
            const Divider(height: 20),
            _row('Total', soles(o['total']), big: true),
          ]),
        ),
      ),
      const SizedBox(height: 16),
      if (store['whatsappNumber'] != null && status != 'CANCELLED')
        FilledButton.icon(
          style: FilledButton.styleFrom(backgroundColor: whatsapp),
          icon: const Icon(Icons.chat),
          label: const Text('Escribir a la tienda'),
          onPressed: () => openWhatsApp(context, store['whatsappNumber'] as String, 'Hola, te escribo por mi pedido de LIVEZA (${(o['id'] as String).substring(0, 8)}).'),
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
        appBar: AppBar(title: const Text('Mis compras')),
        body: RefreshIndicator(
          onRefresh: _load,
          child: ListView(children: [
            errorLine(context),
            if (!loading && _orders.isEmpty) const Padding(padding: EdgeInsets.all(32), child: Text('Aún no compraste nada', textAlign: TextAlign.center, style: TextStyle(color: muted))),
            for (final o in _orders)
              ListTile(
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

// ======================= Separar (elegir talla) =======================

/// Hoja de producto con talla y botón Separar. Desde un LIVE pasa [liveId] para aplicar la oferta.
Future<bool> showHoldSheet(BuildContext context, Json product, {String? liveId, Json? offer}) async {
  final ok = await showModalBottomSheet<bool>(context: context, isScrollControlled: true, builder: (_) => _HoldSheet(product: product, liveId: liveId, offer: offer));
  return ok == true;
}

class _HoldSheet extends StatefulWidget {
  const _HoldSheet({required this.product, this.liveId, this.offer});
  final Json product;
  final String? liveId;
  final Json? offer;
  @override
  State<_HoldSheet> createState() => _HoldSheetState();
}

class _HoldSheetState extends State<_HoldSheet> with Busy {
  String? _option;

  Future<void> _hold() => run(() async {
        final nav = Navigator.of(context), messenger = ScaffoldMessenger.of(context);
        final body = {'productId': widget.product['id'], if (_option != null) 'option': _option};
        await api.request('POST', widget.liveId == null ? '/holds' : '/lives/${widget.liveId}/hold', body: body);
        refreshHolds();
        messenger.showSnackBar(const SnackBar(content: Text('Separado por 30 min. Lo pagas al final en Separados')));
        nav.pop(true);
      });

  @override
  Widget build(BuildContext context) {
    final p = widget.product, options = ((p['options'] as List?) ?? const []).cast<String>();
    final offer = widget.offer, stock = p['stock'] as int? ?? 0;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            productImage(p, w: 72, h: 90),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${p['title']}', style: display(18)),
                const SizedBox(height: 4),
                Row(children: [
                  Text(soles(offer?['offerPrice'] ?? p['price']), style: display(20)),
                  if (offer != null) ...[
                    const SizedBox(width: 8),
                    Text(soles(p['price']), style: const TextStyle(color: muted, decoration: TextDecoration.lineThrough)),
                  ],
                ]),
                Text(stock > 0 ? 'Quedan $stock' : 'Agotado', style: TextStyle(color: stock > 0 ? muted : danger, fontSize: 13)),
              ]),
            ),
          ]),
          if (options.isNotEmpty) ...[
            const SizedBox(height: 16),
            const Text('Talla', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, children: [
              for (final o in options) ChoiceChip(label: Text(o), selected: _option == o, onSelected: (_) => setState(() => _option = o)),
            ]),
          ],
          errorLine(context),
          const SizedBox(height: 16),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: coral, foregroundColor: ink),
            onPressed: loading || stock == 0 || (options.isNotEmpty && _option == null) ? null : _hold,
            child: loading ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Separar 30 min'),
          ),
          const SizedBox(height: 6),
          const Text('Nadie ve qué separaste. Pagas todo junto al final.', textAlign: TextAlign.center, style: TextStyle(color: muted, fontSize: 12)),
        ]),
      ),
    );
  }
}

// ======================= Tienda pública =======================

class StoreScreen extends StatefulWidget {
  const StoreScreen({super.key, required this.slug});
  final String slug;
  @override
  State<StoreScreen> createState() => _StoreScreenState();
}

class _StoreScreenState extends State<StoreScreen> with Busy {
  Json? _s;

  @override
  void initState() {
    super.initState();
    run(() async => _s = await api.request('GET', '/stores/${widget.slug}') as Json);
  }

  @override
  Widget build(BuildContext context) {
    final s = _s, products = ((s?['products'] as List?) ?? const []).cast<Json>();
    return Scaffold(
      appBar: AppBar(title: Text(s == null ? 'Tienda' : '${s['name']}')),
      body: s == null
          ? Center(child: loading ? const CircularProgressIndicator() : errorLine(context))
          : CustomScrollView(slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Row(children: [
                    Avatar(user: s['owner'] as Json, size: 48),
                    const SizedBox(width: 12),
                    Expanded(child: Text('${s['description'] ?? '@${(s['owner'] as Json)['username']}'}', style: const TextStyle(color: muted))),
                    if (s['whatsappNumber'] != null)
                      IconButton(tooltip: 'WhatsApp de la tienda', icon: const Icon(Icons.chat, color: whatsapp), onPressed: () => openWhatsApp(context, s['whatsappNumber'] as String, 'Hola, vi tu tienda en LIVEZA')),
                  ]),
                ),
              ),
              if (products.isEmpty) const SliverToBoxAdapter(child: Padding(padding: EdgeInsets.all(32), child: Text('Sin productos por ahora', textAlign: TextAlign.center, style: TextStyle(color: muted)))),
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                sliver: SliverGrid.count(
                  crossAxisCount: 2,
                  childAspectRatio: 0.62,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                  children: [
                    for (final p in products)
                      InkWell(
                        borderRadius: card,
                        onTap: () => showHoldSheet(context, p),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Expanded(child: productImage(p, w: double.infinity, radius: 20)),
                          const SizedBox(height: 8),
                          Text('${p['title']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                          Text(soles(p['price']), style: display(16)),
                        ]),
                      ),
                  ],
                ),
              ),
            ]),
    );
  }
}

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

  Future<void> _load() => run(() async {
        _store = await api.request('GET', '/stores/me') as Json?;
        if (_store != null) {
          final r = await Future.wait([api.request('GET', '/products/mine'), api.request('GET', '/orders/store')]);
          _products = (r[0] as List).cast<Json>();
          _orders = (r[1] as List).cast<Json>();
        }
        _loaded = true;
      });

  Future<void> _editStore() async {
    final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => StoreForm(store: _store)));
    if (saved == true) {
      // Abrir tienda agrega el rol de vendedor: se refresca la sesión.
      api.user.value = {...?api.user.value, ...await api.request('GET', '/auth/me') as Json};
      await _load();
    }
  }

  Future<void> _editProduct([Json? p]) async {
    final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => ProductForm(product: p)));
    if (saved == true) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final s = _store;
    final review = _orders.where((o) => o['status'] == 'PAYMENT_UNDER_REVIEW').length;
    return Scaffold(
      appBar: AppBar(title: Text(s == null ? 'Vender' : '${s['name']}'), actions: [
        if (s != null) IconButton(tooltip: 'Editar tienda', icon: const Icon(Icons.edit_outlined), onPressed: _editStore),
      ]),
      floatingActionButton: s == null
          ? null
          : FloatingActionButton.extended(
              backgroundColor: ink,
              foregroundColor: Colors.white,
              icon: const Icon(Icons.add),
              label: const Text('Producto'),
              onPressed: () => _editProduct(),
            ),
      body: !_loaded
          ? Center(child: loading ? const CircularProgressIndicator() : errorLine(context))
          : s == null
              ? ListView(padding: const EdgeInsets.all(24), children: [
                  Text('Vende en vivo', style: display(28)),
                  const SizedBox(height: 8),
                  const Text(
                    'Abre tu tienda, sube tus productos con tallas y precio, y véndelos en un LIVE. '
                    'Tus clientes separan por 30 minutos y te pagan directo a tu Yape o Plin.',
                    style: TextStyle(color: muted, height: 1.4),
                  ),
                  const SizedBox(height: 24),
                  FilledButton(onPressed: _editStore, child: const Text('Abrir mi tienda')),
                ])
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 96), children: [
                    errorLine(context),
                    if (s['verificationStatus'] != 'APPROVED')
                      Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(color: const Color(0xFFFFF7E0), borderRadius: BorderRadius.circular(14)),
                        child: Text(
                          s['verificationStatus'] == 'REJECTED'
                              ? 'Tu tienda no fue aprobada para vender en vivo. Escríbenos para revisarlo.'
                              : 'Estamos revisando tu tienda. Mientras tanto puedes subir productos y hacer LIVEs sociales.',
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.sensors),
                      label: const Text('Vender en vivo'),
                      onPressed: () => Navigator.of(context).push(MaterialPageRoute(fullscreenDialog: true, builder: (_) => const CreateScreen(commerce: true))),
                    ),
                    const SizedBox(height: 20),
                    Row(children: [
                      Text('Pedidos', style: display(20)),
                      const SizedBox(width: 8),
                      if (review > 0) Badge(label: Text('$review por revisar'), backgroundColor: coral, textColor: ink),
                    ]),
                    if (_orders.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Text('Aún no tienes pedidos', style: TextStyle(color: muted))),
                    for (final o in _orders.take(20))
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text('${(o['items'] as List).length} producto(s) · ${soles(o['total'])}', style: const TextStyle(fontWeight: FontWeight.w600)),
                        subtitle: Text('@${(o['buyer'] as Json)['username']}'),
                        trailing: OrderChip(status: o['status'] as String),
                        onTap: () async {
                          await Navigator.of(context).push(MaterialPageRoute(builder: (_) => StoreOrderScreen(order: o)));
                          _load();
                        },
                      ),
                    const SizedBox(height: 20),
                    Text('Productos', style: display(20)),
                    if (_products.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Text('Sube tu primer producto', style: TextStyle(color: muted))),
                    for (final p in _products)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: productImage(p, w: 48, h: 60, radius: 10),
                        title: Text('${p['title']}'),
                        subtitle: Text('${soles(p['price'])} · stock ${p['stock']}${(p['options'] as List).isEmpty ? '' : ' · ${(p['options'] as List).join(' ')}'}'),
                        trailing: p['status'] == 'ACTIVE' ? null : const Text('Oculto', style: TextStyle(color: muted)),
                        onTap: () => _editProduct(p),
                      ),
                  ]),
                ),
    );
  }
}

class StoreForm extends StatefulWidget {
  const StoreForm({super.key, this.store});
  final Json? store;
  @override
  State<StoreForm> createState() => _StoreFormState();
}

class _StoreFormState extends State<StoreForm> with Busy {
  late final _name = TextEditingController(text: '${widget.store?['name'] ?? ''}');
  late final _desc = TextEditingController(text: '${widget.store?['description'] ?? ''}');
  late final _yape = TextEditingController(text: '${widget.store?['yapeNumber'] ?? ''}');
  late final _plin = TextEditingController(text: '${widget.store?['plinNumber'] ?? ''}');
  late final _wa = TextEditingController(text: '${widget.store?['whatsappNumber'] ?? ''}');

  Future<void> _save() => run(() async {
        final nav = Navigator.of(context);
        String? v(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();
        await api.request('PUT', '/stores/me', body: {
          'name': _name.text.trim(),
          if (v(_desc) != null) 'description': v(_desc),
          if (v(_yape) != null) 'yapeNumber': v(_yape),
          if (v(_plin) != null) 'plinNumber': v(_plin),
          if (v(_wa) != null) 'whatsappNumber': v(_wa),
        });
        nav.pop(true);
      });

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.store == null ? 'Abrir tienda' : 'Editar tienda')),
        body: ListView(padding: const EdgeInsets.all(20), children: [
          TextField(controller: _name, maxLength: 60, decoration: const InputDecoration(labelText: 'Nombre de la tienda')),
          const SizedBox(height: 8),
          TextField(controller: _desc, maxLength: 300, maxLines: 2, decoration: const InputDecoration(labelText: 'Qué vendes (opcional)')),
          const SizedBox(height: 8),
          const Text('Cómo te pagan', style: TextStyle(fontWeight: FontWeight.w700)),
          const Text('El dinero va directo a tu cuenta. LIVEZA no cobra por ti.', style: TextStyle(color: muted, fontSize: 13)),
          const SizedBox(height: 12),
          TextField(controller: _yape, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'Celular de Yape')),
          const SizedBox(height: 12),
          TextField(controller: _plin, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'Celular de Plin (opcional)')),
          const SizedBox(height: 12),
          TextField(controller: _wa, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'WhatsApp para coordinar entregas')),
          errorLine(context),
          const SizedBox(height: 20),
          submit('Guardar', _save),
        ]),
      );
}

class ProductForm extends StatefulWidget {
  const ProductForm({super.key, this.product});
  final Json? product;
  @override
  State<ProductForm> createState() => _ProductFormState();
}

class _ProductFormState extends State<ProductForm> with Busy {
  late final _title = TextEditingController(text: '${widget.product?['title'] ?? ''}');
  late final _desc = TextEditingController(text: '${widget.product?['description'] ?? ''}');
  late final _price = TextEditingController(text: '${widget.product?['price'] ?? ''}');
  late final _stock = TextEditingController(text: '${widget.product?['stock'] ?? '1'}');
  late final _options = TextEditingController(text: ((widget.product?['options'] as List?) ?? const []).join(', '));
  late bool _active = widget.product == null || widget.product!['status'] == 'ACTIVE';
  List<XFile> _photos = [];

  Future<void> _save() => run(() async {
        final nav = Navigator.of(context);
        final ids = await Future.wait(_photos.map((f) => api.uploadMedia('product', f.path)));
        final body = {
          'title': _title.text.trim(),
          if (_desc.text.trim().isNotEmpty) 'description': _desc.text.trim(),
          'price': _price.text.trim().replaceAll(',', '.'),
          'stock': int.tryParse(_stock.text.trim()) ?? 0,
          'options': _options.text.split(RegExp(r'[,\s]+')).where((s) => s.isNotEmpty).toList(),
          'status': _active ? 'ACTIVE' : 'DRAFT',
          if (ids.isNotEmpty) 'imagePublicIds': ids,
        };
        final p = widget.product;
        await api.request(p == null ? 'POST' : 'PATCH', p == null ? '/products' : '/products/${p['id']}', body: body);
        nav.pop(true);
      });

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.product == null ? 'Nuevo producto' : 'Editar producto')),
        body: ListView(padding: const EdgeInsets.all(20), children: [
          OutlinedButton.icon(
            icon: const Icon(Icons.add_photo_alternate_outlined),
            label: Text(_photos.isEmpty ? (widget.product == null ? 'Agregar fotos' : 'Cambiar fotos') : '${_photos.length} foto(s) lista(s)'),
            onPressed: () async {
              final f = await ImagePicker().pickMultiImage(maxWidth: 1600, imageQuality: 85, limit: 6);
              if (f.isNotEmpty) setState(() => _photos = f.take(6).toList());
            },
          ),
          const SizedBox(height: 12),
          TextField(controller: _title, maxLength: 80, decoration: const InputDecoration(labelText: 'Nombre')),
          TextField(controller: _desc, maxLength: 1000, maxLines: 3, decoration: const InputDecoration(labelText: 'Descripción (opcional)')),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: TextField(controller: _price, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Precio (S/)'))),
            const SizedBox(width: 12),
            Expanded(child: TextField(controller: _stock, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Stock'))),
          ]),
          const SizedBox(height: 12),
          TextField(controller: _options, decoration: const InputDecoration(labelText: 'Tallas (opcional)', hintText: 'S, M, L')),
          SwitchListTile(contentPadding: EdgeInsets.zero, value: _active, onChanged: (v) => setState(() => _active = v), title: const Text('Visible en mi tienda')),
          errorLine(context),
          const SizedBox(height: 12),
          submit('Guardar', _save),
        ]),
      );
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

  @override
  Widget build(BuildContext context) {
    final o = _o, status = o['status'] as String;
    final attempt = ((o['paymentAttempts'] as List?) ?? const []).cast<Json>().firstOrNull;
    return Scaffold(
      appBar: AppBar(title: const Text('Pedido')),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        Row(children: [Text('@${(o['buyer'] as Json)['username']}', style: display(20)), const Spacer(), OrderChip(status: status)]),
        const SizedBox(height: 12),
        for (final i in (o['items'] as List).cast<Json>()) _row('${i['titleSnapshot']}${i['option'] != null ? ' · ${i['option']}' : ''}', soles(i['lineTotal'])),
        if (o['discount'] != '0') _row('Cupón del LIVE', '− ${soles(o['discount'])}', color: green),
        const Divider(height: 20),
        _row('Debe pagarte', soles(o['total']), big: true),
        _row('Medio', o['paymentMethod'] == 'YAPE' ? 'Yape' : 'Plin'),
        if (attempt?['evidenceUrl'] != null) ...[
          const SizedBox(height: 16),
          const Text('Comprobante', style: TextStyle(fontWeight: FontWeight.w700)),
          if (attempt?['externalReference'] != null) Text('Operación: ${'${attempt!['externalReference']}'.split(':').last}', style: const TextStyle(color: muted)),
          const SizedBox(height: 8),
          ClipRRect(borderRadius: BorderRadius.circular(14), child: Image.network(attempt!['evidenceUrl'] as String, errorBuilder: (_, _, _) => const Text('No se pudo cargar la imagen'))),
          const SizedBox(height: 6),
          const Text('Confirma solo si el dinero ya está en tu Yape/Plin. Una captura se puede falsificar.', style: TextStyle(color: muted, fontSize: 12)),
        ],
        errorLine(context),
        const SizedBox(height: 16),
        if (status == 'PAYMENT_UNDER_REVIEW') ...[
          submit('Confirmar pago recibido', () => _act('review', {'approve': true})),
          const SizedBox(height: 8),
          OutlinedButton(onPressed: loading ? null : () => _act('review', {'approve': false, 'reason': 'No encontré el pago'}), child: const Text('No recibí el pago')),
        ],
        if (status == 'PAID') submit('Marcar como entregado', () => _act('fulfill')),
        if (status == 'PENDING_PAYMENT') OutlinedButton(onPressed: loading ? null : () => _act('cancel'), child: const Text('Cancelar pedido')),
      ]),
    );
  }
}
