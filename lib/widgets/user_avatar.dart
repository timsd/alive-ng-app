import 'package:flutter/material.dart';

import 'custom_image.dart';

/// Bulletproof circular user avatar that NEVER renders a blank circle.
///
/// Unlike `CircleAvatar(backgroundImage: NetworkImage(...), child: hasUrl ? null : ...)`,
/// which leaves an empty solid circle whenever a URL returns 404 or fails to load,
/// [UserAvatar] renders [CustomImage] inside a [ClipOval] with the user's initials
/// (or [fallbackIcon]) wired as BOTH `placeholder` and `errorWidget`.
class UserAvatar extends StatelessWidget {
  final String? imageUrl;
  final String? displayName;
  final double radius;
  final Color backgroundColor;
  final Color foregroundColor;
  final IconData? fallbackIcon;
  final double? fontSize;

  const UserAvatar({
    super.key,
    required this.imageUrl,
    this.displayName,
    this.radius = 20,
    required this.backgroundColor,
    this.foregroundColor = Colors.white,
    this.fallbackIcon,
    this.fontSize,
  });

  String? get _initial {
    final trimmed = displayName?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    return trimmed[0].toUpperCase();
  }

  Widget _buildFallback() {
    final diameter = radius * 2;
    final initial = _initial;
    return Container(
      width: diameter,
      height: diameter,
      color: backgroundColor,
      alignment: Alignment.center,
      child: (fallbackIcon != null || initial == null)
          ? Icon(
              fallbackIcon ?? Icons.person,
              color: foregroundColor,
              size: radius * 1.05,
            )
          : Text(
              initial,
              style: TextStyle(
                color: foregroundColor,
                fontSize: fontSize ?? (radius * 0.78),
                fontWeight: FontWeight.bold,
              ),
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cleanUrl = imageUrl?.trim();
    final diameter = radius * 2;
    final fallback = _buildFallback();

    return SizedBox(
      width: diameter,
      height: diameter,
      child: ClipOval(
        child: (cleanUrl != null && cleanUrl.isNotEmpty)
            ? CustomImage(
                key: ValueKey(cleanUrl),
                imageUrl: cleanUrl,
                width: diameter,
                height: diameter,
                fit: BoxFit.cover,
                backgroundColor: backgroundColor,
                placeholder: fallback,
                errorWidget: fallback,
              )
            : fallback,
      ),
    );
  }
}
