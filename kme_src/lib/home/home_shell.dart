import 'package:flutter/material.dart';
import '../staff/session.dart';

import '../common/kme_theme.dart';
import 'app_menu.dart';

import '../accounting/accounting_screen.dart';
import '../accounts/accounts_screen.dart';
import '../amc/amc_screen.dart';
import '../billing/billing_screen.dart';
import '../billing/return_screen.dart';
import '../direct_sell/direct_sell_reconciliation_screen.dart';
import '../due/due_manager_screen.dart';
import '../excel_io/product_import_screen.dart';
import '../excel_io/report_export_screen.dart';
import '../expense/expense_screen.dart';
import '../inventory/inventory_screen.dart';
import '../printing/invoice_print_screen.dart';
import '../purchase/grn_screen.dart';
import '../repair/repair_screen.dart';
import '../reports/report_center_screen.dart';
import '../settings/settings_screen.dart';
import '../vat/vat_screen.dart';
import '../vendor/vendor_ledger_screen.dart';
import '../warranty/warranty_screen.dart';

/// Main menu -- matches kme.py's own module list. Phase B wired up Billing,
/// Inventory/Stock, Due Manager. Phase C1 added Vendor Ledger, GRN/Purchases
/// and Warranty. Phase C2 completes the list: VAT, Repair/Service,
/// Accounting (GL) and Reports -- all 10 modules now have real screens.
class HomeShell extends StatelessWidget {
  const HomeShell({super.key});

  static final _modules = <_Module>[
    _Module('Billing', Icons.point_of_sale, builder: (_) => const BillingScreen()),
    _Module('Sales Return / Refund', Icons.assignment_return, builder: (_) => const ReturnScreen()),
    _Module('Print Invoice', Icons.print, builder: (_) => const InvoicePrintScreen()),
    _Module('Export Reports (Excel)', Icons.table_chart, builder: (_) => const ReportExportScreen()),
    _Module('Product Import/Export (Excel)', Icons.inventory, builder: (_) => const ProductImportScreen()),
    _Module('Inventory / Stock', Icons.inventory_2, builder: (_) => const InventoryScreen()),
    _Module('Due Manager', Icons.account_balance_wallet, builder: (_) => const DueManagerScreen()),
    _Module('Expense', Icons.payments, builder: (_) => const ExpenseScreen()),
    _Module('Vendor Ledger', Icons.handshake, builder: (_) => const VendorLedgerScreen()),
    _Module('GRN / Purchases', Icons.local_shipping, builder: (_) => const GrnScreen()),
    _Module('VAT', Icons.receipt_long, builder: (_) => const VatScreen()),
    _Module('Repair / Service', Icons.build, builder: (_) => const RepairScreen()),
    _Module('AMC Contracts', Icons.event_repeat, builder: (_) => const AmcScreen()),
    _Module('Direct Sell Reconciliation', Icons.fact_check, builder: (_) => const DirectSellReconciliationScreen()),
    _Module('Warranty', Icons.verified_user, builder: (_) => const WarrantyScreen()),
    _Module('Accounts (Cash/Bank/MFS)', Icons.savings, builder: (_) => const AccountsScreen()),
    _Module('Accounting (GL)', Icons.account_balance, builder: (_) => const AccountingScreen()),
    _Module('Reports', Icons.bar_chart, builder: (_) => const ReportCenterScreen()),
    _Module('Settings', Icons.settings, builder: (_) => const SettingsScreen()),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('KME POS'),
        actions: [
          AnimatedBuilder(
            animation: KmeSession.instance,
            builder: (_, __) => Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Center(
                child: Text(
                  '${KmeSession.instance.adminUnlocked ? '🔓' : '🔒'} ${KmeSession.instance.username} (${KmeSession.instance.role})',
                  key: const Key('user-chip'),
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          const AppMenuBar(),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final narrow = constraints.maxWidth < 500;
                return GridView.count(
                  padding: const EdgeInsets.all(12),
                  crossAxisCount: narrow ? 2 : 3,
                  mainAxisSpacing: 10,
                  crossAxisSpacing: 10,
                  childAspectRatio: narrow ? 0.95 : 1.05,
                  children: [
                    for (final m in _modules)
                      Card(
                        child: InkWell(
                          borderRadius: BorderRadius.circular(10),
                          onTap: () {
                            if (m.builder == null) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text('${m.name} -- এই module পরের phase-এ আসবে।')),
                              );
                              return;
                            }
                            Navigator.of(context).push(MaterialPageRoute(builder: m.builder!));
                          },
                          child: Padding(
                            padding: const EdgeInsets.all(6),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(m.icon, size: 28, color: KmeColors.accent),
                                const SizedBox(height: 8),
                                Text(m.name,
                                    textAlign: TextAlign.center,
                                    maxLines: 3,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _Module {
  final String name;
  final IconData icon;
  final WidgetBuilder? builder;
  const _Module(this.name, this.icon, {this.builder});
}
