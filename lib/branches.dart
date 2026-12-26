import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'api.dart';
import 'main.dart' show Busy;
import 'team.dart' show storeCan;
import 'theme.dart';

typedef Json = Map<String, dynamic>;

const payLabels = {'YAPE': 'Yape', 'PLIN': 'Plin', 'TRANSFER': 'Transferencia'};

/// Grupo de la Bolsa con el nombre de quien cobra: «Moda Ana · Miraflores».
String collectorName(Json g) => [(g['store'] as Map)['name'], (g['branch'] as Map?)?['name']].nonNulls.join(' · ');

/// Cómo se le puede pagar a ese grupo.
List<String> methodsOf(Json g) {
  final store = g['store'] as Map;
  return (g['methods'] as List?)?.cast<String>() ?? [if (store['yapeNumber'] != null) 'YAPE', if (store['plinNumber'] != null) 'PLIN'];
}

/// A dónde se paga un pedido: número (o cuenta) y a nombre de quién está.
({String number, String name}) destinationOf(Json o) {
  final store = o['store'] as Map, to = (o['payTo'] as Map?) ?? store;
  final (number, name) = switch (o['paymentMethod']) {
    'TRANSFER' => (to['bankAccount'], [to['bankName'], to['bankHolder']].nonNulls.join(' · ')),
    'PLIN' => (to['plinNumber'], to['plinName']),
    _ => (to['yapeNumber'], to['yapeName']),
  };
  return (number: '${number ?? ''}', name: '${name ?? store['name']}');
}

/// Quién vende un producto del LIVE. Con una sola tienda sin sucursales no hace falta decirlo.
String? sellerLabel(Json p, int sellers) {
  final s = p['seller'] as Map?;
  if (s == null || (sellers < 2 && s['branchName'] == null)) return null;
  return [s['storeName'], s['branchName']].nonNulls.join(' · ');
}

/// Precio en el LIVE: el mejor entre la oferta relámpago y el descuento de la sucursal.
Object? livePrice(Json p, Json? offer) {
  final prices = [?offer?['offerPrice'], ?p['salePrice'], p['price']];
  return prices.reduce((a, b) => (num.tryParse('$b') ?? 0) < (num.tryParse('$a') ?? 0) ? b : a);
}

String? _v(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();
String? _phone(TextEditingController c) => _v(c)?.replaceAll(RegExp(r'[^\d+]'), '');
String? _money(TextEditingController c) => _v(c)?.replaceAll(',', '.').replaceAll(RegExp(r'[^\d.]'), '');

Widget _title(String text, [String? sub]) => Padding(
      padding: const EdgeInsets.only(top: 20, bottom: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(text, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
        if (sub != null) Text(sub, style: const TextStyle(color: muted, fontSize: 13)),
      ]),
    );

Widget _field(TextEditingController c, String label, {String? hint, int? max, TextInputType? type}) => Padding(
      padding: const EdgeInsets.only(top: 8),
      child: TextField(controller: c, maxLength: max, keyboardType: type, decoration: InputDecoration(labelText: label, hintText: hint, counterText: '', isDense: true)),
    );

/// Yape, Plin y cuenta bancaria, cada uno con el nombre de su titular.
class PayFields {
  PayFields(Json? from) : _c = {for (final k in _keys) k: TextEditingController(text: '${from?[k] ?? ''}')};
  static const _keys = ['yapeNumber', 'yapeName', 'plinNumber', 'plinName', 'bankName', 'bankAccount', 'bankHolder'];
  final Map<String, TextEditingController> _c;

  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
  }

  Map<String, String?> body() => {
        for (final k in _keys)
          k: switch (k) { 'yapeNumber' || 'plinNumber' => _phone(_c[k]!), 'bankAccount' => _v(_c[k]!)?.replaceAll(RegExp(r'\D'), ''), _ => _v(_c[k]!) },
      };

  List<Widget> fields() => [
        _field(_c['yapeNumber']!, 'Celular de Yape', type: TextInputType.phone),
        _field(_c['yapeName']!, 'Yape a nombre de', hint: 'Como sale en la app de Yape', max: 80),
        const SizedBox(height: 8),
        _field(_c['plinNumber']!, 'Celular de Plin (opcional)', type: TextInputType.phone),
        _field(_c['plinName']!, 'Plin a nombre de', max: 80),
        const SizedBox(height: 8),
        _field(_c['bankName']!, 'Banco (opcional)', hint: 'BCP, Interbank, BBVA…', max: 40),
        _field(_c['bankAccount']!, 'Número de cuenta o CCI', type: TextInputType.number),
        _field(_c['bankHolder']!, 'Titular de la cuenta', max: 80),
      ];
}

// ======================= Pagos =======================

/// Un solo cobro para toda la empresa o uno por sucursal, y a dónde paga la gente.
class PaymentsScreen extends StatefulWidget {
  const PaymentsScreen({super.key, required this.access});
  final Json? access;
  @override
  State<PaymentsScreen> createState() => _PaymentsScreenState();
}

class _PaymentsScreenState extends State<PaymentsScreen> with Busy {
  Json? _data;
  PayFields? _pay;
  bool _perBranch = false;

  @override
  void initState() {
    super.initState();
    run(_load);
  }

  @override
  void dispose() {
    _pay?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final d = await api.request('GET', '/stores/me/branches') as Json;
    if (!mounted) return;
    _data = d;
    _perBranch = d['branchPayments'] == true;
    _pay ??= PayFields(d['payments'] as Json?);
  }

  Future<void> _save() => run(() async {
        final nav = Navigator.of(context);
        await api.request('PUT', '/stores/me/payments', body: {'branchPayments': _perBranch, ..._pay!.body()});
        nav.pop(true);
      });

  Future<void> _open(Json b) async {
    final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => BranchForm(branch: b, access: widget.access, ownPayments: true)));
    if (saved == true) await run(_load);
  }

  @override
  Widget build(BuildContext context) {
    final d = _data, branches = ((d?['branches'] as List?) ?? const []).cast<Json>();
    return Scaffold(
      appBar: AppBar(title: const Text('Pagos')),
      body: d == null
          ? Center(child: loading ? const CircularProgressIndicator() : errorLine(context))
          : ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 24), children: [
              const Text('El dinero va directo a tu cuenta. Ventigo no cobra por ti.', style: TextStyle(color: muted, fontSize: 13)),
              if (branches.isNotEmpty) ...[
                _title('Quién cobra'),
                RadioGroup<bool>(
                  groupValue: _perBranch,
                  onChanged: (v) => setState(() => _perBranch = v!),
                  child: const Column(children: [
                    RadioListTile<bool>(contentPadding: EdgeInsets.zero, value: false, title: Text('Un solo cobro para toda la empresa')),
                    RadioListTile<bool>(contentPadding: EdgeInsets.zero, value: true, title: Text('Cada sucursal cobra lo suyo'), subtitle: Text('Quien compra en dos sucursales paga dos veces, una a cada una')),
                  ]),
                ),
              ],
              if (_perBranch && branches.isNotEmpty) ...[
                _title('Cobro de cada sucursal', 'Toca una para poner su Yape, Plin o cuenta. Sin cobro, no puede vender.'),
                for (final b in branches)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('${b['name']}', style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: _ready([b['yapeNumber'], b['plinNumber'], b['bankAccount']].any((x) => x != null)),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => _open(b),
                  ),
              ] else ...[
                _title('A dónde te pagan', 'Quien compra compara el nombre antes de pagar: escríbelo igual que en tu banco.'),
                ..._pay!.fields(),
              ],
              errorLine(context),
              const SizedBox(height: 20),
              submit('Guardar', _save),
            ]),
    );
  }
}

Widget _ready(bool ok) => Text(ok ? 'Cobro listo' : 'Falta configurar su cobro', style: TextStyle(color: ok ? green : danger, fontSize: 13, fontWeight: FontWeight.w600));

// ======================= Sucursales =======================

class BranchesScreen extends StatefulWidget {
  const BranchesScreen({super.key, required this.access});
  final Json? access;
  @override
  State<BranchesScreen> createState() => _BranchesScreenState();
}

class _BranchesScreenState extends State<BranchesScreen> with Busy {
  Json? _data;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() => run(() async => _data = await api.request('GET', '/stores/me/branches') as Json);

  Future<void> _open([Json? b]) async {
    final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => BranchForm(branch: b, access: widget.access, ownPayments: _data!['branchPayments'] == true)));
    if (saved == true) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final d = _data, branches = ((d?['branches'] as List?) ?? const []).cast<Json>();
    return Scaffold(
      appBar: AppBar(title: const Text('Sucursales')),
      floatingActionButton: d?['canCreate'] != true
          ? null
          : FloatingActionButton.extended(backgroundColor: ink, foregroundColor: Colors.white, onPressed: () => _open(), icon: const Icon(Icons.add_rounded), label: const Text('Agregar sucursal')),
      body: d == null
          ? Center(child: loading ? const CircularProgressIndicator() : errorLine(context))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 96), children: [
                const Text('Cada sucursal tiene su stock, su entrega y sus descuentos. También puede cobrar por separado.', style: TextStyle(color: muted, fontSize: 13)),
                errorLine(context),
                if (branches.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 40),
                    child: Text('Aún no tienes sucursales.\nSi vendes desde un solo lugar, no las necesitas.\n\nLa primera que agregues se queda con todo tu stock de ahora.', textAlign: TextAlign.center, style: TextStyle(color: muted, height: 1.4)),
                  ),
                for (final b in branches)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.storefront_outlined),
                    title: Text('${b['name']}', style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      if (b['pickupAddress'] != null) Text('${b['pickupAddress']}', maxLines: 1, overflow: TextOverflow.ellipsis),
                      if ((b['discountPercent'] as int? ?? 0) > 0) Text('−${b['discountPercent']} % ${daysText((b['discountDays'] as List).cast<int>())}'),
                      _ready(b['ready'] == true),
                    ]),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => _open(b),
                  ),
              ]),
            ),
    );
  }
}

const _days = ['Lun', 'Mar', 'Mié', 'Jue', 'Vie', 'Sáb', 'Dom'];
String daysText(List<int> days) => days.isEmpty || days.length == 7 ? 'todos los días' : ([...days]..sort()).map((d) => _days[d]).join(', ');

class BranchForm extends StatefulWidget {
  const BranchForm({super.key, this.branch, required this.access, required this.ownPayments});
  final Json? branch, access;
  /// La empresa eligió que cada sucursal cobre lo suyo.
  final bool ownPayments;
  @override
  State<BranchForm> createState() => _BranchFormState();
}

class _BranchFormState extends State<BranchForm> with Busy {
  late final Json _b = widget.branch ?? const {};
  TextEditingController _t(String k) => TextEditingController(text: '${_b[k] ?? ''}');
  late final _name = _t('name'), _wa = _t('whatsappNumber'), _hours = _t('hours'), _pickup = _t('pickupAddress');
  late final _deliveryFee = _t('deliveryFee'), _deliveryArea = _t('deliveryArea'), _shippingFee = _t('shippingFee');
  late final _code = _t('couponCode'), _amount = _t('couponAmount'), _min = _t('couponMin');
  late final _pay = PayFields(_b);
  late bool _offersDelivery = _b['deliveryFee'] != null, _offersShipping = _b['shippingFee'] != null;
  late int _percent = _b['discountPercent'] as int? ?? 0;
  late final Set<int> _sale = {...((_b['discountDays'] as List?) ?? const []).cast<int>()};

  bool get _isNew => widget.branch == null;
  bool get _owner => widget.access?['role'] == 'OWNER';
  bool get _canPay => widget.ownPayments && storeCan(widget.access, 'PAYMENTS');
  bool get _canDiscount => storeCan(widget.access, 'DISCOUNTS');

  @override
  void dispose() {
    for (final c in [_name, _wa, _hours, _pickup, _deliveryFee, _deliveryArea, _shippingFee, _code, _amount, _min]) {
      c.dispose();
    }
    _pay.dispose();
    super.dispose();
  }

  Future<void> _save() => run(() async {
        final nav = Navigator.of(context);
        await api.request(_isNew ? 'POST' : 'PATCH', _isNew ? '/stores/me/branches' : '/stores/me/branches/${_b['id']}', body: {
          'name': _name.text.trim(),
          'whatsappNumber': _phone(_wa),
          'hours': _v(_hours),
          'pickupAddress': _v(_pickup),
          'deliveryFee': _offersDelivery ? (_money(_deliveryFee) ?? '0') : null,
          'deliveryArea': _offersDelivery ? _v(_deliveryArea) : null,
          'shippingFee': _offersShipping ? (_money(_shippingFee) ?? '0') : null,
          // Solo lo que esta persona puede cambiar: el servidor rechaza el resto.
          if (_canDiscount) ...{
            'discountPercent': _percent,
            'discountDays': _sale.toList(),
            'couponCode': _v(_code),
            'couponAmount': _v(_code) == null ? null : _money(_amount),
            'couponMin': _v(_code) == null ? null : _money(_min),
          },
          if (_canPay) ..._pay.body(),
        });
        nav.pop(true);
      });

  Future<void> _close() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('¿Cerrar ${_b['name']}?'),
        content: const Text('Su stock pasa a tu sucursal más antigua. Los pedidos que ya tiene siguen igual. Si es la única, tu tienda vuelve a funcionar sin sucursales.'),
        actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')), FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Cerrar sucursal'))],
      ),
    );
    if (ok != true || !mounted) return;
    await run(() async {
      final nav = Navigator.of(context);
      await api.request('DELETE', '/stores/me/branches/${_b['id']}');
      nav.pop(true);
    });
  }

  @override
  Widget build(BuildContext context) {
    const money = TextInputType.numberWithOptions(decimal: true);
    return Scaffold(
      appBar: AppBar(title: Text(_isNew ? 'Nueva sucursal' : '${_b['name']}')),
      body: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 24), children: [
        TextField(controller: _name, maxLength: 60, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Nombre', hintText: 'Miraflores, Gamarra…', counterText: '')),
        _field(_wa, 'WhatsApp de la sucursal (opcional)', type: TextInputType.phone),
        _field(_hours, 'Horario (opcional)', hint: 'Lun a sáb, 10 a. m. a 8 p. m.', max: 80),
        _title('Entregas', 'Si no pones ninguna, valen las de tu empresa.'),
        _field(_pickup, 'Dirección de recojo (opcional)', max: 200),
        SwitchListTile(contentPadding: EdgeInsets.zero, value: _offersDelivery, onChanged: (v) => setState(() => _offersDelivery = v), title: const Text('Delivery')),
        if (_offersDelivery)
          Row(children: [
            Expanded(child: _field(_deliveryFee, 'Costo (S/)', hint: '0 = gratis', type: money)),
            const SizedBox(width: 12),
            Expanded(flex: 2, child: _field(_deliveryArea, 'Zona', hint: 'Miraflores y Surco', max: 120)),
          ]),
        SwitchListTile(contentPadding: EdgeInsets.zero, value: _offersShipping, onChanged: (v) => setState(() => _offersShipping = v), title: const Text('Envío a provincia (agencia)')),
        if (_offersShipping) _field(_shippingFee, 'Costo del envío (S/)', hint: '0 = gratis', type: money),
        if (_canPay) ...[_title('Cobro de esta sucursal', 'A nombre de quién está: quien compra lo compara antes de pagar.'), ..._pay.fields()],
        if (_canDiscount) ...[
          _title('Descuento por día', 'A todo lo de esta sucursal. Si hay oferta relámpago, vale el mejor de los dos.'),
          Wrap(spacing: 8, runSpacing: 4, children: [
            for (final p in {0, 5, 10, 15, 20, 30, 50, _percent}.toList()..sort()) ChoiceChip(label: Text(p == 0 ? 'Sin descuento' : '−$p %'), selected: _percent == p, onSelected: (_) => setState(() => _percent = p)),
          ]),
          if (_percent > 0) ...[
            const SizedBox(height: 8),
            Text('Vale ${daysText(_sale.toList())}', style: const TextStyle(color: muted, fontSize: 13)),
            Wrap(spacing: 6, children: [
              for (var i = 0; i < 7; i++) FilterChip(label: Text(_days[i]), selected: _sale.contains(i), onSelected: (v) => setState(() => v ? _sale.add(i) : _sale.remove(i))),
            ]),
          ],
          _title('Cupón con código (opcional)', 'Quien compra lo escribe en su Bolsa. Vale para todos hasta que lo borres.'),
          TextField(
            controller: _code,
            textCapitalization: TextCapitalization.characters,
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp('[A-Za-z0-9]')), LengthLimitingTextInputFormatter(20)],
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(labelText: 'Código', hintText: 'MIRA10', isDense: true),
          ),
          if (_v(_code) != null)
            Row(children: [
              Expanded(child: _field(_amount, 'Descuenta (S/)', type: money)),
              const SizedBox(width: 12),
              Expanded(child: _field(_min, 'Compra mínima (S/)', hint: 'Opcional', type: money)),
            ]),
        ],
        errorLine(context),
        const SizedBox(height: 20),
        submit(_isNew ? 'Agregar sucursal' : 'Guardar', _name.text.trim().length < 2 ? null : _save),
        if (!_isNew && _owner) TextButton(onPressed: loading ? null : _close, child: const Text('Cerrar esta sucursal', style: TextStyle(color: danger))),
      ]),
    );
  }
}

// ======================= ¿Quién vende en este LIVE? =======================

String sellerKey(Json s) => '${s['branchId'] ?? s['storeId']}';
String sellerName(Json s) => [s['storeName'], s['branchName']].nonNulls.join(' · ');

/// Lo que se manda al servidor, en el orden en que se eligieron.
List<Json> sellerRefs(List<Json> rows, List<String> keys) => [
      for (final k in keys)
        for (final s in rows)
          if (sellerKey(s) == k) {'storeId': s['storeId'], if (s['branchId'] != null) 'branchId': s['branchId']},
    ];

/// Elegir una o varias tiendas y sucursales. Devuelve sus claves en orden, o null si se cancela.
Future<List<String>?> pickSellers(BuildContext context, List<Json> rows, List<String> chosen) {
  final picked = [...chosen];
  return showModalBottomSheet<List<String>>(
    context: context,
    backgroundColor: Colors.white,
    isScrollControlled: true,
    builder: (c) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(c).height * 0.8),
        child: StatefulBuilder(
          builder: (c, set) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(padding: const EdgeInsets.fromLTRB(20, 16, 20, 4), child: Text('¿Quién vende en este LIVE?', style: display(20))),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 20),
              child: Text('Puedes elegir varias. Cada una cobra y entrega lo suyo. Los minutos los pone la primera que elijas.', style: TextStyle(color: muted, fontSize: 13)),
            ),
            Flexible(
              child: ListView(shrinkWrap: true, children: [
                for (final s in rows)
                  CheckboxListTile(
                    value: picked.contains(sellerKey(s)),
                    title: Text(sellerName(s), style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text('${s['missing'] ?? (picked.firstOrNull == sellerKey(s) ? 'Pone los minutos' : s['own'] == true ? 'Tuya' : 'La presentas')}',
                        style: TextStyle(color: s['missing'] != null ? danger : muted)),
                    onChanged: s['missing'] != null && !picked.contains(sellerKey(s)) ? null : (v) => set(() => v == true ? picked.add(sellerKey(s)) : picked.remove(sellerKey(s))),
                  ),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: FilledButton(onPressed: picked.isEmpty ? null : () => Navigator.pop(c, picked), child: Text(picked.length > 1 ? 'Venden ${picked.length}' : 'Listo')),
            ),
          ]),
        ),
      ),
    ),
  );
}
