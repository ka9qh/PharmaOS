import '../entities/users_entity.dart';
import '../../../../core/security/role_guard.dart';

abstract class UsersRepository {
  Future<List<UserAccountEntity>> listUsers();

  Future<UserAccountEntity> createUser({
    required String fullName,
    required String username,
    required String password,
    required AppRole role,
  });

  Future<void> setActive(int userId, bool isActive);

  Future<void> resetPassword(int userId, String newPassword);

  /// تغيير كلمة مرور أي مستخدم — محمي ومقفل برمجياً للمدير فقط (Admin/Owner Only)
  Future<void> adminChangeUserPassword({
    required int actingUserId,
    required int targetUserId,
    required String newPassword,
  });

  /// تعديل اسم المستخدم و/أو كلمة المرور الخاصة بالمدير نفسه بعد التحقق من كلمة المرور الحالية
  Future<UserAccountEntity> updateOwnAdminCredentials({
    required int actingUserId,
    required String currentPassword,
    String? newUsername,
    String? newPassword,
  });
}
