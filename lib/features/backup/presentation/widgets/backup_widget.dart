import 'package:flutter/material.dart';
import '../../domain/entities/backup_entity.dart';

class BackupFileTile extends StatelessWidget {
  final BackupFileInfo backup;
  final VoidCallback? onRestore;

  const BackupFileTile({
    super.key,
    required this.backup,
    this.onRestore,
  });

  String _formatDateTime(DateTime dt) {
    final two = (int v) => v.toString().padLeft(2, '0');
    return '${dt.year}-${two(dt.month)}-${two(dt.day)} ${two(dt.hour)}:${two(dt.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 6),
      child: ListTile(
        leading: const Icon(Icons.save_outlined, color: Colors.teal),
        title: Text(backup.fileName, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        subtitle: Text('${_formatDateTime(backup.createdAt)} • ${backup.sizeReadable}\n${backup.filePath}',
            style: const TextStyle(fontSize: 11)),
        isThreeLine: true,
        trailing: onRestore != null
            ? FilledButton.tonalIcon(
                icon: const Icon(Icons.restore_rounded, size: 16),
                label: const Text('استعادة'),
                onPressed: onRestore,
              )
            : null,
      ),
    );
  }
}
