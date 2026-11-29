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

/// Avatar con inicial cuando no hay foto.
class Avatar extends StatelessWidget {
  const Avatar({super.key, required this.user, this.size = 40});
  final Map<String, dynamic>? user;
  final double size;
  @override
  Widget build(BuildContext context) {
    final url = user?['avatarUrl'] as String?;
    final name = '${user?['displayName'] ?? user?['username'] ?? '?'}';
    return CircleAvatar(
      radius: size / 2,
      backgroundColor: line,
      foregroundImage: url == null ? null : NetworkImage(url),
      child: Text(name.isEmpty ? '?' : name.characters.first.toUpperCase(), style: TextStyle(color: ink, fontWeight: FontWeight.w700, fontSize: size * 0.4)),
    );
  }
}

String soles(Object? amount) {
  final v = double.tryParse('$amount') ?? 0;
  return 'S/ ${v.toStringAsFixed(2)}';
}
