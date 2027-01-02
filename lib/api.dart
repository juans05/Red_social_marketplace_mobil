import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:socket_io_client/socket_io_client.dart' as io;

const apiUrl = String.fromEnvironment('API_URL', defaultValue: 'http://10.0.2.2:3001/api/v1');

/// Páginas legales que sirve el backend sin el prefijo /api/v1 (términos, privacidad, normas...).
Uri legalUrl(String page) => Uri.parse('${apiUrl.replaceFirst(RegExp(r'/api/v1/?$'), '')}/legal/$page');

/// ¿Los primeros bytes son de una foto (JPG, PNG, WEBP o HEIC)? El nombre del archivo no prueba nada.
bool isImageBytes(List<int> b) {
  bool at(int i, List<int> sig) => b.length >= i + sig.length && Iterable<int>.generate(sig.length).every((k) => b[i + k] == sig[k]);
  return at(0, [0xFF, 0xD8, 0xFF]) ||
      at(0, [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) ||
      (at(0, 'RIFF'.codeUnits) && at(8, 'WEBP'.codeUnits)) ||
      (at(4, 'ftyp'.codeUnits) && ['heic', 'heix', 'mif1', 'msf1', 'hevc'].any((m) => at(8, m.codeUnits)));
}

/// MP4/MOV (caja ftyp) o WEBM.
bool isVideoBytes(List<int> b) =>
    (b.length >= 8 && String.fromCharCodes(b.sublist(4, 8)) == 'ftyp' && !isImageBytes(b)) ||
    (b.length >= 4 && b[0] == 0x1A && b[1] == 0x45 && b[2] == 0xDF && b[3] == 0xA3);

class ApiException implements Exception {
  ApiException(this.status, this.message, [this.code]);
  final int status;
  final String message;
  final String? code; // código estable del backend, p. ej. MFA_REQUIRED
  @override
  String toString() => message;
}

String errorText(Object e) => switch (e) {
      ApiException(:final message) => message,
      http.ClientException() || TimeoutException() => 'No se pudo conectar. Revisa tu conexión.',
      _ => 'Algo salió mal. Intenta de nuevo.',
    };

class ApiClient {
  static const _storage = FlutterSecureStorage();
  final _http = http.Client();
  final user = ValueNotifier<Map<String, dynamic>?>(null);
  String? _access, _refresh;
  String? get accessToken => _access;

  /// Sin cuenta, una acción que la exige respondió 401 (la app ofrece crearla).
  void Function()? onAccountRequired;
  Future<void>? _refreshing;

  /// Mirar sin cuenta exige confirmar una vez que se tiene 18 años (Ventigo es solo para mayores).
  final adult = ValueNotifier(false);
  Future<void> confirmAdult() async {
    adult.value = true;
    await _storage.write(key: 'adult', value: '1');
  }

  /// Tienda con la que se trabaja en «Mi tienda» (la propia o una donde ayuda). Va en cada pedido como X-Store-Id.
  final store = ValueNotifier<String?>(null);
  Future<void> selectStore(String? id) async {
    store.value = id;
    id == null ? await _storage.delete(key: 'store') : await _storage.write(key: 'store', value: id);
  }

  Future<void> restore() async {
    adult.value = await _storage.read(key: 'adult') == '1';
    store.value = await _storage.read(key: 'store');
    _access = await _storage.read(key: 'access');
    _refresh = await _storage.read(key: 'refresh');
    if (_refresh == null) return;
    try {
      user.value = await request('GET', '/auth/me') as Map<String, dynamic>;
    } on ApiException catch (e) {
      if (e.status != 401) rethrow;
    }
  }

  Future<void> login(String email, String password, {String? otp}) => _auth('/auth/login', {
        'email': email,
        'password': password,
        if (otp != null && otp.isNotEmpty) 'twoFactorCode': otp,
      });

  /// birthDate = 'AAAA-MM-DD'; el servidor rechaza a menores de 18.
  Future<void> register(
          {required String email, required String password, required String fullName, required String birthDate, required String username}) =>
      _auth('/auth/register', {
        'email': email,
        'password': password,
        'fullName': fullName,
        'birthDate': birthDate,
        'acceptTerms': true, // la pantalla solo habilita el envío con las dos casillas marcadas
        'username': username,
      });

  /// ¿Formato válido y libre? Para avisar mientras se escribe el usuario en el registro.
  Future<bool> usernameAvailable(String username) async =>
      (await request('GET', '/auth/username-available?username=${Uri.encodeQueryComponent(username)}', auth: false) as Map)['available'] == true;

  Future<void> verifyEmail(String code) async =>
      user.value = {...?user.value, ...await request('POST', '/auth/verify-email', body: {'code': code}) as Map<String, dynamic>};

  Future<void> resendVerification() => request('POST', '/auth/verify-email/resend');

  /// Sube un archivo directo a Cloudinary con una firma del backend; devuelve el public_id.
  /// El backend vuelve a validar formato, tamaño y duración al recibir ese public_id.
  /// [onProgress] recibe de 0 a 1 según lo enviado.
  Future<String> uploadMedia(String purpose, String path, {void Function(double)? onProgress}) async {
    final head = await File(path).openRead(0, 12).fold(<int>[], (a, c) => a..addAll(c));
    final video = purpose == 'video';
    if (!(video ? isVideoBytes(head) : isImageBytes(head))) {
      throw ApiException(415, video ? 'Ese archivo no es un video (MP4, MOV o WEBM)' : 'Ese archivo no es una imagen (JPG, PNG, WEBP o HEIC)');
    }
    final sig = await request('POST', '/media/signature', body: {'purpose': purpose}) as Map<String, dynamic>;
    final maxBytes = sig['maxBytes'] as int, file = File(path), total = await file.length();
    if (total > maxBytes) {
      throw ApiException(413, 'El archivo supera ${maxBytes ~/ (1024 * 1024)} MB');
    }
    var sent = 0;
    final stream = file.openRead().map((chunk) {
      sent += chunk.length;
      onProgress?.call(sent / total);
      return chunk;
    });
    final req = http.MultipartRequest('POST', Uri.parse(sig['uploadUrl'] as String))
      ..fields.addAll((sig['fields'] as Map).map((k, v) => MapEntry('$k', '$v')))
      ..files.add(http.MultipartFile('file', stream, total, filename: file.uri.pathSegments.last));
    final res = await _http.send(req).then(http.Response.fromStream).timeout(const Duration(minutes: 10));
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode >= 400) {
      throw ApiException(res.statusCode, 'No se pudo subir el archivo: ${(data['error'] as Map?)?['message'] ?? res.statusCode}');
    }
    return data['public_id'] as String;
  }

  Future<void> setAvatar(String path) async {
    final publicId = await uploadMedia('avatar', path);
    user.value = {...?user.value, ...await request('PUT', '/users/me/avatar', body: {'publicId': publicId}) as Map<String, dynamic>};
  }

  /// Publica un short ya subido. [visibility]: PUBLIC, FOLLOWERS o CLOSE_FRIENDS.
  Future<Map<String, dynamic>> createVideo(String publicId,
          {String? caption,
          String visibility = 'PUBLIC',
          String? categoryId,
          bool commentsOff = false,
          bool hideLikes = false,
          bool hideShares = false,
          bool muteAudio = false,
          List<String> productIds = const []}) async =>
      await request('POST', '/videos', body: {
        'muteAudio': muteAudio,
        'publicId': publicId,
        'rightsConfirmed': true, // solo se llama tras marcar la declaración
        if (caption != null && caption.isNotEmpty) 'caption': caption,
        if (productIds.isNotEmpty) 'productIds': productIds,
        'categoryId': ?categoryId,
        'visibility': visibility,
        'commentsOff': commentsOff,
        'hideLikes': hideLikes,
        'hideShares': hideShares,
      }) as Map<String, dynamic>;

  /// Elimina la cuenta en el servidor (anonimiza y cierra sesiones) y borra la sesión local.
  Future<void> deleteAccount(String password) async {
    await request('DELETE', '/users/me', body: {'password': password});
    await _clear();
  }

  Future<void> forgotPassword(String email) =>
      request('POST', '/auth/forgot-password', body: {'email': email}, auth: false);

  Future<void> resetPassword(String email, String code, String password) =>
      request('POST', '/auth/reset-password', body: {'email': email, 'code': code, 'password': password}, auth: false);

  /// Se llama antes de cerrar la sesión en el servidor (push.dart borra el token de este teléfono).
  Future<void> Function()? beforeLogout;

  Future<void> logout() async {
    await beforeLogout?.call();
    if (_refresh != null) {
      try {
        await request('POST', '/auth/logout', body: {'refreshToken': _refresh});
      } catch (_) {} // best effort: the local session is cleared either way
    }
    await _clear();
  }

  /// Cierra la sesión en todos los dispositivos, también en este. Si el servidor no lo confirma, no sale:
  /// creería que los demás quedaron fuera.
  Future<void> logoutAll() async {
    await request('POST', '/auth/logout-all');
    await _clear();
  }

  Future<void> _auth(String path, Map<String, dynamic> body) async {
    final r = await request('POST', path, body: body, auth: false) as Map<String, dynamic>;
    await _save(r);
    user.value = r['user'] as Map<String, dynamic>;
  }

  Future<void> _save(Map<String, dynamic> t) async {
    _access = t['accessToken'] as String;
    _refresh = t['refreshToken'] as String;
    await _storage.write(key: 'access', value: _access);
    await _storage.write(key: 'refresh', value: _refresh);
  }

  Future<void> _clear() async {
    _access = _refresh = null;
    user.value = null;
    store.value = null;
    await _storage.delete(key: 'store');
    await _storage.delete(key: 'access');
    await _storage.delete(key: 'refresh');
  }

  Future<void> _tryRefresh() async {
    try {
      await _save(await request('POST', '/auth/refresh', body: {'refreshToken': _refresh}, auth: false)
          as Map<String, dynamic>);
    } on ApiException {
      await _clear(); // network errors propagate so a flaky connection doesn't log the user out
    }
  }

  Future<dynamic> request(String method, String path, {Object? body, bool auth = true, bool retried = false}) async {
    final req = http.Request(method, Uri.parse('$apiUrl$path'))..headers['Content-Type'] = 'application/json';
    if (auth && _access != null) req.headers['Authorization'] = 'Bearer $_access';
    if (auth && store.value != null) req.headers['X-Store-Id'] = store.value!;
    if (body != null) req.body = jsonEncode(body);
    final res = await _http.send(req).then(http.Response.fromStream).timeout(const Duration(seconds: 15));
    Object? data;
    try {
      data = res.body.isEmpty ? null : jsonDecode(res.body);
    } on FormatException {
      data = null;
    }
    if (res.statusCode == 401 && auth && !retried && _refresh != null) {
      await (_refreshing ??= _tryRefresh().whenComplete(() => _refreshing = null));
      if (_access != null) return request(method, path, body: body, retried: true);
    }
    final guest = _refresh == null && user.value == null;
    if (res.statusCode == 401 && auth && guest) {
      if (method != 'GET' && !path.endsWith('/view')) onAccountRequired?.call();
      throw ApiException(401, 'Crea una cuenta o inicia sesión para continuar.', 'ACCOUNT_REQUIRED');
    }
    if (res.statusCode == 401 && auth) await _clear();
    if (res.statusCode >= 400) {
      throw ApiException(res.statusCode, _message(res.statusCode, data, path), data is Map ? data['code'] as String? : null);
    }
    return data;
  }

  static String _message(int status, Object? data, String path) {
    final raw = data is Map ? data['message'] : null;
    final msg = raw is List ? raw.join('\n') : raw?.toString();
    if (status == 401) {
      if (data is Map && data['code'] == 'ACCOUNT_SUSPENDED') return msg!;
      if ((msg ?? '').contains('banned')) return 'Tu cuenta está suspendida';
      if (data is Map && '${data['code']}'.startsWith('MFA')) return msg ?? 'Código MFA requerido';
      return path == '/auth/login' ? 'Credenciales inválidas' : 'Tu sesión expiró. Ingresa de nuevo.';
    }
    // 503 con código (p. ej. LIVE_NOT_CONFIGURED) trae un mensaje pensado para la persona.
    if (status >= 500 && !(status == 503 && msg != null)) return 'Error del servidor. Intenta más tarde.';
    return msg ?? 'Error $status';
  }
}

String newIdempotencyKey() {
  final r = Random.secure();
  return List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
}

/// Conexión a la sala en tiempo real de un LIVE (chat, producto en pantalla, ofertas, trivia, espectadores).
io.Socket liveSocket(String liveId) {
  final base = Uri.parse(apiUrl);
  final s = io.io(
    '${base.scheme}://${base.authority}/live',
    io.OptionBuilder().setTransports(['websocket']).disableAutoConnect().enableForceNew().setAuth({'token': api.accessToken ?? ''}).build(),
  );
  s.onConnect((_) => s.emit('join', {'liveId': liveId}));
  // El token se lee en cada (re)conexión: tras un corte no se usa el de hace 15 minutos ya vencido.
  s.auth = (void Function(dynamic) send) => send({'token': api.accessToken ?? ''});
  return s..connect();
}

/// Avisos en tiempo real del chat (sala propia del usuario).
io.Socket chatSocket() {
  final base = Uri.parse(apiUrl);
  return io.io(
    '${base.scheme}://${base.authority}/chat',
    io.OptionBuilder().setTransports(['websocket']).disableAutoConnect().enableForceNew().setAuth({'token': api.accessToken ?? ''}).build(),
  )
    ..auth = ((void Function(dynamic) send) => send({'token': api.accessToken ?? ''}))
    ..connect();
}

final api = ApiClient();
