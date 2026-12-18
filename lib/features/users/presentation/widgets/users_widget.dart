import 'package:flutter/material.dart';
import '../../domain/entities/users_entity.dart';

class UserListTile extends StatelessWidget {
  final UserAccountEntity user;
  final ValueChanged<bool> onActiveChanged;
  final VoidCallback onManagePermissions;
  final VoidCallback? onChangePassword;
  final bool canManage;
  final bool canChangePassword;

  const UserListTile({
    super.key,
    required this.user,
    required this.onActiveChanged,
    required this.onManagePermissions,
    this.onChangePassword,
    required this.canManage,
    this.canChangePassword = false,
  });

  String get _roleLabel {
    switch (user.role.name) {
      case 'owner':
        return 'مالك';
      case 'manager':
        return 'مدير';
      case 'accountant':
        return 'محاسب';
      case 'pharmacist':
        return 'صيدلي';
      case 'cashier':
        return 'كاشير';
      case 'inventoryClerk':
        return 'مسؤول مخزون';
      case 'employee':
        return 'موظف';
      default:
        return user.role.name;
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: CircleAvatar(child: Text(user.fullName.isNotEmpty ? user.fullName[0] : '?')),
      title: Text(user.fullName),
      subtitle: Text('${user.username} • $_roleLabel'),
      trailing: canManage || canChangePassword
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (canChangePassword && onChangePassword != null)
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF7C3AED),
                      side: const BorderSide(color: Color(0xFFDDD6FE)),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    ),
                    icon: const Icon(Icons.key_rounded, size: 16),
                    label: const Text('تغيير كلمة المرور', style: TextStyle(fontSize: 12)),
                    onPressed: onChangePassword,
                  ),
                if (canManage) ...[
                  const SizedBox(width: 4),
                  IconButton(
                    icon: const Icon(Icons.security, color: Colors.blue),
                    onPressed: onManagePermissions,
                    tooltip: 'تخصيص الصلاحيات',
                  ),
                  Switch(value: user.isActive, onChanged: onActiveChanged),
                ],
              ],
            )
          : Text(user.isActive ? 'نشط' : 'معطّل'),
    );
  }
}
