import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

Widget settingsSectionHeader(
  BuildContext context,
  String text, {
  required bool miuix,
  required bool glass,
}) {
  if (miuix) {
    return MiuixSmallTitle(
      text,
      insideMargin: const EdgeInsets.fromLTRB(12, 4, 12, 8),
    );
  }
  if (glass) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: Theme.of(context).colorScheme.onSurfaceVariant,
          fontWeight: FontWeight.w500,
          letterSpacing: 0.2,
        ),
      ),
    );
  }
  return Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(text, style: Theme.of(context).textTheme.titleSmall),
  );
}
