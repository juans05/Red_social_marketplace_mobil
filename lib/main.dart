import 'dart:async';
import 'package:flutter/material.dart';
import 'api.dart';
import 'push.dart';
import 'social.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await api.restore();
  } catch (_) {}
  // Sin cuenta, una acción que la necesita (seguir, comentar, separar…) responde 401: se ofrece crearla.
  api.onAccountRequired = () {
    final c = navigatorKey.currentContext;
    if (c != null) requireAccount(c);
  };
  runApp(const MainApp());
  unawaited(Push.init());
}

final navigatorKey = GlobalKey<NavigatorState>();

bool _asking = false;

/// Hoja "Crea tu cuenta para …". Al terminar, la persona vuelve a donde estaba.
Future<void> requireAccount(BuildContext context, [String why = 'para continuar']) async {
  if (_asking) return;
  _asking = true;
  try {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Crea tu cuenta $why', style: display(22)),
            const SizedBox(height: 6),
            const Text('Es gratis y toma menos de un minuto. Al terminar vuelves aquí.', style: TextStyle(color: muted)),
            const SizedBox(height: 18),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: fucsia, foregroundColor: ink),
              onPressed: () {
                Navigator.pop(c);
                openAuth(context, register: true);
              },
              child: const Text('Crear cuenta'),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () {
                Navigator.pop(c);
                openAuth(context);
              },
              child: const Text('Ya tengo cuenta'),
            ),
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('Ahora no')),
          ]),
        ),
      ),
    );
  } finally {
    _asking = false;
  }
}

/// Registro o ingreso encima de lo que se estaba mirando.
void openAuth(BuildContext context, {bool register = false}) =>
    Navigator.of(context).push(MaterialPageRoute(fullscreenDialog: true, builder: (_) => AuthScreen(register: register)));

class MainApp extends StatelessWidget {
  const MainApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Tapza',
        navigatorKey: navigatorKey,
        theme: buildTheme(Brightness.light),
        // Enlace tapza://open/u/<usuario> (QR o enlace compartido): abre ese perfil.
        onGenerateRoute: (s) => s.name != null && s.name!.startsWith('/u/') && s.name!.length > 3
            ? MaterialPageRoute(builder: (_) => ProfileScreen(username: Uri.decodeComponent(s.name!.substring(3))))
            : null,
        home: ValueListenableBuilder(
          valueListenable: api.user,
          builder: (_, user, _) => switch (user) {
            null => ValueListenableBuilder(
                valueListenable: api.adult,
                builder: (_, ok, _) => ok ? const Shell(key: ValueKey('guest'), user: null) : const AgeGateScreen()),
            {'emailVerifiedAt': null} => VerifyEmailScreen(email: '${user['email']}'),
            _ => Shell(key: ValueKey(user['id']), user: user),
          },
        ),
      );
}

/// Envoltorio común: deshabilita mientras carga, muestra el error y deja el resto a la pantalla.
mixin Busy<T extends StatefulWidget> on State<T> {
  bool loading = false;
  String? error;

  Future<void> run(Future<void> Function() action) async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => error = errorText(e));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Widget errorLine(BuildContext context) => error == null
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error), semanticsLabel: 'Error: $error'),
        );

  Widget submit(String label, VoidCallback? onPressed) => FilledButton(
        onPressed: loading ? null : onPressed,
        child: loading
            ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2))
            : Text(label),
      );
}

const _codeField = InputDecoration(labelText: 'Código de 6 dígitos', counterText: '');

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key, this.register = false});
  final bool register;
  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> with Busy {
  final _email = TextEditingController();
  final _pass = TextEditingController();
  final _name = TextEditingController();
  final _username = TextEditingController();
  final _otp = TextEditingController();
  final _birth = TextEditingController();
  late bool _register = widget.register;
  bool _terms = false, _needOtp = false;

  Future<void> _submit() => run(() async {
        final email = _email.text.trim();
        if (_register) {
          final u = _username.text.trim(), birth = isoDate(_birth.text);
          if (birth == null) throw ApiException(0, 'Escribe tu fecha de nacimiento como DD/MM/AAAA');
          await api.register(
              email: email, password: _pass.text, fullName: _name.text.trim(), birthDate: birth, username: u.isEmpty ? null : u);
          unawaited(api.confirmAdult());
        } else {
          try {
            await api.login(email, _pass.text, otp: _needOtp ? _otp.text.trim() : null);
          } on ApiException catch (e) {
            if (e.code == 'MFA_REQUIRED') setState(() => _needOtp = true);
            rethrow;
          }
        }
        if (!mounted) return;
        // Cuenta nueva: verifica el correo encima de lo que miraba y luego vuelve ahí.
        final nav = Navigator.of(context);
        api.user.value?['emailVerifiedAt'] == null ? nav.pushReplacement(MaterialPageRoute(builder: (_) => VerifyEmailScreen(email: email, pop: true))) : nav.pop();
      });

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(),
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: AutofillGroup(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const Center(child: TapzaMark(size: 72)),
                const SizedBox(height: 8),
                Text('tapza', textAlign: TextAlign.center, style: display(44, weight: FontWeight.w800)),
                const Text('Videos, comunidades y compras en vivo', textAlign: TextAlign.center, style: TextStyle(color: muted)),
                const SizedBox(height: 24),
                if (_register) ...[
                  TextField(controller: _name, decoration: const InputDecoration(labelText: 'Nombre completo')),
                  const SizedBox(height: 12),
                  TextField(controller: _username, decoration: const InputDecoration(labelText: 'Usuario (opcional)')),
                  const SizedBox(height: 12),
                  TextField(
                      controller: _birth,
                      keyboardType: TextInputType.datetime,
                      autofillHints: const [AutofillHints.birthday],
                      decoration: const InputDecoration(
                          labelText: 'Fecha de nacimiento', hintText: 'DD/MM/AAAA', helperText: 'Tapza es solo para mayores de 18')),
                  const SizedBox(height: 12),
                ],
                TextField(
                    controller: _email,
                    keyboardType: TextInputType.emailAddress,
                    autofillHints: const [AutofillHints.email],
                    decoration: const InputDecoration(labelText: 'Correo')),
                const SizedBox(height: 12),
                TextField(
                    controller: _pass,
                    obscureText: true,
                    autofillHints: [_register ? AutofillHints.newPassword : AutofillHints.password],
                    decoration: InputDecoration(
                        labelText: 'Contraseña',
                        helperText: _register ? 'Mínimo 8, con mayúscula, minúscula y número o símbolo' : null),
                    onSubmitted: (_) => _submit()),
                if (_needOtp && !_register) ...[
                  const SizedBox(height: 12),
                  TextField(
                      controller: _otp,
                      keyboardType: TextInputType.number,
                      maxLength: 6,
                      autofocus: true,
                      autofillHints: const [AutofillHints.oneTimeCode],
                      decoration: _codeField.copyWith(labelText: 'Código de tu app autenticadora')),
                ],
                if (_register)
                  CheckboxListTile(
                    value: _terms,
                    onChanged: (v) => setState(() => _terms = v ?? false),
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: const Text('Acepto los Términos y la Política de privacidad'),
                  ),
                if (_register)
                  Wrap(spacing: 4, children: [
                    TextButton(onPressed: () => openLegal(context, 'terminos'), child: const Text('Leer Términos')),
                    TextButton(onPressed: () => openLegal(context, 'privacidad'), child: const Text('Leer Privacidad')),
                  ]),
                errorLine(context),
                const SizedBox(height: 24),
                submit(_register ? 'Crear cuenta' : 'Ingresar', _register && !_terms ? null : _submit),
                if (!_register)
                  TextButton(
                      onPressed: loading
                          ? null
                          : () => Navigator.of(context)
                              .push(MaterialPageRoute(builder: (_) => ForgotPasswordScreen(email: _email.text.trim()))),
                      child: const Text('¿Olvidaste tu contraseña?')),
                TextButton(
                    onPressed: loading
                        ? null
                        : () => setState(() {
                              _register = !_register;
                              _needOtp = false;
                              error = null;
                            }),
                    child: Text(_register ? '¿Ya tienes cuenta? Ingresa' : '¿No tienes cuenta? Regístrate')),
              ]),
            ),
          ),
        ),
      );
}

/// Primera vez sin cuenta: Tapza es solo para mayores de 18.
class AgeGateScreen extends StatefulWidget {
  const AgeGateScreen({super.key});
  @override
  State<AgeGateScreen> createState() => _AgeGateScreenState();
}

class _AgeGateScreenState extends State<AgeGateScreen> {
  bool _minor = false;

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Center(child: TapzaMark(size: 72)),
              const SizedBox(height: 16),
              Text(_minor ? 'Lo sentimos' : 'Solo para mayores de 18', textAlign: TextAlign.center, style: display(28)),
              const SizedBox(height: 8),
              Text(
                  _minor
                      ? 'Tapza es solo para personas mayores de 18 años.'
                      : 'Tapza es solo para personas mayores de edad. ¿Tienes 18 años o más?',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: muted)),
              if (!_minor) ...[
                const SizedBox(height: 24),
                FilledButton(onPressed: api.confirmAdult, child: const Text('Sí, tengo 18 o más')),
                const SizedBox(height: 8),
                OutlinedButton(onPressed: () => setState(() => _minor = true), child: const Text('No')),
              ],
            ]),
          ),
        ),
      );
}

/// 'DD/MM/AAAA' → 'AAAA-MM-DD' (null si no tiene ese formato; el servidor valida la fecha y la edad).
String? isoDate(String s) {
  final m = RegExp(r'^(\d{1,2})/(\d{1,2})/(\d{4})$').firstMatch(s.trim());
  return m == null ? null : '${m[3]}-${m[2]!.padLeft(2, '0')}-${m[1]!.padLeft(2, '0')}';
}

class VerifyEmailScreen extends StatefulWidget {
  const VerifyEmailScreen({super.key, required this.email, this.pop = false});
  final String email;
  final bool pop; // abierta encima de lo que se miraba: al verificar, vuelve ahí
  @override
  State<VerifyEmailScreen> createState() => _VerifyEmailScreenState();
}

class _VerifyEmailScreenState extends State<VerifyEmailScreen> with Busy {
  final _code = TextEditingController();

  Future<void> _verify() => run(() async {
        await api.verifyEmail(_code.text.trim());
        if (widget.pop && mounted) Navigator.of(context).pop();
      });

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Verifica tu correo'), actions: [
          IconButton(tooltip: 'Cerrar sesión', icon: const Icon(Icons.logout), onPressed: api.logout),
        ]),
        body: ListView(padding: const EdgeInsets.all(24), children: [
          Text('Te enviamos un código a ${widget.email}. Vence en 15 minutos.'),
          const SizedBox(height: 16),
          TextField(
              controller: _code,
              keyboardType: TextInputType.number,
              maxLength: 6,
              autofocus: true,
              autofillHints: const [AutofillHints.oneTimeCode],
              decoration: _codeField,
              onSubmitted: (_) => _verify()),
          errorLine(context),
          const SizedBox(height: 16),
          submit('Verificar', _verify),
          TextButton(
              onPressed: loading
                  ? null
                  : () => run(() async {
                        await api.resendVerification();
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Te enviamos un código nuevo')));
                      }),
              child: const Text('Reenviar código')),
        ]),
      );
}

class ForgotPasswordScreen extends StatefulWidget {
  const ForgotPasswordScreen({super.key, this.email = ''});
  final String email;
  @override
  State<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends State<ForgotPasswordScreen> with Busy {
  late final _email = TextEditingController(text: widget.email);
  final _code = TextEditingController();
  final _pass = TextEditingController();
  bool _sent = false;

  Future<void> _send() => run(() async {
        await api.forgotPassword(_email.text.trim());
        if (mounted) setState(() => _sent = true);
      });

  Future<void> _reset() => run(() async {
        final messenger = ScaffoldMessenger.of(context), nav = Navigator.of(context);
        await api.resetPassword(_email.text.trim(), _code.text.trim(), _pass.text);
        messenger.showSnackBar(const SnackBar(content: Text('Contraseña actualizada. Ingresa con la nueva.')));
        nav.pop();
      });

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Recuperar contraseña')),
        body: ListView(padding: const EdgeInsets.all(24), children: [
          TextField(
              controller: _email,
              enabled: !_sent,
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.email],
              decoration: const InputDecoration(labelText: 'Correo')),
          if (_sent) ...[
            const SizedBox(height: 12),
            const Text('Si el correo está registrado, te llegó un código.'),
            const SizedBox(height: 12),
            TextField(
                controller: _code,
                keyboardType: TextInputType.number,
                maxLength: 6,
                autofillHints: const [AutofillHints.oneTimeCode],
                decoration: _codeField),
            TextField(
                controller: _pass,
                obscureText: true,
                autofillHints: const [AutofillHints.newPassword],
                decoration: const InputDecoration(
                    labelText: 'Nueva contraseña', helperText: 'Mínimo 8, con mayúscula, minúscula y número o símbolo')),
          ],
          errorLine(context),
          const SizedBox(height: 24),
          submit(_sent ? 'Cambiar contraseña' : 'Enviar código', _sent ? _reset : _send),
        ]),
      );
}
