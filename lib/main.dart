import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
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
        // Calendario, menús de copiar/pegar y demás textos del sistema en español.
        locale: const Locale('es'),
        supportedLocales: const [Locale('es')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        // Enlaces tapza://open/u/<usuario> (perfil) y tapza://open/v/<id> (short), del QR o de un enlace compartido.
        onGenerateRoute: (s) {
          final name = s.name ?? '';
          if (name.length <= 3) return null;
          final rest = Uri.decodeComponent(name.substring(3));
          if (name.startsWith('/u/')) return MaterialPageRoute(builder: (_) => ProfileScreen(username: rest));
          if (name.startsWith('/v/')) return MaterialPageRoute(builder: (_) => ShortScreen(id: rest));
          return null;
        },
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

const _months = ['enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', 'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre'];
final _usernameRe = RegExp(r'^[a-zA-Z0-9_.]{3,30}$'); // igual que el backend
final _emailRe = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]{2,}$');

/// Mismas reglas que el backend (StrongPassword); null si cumple.
String? passwordProblem(String p) => p.length < 8
    ? 'Mínimo 8 caracteres'
    : p.length > 50
        ? 'Máximo 50 caracteres'
        : !p.contains(RegExp('[A-Z]'))
            ? 'Falta una mayúscula'
            : !p.contains(RegExp('[a-z]'))
                ? 'Falta una minúscula'
                : !p.contains(RegExp(r'[\d\W]') /* el backend no cuenta "_" como símbolo */)
                    ? 'Falta un número o un símbolo'
                    : null;

class _AuthScreenState extends State<AuthScreen> with Busy {
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _pass = TextEditingController();
  final _name = TextEditingController();
  final _username = TextEditingController();
  final _otp = TextEditingController();
  final _birth = TextEditingController();
  late bool _register = widget.register;
  bool _terms = false, _privacy = false, _needOtp = false;
  DateTime? _birthDate;
  bool? _userFree; // null = sin consultar todavía
  Timer? _userCheck;

  @override
  void dispose() {
    _userCheck?.cancel();
    for (final c in [_email, _pass, _name, _username, _otp, _birth]) {
      c.dispose();
    }
    super.dispose();
  }

  /// Consulta al servidor si el usuario está libre, medio segundo después de dejar de escribir.
  void _onUsername(String v) {
    _userCheck?.cancel();
    setState(() => _userFree = null);
    final u = v.trim();
    if (!_usernameRe.hasMatch(u)) return;
    _userCheck = Timer(const Duration(milliseconds: 500), () async {
      try {
        final free = await api.usernameAvailable(u);
        if (mounted && _username.text.trim() == u) {
          setState(() => _userFree = free);
          _form.currentState?.validate();
        }
      } catch (_) {} // sin red: el servidor lo vuelve a revisar al crear la cuenta
    });
  }

  Future<void> _pickBirth() async {
    final now = DateTime.now(), adult = DateTime(now.year - 18, now.month, now.day);
    final d = await showDatePicker(
      context: context,
      initialDate: _birthDate ?? DateTime(now.year - 25, 1, 1),
      firstDate: DateTime(1900),
      lastDate: adult, // solo mayores de 18
      initialDatePickerMode: DatePickerMode.year,
      helpText: 'Fecha de nacimiento',
    );
    if (d == null) return;
    setState(() {
      _birthDate = d;
      _birth.text = '${d.day} de ${_months[d.month - 1]} de ${d.year}';
    });
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    await run(() async {
        final email = _email.text.trim();
        if (_register) {
          await api.register(
              email: email,
              password: _pass.text,
              fullName: _name.text.trim(),
              birthDate: _birthDate!.toIso8601String().substring(0, 10),
              username: _username.text.trim());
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
  }

  /// Casilla "Acepto …" con el documento como enlace a su página web.
  Widget _accept(String prefix, String doc, String page, bool value, void Function(bool) set) => Row(children: [
        Checkbox(value: value, semanticLabel: 'Acepto $doc', onChanged: (v) => setState(() => set(v ?? false))),
        Expanded(
          child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
            GestureDetector(onTap: () => setState(() => set(!value)), child: Text(prefix)),
            InkWell(
              onTap: () => openLegal(context, page),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text(doc, style: const TextStyle(fontWeight: FontWeight.w700, decoration: TextDecoration.underline)),
              ),
            ),
          ]),
        ),
      ]);

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(),
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: AutofillGroup(
              child: Form(
              key: _form,
              autovalidateMode: AutovalidateMode.onUserInteraction,
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const Center(child: TapzaMark(size: 72)),
                const SizedBox(height: 8),
                Text('tapza', textAlign: TextAlign.center, style: display(44, weight: FontWeight.w800)),
                const Text('Videos, comunidades y compras en vivo', textAlign: TextAlign.center, style: TextStyle(color: muted)),
                const SizedBox(height: 24),
                if (_register) ...[
                  TextFormField(
                      controller: _name,
                      textCapitalization: TextCapitalization.words,
                      autofillHints: const [AutofillHints.name],
                      decoration: const InputDecoration(labelText: 'Nombre completo'),
                      validator: (v) => (v ?? '').trim().length < 2 ? 'Escribe tu nombre' : null),
                  const SizedBox(height: 12),
                  TextFormField(
                      controller: _username,
                      autocorrect: false,
                      autofillHints: const [AutofillHints.newUsername],
                      onChanged: _onUsername,
                      decoration: InputDecoration(
                        labelText: 'Usuario',
                        prefixText: '@',
                        helperText: _userFree == true ? 'Disponible' : 'Letras, números, punto o guion bajo',
                        suffixIcon: _userFree == true ? const Icon(Icons.check_circle_rounded, color: green) : null,
                      ),
                      validator: (v) => !_usernameRe.hasMatch((v ?? '').trim())
                          ? 'Entre 3 y 30 letras, números, punto o guion bajo'
                          : _userFree == false
                              ? 'Ese usuario ya está en uso. Prueba con otro.'
                              : null),
                  const SizedBox(height: 12),
                  TextFormField(
                      controller: _birth,
                      readOnly: true,
                      onTap: _pickBirth,
                      decoration: const InputDecoration(
                          labelText: 'Fecha de nacimiento',
                          suffixIcon: Icon(Icons.calendar_month_rounded),
                          helperText: 'Tapza es solo para mayores de 18'),
                      validator: (_) => _birthDate == null ? 'Elige tu fecha de nacimiento' : null),
                  const SizedBox(height: 12),
                ],
                TextFormField(
                    controller: _email,
                    keyboardType: TextInputType.emailAddress,
                    autocorrect: false,
                    autofillHints: const [AutofillHints.email],
                    decoration: const InputDecoration(labelText: 'Correo'),
                    validator: (v) => _emailRe.hasMatch((v ?? '').trim()) ? null : 'Escribe un correo válido'),
                const SizedBox(height: 12),
                TextFormField(
                    controller: _pass,
                    obscureText: true,
                    autofillHints: [_register ? AutofillHints.newPassword : AutofillHints.password],
                    decoration: InputDecoration(
                        labelText: 'Contraseña',
                        helperText: _register ? 'Mínimo 8, con mayúscula, minúscula y número o símbolo' : null,
                        helperMaxLines: 2),
                    validator: (v) => _register ? passwordProblem(v ?? '') : (v ?? '').isEmpty ? 'Escribe tu contraseña' : null,
                    onFieldSubmitted: (_) => _submit()),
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
                if (_register) ...[
                  const SizedBox(height: 8),
                  _accept('Acepto los ', 'Términos y condiciones', 'terminos', _terms, (v) => _terms = v),
                  _accept('Acepto la ', 'Política de privacidad', 'privacidad', _privacy, (v) => _privacy = v),
                ],
                errorLine(context),
                const SizedBox(height: 24),
                submit(_register ? 'Crear cuenta' : 'Ingresar', _register && !(_terms && _privacy) ? null : _submit),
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
