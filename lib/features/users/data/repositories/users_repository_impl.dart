import '../../domain/entities/users_entity.dart';
import '../../domain/repositories/users_repository.dart';
import '../datasources/users_datasource.dart';
import '../models/users_model.dart';
import '../../../../core/security/password_hasher.dart';
import '../../../../core/security/role_guard.dart';
import '../../../../core/security/audit_logger.dart';
import '../../../../core/errors/app_exceptions.dart';

class UsersRepositoryImpl implements UsersRepository {
  final UsersDataSource dataSource;
  final AuditLogger auditLogger;

  UsersRepositoryImpl({required this.dataSource, required this.auditLogger});

  @override
  Future<List<UserAccountEntity>> listUsers() async {
    final rows = await dataSource.listUsers();
    return rows.map((r) => r.toAccountEntity()).toList();
  }

  @override
  Future<UserAccountEntity> createUser({
    required String fullName,
    required String username,
    required String password,
    required AppRole role,
  }) async {
    final exists = await dataSource.usernameExists(username.trim());
    if (exists) {
      throw AppException('اسم المستخدم "$username" مستخدم بالفعل - اختر اسماً آخر');
    }

    final row = await dataSource.createUser(
      fullName: fullName.trim(),
      username: username.trim(),
      passwordHash: PasswordHasher.hash(password),
      role: role.name,
    );

    await auditLogger.log(
      actionType: 'USER_CREATED',
      tableName: 'users',
      recordId: row.id.toString(),
      newValue: 'username=${row.username}, role=${role.name}',
    );

    return row.toAccountEntity();
  }

  @override
  Future<void> setActive(int userId, bool isActive) async {
    await dataSource.setActive(userId, isActive);
    await auditLogger.log(
      actionType: isActive ? 'USER_ACTIVATED' : 'USER_DEACTIVATED',
      tableName: 'users',
      recordId: userId.toString(),
    );
  }

  @override
  Future<void> resetPassword(int userId, String newPassword) async {
    await dataSource.resetPassword(userId, PasswordHasher.hash(newPassword));
    await auditLogger.log(
      actionType: 'PASSWORD_RESET',
      tableName: 'users',
      recordId: userId.toString(),
    );
  }

  @override
  Future<void> adminChangeUserPassword({
    required int actingUserId,
    required int targetUserId,
    required String newPassword,
  }) async {
    final actor = await dataSource.getUserById(actingUserId);
    if (actor == null || !actor.isActive || !RoleGuard.isAdminRoleName(actor.role)) {
      throw const AppException('مرفوض أمنياً: تغيير كلمات مرور المستخدمين متاح للمدير فقط.');
    }

    final cleanPass = newPassword.trim();
    if (cleanPass.length < 4) {
      throw const AppException('كلمة المرور الجديدة يجب أن تكون 4 أحرف على الأقل.');
    }

    final target = await dataSource.getUserById(targetUserId);
    if (target == null) {
      throw const AppException('المستخدم المطلوب غير موجود في النظام.');
    }

    await dataSource.resetPassword(targetUserId, PasswordHasher.hash(cleanPass));

    // توثيق أمني في audit_log بدون أي كلمة مرور صريحة نهائياً
    await auditLogger.log(
      actionType: 'USER_PASSWORD_CHANGED',
      tableName: 'users',
      recordId: targetUserId.toString(),
      userId: actor.id,
      newValue: '{"targetUsername":"${target.username}","changedByAdmin":"${actor.username}","passwordChanged":true}',
    );
  }

  @override
  Future<UserAccountEntity> updateOwnAdminCredentials({
    required int actingUserId,
    required String currentPassword,
    String? newUsername,
    String? newPassword,
  }) async {
    final actor = await dataSource.getUserById(actingUserId);
    if (actor == null || !actor.isActive || !RoleGuard.isAdminRoleName(actor.role)) {
      throw const AppException('مرفوض أمنياً: تعديل بيانات دخول المدير متاح للمدير فقط.');
    }

    if (currentPassword.isEmpty || !PasswordHasher.verify(currentPassword, actor.passwordHash)) {
      throw const AppException('كلمة المرور الحالية غير صحيحة.');
    }

    final trimmedUser = newUsername?.trim();
    final trimmedPass = newPassword?.trim();

    final usernameChanged = trimmedUser != null && trimmedUser.isNotEmpty && trimmedUser != actor.username;
    final passwordChanged = trimmedPass != null && trimmedPass.isNotEmpty;

    if (trimmedUser != null && trimmedUser.isEmpty) {
      throw const AppException('اسم المستخدم لا يمكن أن يكون فارغاً.');
    }
    if (!usernameChanged && !passwordChanged) {
      throw const AppException('لم يتم إجراء أي تغيير — أدخل اسم مستخدم جديد أو كلمة مرور جديدة.');
    }
    if (usernameChanged) {
      if (trimmedUser.length < 3) {
        throw const AppException('اسم المستخدم يجب أن يكون 3 أحرف على الأقل.');
      }
      final dup = await dataSource.usernameExistsExcluding(trimmedUser, actingUserId);
      if (dup) {
        throw AppException('اسم المستخدم "$trimmedUser" مستخدم بالفعل لحساب آخر — اختر اسماً آخر.');
      }
    }
    if (passwordChanged && trimmedPass.length < 4) {
      throw const AppException('كلمة المرور الجديدة يجب أن تكون 4 أحرف على الأقل.');
    }

    final updatedRow = await dataSource.updateCredentials(
      userId: actingUserId,
      newUsername: usernameChanged ? trimmedUser : null,
      newPasswordHash: passwordChanged ? PasswordHasher.hash(trimmedPass) : null,
    );

    // توثيق أمني في audit_log بدون أي كلمة مرور كنص صريح
    await auditLogger.log(
      actionType: 'ADMIN_CREDENTIALS_UPDATED',
      tableName: 'users',
      recordId: actor.id.toString(),
      userId: actor.id,
      oldValue: '{"username":"${actor.username}"}',
      newValue: '{"username":"${updatedRow.username}","usernameChanged":$usernameChanged,"passwordChanged":$passwordChanged}',
    );

    return updatedRow.toAccountEntity();
  }
}
