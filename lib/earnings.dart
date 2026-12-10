import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'api.dart';
import 'main.dart' show Busy;
import 'social.dart' show openLegal;
import 'theme.dart';

typedef Json = Map<String, dynamic>;

String _date(Object? iso) {
  final d = DateTime.tryParse('$iso')?.toLocal();
  return d == null ? '' : '${d.day}/${d.month}/${d.year}';
}

/// Mis ganancias: puntos de los regalos, cuánto se puede retirar y los retiros pedidos.
/// Reglas (Monedas y regalos §4): en soles, desde S/ 380, regalos 14 días en espera, a una cuenta a tu nombre.
class EarningsScreen extends StatefulWidget {
  const EarningsScreen({super.key});
  @override
  State<EarningsScreen> createState() => _EarningsScreenState();
}

class _EarningsScreenState extends State<EarningsScreen> with Busy {
  Json? _me;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() => run(() async => _me = await api.request('GET', '/payouts/me') as Json);

  Future<void> _account() async {
    final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => PayoutAccountScreen(me: _me!)));
    if (saved == true) _load();
  }

  Future<void> _withdraw() async {
    final m = _me!, a = m['account'] as Json;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Retirar ${soles(m['availableSoles'])}'),
        content: Text('Lo transferimos a tu cuenta ${a['bank']} terminada en ${a['accountLast4']}, a nombre de ${a['fullName']}, '
            'en 2 a 3 días hábiles después de revisarlo.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Retirar')),
        ],
      ),
    );
    if (ok != true) return;
    await run(() async => api.request('POST', '/payouts/me/withdrawals'));
    if (error == null) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Pedido enviado. Te avisaremos cuando esté pagado')));
      _load();
    }
  }

  Widget _amount(String label, Object? value, {String? hint, bool big = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: const TextStyle(color: muted)),
              if (hint != null) Text(hint, style: const TextStyle(color: muted, fontSize: 12)),
            ]),
          ),
          Text(soles(value), style: display(big ? 28 : 18)),
        ]),
      );

  Widget _withdrawal(Json w) {
    final (text, color) = switch (w['status']) {
      'PAID' => ('Pagado${w['operationNumber'] != null ? ' · Op. ${w['operationNumber']}' : ''}', const Color(0xFF1E8E3E)),
      'REJECTED' => ('Rechazado${w['note'] != null ? ': ${w['note']}' : ''} · los puntos volvieron a tu saldo', danger),
      _ => ('En revisión · se paga en 2 a 3 días hábiles', muted),
    };
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text('${soles(w['amount'])} · ${_date(w['createdAt'])}', style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text(text, style: TextStyle(color: color)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final m = _me;
    final account = m?['account'] as Json?;
    final withdrawals = ((m?['withdrawals'] as List?) ?? const []).cast<Json>();
    final open = withdrawals.any((w) => w['status'] == 'REQUESTED');
    final available = m?['available'] as int? ?? 0, minPoints = m?['minPoints'] as int? ?? 7600;
    final missing = ((minPoints - available).clamp(0, minPoints) * 5 / 100).toStringAsFixed(2);
    final readyAt = DateTime.tryParse('${account?['readyAt']}')?.toLocal();
    final waiting = readyAt != null && readyAt.isAfter(DateTime.now());
    return Scaffold(
      appBar: AppBar(title: const Text('Mis ganancias')),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 32), children: [
          if (loading && m == null) const LinearProgressIndicator(),
          errorLine(context),
          if (m != null) ...[
            _amount('Disponible para retirar', m['availableSoles'], hint: '${m['available']} puntos', big: true),
            if ((m['pending'] as int) > 0)
              _amount('En espera', m['pendingSoles'], hint: 'Cada regalo espera 14 días. Lo próximo se libera el ${_date(m['nextReleaseAt'])}'),
            const SizedBox(height: 12),
            if (open)
              const Text('Tienes un retiro en revisión.', style: TextStyle(color: muted))
            else if (available < minPoints)
              Text('El mínimo para retirar es S/ ${m['minSoles']}. Te faltan S/ $missing.', style: const TextStyle(color: muted))
            else if (waiting)
              Text('Por seguridad, podrás retirar desde el ${_date(readyAt.toIso8601String())} a las ${readyAt.hour}:${'${readyAt.minute}'.padLeft(2, '0')} '
                  '(48 h después de registrar o cambiar tu cuenta).', style: const TextStyle(color: muted)),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: loading || account == null || open || waiting || available < minPoints ? null : _withdraw,
              child: const Text('Retirar'),
            ),
            const Divider(height: 40),
            Text('Cuenta para cobrar', style: display(17)),
            const SizedBox(height: 6),
            if (account == null) ...[
              const Text('Registra una cuenta bancaria a tu nombre y una selfie con tu DNI para poder retirar.', style: TextStyle(color: muted)),
              const SizedBox(height: 8),
              OutlinedButton.icon(onPressed: _account, icon: const Icon(Icons.account_balance_outlined), label: const Text('Registrar mi cuenta bancaria')),
            ] else
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.account_balance_outlined),
                title: Text('${account['bank']} · CCI ****${account['accountLast4']}'),
                subtitle: Text('${account['fullName']} · DNI ****${account['dniLast4']}'),
                trailing: TextButton(onPressed: _account, child: const Text('Cambiar')),
              ),
            if (withdrawals.isNotEmpty) ...[
              const Divider(height: 40),
              Text('Mis retiros', style: display(17)),
              for (final w in withdrawals) _withdrawal(w),
            ],
            const SizedBox(height: 24),
            Text('Ganas el 50% de las monedas que te regalan (1 punto = S/ 0,05). Se paga siempre en soles. '
                'Lo que retiras es un ingreso tuyo: declararlo y pagar sus impuestos te corresponde.',
                style: const TextStyle(color: muted, fontSize: 12)),
            TextButton(onPressed: () => openLegal(context, 'monedas'), child: const Text('Reglas de monedas y regalos')),
          ],
        ]),
      ),
    );
  }
}

/// Cuenta bancaria a nombre propio + selfie con DNI (privada, solo la ve el equipo al pagar).
class PayoutAccountScreen extends StatefulWidget {
  const PayoutAccountScreen({super.key, required this.me});
  final Json me;
  @override
  State<PayoutAccountScreen> createState() => _PayoutAccountScreenState();
}

class _PayoutAccountScreenState extends State<PayoutAccountScreen> with Busy {
  late final _name = TextEditingController(text: (widget.me['account'] as Json?)?['fullName'] as String? ?? '');
  final _dni = TextEditingController(), _cci = TextEditingController(), _password = TextEditingController();
  late String? _bank = (widget.me['account'] as Json?)?['bank'] as String?;
  XFile? _selfie;
  bool _holder = false;
  bool get _first => widget.me['account'] == null;

  @override
  void dispose() {
    _name.dispose();
    _dni.dispose();
    _cci.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _takeSelfie() async {
    final f = await ImagePicker().pickImage(source: ImageSource.camera, preferredCameraDevice: CameraDevice.front, maxWidth: 1600, imageQuality: 85);
    if (f != null) setState(() => _selfie = f);
  }

  bool get _ready =>
      _name.text.trim().length >= 5 &&
      RegExp(r'^\d{8}$').hasMatch(_dni.text) &&
      _bank != null &&
      RegExp(r'^\d{20}$').hasMatch(_cci.text) &&
      _holder &&
      _password.text.isNotEmpty &&
      (!_first || _selfie != null);

  Future<void> _save() => run(() async {
        final nav = Navigator.of(context);
        final selfie = _selfie == null ? null : await api.uploadMedia('kyc', _selfie!.path);
        await api.request('PUT', '/payouts/me/account', body: {
          'fullName': _name.text.trim(),
          'dni': _dni.text,
          'bank': _bank,
          'accountNumber': _cci.text,
          'holder': _holder,
          'password': _password.text,
          'selfiePublicId': ?selfie,
        });
        nav.pop(true);
      });

  @override
  Widget build(BuildContext context) {
    final banks = ((widget.me['banks'] as List?) ?? const []).cast<String>();
    return Scaffold(
      appBar: AppBar(title: const Text('Cuenta para cobrar')),
      body: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 32), children: [
        const Text('Te pagamos en soles por transferencia. La cuenta debe estar a tu nombre, el mismo de tu DNI.', style: TextStyle(color: muted, height: 1.4)),
        const SizedBox(height: 16),
        TextField(controller: _name, onChanged: (_) => setState(() {}), textCapitalization: TextCapitalization.words, decoration: const InputDecoration(labelText: 'Nombre completo (como en tu DNI)')),
        const SizedBox(height: 12),
        TextField(
          controller: _dni,
          onChanged: (_) => setState(() {}),
          keyboardType: TextInputType.number,
          maxLength: 8,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: InputDecoration(labelText: 'DNI', helperText: _first ? null : 'Vuelve a escribirlo para confirmar el cambio'),
        ),
        const SizedBox(height: 4),
        DropdownButtonFormField<String>(
          initialValue: _bank,
          items: [for (final b in banks) DropdownMenuItem(value: b, child: Text(b))],
          onChanged: (b) => setState(() => _bank = b),
          decoration: const InputDecoration(labelText: 'Banco'),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _cci,
          onChanged: (_) => setState(() {}),
          keyboardType: TextInputType.number,
          maxLength: 20,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: const InputDecoration(labelText: 'Número de cuenta interbancario (CCI)', helperText: '20 dígitos. Lo ves en la app de tu banco, en el detalle de tu cuenta', helperMaxLines: 2),
        ),
        const SizedBox(height: 16),
        Text(_first ? 'Selfie con tu DNI' : 'Selfie con tu DNI (nueva si cambias el nombre o el DNI)', style: display(16)),
        const Text('Sostén tu DNI junto a tu cara. Es privada: solo la ve el equipo de Ventigo al pagarte.', style: TextStyle(color: muted, fontSize: 13)),
        const SizedBox(height: 8),
        Row(children: [
          if (_selfie != null) ...[
            ClipRRect(borderRadius: BorderRadius.circular(12), child: Image.file(File(_selfie!.path), width: 72, height: 96, fit: BoxFit.cover, cacheWidth: 144)),
            const SizedBox(width: 12),
          ],
          OutlinedButton.icon(onPressed: loading ? null : _takeSelfie, icon: const Icon(Icons.photo_camera_front_outlined), label: Text(_selfie == null ? 'Tomar selfie' : 'Tomar otra')),
        ]),
        CheckboxListTile(
          value: _holder,
          onChanged: (v) => setState(() => _holder = v ?? false),
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: const Text('La cuenta está a mi nombre'),
        ),
        TextField(
          controller: _password,
          onChanged: (_) => setState(() {}),
          obscureText: true,
          autofillHints: const [AutofillHints.password],
          decoration: const InputDecoration(labelText: 'Tu contraseña de Ventigo', helperText: 'Para que nadie más cambie a dónde te pagamos. Podrás retirar 48 h después', helperMaxLines: 2),
        ),
        errorLine(context),
        const SizedBox(height: 8),
        submit('Guardar', _ready ? _save : null),
      ]),
    );
  }
}

/// Solo admin: retiros pedidos. Se paga a mano por transferencia y se anota el número de operación.
class AdminWithdrawalsScreen extends StatefulWidget {
  const AdminWithdrawalsScreen({super.key});
  @override
  State<AdminWithdrawalsScreen> createState() => _AdminWithdrawalsScreenState();
}

class _AdminWithdrawalsScreenState extends State<AdminWithdrawalsScreen> with Busy {
  List<Json> _list = [];
  String _status = 'REQUESTED';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() => run(() async => _list = ((await api.request('GET', '/admin/withdrawals?status=$_status')) as List).cast<Json>());

  Future<void> _resolve(Json w, bool pay) async {
    final c = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, set) => AlertDialog(
          title: Text(pay ? 'Marcar pagado ${soles(w['amount'])}' : 'Rechazar retiro'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (pay) Text('Primero transfiere ${soles(w['amount'])} a ${w['bank']} CCI ${w['accountNumber']} (${w['fullName']}). Luego anota la operación.'),
            TextField(
              controller: c,
              onChanged: (_) => set(() {}),
              maxLength: pay ? 40 : 300,
              decoration: InputDecoration(labelText: pay ? 'Número de operación' : 'Motivo (lo verá la persona)'),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancelar')),
            FilledButton(onPressed: c.text.trim().length >= (pay ? 3 : 5) ? () => Navigator.pop(d, c.text.trim()) : null, child: Text(pay ? 'Pagado' : 'Rechazar')),
          ],
        ),
      ),
    );
    if (text == null) return;
    await run(() async => api.request('POST', '/admin/withdrawals/${w['id']}/${pay ? 'pay' : 'reject'}', body: pay ? {'operationNumber': text} : {'reason': text}));
    _load();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Retiros')),
        body: RefreshIndicator(
          onRefresh: _load,
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
            SegmentedButton<String>(
              segments: const [ButtonSegment(value: 'REQUESTED', label: Text('Por pagar')), ButtonSegment(value: 'PAID', label: Text('Pagados')), ButtonSegment(value: 'REJECTED', label: Text('Rechazados'))],
              selected: {_status},
              onSelectionChanged: (s) {
                setState(() => _status = s.first);
                _load();
              },
            ),
            if (loading) const LinearProgressIndicator(),
            errorLine(context),
            if (!loading && _list.isEmpty) const Padding(padding: EdgeInsets.all(32), child: Text('No hay retiros', textAlign: TextAlign.center, style: TextStyle(color: muted))),
            for (final w in _list) _card(w),
          ]),
        ),
      );

  Widget _card(Json w) {
    final u = w['user'] as Json, g = w['gifts'] as Json;
    final payable = DateTime.tryParse('${w['payableFrom']}')?.isBefore(DateTime.now()) ?? true;
    final days = DateTime.now().difference(DateTime.parse('${u['createdAt']}')).inDays;
    return Card(
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text('${soles(w['amount'])}${w['final'] == true ? ' · retiro final' : ''}', style: display(20))),
            Text(_date(w['createdAt']), style: const TextStyle(color: muted)),
          ]),
          Text('@${u['username']} · cuenta de $days días${u['status'] == 'DELETED' ? ' · eliminada' : ''}', style: const TextStyle(color: muted)),
          const SizedBox(height: 6),
          SelectableText('${w['fullName']} · DNI ${w['dni']}\n${w['bank']} · CCI ${w['accountNumber']}'),
          const SizedBox(height: 6),
          // Señal de fraude: casi todo de una sola persona (p. ej. tarjeta robada → cómplice → retiro).
          Text('Regalos de ${g['senders']} persona(s); la que más regaló aportó el ${g['topSenderPercent']}%',
              style: TextStyle(color: (g['topSenderPercent'] as int) >= 70 ? danger : muted, fontWeight: FontWeight.w600)),
          if ((w['sameBankOrDni'] as List?)?.isNotEmpty ?? false)
            Text('Mismo CCI o DNI que cobra para: ${(w['sameBankOrDni'] as List).map((u) => '@$u').join(', ')}', style: const TextStyle(color: danger, fontWeight: FontWeight.w600)),
          if (!payable) Text('En espera hasta el ${_date(w['payableFrom'])}', style: const TextStyle(color: danger)),
          if (w['operationNumber'] != null) Text('Op. ${w['operationNumber']}'),
          if (w['note'] != null) Text('Motivo: ${w['note']}'),
          if (_status == 'REQUESTED') ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: Semantics(
                button: true,
                label: 'Ver selfie con DNI',
                child: InkWell(
                  onTap: () => showDialog<void>(
                    context: context,
                    builder: (c) => Dialog(
                      child: InteractiveViewer(child: Image.network('$apiUrl/admin/withdrawals/${w['id']}/selfie', headers: {'Authorization': 'Bearer ${api.accessToken ?? ''}'})),
                    ),
                  ),
                  child: const Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Text('Ver selfie con DNI', style: TextStyle(decoration: TextDecoration.underline))),
                ),
              ),
            ),
            Row(children: [
              Expanded(child: OutlinedButton(onPressed: loading ? null : () => _resolve(w, false), child: const Text('Rechazar'))),
              const SizedBox(width: 8),
              Expanded(child: FilledButton(onPressed: loading || !payable ? null : () => _resolve(w, true), child: const Text('Marcar pagado'))),
            ]),
          ],
        ]),
      ),
    );
  }
}
