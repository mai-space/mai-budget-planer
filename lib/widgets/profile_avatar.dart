import 'package:flutter/material.dart';

import '../data/app_database.dart';
import '../data/repositories/profile_repository.dart';
import '../theme/app_theme.dart';

/// Runder Avatar mit Initialen in der Profil- bzw. Personenfarbe.
class ProfileAvatar extends StatelessWidget {
  const ProfileAvatar({
    super.key,
    required this.name,
    required this.colorIndex,
    this.radius = 16,
  });

  ProfileAvatar.profile(Profile p, {Key? key, double radius = 16})
    : this(key: key, name: p.name, colorIndex: p.colorIndex, radius: radius);

  final String name;
  final int colorIndex;
  final double radius;

  @override
  Widget build(BuildContext context) => CircleAvatar(
    radius: radius,
    backgroundColor: AppColors.person(colorIndex),
    foregroundColor: Colors.white,
    child: Text(
      initialsOf(name),
      style: TextStyle(fontSize: radius * 0.8, fontWeight: FontWeight.w600),
    ),
  );
}
