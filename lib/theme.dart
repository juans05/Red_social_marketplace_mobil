import 'dart:math' as math;
import 'dart:ui' show ImageFilter, PlatformDispatcher;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

// Paleta "Fucsia fiesta" de Ventigo (lienzo de marca, 2026-12-05): blanco, tinta y fucsia para EN VIVO y Separar.
const paper = Color(0xFFFFFFFF); // fondo
const ink = Color(0xFF17121C); // texto y botones principales
const muted = Color(0xFF6A6170); // texto secundario (5.9:1 sobre blanco)
const line = Color(0xFFF0E5EC); // bordes y separadores
const fucsia = Color(0xFFFF2D87); // EN VIVO y Separar; con texto tinta (4.9:1). Blanco sobre fucsia no pasa AA
const fucsiaDark = Color(0xFFD6006A); // fucsia para letras sobre blanco, o fondo con texto blanco
const amarillo = Color(0xFFFFD23F); // acento secundario: ofertas y premios, con texto tinta
const green = Color(0xFF15803D); // tiempo de sobra, pagado
const greenBg = Color(0xFFE4F5EA);
const whatsapp = Color(0xFF1FAF5A);
const danger = Color(0xFFD92D20);
const yapeColor = Color(0xFF742284); // etiqueta Yape, con texto blanco
const plinColor = Color(0xFF14C3B4); // etiqueta Plin, con texto tinta

// Compatibilidad con pantallas anteriores.
const brandCoral = fucsia;
const brandPurple = ink;
const brandLime = greenBg;
const inkDark = ink;

TextStyle display(double size, {Color color = ink, FontWeight weight = FontWeight.w700}) =>
    GoogleFonts.bricolageGrotesque(fontSize: size, fontWeight: weight, color: color, letterSpacing: -0.3);

const card = BorderRadius.all(Radius.circular(20));

ThemeData buildTheme(Brightness _) {
  final scheme = ColorScheme.fromSeed(seedColor: ink, brightness: Brightness.light).copyWith(
    primary: ink,
    onPrimary: Colors.white,
    secondary: fucsia,
    onSecondary: ink,
    surface: paper,
    onSurface: ink,
    outline: line,
    error: danger,
  );
  final text = GoogleFonts.interTextTheme().apply(bodyColor: ink, displayColor: ink);
  const pill = StadiumBorder();
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: paper,
    textTheme: text.copyWith(
      // Escala tipográfica (razón 1.25): 12 · 14 · 16 · 20 · 25 · 31.
      headlineMedium: display(31),
      headlineSmall: display(25),
      titleLarge: display(20),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: paper,
      foregroundColor: ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: display(22),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: ink,
        foregroundColor: Colors.white,
        minimumSize: const Size.fromHeight(52), // objetivo táctil ≥ 48 dp
        shape: pill,
        textStyle: GoogleFonts.inter(fontWeight: FontWeight.w700, fontSize: 16),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: ink,
        minimumSize: const Size.fromHeight(48),
        shape: pill,
        side: const BorderSide(color: line, width: 1.5),
        textStyle: GoogleFonts.inter(fontWeight: FontWeight.w600, fontSize: 15),
      ),
    ),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(foregroundColor: ink)),
    chipTheme: ChipThemeData(
      backgroundColor: Colors.white,
      selectedColor: ink,
      secondarySelectedColor: ink,
      side: const BorderSide(color: line),
      shape: pill,
      labelStyle: GoogleFonts.inter(fontWeight: FontWeight.w600, fontSize: 13, color: ink),
      secondaryLabelStyle: GoogleFonts.inter(fontWeight: FontWeight.w600, fontSize: 13, color: Colors.white),
      checkmarkColor: Colors.white,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: line)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: line)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: ink, width: 1.5)),
    ),
    cardTheme: const CardThemeData(color: Colors.white, elevation: 0, shape: RoundedRectangleBorder(borderRadius: card, side: BorderSide(color: line))),
    dividerTheme: const DividerThemeData(color: line, space: 1),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: Colors.white,
      indicatorColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      height: 64,
      labelTextStyle: WidgetStateProperty.resolveWith((s) => GoogleFonts.inter(
          fontSize: 11, fontWeight: s.contains(WidgetState.selected) ? FontWeight.w700 : FontWeight.w600, color: s.contains(WidgetState.selected) ? ink : muted)),
      iconTheme: WidgetStateProperty.resolveWith((s) => IconThemeData(color: s.contains(WidgetState.selected) ? ink : muted)),
    ),
    bottomSheetTheme: const BottomSheetThemeData(backgroundColor: paper, showDragHandle: true),
    popupMenuTheme: const PopupMenuThemeData(color: Colors.white, surfaceTintColor: Colors.transparent),
    dialogTheme: const DialogThemeData(backgroundColor: paper, surfaceTintColor: Colors.transparent),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating, backgroundColor: ink),
  );
}

const blue = Color(0xFF2563EB); // público "Amigos"

/// Público de un LIVE: ícono, color y nombre. PUBLIC = la comunidad (todos).
const audiences = {
  'PUBLIC': (Icons.public_rounded, line, 'Comunidad'),
  'FRIENDS': (Icons.people_alt_rounded, blue, 'Amigos'),
  'CLOSE_FRIENDS': (Icons.star_rounded, green, 'Súper amigos'),
};

/// Insignia redonda del público de un LIVE privado (azul amigos, verde súper amigos).
class AudienceBadge extends StatelessWidget {
  const AudienceBadge({super.key, this.audience = 'CLOSE_FRIENDS', this.size = 20});
  final String audience;
  final double size;
  @override
  Widget build(BuildContext context) {
    final (icon, color, _) = audiences[audience] ?? audiences['CLOSE_FRIENDS']!;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle, border: Border.all(color: paper, width: 2)),
      child: Icon(icon, color: Colors.white, size: size * 0.6),
    );
  }
}

/// Etiqueta "EN VIVO" fucsia con texto tinta (contraste AA).
class LiveBadge extends StatelessWidget {
  const LiveBadge({super.key, this.small = false});
  final bool small;
  @override
  Widget build(BuildContext context) => Container(
        padding: EdgeInsets.symmetric(horizontal: small ? 6 : 8, vertical: small ? 2 : 4),
        decoration: BoxDecoration(color: fucsia, borderRadius: BorderRadius.circular(6)),
        child: Text('EN VIVO', style: GoogleFonts.inter(fontSize: small ? 10 : 11, fontWeight: FontWeight.w800, color: ink, letterSpacing: 0.4)),
      );
}

// Degradados vivos con ícono blanco legible (≥ 3:1) para quien no tiene foto o portada.
const _gradients = [
  [Color(0xFFFF5B35), Color(0xFFE11D48)],
  [Color(0xFFEC4899), Color(0xFF7C3AED)],
  [Color(0xFF0D9488), Color(0xFF16A34A)],
  [Color(0xFF2563EB), Color(0xFF7C3AED)],
  [Color(0xFFF97316), Color(0xFFDB2777)],
  [Color(0xFF0891B2), Color(0xFF2563EB)],
];
const _avatarIcons = [
  Icons.face_retouching_natural, Icons.pets, Icons.star_rounded, Icons.bolt_rounded, Icons.local_florist,
  Icons.music_note_rounded, Icons.palette_rounded, Icons.rocket_launch_rounded, Icons.sports_esports_rounded, Icons.favorite_rounded,
];
// Estable entre sesiones: la misma persona siempre tiene el mismo color e ícono.
int _seed(String s) => s.codeUnits.fold(7, (h, c) => (h * 31 + c) & 0x7fffffff);
LinearGradient gradientFor(String seed) {
  final g = _gradients[_seed(seed) % _gradients.length];
  return LinearGradient(colors: g, begin: Alignment.topLeft, end: Alignment.bottomRight);
}

/// Foto de perfil; sin foto, un degradado con ícono propio de cada persona.
class Avatar extends StatelessWidget {
  const Avatar({super.key, required this.user, this.size = 40});
  final Map<String, dynamic>? user;
  final double size;
  @override
  Widget build(BuildContext context) {
    final url = user?['avatarUrl'] as String?;
    final seed = '${user?['id'] ?? user?['username'] ?? '?'}';
    final name = '${user?['displayName'] ?? user?['username'] ?? ''}';
    final icon = DecoratedBox(
      decoration: BoxDecoration(gradient: gradientFor(seed)),
      child: Center(child: Icon(_avatarIcons[_seed(seed) % _avatarIcons.length], color: Colors.white, size: size * 0.55)),
    );
    return Semantics(
      label: name.isEmpty ? 'Foto de perfil' : 'Foto de $name',
      image: true,
      child: ClipOval(
        child: SizedBox.square(
          dimension: size,
          child: url == null
              ? icon
              : netImage(url, decodeWidth: size, fit: BoxFit.cover, fallback: icon, loading: icon),
        ),
      ),
    );
  }
}

const _topicIcons = <String, IconData>{
  'tej': Icons.gesture, 'cost': Icons.content_cut, 'moda': Icons.checkroom, 'ropa': Icons.checkroom,
  'cocin': Icons.restaurant, 'comid': Icons.restaurant, 'reposter': Icons.cake, 'música': Icons.music_note_rounded, 'musica': Icons.music_note_rounded,
  'fit': Icons.fitness_center, 'gym': Icons.fitness_center, 'yoga': Icons.self_improvement, 'belleza': Icons.face_retouching_natural,
  'maquill': Icons.brush, 'foto': Icons.photo_camera, 'video': Icons.videocam_rounded, 'negocio': Icons.storefront, 'emprend': Icons.storefront,
  'venta': Icons.sell, 'tecno': Icons.computer, 'program': Icons.code, 'juego': Icons.sports_esports_rounded, 'gamer': Icons.sports_esports_rounded,
  'arte': Icons.palette_rounded, 'dibujo': Icons.draw, 'viaj': Icons.flight_takeoff, 'mascota': Icons.pets, 'perro': Icons.pets, 'gato': Icons.pets,
  'plant': Icons.local_florist, 'jard': Icons.local_florist, 'baile': Icons.nightlife, 'idioma': Icons.translate, 'inglés': Icons.translate,
  'mamá': Icons.child_friendly, 'bebé': Icons.child_friendly, 'deporte': Icons.sports_soccer, 'fútbol': Icons.sports_soccer, 'futbol': Icons.sports_soccer,
};

/// Portada de comunidad sin imagen: degradado con un ícono según el tema del nombre.
class TopicTile extends StatelessWidget {
  const TopicTile({super.key, required this.seed, required this.name, this.size = 56, this.radius = 14, this.aspect = 1});
  final String seed, name;
  final double size, radius, aspect;
  @override
  Widget build(BuildContext context) {
    final n = name.toLowerCase();
    final icon = _topicIcons.entries.firstWhere((e) => n.contains(e.key), orElse: () => const MapEntry('', Icons.groups_rounded)).value;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: AspectRatio(
        aspectRatio: aspect,
        child: DecoratedBox(
          decoration: BoxDecoration(gradient: gradientFor(seed)),
          child: Center(child: Icon(icon, color: Colors.white, size: size * 0.5, semanticLabel: name)),
        ),
      ),
    );
  }
}

/// Para campos de precio o costo: cifras y hasta 2 decimales (ni negativos ni letras).
final moneyInput = [FilteringTextInputFormatter.allow(RegExp(r'^\d{0,7}(\.\d{0,2})?'))];
final intInput = [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)];

String soles(Object? amount) {
  final v = double.tryParse('$amount') ?? 0;
  return 'S/ ${v.toStringAsFixed(2)}';
}

/// Foto de internet guardada en el teléfono: al reabrir la app no se vuelve a descargar.
/// Con [decodeWidth] (ancho en pantalla) se decodifica a ese tamaño y no a la resolución original:
/// mucho menos memoria en listas y cuadrículas, sobre todo en teléfonos sencillos.
/// No usar para comprobantes de pago ni moderación: esos no deben quedar guardados en el teléfono.
Widget netImage(String url, {double? decodeWidth, double? height, BoxFit? fit, Widget? fallback, Widget? loading}) {
  final px = decodeWidth != null && decodeWidth.isFinite ? (decodeWidth * PlatformDispatcher.instance.views.first.devicePixelRatio).round() : null;
  return Image(
    image: ResizeImage.resizeIfNeeded(px, null, CachedNetworkImageProvider(url)),
    height: height,
    fit: fit,
    errorBuilder: (_, _, _) => fallback ?? const SizedBox(),
    loadingBuilder: loading == null ? null : (_, w, p) => p == null ? w : loading,
  );
}

/// Foto completa (sin recortar) sobre su propia luz ambiental: la misma foto, difuminada, llena el fondo.
/// ponytail: un desenfoque por foto a la vista; si los teléfonos sencillos se traban, cambiar por un color promedio.
class AmbientImage extends StatelessWidget {
  const AmbientImage(this.url, {super.key, this.decodeWidth, this.fallback, this.loading});
  final String url;
  final double? decodeWidth;
  final Widget? fallback, loading;
  @override
  Widget build(BuildContext context) => ClipRect(
        child: Stack(fit: StackFit.expand, children: [
          ExcludeSemantics(
            child: RepaintBoundary(
              child: ImageFiltered(
                imageFilter: ImageFilter.blur(sigmaX: 24, sigmaY: 24, tileMode: TileMode.clamp),
                child: netImage(url, decodeWidth: 24, fit: BoxFit.cover),
              ),
            ),
          ),
          netImage(url, decodeWidth: decodeWidth, fit: BoxFit.contain, fallback: fallback, loading: loading),
        ]),
      );
}

/// Símbolo de Ventigo (logo A «V de venta»): una V gruesa que también es un check, y el punto amarillo del EN VIVO.
/// Va suelto, sin cuadro, junto a la palabra «ventigo».
class VentigoMark extends StatelessWidget {
  const VentigoMark({super.key, this.size = 64});
  final double size;
  @override
  Widget build(BuildContext context) => Semantics(
        label: 'Ventigo',
        image: true,
        child: SizedBox.square(dimension: size, child: CustomPaint(painter: VentigoMarkPainter(v: fucsia, dot: amarillo))),
      );
}

/// Palabra «ventigo»: «venti» en tinta y «go» en fucsia oscuro.
class Wordmark extends StatelessWidget {
  const Wordmark({super.key, this.size = 24});
  final double size;
  @override
  Widget build(BuildContext context) => Text.rich(
        TextSpan(text: 'venti', children: [TextSpan(text: 'go', style: TextStyle(color: fucsiaDark))]),
        style: display(size, weight: FontWeight.w800).copyWith(letterSpacing: -size * 0.04),
        semanticsLabel: 'Ventigo',
      );
}

/// Carga con la marca: la V se dibuja de un trazo y el punto late, en bucle.
/// Con "reducir movimiento" activado en el teléfono se muestra quieto.
class VentigoLoader extends StatefulWidget {
  const VentigoLoader({super.key, this.size = 56, this.color = fucsia});
  final double size;
  final Color color;
  @override
  State<VentigoLoader> createState() => _VentigoLoaderState();
}

class _VentigoLoaderState extends State<VentigoLoader> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1200))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.of(context).disableAnimations;
    return Semantics(
      label: 'Cargando',
      child: SizedBox.square(
        dimension: widget.size,
        child: AnimatedBuilder(
          animation: _c,
          builder: (_, _) => CustomPaint(painter: VentigoMarkPainter(v: widget.color, dot: widget.color == fucsia ? amarillo : widget.color, t: still ? null : _c.value)),
        ),
      ),
    );
  }
}

/// Dibujo del símbolo en una grilla de 100 × 100 (igual que logo.svg de la web). [t] (0 a 1) anima; null = quieto.
class VentigoMarkPainter extends CustomPainter {
  VentigoMarkPainter({required this.v, required this.dot, this.t});
  final Color v, dot;
  final double? t;

  @override
  void paint(Canvas canvas, Size size) {
    final u = size.width / 100, t = this.t;
    final path = Path()
      ..moveTo(14 * u, 30 * u)
      ..lineTo(44 * u, 82 * u)
      ..lineTo(74 * u, 30 * u);
    final pen = Paint()
      ..color = v
      ..style = PaintingStyle.stroke
      ..strokeWidth = 18 * u
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    // 0 a 0.6: la V se dibuja; 0.6 a 1: queda completa y el punto late.
    final drawn = t == null ? 1.0 : Curves.easeOut.transform((t / 0.6).clamp(0.0, 1.0));
    if (drawn >= 1) {
      canvas.drawPath(path, pen);
    } else if (drawn > 0) {
      final m = path.computeMetrics().first;
      canvas.drawPath(m.extractPath(0, m.length * drawn), pen);
    }
    final beat = t == null || t < 0.6 ? 1.0 : 1 + 0.25 * math.sin((t - 0.6) / 0.4 * math.pi);
    canvas.drawCircle(Offset(84 * u, 18 * u), 10 * u * beat, Paint()..color = dot);
  }

  @override
  bool shouldRepaint(VentigoMarkPainter old) => old.t != t || old.v != v || old.dot != dot;
}
