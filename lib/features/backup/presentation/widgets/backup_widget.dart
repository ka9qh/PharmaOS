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
    String two(int v) => v.toString().padLeft(2, '0');
    return '${dt.year}-${two(dt.month)}-${two(dt.day)} ${two(dt.hour)}:${two(dt.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final m = backup.metrics;
    final hasRealData = m != null && !m.isMeaningfullyEmpty;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: hasRealData ? Colors.teal.shade200 : Colors.grey.shade300,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            CircleAvatar(
              backgroundColor: hasRealData ? Colors.teal.shade50 : Colors.blueGrey.shade50,
              child: Icon(
                hasRealData ? Icons.verified_rounded : Icons.save_outlined,
                color: hasRealData ? Colors.teal.shade700 : Colors.blueGrey,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          backup.fileName,
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                          color: Colors.teal.shade50,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          backup.sourceLabel,
                          style: TextStyle(fontSize: 10, color: Colors.teal.shade800, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '📅 ${_formatDateTime(backup.createdAt)}  •  📦 ${backup.sizeReadable}'
                    '${backup.branchLabel.isNotEmpty ? '  •  🏥 ${backup.branchLabel}' : ''}',
                    style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
                  ),
                  if (m != null && m.integrityOk) ...[
                    const SizedBox(height: 4),
                    Text(
                      '📊 ${m.toSummaryLine()}',
                      style: TextStyle(
                        fontSize: 11,
                        color: hasRealData ? Colors.teal.shade900 : Colors.orange.shade800,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (onRestore != null) ...[
              const SizedBox(width: 10),
              FilledButton.tonalIcon(
                icon: const Icon(Icons.restore_rounded, size: 16),
                label: const Text('استعادة'),
                onPressed: onRestore,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
