import 'package:flutter/material.dart';

/// Dark premium theme matching the /call page:
/// background #0B1220, green #22C55E. Arabic-first RTL.
class QalaaTheme {
  static const Color bg = Color(0xFF0B1220);
  static const Color bg2 = Color(0xFF0F172A);
  static const Color card = Color(0xFF16213A);
  static const Color green = Color(0xFF22C55E);
  static const Color greenDark = Color(0xFF047857);
  static const Color cyan = Color(0xFF22D3EE);
  static const Color gold = Color(0xFFF59E0B);
  static const Color red = Color(0xFFEF4444);
  static const Color text = Color(0xFFF1F5F9);
  static const Color muted = Color(0xFF94A3B8);
  static const Color border = Color(0xFF334155);

  static ThemeData get dark {
    return ThemeData(
      brightness: Brightness.dark,
      scaffoldBackgroundColor: bg,
      colorScheme: const ColorScheme.dark(
        primary: green,
        secondary: cyan,
        surface: bg2,
        error: red,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: bg,
        foregroundColor: text,
        elevation: 0,
        centerTitle: true,
      ),
      cardTheme: CardThemeData(
        color: card,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: border, width: 1),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: green,
          foregroundColor: Colors.white,
          minimumSize: const Size.fromHeight(52),
          textStyle: const TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w800,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: text,
          side: const BorderSide(color: border, width: 1.5),
          minimumSize: const Size(0, 48),
          textStyle: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: bg2,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: green, width: 2),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 14,
        ),
      ),
      textTheme: const TextTheme(
        bodyMedium: TextStyle(color: text, fontSize: 15),
        bodySmall: TextStyle(color: muted, fontSize: 13),
        titleLarge: TextStyle(
          color: text,
          fontSize: 20,
          fontWeight: FontWeight.w800,
        ),
        titleMedium: TextStyle(
          color: text,
          fontSize: 17,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}

Widget avatarCircle(String name, {double size = 52, double fontSize = 22}) {
  final letter = name.trim().isNotEmpty ? name.trim()[0] : '؟';
  return Container(
    width: size,
    height: size,
    alignment: Alignment.center,
    decoration: const BoxDecoration(
      shape: BoxShape.circle,
      gradient: LinearGradient(
        colors: [Color(0xFF34D399), Color(0xFF065F46)],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ),
    ),
    child: Text(
      letter,
      style: TextStyle(
        color: Colors.white,
        fontSize: fontSize,
        fontWeight: FontWeight.w800,
      ),
    ),
  );
}

Widget deptBadge(String dept) {
  final isBilling = dept == 'billing';
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(
      color: (isBilling ? QalaaTheme.cyan : QalaaTheme.green).withValues(
        alpha: 0.14,
      ),
      borderRadius: BorderRadius.circular(999),
      border: Border.all(
        color: (isBilling ? QalaaTheme.cyan : QalaaTheme.green).withValues(
          alpha: 0.35,
        ),
      ),
    ),
    child: Text(
      isBilling ? '💳 حسابات وفواتير' : '🛠️ دعم فني',
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w700,
        color: isBilling ? QalaaTheme.cyan : QalaaTheme.green,
      ),
    ),
  );
}

Widget statusBadge(String status) {
  final label = callStatusLabelLocal(status);
  final Color color;
  switch (status) {
    case 'active':
      color = QalaaTheme.green;
      break;
    case 'ringing':
    case 'waiting':
      color = QalaaTheme.gold;
      break;
    case 'ended':
      color = QalaaTheme.cyan;
      break;
    default:
      color = QalaaTheme.red;
  }
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(999),
      border: Border.all(color: color.withValues(alpha: 0.35)),
    ),
    child: Text(
      label,
      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: color),
    ),
  );
}

String callStatusLabelLocal(String status) {
  switch (status) {
    case 'waiting':
      return 'بانتظار';
    case 'ringing':
      return 'يرن';
    case 'active':
      return 'نشطة';
    case 'ended':
      return 'منتهية';
    case 'missed':
      return 'فائتة';
    case 'rejected':
      return 'مرفوضة';
    case 'cancelled':
      return 'ملغاة';
    default:
      return status;
  }
}

String formatDuration(int seconds) {
  final m = (seconds ~/ 60).toString().padLeft(2, '0');
  final s = (seconds % 60).toString().padLeft(2, '0');
  return '$m:$s';
}

String formatMoney(double? balance) {
  if (balance == null || balance <= 0) return 'لا يوجد';
  return '${balance.toStringAsFixed(0)} ر.س';
}
