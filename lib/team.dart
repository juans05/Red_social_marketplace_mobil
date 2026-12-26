import 'package:flutter/material.dart';

import 'api.dart';
import 'main.dart' show Busy;
import 'theme.dart';

typedef Json = Map<String, dynamic>;

const adminPerms = {
  'PRODUCTS': 'Productos, precios y stock',
  'DISCOUNTS': 'Descuentos y cupones',
  'ORDERS': 'Pedidos y envíos',
  'PAYMENTS': 'Configurar cobros',
  'MONEY': 'Retirar y devolver dinero',
  'TEAM_LIVE': 'Configurar a quien hace el LIVE',
  'LIVE': 'Hacer LIVE él mismo',
};
const livePerms = {
  'SHOWCASE': 'Poner productos en vitrina',
  'OFFERS': 'Lanzar ofertas relámpago',
  'TRIVIA': 'Hacer trivias con premio',
  'YAPA': 'Dar yapa',
};
const roleLabel = {'OWNER': 'Dueña', 'ADMIN': 'Administrador', 'PRESENTER': 'Presentador'};

/// Lo mismo que decide el servidor (store-access.ts): la app solo oculta lo que no se puede hacer.
bool storeCan(Json? access, String p) {
  final role = access?['role'], perms = (access?['permissions'] as List?) ?? const [];
  if (role == 'OWNER') return true;
  if (role == 'ADMIN') return perms.contains(p) || (livePerms.containsKey(p) && perms.contains('LIVE'));
  return p == 'LIVE' || (livePerms.containsKey(p) && perms.contains(p));
}

Widget roleTag(String role) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(color: line, borderRadius: BorderRadius.circular(6)),
      child: Text(roleLabel[role] ?? role, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: ink)),
    );

Widget _logo(Json s) => ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: SizedBox.square(
        dimension: 40,
        child: s['logoUrl'] != null ? netImage('${s['logoUrl']}', decodeWidth: 40, fit: BoxFit.cover) : const ColoredBox(color: line, child: Icon(Icons.storefront_outlined, color: muted)),
      ),
    );

/// «Mis tiendas»: elegir con qué tienda trabajar, aceptar invitaciones o abrir otra.
/// Devuelve 'changed' si cambió la tienda elegida y 'create' si quiere abrir otra.
Future<String?> showStoreSwitcher(BuildContext context, {String? current}) => showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      builder: (_) => _StoreSwitcher(current: current),
    );

class _StoreSwitcher extends StatefulWidget {
  const _StoreSwitcher({this.current});
  final String? current;
  @override
  State<_StoreSwitcher> createState() => _StoreSwitcherState();
}

class _StoreSwitcherState extends State<_StoreSwitcher> with Busy {
  Json? _mine;
  String? _acting; // invitación que se está aceptando o rechazando

  @override
  void initState() {
    super.initState();
    run(() async => _mine = await api.request('GET', '/stores/mine') as Json);
  }

  Future<void> _pick(String id) async {
    final nav = Navigator.of(context);
    await api.selectStore(id);
    nav.pop('changed');
  }

  Future<void> _answer(String storeId, bool accept) async {
    setState(() => _acting = storeId);
    await run(() async {
      _mine = await api.request('POST', '/stores/$storeId/team/${accept ? 'accept' : 'decline'}') as Json;
      if (accept) api.user.value = {...?api.user.value, ...await api.request('GET', '/auth/me') as Json}; // ahora vende: rol nuevo
    });
    if (mounted) setState(() => _acting = null);
  }

  @override
  Widget build(BuildContext context) {
    final own = ((_mine?['own'] as List?) ?? []).cast<Json>(), member = ((_mine?['member'] as List?) ?? []).cast<Json>();
    final current = widget.current;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 16, 16, 20), children: [
          Text('Mis tiendas', style: display(20)),
          errorLine(context),
          if (_mine == null && loading) const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
          if (own.isNotEmpty) const _Section('Tuyas'),
          for (final s in own)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: _logo(s),
              title: Text('${s['name']}', style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text(s['verificationStatus'] == 'APPROVED' ? 'Verificada' : 'Sin verificar'),
              trailing: s['id'] == current ? const Icon(Icons.check_rounded, color: ink) : null,
              onTap: () => _pick(s['id'] as String),
            ),
          if (member.isNotEmpty) const _Section('Ayudas a llevar'),
          for (final m in member)
            Builder(builder: (_) {
              final s = m['store'] as Json, pending = m['acceptedAt'] == null, busy = _acting == s['id'];
              return ListTile(
                contentPadding: EdgeInsets.zero,
                leading: _logo(s),
                title: Text('${s['name']}', style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Row(children: [
                  Flexible(child: Text('de @${(s['owner'] as Json)['username']} · ', overflow: TextOverflow.ellipsis)),
                  roleTag('${m['role']}'),
                ]),
                trailing: pending
                    ? busy
                        ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                        : Row(mainAxisSize: MainAxisSize.min, children: [
                            TextButton(onPressed: () => _answer(s['id'] as String, false), child: const Text('Rechazar')),
                            FilledButton(onPressed: () => _answer(s['id'] as String, true), child: const Text('Aceptar')),
                          ])
                    : s['id'] == current
                        ? const Icon(Icons.check_rounded, color: ink)
                        : null,
                onTap: pending ? null : () => _pick(s['id'] as String),
              );
            }),
          if (_mine != null && own.length < ((_mine!['maxOwn'] as int?) ?? 5))
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: OutlinedButton.icon(onPressed: () => Navigator.pop(context, 'create'), icon: const Icon(Icons.add_rounded), label: Text(own.isEmpty ? 'Abrir mi tienda' : 'Crear otra tienda')),
            ),
        ]),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 14, bottom: 2),
        child: Text(text.toUpperCase(), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: muted, letterSpacing: 0.5)),
      );
}

/// Equipo de la tienda en tres niveles: dueña, administradores y quienes hacen el LIVE.
class TeamScreen extends StatefulWidget {
  const TeamScreen({super.key, required this.storeName});
  final String storeName;
  @override
  State<TeamScreen> createState() => _TeamScreenState();
}

class _TeamScreenState extends State<TeamScreen> with Busy {
  Json? _team;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() => run(() async => _team = await api.request('GET', '/stores/me/team') as Json);

  Json get _me => (_team?['me'] as Json?) ?? const {};
  bool get _owner => _me['role'] == 'OWNER';
  bool _canEdit(Json m) => _owner || (m['role'] == 'PRESENTER' && storeCan({'role': _me['role'], 'permissions': _me['perms']}, 'TEAM_LIVE'));

  Future<void> _open([Json? m]) async {
    final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => MemberForm(member: m, me: _me, branches: ((_team?['branches'] as List?) ?? const []).cast<Json>())));
    if (saved == true) await _load();
  }

  Widget _person(Json m) {
    final u = m['user'] as Json, pending = m['acceptedAt'] == null;
    final by = (m['configuredBy'] as Json?)?['username'];
    final scope = m['role'] == 'PRESENTER'
        ? [for (final p in (m['permissions'] as List)) livePerms[p]].whereType<String>().join(' · ')
        : '${(m['permissions'] as List).length} permisos';
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Avatar(user: u, size: 40),
      title: Row(children: [Flexible(child: Text('@${u['username']}', overflow: TextOverflow.ellipsis)), const SizedBox(width: 6), roleTag('${m['role']}')]),
      subtitle: Text(pending ? 'Invitación enviada · falta que acepte' : '${scope.isEmpty ? 'Sin permisos' : scope}${by != null ? ' · lo configura @$by' : ''}'),
      trailing: _canEdit(m) ? const Icon(Icons.chevron_right_rounded) : null,
      onTap: _canEdit(m) ? () => _open(m) : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final members = ((_team?['members'] as List?) ?? []).cast<Json>();
    final owner = _team?['owner'] as Json?;
    return Scaffold(
      appBar: AppBar(title: Text('Equipo de ${widget.storeName}')),
      floatingActionButton: _team == null
          ? null
          : FloatingActionButton.extended(backgroundColor: ink, foregroundColor: Colors.white, onPressed: () => _open(), icon: const Icon(Icons.person_add_alt_1), label: const Text('Agregar al equipo')),
      body: _team == null
          ? Center(child: loading ? const CircularProgressIndicator() : errorLine(context))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 96), children: [
                const Text('Cada uno configura al de abajo: la dueña a los administradores, y la dueña o un administrador a quien hace el LIVE.',
                    style: TextStyle(color: muted, fontSize: 13)),
                errorLine(context),
                const _Section('Dueña'),
                if (owner != null)
                  ListTile(contentPadding: EdgeInsets.zero, leading: Avatar(user: owner, size: 40), title: Text('@${owner['username']}'), subtitle: const Text('Puede todo')),
                const _Section('Administradores'),
                for (final m in members.where((m) => m['role'] == 'ADMIN')) _person(m),
                if (!members.any((m) => m['role'] == 'ADMIN')) const Text('Todavía no hay administradores', style: TextStyle(color: muted)),
                const _Section('Hacen los LIVE'),
                for (final m in members.where((m) => m['role'] == 'PRESENTER')) _person(m),
                if (!members.any((m) => m['role'] == 'PRESENTER')) const Text('Todavía no hay presentadores', style: TextStyle(color: muted)),
              ]),
            ),
    );
  }
}

/// Invitar o cambiar a alguien del equipo. Solo se pueden marcar los permisos que tiene quien configura.
class MemberForm extends StatefulWidget {
  const MemberForm({super.key, this.member, required this.me, this.branches = const []});
  final Json? member, me;
  /// Sucursales que puede repartir quien configura.
  final List<Json> branches;
  @override
  State<MemberForm> createState() => _MemberFormState();
}

class _MemberFormState extends State<MemberForm> with Busy {
  final _username = TextEditingController();
  late String _role = '${widget.member?['role'] ?? (_owner ? 'ADMIN' : 'PRESENTER')}';
  late final Set<String> _perms = {...((widget.member?['permissions'] as List?) ?? const []).cast<String>()};
  late final Set<String> _branches = {...((widget.member?['branchIds'] as List?) ?? const []).cast<String>()};
  late int? _maxOffer = widget.member?['maxOfferPercent'] as int?, _maxPrize = widget.member?['maxPrizePercent'] as int?;

  Json get _me => widget.me ?? const {};
  bool get _owner => _me['role'] == 'OWNER';
  bool get _isNew => widget.member == null;
  bool _mayGrant(String p) => storeCan({'role': _me['role'], 'permissions': _me['perms']}, p);
  int get _myOffer => (_me['maxOfferPercent'] as int?) ?? 100;
  int get _myPrize => (_me['maxPrizePercent'] as int?) ?? 100;

  Future<void> _save() => run(() async {
        final nav = Navigator.of(context);
        final body = {
          'role': _role,
          'permissions': _perms.where((p) => (_role == 'ADMIN' ? adminPerms : livePerms).containsKey(p)).toList(),
          if (widget.branches.isNotEmpty) 'branchIds': _branches.toList(),
          if (_role == 'PRESENTER') ...{'maxOfferPercent': _maxOffer, 'maxPrizePercent': _maxPrize},
        };
        if (_isNew) {
          await api.request('POST', '/stores/me/team', body: {...body, 'username': _username.text.trim()});
        } else {
          await api.request('PATCH', '/stores/me/team/${widget.member!['id']}', body: body);
        }
        nav.pop(true);
      });

  Future<void> _remove() async {
    final u = (widget.member!['user'] as Json)['username'];
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('¿Quitar a @$u del equipo?'),
        content: const Text('Deja de ver esta tienda. Si configuraba a quienes hacen el LIVE, pasan a tu cargo.'),
        actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')), FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Quitar'))],
      ),
    );
    if (ok != true || !mounted) return;
    await run(() async {
      final nav = Navigator.of(context);
      await api.request('DELETE', '/stores/me/team/${widget.member!['id']}');
      nav.pop(true);
    });
  }

  Widget _limit(String label, List<int> values, int max, int? value, void Function(int?) set) => Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final v in values.where((v) => v <= max)) ChoiceChip(label: Text('$v %'), selected: value == v, onSelected: (_) => setState(() => set(v))),
          ]),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final perms = _role == 'ADMIN' ? adminPerms : livePerms;
    final u = widget.member?['user'] as Json?;
    return Scaffold(
      appBar: AppBar(title: Text(_isNew ? 'Nuevo integrante' : '@${u?['username']}')),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        if (_isNew)
          TextField(controller: _username, autocorrect: false, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Usuario', prefixText: '@', helperText: 'Tiene que aceptar la invitación desde «Mi tienda»')),
        const SizedBox(height: 16),
        const Text('Rol', style: TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        Wrap(spacing: 8, children: [
          if (_owner) ChoiceChip(label: const Text('Administrador'), selected: _role == 'ADMIN', onSelected: (_) => setState(() => _role = 'ADMIN')),
          ChoiceChip(label: const Text('Presentador (hace LIVE)'), selected: _role == 'PRESENTER', onSelected: _owner ? (_) => setState(() => _role = 'PRESENTER') : null),
        ]),
        const SizedBox(height: 16),
        if (widget.branches.isNotEmpty) ...[
          const Text('Qué sucursales lleva', style: TextStyle(fontWeight: FontWeight.w700)),
          Text(_branches.isEmpty ? 'Todas. Toca las que quieras para que lleve solo esas.' : 'Solo ve y vende lo de las marcadas.', style: const TextStyle(color: muted, fontSize: 13)),
          const SizedBox(height: 6),
          Wrap(spacing: 8, children: [
            for (final b in widget.branches)
              FilterChip(label: Text('${b['name']}'), selected: _branches.contains(b['id']), onSelected: (v) => setState(() => v ? _branches.add(b['id'] as String) : _branches.remove(b['id']))),
          ]),
          const SizedBox(height: 16),
        ],
        Text(_role == 'ADMIN' ? 'Qué puede hacer' : 'En el LIVE puede', style: const TextStyle(fontWeight: FontWeight.w700)),
        for (final e in perms.entries)
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: _perms.contains(e.key),
            title: Text(e.value),
            subtitle: e.key == 'MONEY' ? const Text('Solo si tú se lo das') : (!_mayGrant(e.key) ? const Text('No lo puedes dar: tú no lo tienes') : null),
            onChanged: _mayGrant(e.key) ? (v) => setState(() => v == true ? _perms.add(e.key) : _perms.remove(e.key)) : null,
          ),
        if (_role == 'PRESENTER' && _perms.contains('OFFERS'))
          _limit('Descuento máximo de la oferta', const [10, 20, 30, 50, 70], _myOffer, _maxOffer, (v) => _maxOffer = v),
        if (_role == 'PRESENTER' && _perms.contains('TRIVIA'))
          _limit('Premio máximo de la trivia', const [5, 10, 15, 20, 30, 50], _myPrize, _maxPrize, (v) => _maxPrize = v),
        Container(
          margin: const EdgeInsets.only(top: 16),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: line, borderRadius: BorderRadius.circular(12)),
          child: Text(_role == 'ADMIN' ? 'Solo la dueña nombra administradores. Lo puedes quitar cuando quieras.' : 'Nadie puede dar un permiso que no tiene, ni un tope mayor al suyo.',
              style: const TextStyle(fontSize: 13)),
        ),
        errorLine(context),
        const SizedBox(height: 16),
        submit(_isNew ? 'Enviar invitación' : 'Guardar', _isNew && _username.text.trim().isEmpty ? null : _save),
        if (!_isNew) TextButton(onPressed: loading ? null : _remove, child: const Text('Quitar del equipo', style: TextStyle(color: danger))),
      ]),
    );
  }
}
