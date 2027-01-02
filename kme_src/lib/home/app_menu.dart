import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../accounts/accounts_screen.dart';
import '../amc/amc_screen.dart';
import '../billing/return_screen.dart';
import '../common/kme_theme.dart';
import '../direct_sell/ds_money_screens.dart';
import '../direct_sell/ds_cancel_bill_screen.dart';
import '../inventory/inventory_screen.dart';
import '../license/license_screen.dart';
import '../purchase/grn_screen.dart';
import '../repair/repair_screen.dart';
import '../reports/report_center_screen.dart';
import '../service/service_screens.dart';
import '../eod/eod_screen.dart';
import '../reports/custom_report.dart';
import '../staff/session.dart';
import '../tools/tools_screens.dart';
import '../purchase/grn_payment_screen.dart';
import '../purchase/grn_import_screen.dart';
import '../staff/staff_screens.dart';
import '../settings/backup_screen.dart';
import '../settings/settings_screen.dart';
import '../settings/system_speed_screen.dart';
import '../vat/vat_screen.dart';
import '../warranty/warranty_screen.dart';

/// One line of a desktop menu. Exactly one of [page], [report], [action] is
/// set; with none of them the entry is "Soon" (screen not built yet).
class MenuEntry {
  final String label;
  final Widget Function()? page;
  final String? report;
  final Future<void> Function(BuildContext)? action;
  const MenuEntry(this.label, {this.page, this.report, this.action});
  bool get ready => page != null || report != null || action != null;
}

/// Which permission (if any) a menu line needs -- same keys as the desktop.
String? permOf(MenuEntry e) {
  const adminReports = {'pnl', 'balance_sheet', 'audit_log', 'txn_ledger', 'cash_bank', 'ds_recon', 'ds_adjusted'};
  if (e.report != null) {
    if (adminReports.contains(e.report)) return 'admin_financial_reports';
    if (e.report == 'dashboard') return 'dashboard';
    if (e.report!.startsWith('ds_')) return 'direct_sell';
    if (e.report == 'eod_fixlog') return 'eod_close';
    return 'reports_basic';
  }
  final l = e.label;
  if (l.contains('Staff Users')) return 'admin_settings_backup';
  if (l.contains('Backup / Restore') || l == '⚙️ Settings') return 'admin_settings_backup';
  if (l.contains('EOD Close')) return 'eod_close';
  if (l.contains('Custom Report')) return 'admin_financial_reports';
  if (l.contains('Stock Workbench') || l.contains('Total Stock')) return 'stock_view';
  if (l.contains('New Purchase') || l.contains('GRN')) return 'vendor_grn';
  if (l.contains('Cash & Bank Ledger')) return 'accounts_ledger';
  if (l.contains('Sales Return')) return 'sales_return';
  if (l.contains('Cancel Bill')) return 'direct_sell';
  if (l.contains('Repair') || l.contains('AMC') || l.contains('Warranty Management')) return 'repair_service';
  if (l.contains('(isolated)') || l.contains('Advance / Proforma')) return 'direct_sell';
  return null;
}

class AppMenu {
  final String name;
  final List<MenuEntry> items;
  const AppMenu(this.name, this.items);
}

/// Search every menu line by name and open it (desktop Ctrl+K palette).
Future<void> commandPalette(BuildContext context) async {
  final q = TextEditingController();
  final picked = await showDialog<MenuEntry>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) {
        final w = q.text.trim().toLowerCase();
        final hits = <MenuEntry>[
          for (final m in appMenus)
            for (final e in m.items)
              if (e.ready && e.action != commandPalette && (w.isEmpty || '${m.name} ${e.label}'.toLowerCase().contains(w))) e
        ];
        return AlertDialog(
          title: const Text('⚡ Command Palette'),
          content: SizedBox(
            width: 420,
            height: 420,
            child: Column(children: [
              TextField(key: const Key('cp-q'), controller: q, autofocus: true, onChanged: (_) => set(() {}), decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'কী খুলবেন? লিখুন', border: OutlineInputBorder(), isDense: true)),
              const SizedBox(height: 6),
              Expanded(
                child: ListView.builder(
                  key: const Key('cp-list'),
                  itemCount: hits.length,
                  itemBuilder: (_, i) => ListTile(key: Key('cp-hit-$i'), dense: true, title: Text(hits[i].label), onTap: () => Navigator.pop(ctx, hits[i])),
                ),
              ),
            ]),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('বন্ধ'))],
        );
      },
    ),
  );
  if (picked == null || !context.mounted) return;
  final need = permOf(picked);
  if (need != null && !KmeSession.instance.has(need) && !await askAdminPassword(context)) return;
  if (!context.mounted) return;
  if (picked.report != null) {
    await openReportById(context, picked.report!);
  } else if (picked.page != null) {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => picked.page!()));
  } else if (picked.action != null) {
    await picked.action!(context);
  }
}

bool _full = false;

Future<void> _toggleFull(BuildContext c) async {
  _full = !_full;
  await SystemChrome.setEnabledSystemUIMode(_full ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge);
}

Future<void> _exit(BuildContext c) async {
  final ok = await showDialog<bool>(
    context: c,
    builder: (ctx) => AlertDialog(
      title: const Text('Exit'),
      content: const Text('অ্যাপ বন্ধ করবেন?'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('না')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('হ্যাঁ')),
      ],
    ),
  );
  if (ok == true) await SystemNavigator.pop();
}

/// Same menus, same names and same order as the desktop menu bar.
final List<AppMenu> appMenus = [
  AppMenu('File', [
    MenuEntry('💾 Backup / Restore / Email', page: () => const BackupScreen()),
    MenuEntry('☁ Cloud Sync (Multi-Counter)', page: () => const CloudSyncScreen()),
    MenuEntry('🗃️ Stock Workbench', page: () => const InventoryScreen()),
    const MenuEntry('📄 Quotations / Estimate', report: 'quotations'),
    MenuEntry('🏦 Cash & Bank Ledger (Contra)', page: () => const AccountsScreen()),
    MenuEntry('🔄 Switch Staff User', action: switchStaffUser),
    MenuEntry('🔒 Lock Admin', action: lockAdminNow),
    MenuEntry('⛶ Full Screen', action: _toggleFull),
    MenuEntry('🚪 Exit', action: _exit),
  ]),
  AppMenu('Inventory', [
    MenuEntry('📦 Total Stock', page: () => const InventoryScreen()),
    const MenuEntry('🔢 Serial Number Inventory', report: 'serial_inventory'),
    const MenuEntry('🔻 Low Stock Alert', report: 'low_stock'),
    const MenuEntry('🏷️ Price History', report: 'price_history'),
    const MenuEntry('📦 Stock Valuation', report: 'stock_valuation'),
    const MenuEntry('📥 Purchase Report', report: 'purchase'),
    const MenuEntry('🛡️ Product Warranty Details', report: 'product_warranty'),
    const MenuEntry('📦 Pack/Extra Barcodes', report: 'pack_barcodes'),
    const MenuEntry('🏷️ Barcode Labels (Sticker Print)', report: 'barcode_labels'),
    const MenuEntry('📷 Barcode Scan Log', report: 'barcode_scans'),
    MenuEntry('🧾 New Purchase (GRN)', page: () => const GrnScreen()),
    const MenuEntry('📋 GRN Register', report: 'grn_register'),
    MenuEntry('📥 Import GRN (PDF / Excel)', page: () => const GrnImportScreen()),
    MenuEntry('💵 Vendor Payment (GRN wise)', page: () => const GrnPaymentScreen()),
    MenuEntry('📜 GRN Purchase & Payment Policy', page: () => const GrnPolicyScreen()),
  ]),
  AppMenu('Report', [
    MenuEntry('📈 Reports Center', page: () => const ReportCenterScreen()),
    MenuEntry('🧩 Custom Report Builder', page: () => const CustomReportBuilderScreen()),
    const MenuEntry('📊 Dashboard', report: 'dashboard'),
    const MenuEntry('🧾 Sales Report', report: 'sales'),
    const MenuEntry('↩ Sales Return Report', report: 'sales_returns'),
    const MenuEntry('💰 Collection / Payment', report: 'collection'),
    const MenuEntry('💳 Due Collection (with Discount)', report: 'due_collections'),
    const MenuEntry('💸 Expense Report', report: 'exp_register'),
    const MenuEntry('💸 Expense Category + Budget', report: 'exp_category'),
    const MenuEntry('💸 Expense Payable (Due)', report: 'exp_payable'),
    const MenuEntry('💸 Expense Payments Ledger', report: 'exp_payments'),
    const MenuEntry('📈 Item wise Profit', report: 'item_profit'),
    const MenuEntry('📅 Day Close / Cash', report: 'day_close'),
    MenuEntry('🌙 EOD Close Wizard (guided)', page: () => const EodWizardScreen()),
    const MenuEntry('🌙 EOD Fix Log', report: 'eod_fixlog'),
    const MenuEntry('📋 Daily Income Statement', report: 'daily_income'),
    const MenuEntry('💹 Profit & Loss', report: 'pnl'),
    const MenuEntry('⚖️ Balance Sheet', report: 'balance_sheet'),
    const MenuEntry('🏦 Cash & Bank Ledger', report: 'cash_bank'),
    const MenuEntry('📜 Transaction Ledger (Audit)', report: 'txn_ledger'),
  ]),
  AppMenu('Service', [
    MenuEntry('🛠️ Repair & Maintenance Module', page: () => const RepairScreen()),
    MenuEntry('➕ New Repair Ticket', page: () => const RepairScreen()),
    MenuEntry('📄 New AMC Contract', page: () => const AmcScreen()),
    MenuEntry('✅ AMC Visits (mark done)', page: () => const AmcVisitsScreen()),
    const MenuEntry('📊 Service Summary', report: 'service_summary'),
    const MenuEntry('🛡️ Warranty vs Paid', report: 'warranty_vs_paid'),
    MenuEntry('🛠 Warranty Management', page: () => const WarrantyScreen()),
    const MenuEntry('🛡️ Product Warranty Details', report: 'product_warranty'),
    const MenuEntry('📄 AMC & Maintenance', report: 'amc'),
    const MenuEntry('🔧 Spare Parts Usage', report: 'spare_parts'),
    const MenuEntry('👨‍🔧 Technician Performance', report: 'technician'),
    const MenuEntry('📜 Client Service History', report: 'client_service'),
    MenuEntry('⚙️ Service Settings', page: () => const ServiceSettingsScreen()),
  ]),
  AppMenu('Direct Sell', [
    const MenuEntry('🧾 Bills Report (isolated)', report: 'ds_bills'),
    MenuEntry('🚫 Cancel Bill 🔒', page: () => const DsCancelBillScreen()),
    const MenuEntry('📡 Channel Watch', report: 'ds_channel'),
    MenuEntry('💰 Due Collection (isolated)', page: () => const DsCollectionScreen()),
    MenuEntry('↩ Sales Return / Refund (isolated)', page: () => const DsReturnScreen()),
    MenuEntry('💸 Expense (isolated)', page: () => const DsExpenseScreen()),
    MenuEntry('🧾 Advance / Proforma Receipt', page: () => const DsAdvanceScreen()),
    const MenuEntry('📄 Client Statement (isolated)', report: 'ds_statement'),
    const MenuEntry('🧮 Monthly/Yearly Reconciliation (Post) 🔒', report: 'ds_recon'),
    const MenuEntry('📑 Final/Adjusted Summary 🔒', report: 'ds_adjusted'),
  ]),
  AppMenu('Tools', [
    MenuEntry('⚙️ Settings', page: () => const SettingsScreen()),
    MenuEntry('🏛️ VAT / Mushak · Currency · Language', page: () => const VatScreen()),
    MenuEntry('🏛️ VAT/TAX · Reconciliation · Cash count · Due aging · FX', page: () => const VatScreen()),
    const MenuEntry('📝 Audit Log', report: 'audit_log'),
    MenuEntry('⚡ System Speed & Auto-Optimize', page: () => const SystemSpeedScreen()),
    MenuEntry('👥 Staff Users & Roles 🔒', page: () => const StaffUsersScreen()),
    MenuEntry('🔄 Switch Staff User', action: switchStaffUser),
    MenuEntry('🔑 License / Renew', page: () => const LicenseScreen()),
    MenuEntry('🔒 Lock Admin Now', action: lockAdminNow),
  ]),
  AppMenu('Help', [
    MenuEntry('📘 User Guide (Bangla)', page: () => const UserGuideScreen()),
    const MenuEntry('📜 Transaction Ledger', report: 'txn_ledger'),
    MenuEntry('↩ Sales Return', page: () => const ReturnScreen()),
    MenuEntry('📦 Update From File…', page: () => const UpdateInfoScreen()),
    const MenuEntry('⚡ Ultra Command Palette', action: commandPalette),
    MenuEntry('🩺 Books Doctor', page: () => const BooksDoctorScreen()),
  ]),
];

/// The desktop's menu bar as a horizontally scrolling strip. Tapping a menu
/// opens its list in a bottom sheet (the list scrolls).
class AppMenuBar extends StatelessWidget {
  const AppMenuBar({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      color: KmeColors.menuBar,
      height: 40,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          for (final m in appMenus)
            InkWell(
              key: Key('menu-${m.name}'),
              onTap: () => showAppMenu(context, m),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Center(
                  child: Text(m.name,
                      style: const TextStyle(color: KmeColors.headerFg, fontSize: 14, fontWeight: FontWeight.w500)),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

Future<void> showAppMenu(BuildContext context, AppMenu m) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
    builder: (sheetCtx) => ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(sheetCtx).size.height * 0.8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 10),
          Container(width: 40, height: 4, decoration: BoxDecoration(color: KmeColors.border, borderRadius: BorderRadius.circular(2))),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text('${m.name}  (${m.items.length})',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: KmeColors.accent)),
            ),
          ),
          Flexible(
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: m.items.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (_, i) {
                final e = m.items[i];
                return ListTile(
                  key: Key('menu-item-${m.name}-$i'),
                  minVerticalPadding: 14,
                  title: Text(e.label, style: TextStyle(fontSize: 15, color: e.ready ? KmeColors.text : KmeColors.muted)),
                  trailing: e.ready
                      ? null
                      : const Text('Soon', style: TextStyle(fontSize: 12, color: KmeColors.muted)),
                  onTap: () async {
                    Navigator.pop(sheetCtx);
                    if (!context.mounted) return;
                    final need = permOf(e);
                    if (e.ready && need != null && !KmeSession.instance.has(need) && !await askAdminPassword(context)) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('🔒 ${KmeSession.instance.username} এই ফর্মে ঢুকতে পারবে না (Access Restricted)')),
                        );
                      }
                      return;
                    }
                    if (!context.mounted) return;
                    if (!e.ready) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('${e.label} -- এই স্ক্রিন পরের ধাপে আসবে।')),
                      );
                    } else if (e.report != null) {
                      await openReportById(context, e.report!);
                    } else if (e.page != null) {
                      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => e.page!()));
                    } else {
                      await e.action!(context);
                    }
                  },
                );
              },
            ),
          ),
        ],
      ),
    ),
  );
}
