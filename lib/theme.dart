import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

// Tokens del diseño aprobado (lienzo "Flujo completo"): crema, tinta y coral solo para EN VIVO y Separar.
const cream = Color(0xFFFBF8F4); // fondo
const ink = Color(0xFF1A1614); // texto y botones principales
const muted = Color(0xFF756E68); // texto secundario (5.0:1 sobre crema)
const line = Color(0xFFECE6DF); // bordes y separadores
const coral = Color(0xFFFF5B35); // EN VIVO y Separar; con texto tinta (blanco sobre coral no pasa AA)
const green = Color(0xFF15803D); // tiempo de sobra, pagado
const greenBg = Color(0xFFE4F5EA);
const whatsapp = Color(0xFF1FAF5A);
const danger = Color(0xFFD92D20);

// Compatibilidad con pantallas anteriores.
const brandCoral = coral;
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
    secondary: coral,
    onSecondary: ink,
    surface: cream,
    onSurface: ink,
    outline: line,
    error: danger,
  );
  final text = GoogleFonts.interTextTheme().apply(bodyColor: ink, displayColor: ink);
  const pill = StadiumBorder();
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: cream,
    textTheme: text.copyWith(
      headlineMedium: display(28),
      headlineSmall: display(24),
      titleLarge: display(20),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: cream,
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
    bottomSheetTheme: const BottomSheetThemeData(backgroundColor: cream, showDragHandle: true),
    popupMenuTheme: const PopupMenuThemeData(color: Colors.white, surfaceTintColor: Colors.transparent),
    dialogTheme: const DialogThemeData(backgroundColor: cream, surfaceTintColor: Colors.transparent),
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
      decoration: BoxDecoration(color: color, shape: BoxShape.circle, border: Border.all(color: cream, width: 2)),
      child: Icon(icon, color: Colors.white, size: size * 0.6),
    );
  }
}

/// Etiqueta "EN VIVO" coral con texto tinta (contraste AA).
class LiveBadge extends StatelessWidget {
  const LiveBadge({super.key, this.small = false});
  final bool small;
  @override
  Widget build(BuildContext context) => Container(
        padding: EdgeInsets.symmetric(horizontal: small ? 6 : 8, vertical: small ? 2 : 4),
        decoration: BoxDecoration(color: coral, borderRadius: BorderRadius.circular(6)),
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
              : Image.network(url, fit: BoxFit.cover, errorBuilder: (_, _, _) => icon, loadingBuilder: (_, w, p) => p == null ? w : icon),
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

String soles(Object? amount) {
  final v = double.tryParse('$amount') ?? 0;
  return 'S/ ${v.toStringAsFixed(2)}';
}
