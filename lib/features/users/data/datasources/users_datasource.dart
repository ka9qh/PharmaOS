import 'package:drift/drift.dart';
import '../../../../core/database/app_database.dart';

abstract class UsersDataSource {
  Future<List<UserRow>> listUsers();
  Future<UserRow?> getUserById(int userId);
  Future<bool> usernameExists(String username);
  Future<bool> usernameExistsExcluding(String username, int excludeUserId);
  Future<UserRow> createUser({
    required String fullName,
    required String username,
    required String passwordHash,
    required String role,
  });
  Future<void> setActive(int userId, bool isActive);
  Future<void> resetPassword(int userId, String newPasswordHash);
  Future<UserRow> updateCredentials({
    required int userId,
    String? newUsername,
    String? newPasswordHash,
  });
}

class UsersDataSourceImpl implements UsersDataSource {
  final AppDatabase _db;
  UsersDataSourceImpl(this._db);

  @override
  Future<List<UserRow>> listUsers() {
    return (_db.select(_db.users)..orderBy([(u) => OrderingTerm.asc(u.fullName)])).get();
  }

  @override
  Future<UserRow?> getUserById(int userId) {
    return (_db.select(_db.users)..where((u) => u.id.equals(userId))).getSingleOrNull();
  }

  @override
  Future<bool> usernameExists(String username) async {
    final existing = await (_db.select(_db.users)..where((u) => u.username.equals(username)))
        .getSingleOrNull();
    return existing != null;
  }

  @override
  Future<bool> usernameExistsExcluding(String username, int excludeUserId) async {
    final existing = await (_db.select(_db.users)
          ..where((u) => u.username.equals(username) & u.id.equals(excludeUserId).not()))
        .getSingleOrNull();
    return existing != null;
  }

  @override
  Future<UserRow> createUser({
    required String fullName,
    required String username,
    required String passwordHash,
    required String role,
  }) async {
    final id = await _db.into(_db.users).insert(
          UsersCompanion.insert(
            fullName: fullName,
            username: username,
            passwordHash: passwordHash,
            role: role,
            mustChangePassword: const Value(true),
          ),
        );
    return (_db.select(_db.users)..where((u) => u.id.equals(id))).getSingle();
  }

  @override
  Future<void> setActive(int userId, bool isActive) async {
    await (_db.update(_db.users)..where((u) => u.id.equals(userId)))
        .write(UsersCompanion(isActive: Value(isActive)));
  }

  @override
  Future<void> resetPassword(int userId, String newPasswordHash) async {
    await (_db.update(_db.users)..where((u) => u.id.equals(userId))).write(
      UsersCompanion(passwordHash: Value(newPasswordHash), mustChangePassword: const Value(false)),
    );
  }

  @override
  Future<UserRow> updateCredentials({
    required int userId,
    String? newUsername,
    String? newPasswordHash,
  }) async {
    await (_db.update(_db.users)..where((u) => u.id.equals(userId))).write(
      UsersCompanion(
        username: newUsername != null ? Value(newUsername) : const Value.absent(),
        passwordHash: newPasswordHash != null ? Value(newPasswordHash) : const Value.absent(),
        mustChangePassword: newPasswordHash != null ? const Value(false) : const Value.absent(),
      ),
    );
    return (_db.select(_db.users)..where((u) => u.id.equals(userId))).getSingle();
  }
}
