import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../due/due_repository.dart';
import '../expense/expense_repository.dart';
import '../reports/reports_repository.dart';
import 'xlsx_builder.dart';

/// Excel export for the reports a shop owner actually shares with an
/// accountant or keeps for their own records -- mirrors desktop's many
/// openpyxl-based "Export to Excel" buttons (Daily Sales Summary, Due
/// list, Expense register), but through one shared [buildXlsxBytes]
/// helper instead of a separate hand-rolled openpyxl block per report.
///
/// SCOPE LIMIT: desktop has far more exportable reports (per-product
/// sales, VAT/Mushak registers, GL trial balance, vendor ledgers,
/// P&L/Balance Sheet, ...) -- this is the "three numbers a shop owner
/// checks every day" slice, the same honest scope [ReportsRepository]
/// itself already documents. Bulk IMPORT (Product/Client/Vendor
/// templates) is a separate, not-yet-built feature -- see the note on
/// [ExcelImportScreen] once that exists.
class ReportExportScreen extends StatefulWidget {
  const ReportExportScreen({super.key});

  @override
  State<ReportExportScreen> createState() => _ReportExportScreenState();
}

class _ReportExportScreenState extends State<ReportExportScreen> {
  bool _busy = false;
  String? _error;

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => _error = 'এক্সপোর্ট ব্যর্থ: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _shareXlsx(String filename, List<String> headers, List<List<Object?>> rows, String sheetName) async {
    final bytes = buildXlsxBytes(sheetName: sheetName, headers: headers, rows: rows);
    await SharePlus.instance.share(
      ShareParams(files: [XFile.fromData(bytes, name: filename, mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet')]),
    );
  }

  Future<void> _exportDailySales() => _run(() async {
        final rows = await ReportsRepository().dailySales(days: 60);
        await _shareXlsx(
          'Daily_Sales_Summary.xlsx',
          const ['Date', 'Bill Count', 'Subtotal', 'Discount', 'Total', 'Paid', 'Due'],
          rows.map((r) => [r.day, r.billCount, r.subtotal, r.discount, r.total, r.paid, r.due]).toList(),
          'Daily Sales',
        );
      });

  Future<void> _exportDueList() => _run(() async {
        final rows = await DueRepository().listWithDue();
        await _shareXlsx(
          'Customer_Due_List.xlsx',
          const ['Customer Name', 'Phone', 'Live Due'],
          rows.map((r) => [r.partyName.isEmpty ? r.partyKey : r.partyName, r.partyPhone, r.liveDue]).toList(),
          'Due List',
        );
      });

  Future<void> _exportExpenseList() => _run(() async {
        final rows = await ExpenseRepository().list(limit: 2000);
        await _shareXlsx(
          'Expense_Register.xlsx',
          const ['Voucher No', 'Date', 'Category', 'Amount', 'Payment Method', 'Payee', 'Description'],
          rows.map((r) => [r.voucherNo, r.date, r.category, r.amount, r.paymentMethod, r.payee, r.description]).toList(),
          'Expenses',
        );
      });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Export Reports (Excel)')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FilledButton.icon(
              onPressed: _busy ? null : _exportDailySales,
              icon: const Icon(Icons.bar_chart),
              label: const Text('Export Daily Sales Summary'),
            ),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: _busy ? null : _exportDueList,
              icon: const Icon(Icons.account_balance_wallet),
              label: const Text('Export Customer Due List'),
            ),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: _busy ? null : _exportExpenseList,
              icon: const Icon(Icons.payments),
              label: const Text('Export Expense Register'),
            ),
            if (_busy) ...[
              const SizedBox(height: 16),
              const Center(child: CircularProgressIndicator()),
            ],
            if (_error != null) ...[
              const SizedBox(height: 16),
              Text(_error!, style: const TextStyle(color: Colors.red)),
            ],
          ],
        ),
      ),
    );
  }
}
