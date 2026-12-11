// شريط اختيار نطاق العرض في تطبيق المدير (الكل / فرع محدد / جهاز كاشير محدد)
import 'package:flutter/material.dart';
import '../models/models.dart';
import '../services/owner_api_service.dart';
import '../theme/owner_theme.dart';

class ScopeFilterBar extends StatelessWidget {
  final OwnerConfig config;
  final VoidCallback onScopeChanged;

  const ScopeFilterBar({
    super.key,
    required this.config,
    required this.onScopeChanged,
  });

  @override
  Widget build(BuildContext context) {
    final isMultiBranch = config.licenseType == 'multi_branch';

    return ValueListenableBuilder<OwnerViewScope>(
      valueListenable: OwnerApiService.activeScope,
      builder: (_, scope, __) {
        return ValueListenableBuilder<List<CloudBranch>>(
          valueListenable: OwnerApiService.branchesNotifier,
          builder: (_, branches, __) {
            return ValueListenableBuilder<List<CloudDevice>>(
              valueListenable: OwnerApiService.devicesNotifier,
              builder: (_, devices, __) {
                final posDevices = devices
                    .where((d) =>
                        d.deviceRole != 'owner_mobile' &&
                        (scope.branchId == null || d.branchId == scope.branchId))
                    .toList();

                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: OwnerTheme.cardDecoration(borderRadius: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            isMultiBranch ? Icons.account_tree_outlined : Icons.store_outlined,
                            size: 16,
                            color: OwnerTheme.primaryTeal,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              isMultiBranch
                                  ? 'باقة متعددة الفروع • ${branches.isEmpty ? 1 : branches.length} فروع • ${posDevices.length} أجهزة'
                                  : 'صيدلية فردية • يدعم عدة أجهزة كاشير (${posDevices.isEmpty ? 1 : posDevices.length} جهاز)',
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: OwnerTheme.primaryTeal,
                              ),
                            ),
                          ),
                          if (scope.branchId != null || scope.deviceId != null)
                            InkWell(
                              onTap: () {
                                OwnerApiService.activeScope.value = OwnerViewScope.all;
                                onScopeChanged();
                              },
                              child: const Text(
                                'عرض الكل',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: OwnerTheme.accentBlue,
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          if (isMultiBranch || branches.length > 1) ...[
                            Expanded(
                              child: _dropdownBox(
                                child: DropdownButtonHideUnderline(
                                  child: DropdownButton<int?>(
                                    value: branches.any((b) => b.id == scope.branchId)
                                        ? scope.branchId
                                        : null,
                                    isDense: true,
                                    isExpanded: true,
                                    items: [
                                      const DropdownMenuItem<int?>(
                                        value: null,
                                        child: Text('الفرع: الكل', style: TextStyle(fontSize: 12)),
                                      ),
                                      ...branches.map(
                                        (b) => DropdownMenuItem<int?>(
                                          value: b.id,
                                          child: Text(
                                            b.name,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(fontSize: 12),
                                          ),
                                        ),
                                      ),
                                    ],
                                    onChanged: (val) {
                                      final bName = val == null
                                          ? 'جميع الفروع'
                                          : branches
                                              .firstWhere((b) => b.id == val)
                                              .name;
                                      OwnerApiService.activeScope.value = OwnerViewScope(
                                        branchId: val,
                                        branchLabel: bName,
                                        deviceId: null,
                                        deviceLabel: 'جميع الأجهزة',
                                      );
                                      onScopeChanged();
                                    },
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                          ],
                          Expanded(
                            child: _dropdownBox(
                              child: DropdownButtonHideUnderline(
                                child: DropdownButton<String?>(
                                  value: posDevices.any((d) => d.deviceId == scope.deviceId)
                                      ? scope.deviceId
                                      : null,
                                  isDense: true,
                                  isExpanded: true,
                                  items: [
                                    const DropdownMenuItem<String?>(
                                      value: null,
                                      child: Text('الجهاز: جميع الأجهزة', style: TextStyle(fontSize: 12)),
                                    ),
                                    ...posDevices.map(
                                      (d) => DropdownMenuItem<String?>(
                                        value: d.deviceId,
                                        child: Text(
                                          d.deviceName,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(fontSize: 12),
                                        ),
                                      ),
                                    ),
                                  ],
                                  onChanged: (val) {
                                    final dName = val == null
                                        ? 'جميع الأجهزة'
                                        : posDevices
                                            .firstWhere((d) => d.deviceId == val)
                                            .deviceName;
                                    OwnerApiService.activeScope.value = OwnerViewScope(
                                      branchId: scope.branchId,
                                      branchLabel: scope.branchLabel,
                                      deviceId: val,
                                      deviceLabel: dName,
                                    );
                                    onScopeChanged();
                                  },
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            );
          },
        );
      },
    );
  }

  Widget _dropdownBox({required Widget child}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: OwnerTheme.subtleBg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: OwnerTheme.borderColor),
      ),
      child: child,
    );
  }
}

