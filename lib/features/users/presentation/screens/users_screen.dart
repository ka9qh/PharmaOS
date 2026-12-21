// شاشة إدارة المستخدمين - Owner أو من يملك manageUsers فقط للتعديل
// بدون هذه الشاشة، حساب admin الافتراضي كان سيبقى المستخدم الوحيد الممكن
// إطلاقًا في النظام - ضرورية لأي صيدلية فيها أكثر من موظف.
//
// تحديث: canManage أصبح يعتمد على currentUser.can(...) (الصلاحيات الفعلية
// بعد التخصيص الفردي) بدل RoleGuard.can(role, ...) (افتراضي الدور فقط) -
// حتى يعمل تخصيص manageUsers لمستخدم معيّن عبر شاشة الصلاحيات الجديدة فعليًا.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/users_provider.dart';
import '../controllers/users_controller.dart';
import '../widgets/users_widget.dart';
import '../../domain/entities/users_entity.dart';
import 'user_permissions_screen.dart';
import '../../../auth/presentation/providers/auth_provider.dart';
import '../../../../core/security/role_guard.dart';

import '../../../../core/widgets/section_help_button.dart';
class UsersScreen extends ConsumerWidget {
  const UsersScreen({super.key});

  Future<void> _showAddDialog(BuildContext context, WidgetRef ref) async {
    final fullNameController = TextEditingController();
    final usernameController = TextEditingController();
    final passwordController = TextEditingController();
    AppRole selectedRole = AppRole.cashier;
    String? fullNameError, usernameError, passwordError;

    await showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: const Text('إضافة مستخدم جديد'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: fullNameController,
                  decoration: InputDecoration(labelText: 'الاسم الكامل', errorText: fullNameError),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: usernameController,
                  decoration: InputDecoration(labelText: 'اسم المستخدم', errorText: usernameError),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: passwordController,
                  obscureText: true,
                  decoration: InputDecoration(
                    labelText: 'كلمة مرور مبدئية',
                    errorText: passwordError,
                    helperText: 'سيُطلب من المستخدم تغييرها عند أول دخول',
                  ),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<AppRole>(
                  value: selectedRole,
                  decoration: const InputDecoration(labelText: 'الدور'),
                  items: const [
                    DropdownMenuItem(value: AppRole.manager, child: Text('مدير')),
                    DropdownMenuItem(value: AppRole.accountant, child: Text('محاسب')),
                    DropdownMenuItem(value: AppRole.pharmacist, child: Text('صيدلي')),
                    DropdownMenuItem(value: AppRole.cashier, child: Text('كاشير')),
                    DropdownMenuItem(value: AppRole.inventoryClerk, child: Text('مسؤول مخزون')),
                    DropdownMenuItem(value: AppRole.employee, child: Text('موظف')),
                  ],
                  onChanged: (value) => setState(() => selectedRole = value!),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
            FilledButton(
              onPressed: () async {
                final result = UsersController.validate(
                  fullName: fullNameController.text,
                  username: usernameController.text,
                  password: passwordController.text,
                );
                setState(() {
                  fullNameError = result.fullNameError;
                  usernameError = result.usernameError;
                  passwordError = result.passwordError;
                });
                if (!result.isValid) return;

                final ok = await ref.read(usersNotifierProvider.notifier).add(
                      fullName: fullNameController.text,
                      username: usernameController.text,
                      password: passwordController.text,
                      role: selectedRole,
                    );
                if (ok && context.mounted) Navigator.pop(context);
              },
              child: const Text('إضافة'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showChangePasswordDialog(
    BuildContext context,
    WidgetRef ref,
    UserAccountEntity targetUser,
    int actingAdminId,
  ) async {
    final newPassCtrl = TextEditingController();
    final confirmPassCtrl = TextEditingController();
    bool obscureNew = true;
    bool obscureConfirm = true;
    bool saving = false;
    String? errorText;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Row(
              children: [
                const Icon(Icons.key_rounded, color: Color(0xFF7C3AED)),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('تغيير كلمة مرور المستخدم (للمدير فقط)', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                      Text('${targetUser.fullName} (${targetUser.username})', style: const TextStyle(fontSize: 12, color: Colors.blueGrey)),
                    ],
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: 400,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: newPassCtrl,
                    obscureText: obscureNew,
                    autofocus: true,
                    decoration: InputDecoration(
                      labelText: 'كلمة المرور الجديدة *',
                      border: const OutlineInputBorder(),
                      isDense: true,
                      suffixIcon: IconButton(
                        icon: Icon(obscureNew ? Icons.visibility_off : Icons.visibility, size: 18),
                        onPressed: () => setDlg(() => obscureNew = !obscureNew),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: confirmPassCtrl,
                    obscureText: obscureConfirm,
                    decoration: InputDecoration(
                      labelText: 'تأكيد كلمة المرور الجديدة *',
                      border: const OutlineInputBorder(),
                      isDense: true,
                      suffixIcon: IconButton(
                        icon: Icon(obscureConfirm ? Icons.visibility_off : Icons.visibility, size: 18),
                        onPressed: () => setDlg(() => obscureConfirm = !obscureConfirm),
                      ),
                    ),
                  ),
                  if (errorText != null) ...[
                    const SizedBox(height: 8),
                    Text(errorText!, style: const TextStyle(color: Colors.red, fontSize: 12)),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: saving ? null : () => Navigator.pop(ctx), child: const Text('إلغاء')),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: const Color(0xFF7C3AED)),
                icon: saving
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.check_rounded, size: 18),
                label: const Text('حفظ كلمة المرور'),
                onPressed: saving
                    ? null
                    : () async {
                        final p1 = newPassCtrl.text.trim();
                        final p2 = confirmPassCtrl.text.trim();
                        if (p1.length < 4) {
                          setDlg(() => errorText = 'كلمة المرور يجب أن تكون 4 أحرف على الأقل.');
                          return;
                        }
                        if (p1 != p2) {
                          setDlg(() => errorText = 'كلمتا المرور غير متطابقتين.');
                          return;
                        }
                        setDlg(() {
                          saving = true;
                          errorText = null;
                        });
                        final err = await ref.read(usersNotifierProvider.notifier).adminChangeUserPassword(
                              actingUserId: actingAdminId,
                              targetUserId: targetUser.id,
                              newPassword: p1,
                            );
                        if (!ctx.mounted) return;
                        if (err != null) {
                          setDlg(() {
                            saving = false;
                            errorText = err;
                          });
                        } else {
                          Navigator.pop(ctx);
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('تم تغيير كلمة مرور "${targetUser.fullName}" وتشفيرها وتوثيق العملية بنجاح ✓'),
                                backgroundColor: const Color(0xFF059669),
                              ),
                            );
                          }
                        }
                      },
              ),
            ],
          ),
        ),
      ),
    );

    newPassCtrl.dispose();
    confirmPassCtrl.dispose();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(usersNotifierProvider);
    final currentUser = ref.watch(authNotifierProvider).user;
    final canManage = currentUser != null && currentUser.can(AppPermission.manageUsers);
    final isAdmin = currentUser != null && RoleGuard.isAdminRole(currentUser.role);

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          actions: const [SectionHelpButton(sectionKey: SectionHelpKey.users)],title: const Text('المستخدمون')),
        body: state.isLoading
            ? const Center(child: CircularProgressIndicator())
            : Column(
                children: [
                  if (state.errorMessage != null)
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(state.errorMessage!, style: const TextStyle(color: Colors.red)),
                    ),
                  if (!canManage)
                    const Padding(
                      padding: EdgeInsets.all(12),
                      child: Text(
                        'للعرض فقط - إضافة أو تعطيل المستخدمين يتطلب صلاحية إدارة المستخدمين',
                        style: TextStyle(color: Colors.grey),
                      ),
                    ),
                  Expanded(
                    child: ListView.builder(
                      itemCount: state.items.length,
                      itemBuilder: (context, index) {
                        final user = state.items[index];
                        return UserListTile(
                          user: user,
                          canManage: canManage,
                          canChangePassword: isAdmin,
                          onChangePassword: isAdmin
                              ? () => _showChangePasswordDialog(context, ref, user, currentUser.id)
                              : null,
                          onManagePermissions: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (ctx) => UserPermissionsScreen(user: user),
                              ),
                            );
                          },
                          onActiveChanged: (value) =>
                              ref.read(usersNotifierProvider.notifier).setActive(user.id, value),
                        );
                      },
                    ),
                  ),
                ],
              ),
        floatingActionButton: canManage
            ? FloatingActionButton(
                onPressed: () => _showAddDialog(context, ref),
                child: const Icon(Icons.person_add_alt_1),
              )
            : null,
      ),
    );
  }
}
