import 'package:flutter/material.dart';

/// Reusable spacing scale for layout padding, gaps, and margins.
abstract final class AppSpacing {
  static const double xxs = 2;
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double xxl = 32;
}

/// Reusable corner radius scale for cards, inputs, sheets, and badges.
abstract final class AppRadius {
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double pill = 999;
}

/// Brand and semantic color tokens for Student Scheduler.
abstract final class AppColors {
  static const Color seed = Color(0xFF3F51B5);
  static const Color secondarySeed = Color(0xFF00897B);

  static const Color success = Color(0xFF1B873F);
  static const Color warning = Color(0xFFD97706);
  static const Color info = Color(0xFF0284C7);
}
