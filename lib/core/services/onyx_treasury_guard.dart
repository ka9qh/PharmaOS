// خدمة الحماية المحاسبية الذكية للخزينة والدرج (معيار أونكس المحاسبي المتقدم) - PharmaOS Onyx Treasury Guard
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../database/app_database.dart';
import '../di/service_locator.dart';
import 'cloud_sync_service.dart';
import 'shift_manager_service.dart';
import '../../features/accounting/domain/entities/accounting_entities.dart';
import '../../features/accounting/domain/repositories/general_ledger_repository.dart';
import '../../features/cash_register/data/datasources/cash_register_datasource.dart';

class WalletBalanceInfo {
  final int id;
  final String name;
  final double balance;

  const WalletBalanceInfo({
    required this.id,
    required this.name,
    required this.balance,
  });
}

/// شريحة تمويل واحدة لعملية دفع/تسديد (قد تكون من الدرج، أو من محفظة إلكترونية محددة، أو من تمويل المدير)
class PaymentFundingSlice {
  final String paymentMethod; // 'نقدي' | 'محفظة' | 'تمويل المدير'
  final int? walletId;
  final String? walletName;
  final double amount;

  const PaymentFundingSlice({
    required this.paymentMethod,
    this.walletId,
    this.walletName,
    required this.amount,
  });

  bool get isCash {
    final m = paymentMethod.trim().toLowerCase();
    return m.isEmpty || m == 'نقدي' || m == 'نقد' || m == 'cash';
  }

  bool get isOwnerFunding =>
      paymentMethod.trim() == 'تمويل المدير' ||
      paymentMethod.trim() == 'جاري المالك';

  bool get isWallet => !isCash && !isOwnerFunding;

  String get displayLabel {
    if (isOwnerFunding) return 'تمويل المدير';
    if (isCash) return 'نقدي (الدرج)';
    if (walletName != null && walletName!.trim().isNotEmpty) {
      return 'محفظة ($walletName)';
    }
    return 'محفظة إلكترونية';
  }
}

enum OnyxDeficitAction {
  payAvailableAndCreditRemainder,
  ownerFundsDeficit,
  fullCredit,
  adjustToAvailableOnly,
  cancel,
}

class OnyxGuardResolution {
  final bool approved;
  final double finalPaidAmount;
  final double ownerInjectedAmount;
  final OnyxDeficitAction? chosenAction;

  const OnyxGuardResolution({
    required this.approved,
    required this.finalPaidAmount,
    this.ownerInjectedAmount = 0.0,
    this.chosenAction,
  });
}

class OnyxTreasuryGuard {
  static final NumberFormat _fmt = NumberFormat('#,##0.##', 'en');

  /// جلب الرصيد النقدي الفعلي اللحظي المتوفر في درج الصيدلية حالياً
  static Future<double> getAvailableCashInDrawer() async {
    final stats = await ShiftManagerService.getLiveStats();
    return stats.expectedCashInDrawer;
  }

  /// جلب الأرصدة الفعلية اللحظية لجميع المحافظ الإلكترونية (الوارد - المنصرف لكل محفظة من الدفتر الحقيقي)
  static Future<List<WalletBalanceInfo>> getWalletBalances() async {
    if (!sl.isRegistered<AppDatabase>()) return const [];
    final db = sl<AppDatabase>();
    final ds = CashRegisterDataSourceImpl(db);
    final wallets = await ds.getWallets();
    final result = <WalletBalanceInfo>[];
    for (final w in wallets) {
      final txs = await ds.getTransactions(walletId: w.id);
      double bal = 0.0;
      for (final tx in txs) {
        bal += (tx.type == 'IN' ? tx.amount : -tx.amount);
      }
      result.add(WalletBalanceInfo(
        id: w.id,
        name: w.name,
        balance: double.parse(bal.toStringAsFixed(2)),
      ));
    }
    return result;
  }

  /// جلب الرصيد الفعلي لمحفظة إلكترونية محددة
  static Future<WalletBalanceInfo?> getWalletBalance(int walletId) async {
    final all = await getWalletBalances();
    for (final w in all) {
      if (w.id == walletId) return w;
    }
    return null;
  }

  /// التحقق المحاسبي الصارم (طبقة الخدمة) قبل أي صرف نقدي أو من محفظة أو دفع مشترك من عدة محافظ:
  /// يمنع نهائياً الصرف من درج فارغ أو محفظة رصيدها غير كافٍ — ولا يسمح بالتجاوز إلا عبر «تمويل المدير (3101)».
  static Future<void> validateOutflowSlices(List<PaymentFundingSlice> slices) async {
    if (slices.isEmpty) {
      throw Exception('يجب تحديد مصدر دفع واحد على الأقل.');
    }

    double totalCash = 0.0;
    final walletTotals = <int, double>{};
    final walletNames = <int, String>{};

    for (final s in slices) {
      if (s.amount <= 0) {
        throw Exception('يجب أن يكون مبلغ كل مصدر دفع أكبر من صفر.');
      }
      if (s.isOwnerFunding) continue;
      if (s.isCash) {
        totalCash += s.amount;
      } else {
        if (s.walletId == null) {
          throw Exception('يرجى اختيار المحفظة الإلكترونية المحددة للتحقق من رصيدها قبل الدفع.');
        }
        walletTotals[s.walletId!] = (walletTotals[s.walletId!] ?? 0.0) + s.amount;
        if (s.walletName != null && s.walletName!.trim().isNotEmpty) {
          walletNames[s.walletId!] = s.walletName!.trim();
        }
      }
    }

    if (totalCash > 0.01) {
      final drawerCash = await getAvailableCashInDrawer();
      if (totalCash > drawerCash + 0.01) {
        throw Exception(
          'الرصيد النقدي المتوفر في درج الصيدلية (${_fmt.format(drawerCash)} ر.ي) لا يكفي لدفع ${_fmt.format(totalCash)} ر.ي نقداً.\n'
          'استخدم «تمويل المدير» أو «محفظة إلكترونية» بها رصيد كافٍ أو «الدفع المشترك (أونكس)».',
        );
      }
    }

    if (walletTotals.isNotEmpty) {
      final balances = await getWalletBalances();
      final byId = {for (final b in balances) b.id: b};
      for (final entry in walletTotals.entries) {
        final wInfo = byId[entry.key];
        final wName = wInfo?.name ?? walletNames[entry.key] ?? 'محفظة #${entry.key}';
        final avail = wInfo?.balance ?? 0.0;
        if (entry.value > avail + 0.01) {
          throw Exception(
            'رصيد محفظة "$wName" الفعلي (${_fmt.format(avail)} ر.ي) لا يكفي لصرف ${_fmt.format(entry.value)} ر.ي.\n'
            'يرجى تقليل المبلغ من هذه المحفظة أو تقسيم الدفع على عدة محافظ أو استخدام «تمويل المدير».',
          );
        }
      }
    }
  }

  /// حارس الواجهة قبل أي صرف من محفظة إلكترونية (في المصاريف وسداد الفواتير والمرتجعات)
  static Future<bool> guardWalletOutflow(
    BuildContext context, {
    required int? walletId,
    required double requestedAmount,
    required String operationTitle,
  }) async {
    if (requestedAmount <= 0.01) return true;
    if (walletId == null) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('يرجى اختيار المحفظة الإلكترونية أولاً للتحقق من رصيدها.'),
            backgroundColor: Colors.red,
          ),
        );
      }
      return false;
    }
    final info = await getWalletBalance(walletId);
    final avail = info?.balance ?? 0.0;
    final name = info?.name ?? 'المحفظة';
    if (requestedAmount <= avail + 0.01) return true;

    if (context.mounted) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Row(
              children: [
                Icon(Icons.account_balance_wallet_rounded, color: Colors.red.shade700),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'رصيد المحفظة الإلكترونية غير كافٍ (حارس أونكس)',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(operationTitle, style: const TextStyle(color: Colors.blueGrey, fontSize: 12.5)),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.red.shade50,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.red.shade200),
                  ),
                  child: Column(
                    children: [
                      _metricRow('المحفظة المختارة:', name, Colors.black87),
                      const Divider(height: 12),
                      _metricRow('الرصيد المتوفر فعلياً:', '${_fmt.format(avail)} ر.ي', Colors.teal.shade800),
                      const Divider(height: 12),
                      _metricRow('المبلغ المطلوب صرفه:', '${_fmt.format(requestedAmount)} ر.ي', Colors.red.shade800),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                const Text(
                  'ممنوع الصرف من محفظة رصيدها أقل من المبلغ المطلوب. يمكنك تقليل المبلغ، أو اختيار محفظة أخرى، أو الدفع عبر «تمويل المدير» أو «الدفع المشترك من عدة محافظ».',
                  style: TextStyle(fontSize: 12, color: Colors.blueGrey),
                ),
              ],
            ),
            actions: [
              FilledButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('فهمت، تعديل الدفع'),
              ),
            ],
          ),
        ),
      );
    }
    return false;
  }

  /// تسجيل قيد تغذية صندوق رسمي من المدير / جاري المالك (مدين: 1101 الصندوق / دائن: 3101 جاري المالك)
  static Future<int?> recordOwnerCapitalInjection({
    required double amount,
    required String reason,
    int? userId,
  }) async {
    if (amount <= 0) return null;
    final glRepo = sl<GeneralLedgerRepository>();
    await glRepo.seedDefaultAccountsIfEmpty();

    int? cashAccId = await glRepo.getAccountIdByCode('1101');
    int? ownerAccId = await glRepo.getAccountIdByCode('3101');
    if (ownerAccId == null) {
      int? equityHeaderId = await glRepo.getAccountIdByCode('3');
      equityHeaderId ??= await glRepo.addAccount(
        code: '3',
        name: 'حقوق الملكية',
        type: 'Equity',
        isHeader: true,
      );
      ownerAccId = await glRepo.addAccount(
        code: '3101',
        name: 'جاري المالك / تمويل المدير',
        type: 'Equity',
        parentId: equityHeaderId,
      );
    }

    if (cashAccId == null) return null;

    final refNum = 'OWN-INJ-${DateTime.now().millisecondsSinceEpoch.toString().substring(6)}';
    final jeId = await glRepo.postJournalEntry(
      referenceNumber: refNum,
      date: DateTime.now(),
      description: 'تغذية صندوق من المدير لتغطية: $reason',
      source: 'OwnerCapitalInjection',
      createdBy: userId ?? 1,
      lines: [
        JournalEntryLineEntity(
          id: 0,
          journalEntryId: 0,
          accountId: cashAccId,
          accountName: 'صندوق المعرض',
          debit: amount,
          credit: 0,
          description: 'توريد نقدي للدرج من المدير ($reason)',
        ),
        JournalEntryLineEntity(
          id: 0,
          journalEntryId: 0,
          accountId: ownerAccId,
          accountName: 'جاري المالك / تمويل المدير',
          debit: 0,
          credit: amount,
          description: 'تمويل نقدي من المدير ($reason)',
        ),
      ],
    );

    CloudSyncService.scheduleSync(reason: 'owner_capital_injection_$jeId');
    return jeId;
  }

  /// فحص الرصيد النقدي قبل أي عملية شراء أو سداد مورد أو صرف مصروف وإظهار خيارات أونكس الذكية عند وجود عجز
  static Future<OnyxGuardResolution> guardCashOutflow(
    BuildContext context, {
    required double requestedCash,
    required String operationTitle,
    String partyName = 'المورد',
    bool canDeferRemainderAsDebt = true,
    bool canConvertFullToCredit = false,
    bool allowAdjustToAvailable = false,
    int? userId,
  }) async {
    if (requestedCash <= 0.01) {
      return OnyxGuardResolution(
        approved: true,
        finalPaidAmount: requestedCash,
      );
    }

    final availableCash = await getAvailableCashInDrawer();
    if (requestedCash <= availableCash + 0.01) {
      return OnyxGuardResolution(
        approved: true,
        finalPaidAmount: requestedCash,
      );
    }

    final deficit = (requestedCash - availableCash).clamp(0.0, double.infinity);
    if (!context.mounted) {
      return const OnyxGuardResolution(approved: false, finalPaidAmount: 0);
    }

    OnyxDeficitAction selected = canDeferRemainderAsDebt && availableCash > 0
        ? OnyxDeficitAction.payAvailableAndCreditRemainder
        : OnyxDeficitAction.ownerFundsDeficit;

    final chosen = await showDialog<OnyxDeficitAction>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            title: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.amber.shade50,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(Icons.account_balance_wallet_rounded, color: Colors.amber.shade900),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'تنبيه الرصيد الفعلي بالصندوق (محاسبة أونكس الذكية)',
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                      ),
                      Text(
                        operationTitle,
                        style: const TextStyle(fontSize: 12, color: Colors.blueGrey),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: 500,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFFBEB),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.amber.shade300),
                      ),
                      child: Column(
                        children: [
                          _metricRow('المبلغ المطلوب دفعه نقداً:', '${_fmt.format(requestedCash)} ر.ي', Colors.black87),
                          const Divider(height: 14),
                          _metricRow('الرصيد النقدي الفعلي المتوفر بالدرج الآن:', '${_fmt.format(availableCash)} ر.ي', Colors.teal.shade800),
                          const Divider(height: 14),
                          _metricRow('مقدار العجز (أعلى من رصيد الدرج بـ):', '${_fmt.format(deficit)} ر.ي', Colors.red.shade800),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    const Text(
                      'اختر المعالجة المحاسبية الدقيقة لهذه العملية:',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                    ),
                    const SizedBox(height: 8),
                    if (canDeferRemainderAsDebt && availableCash > 0)
                      _optionTile(
                        value: OnyxDeficitAction.payAvailableAndCreditRemainder,
                        groupValue: selected,
                        onChanged: (v) => setS(() => selected = v),
                        icon: Icons.splitscreen_rounded,
                        color: Colors.blue.shade700,
                        title: 'دفع المتوفر بالدرج والباقي دين (آجل)',
                        subtitle:
                            'يُسحب ${_fmt.format(availableCash)} ر.ي فقط من الدرج، ويُقيّد المتبقي (${_fmt.format(deficit)} ر.ي) ذمة دائنة لصالح $partyName.',
                      ),
                    _optionTile(
                      value: OnyxDeficitAction.ownerFundsDeficit,
                      groupValue: selected,
                      onChanged: (v) => setS(() => selected = v),
                      icon: Icons.person_add_alt_1_rounded,
                      color: Colors.teal.shade700,
                      title: 'المدير يقدّم مبلغ العجز (${_fmt.format(deficit)} ر.ي) وتُدفع بالكامل',
                      subtitle:
                          'يُسجّل قيد تغذية صندوق رسمي من (جاري المالك 3101 -> الصندوق 1101) بقيمة ${_fmt.format(deficit)} ر.ي ثم يُسدد كامل المبلغ (${_fmt.format(requestedCash)} ر.ي).',
                    ),
                    if (canConvertFullToCredit)
                      _optionTile(
                        value: OnyxDeficitAction.fullCredit,
                        groupValue: selected,
                        onChanged: (v) => setS(() => selected = v),
                        icon: Icons.receipt_long_rounded,
                        color: Colors.deepOrange.shade700,
                        title: 'تسجيل الفاتورة بالكامل كدين (آجل - 0 مدفوع)',
                        subtitle:
                            'يبقى رصيد الدرج كما هو (${_fmt.format(availableCash)} ر.ي) وتُقيّد كامل القيمة في حساب $partyName.',
                      ),
                    if (allowAdjustToAvailable && availableCash > 0)
                      _optionTile(
                        value: OnyxDeficitAction.adjustToAvailableOnly,
                        groupValue: selected,
                        onChanged: (v) => setS(() => selected = v),
                        icon: Icons.tune_rounded,
                        color: Colors.indigo.shade700,
                        title: 'تعديل المبلغ إلى المتوفر في الدرج فقط (${_fmt.format(availableCash)} ر.ي)',
                        subtitle: 'يتم اعتماد السند بقيمة الرصيد المتوفر فعلياً في الدرج فقط دون عجز.',
                      ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, OnyxDeficitAction.cancel),
                child: const Text('إلغاء ومراجعة المبلغ'),
              ),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF0F766E),
                  foregroundColor: Colors.white,
                ),
                onPressed: () => Navigator.pop(ctx, selected),
                icon: const Icon(Icons.verified_rounded, size: 18),
                label: const Text('اعتماد المعالجة المحاسبية'),
              ),
            ],
          ),
        ),
      ),
    );

    if (chosen == null || chosen == OnyxDeficitAction.cancel) {
      return const OnyxGuardResolution(
        approved: false,
        finalPaidAmount: 0,
        chosenAction: OnyxDeficitAction.cancel,
      );
    }

    switch (chosen) {
      case OnyxDeficitAction.payAvailableAndCreditRemainder:
      case OnyxDeficitAction.adjustToAvailableOnly:
        return OnyxGuardResolution(
          approved: true,
          finalPaidAmount: availableCash,
          chosenAction: chosen,
        );
      case OnyxDeficitAction.fullCredit:
        return const OnyxGuardResolution(
          approved: true,
          finalPaidAmount: 0.0,
          chosenAction: OnyxDeficitAction.fullCredit,
        );
      case OnyxDeficitAction.ownerFundsDeficit:
        await recordOwnerCapitalInjection(
          amount: deficit,
          reason: operationTitle,
          userId: userId,
        );
        return OnyxGuardResolution(
          approved: true,
          finalPaidAmount: requestedCash,
          ownerInjectedAmount: deficit,
          chosenAction: OnyxDeficitAction.ownerFundsDeficit,
        );
      case OnyxDeficitAction.cancel:
        return const OnyxGuardResolution(approved: false, finalPaidAmount: 0);
    }
  }

  static Widget _metricRow(String label, String value, Color valueColor) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
        Text(
          value,
          style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: valueColor),
        ),
      ],
    );
  }

  static Widget _optionTile({
    required OnyxDeficitAction value,
    required OnyxDeficitAction groupValue,
    required ValueChanged<OnyxDeficitAction> onChanged,
    required IconData icon,
    required Color color,
    required String title,
    required String subtitle,
  }) {
    final isSelected = value == groupValue;
    return GestureDetector(
      onTap: () => onChanged(value),
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: isSelected ? color.withValues(alpha: 0.08) : Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isSelected ? color : Colors.grey.shade300,
            width: isSelected ? 1.6 : 1.0,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Radio<OnyxDeficitAction>(
              value: value,
              groupValue: groupValue,
              activeColor: color,
              onChanged: (v) {
                if (v != null) onChanged(v);
              },
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(icon, size: 17, color: color),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          title,
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                            color: isSelected ? color : Colors.black87,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    style: const TextStyle(fontSize: 11.5, color: Colors.blueGrey, height: 1.35),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

