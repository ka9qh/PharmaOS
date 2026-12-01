// توجيه تبويب الأدوية إلى شاشة المخزون والكتالوج الموحدة
import 'package:flutter/material.dart';
import '../models/models.dart';
import 'remote_inventory_screen.dart';

class MedicinesTab extends StatelessWidget {
  final OwnerConfig config;

  const MedicinesTab({super.key, required this.config});

  @override
  Widget build(BuildContext context) {
    return RemoteInventoryScreen(config: config);
  }
}
