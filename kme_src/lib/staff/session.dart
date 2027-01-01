// Who is signed in, what they may open, and whether the admin password was
// entered recently -- port of the desktop's CURRENT_USER / kme_has_perm /
// kme_admin_unlocked. In memory only; the admin password itself is never kept.
import 'dart:convert';

import 'package:flutter/foundation.dart';

class KmePerm {
  final String key, label;
  final bool adminOnly;
  const KmePerm(this.key, this.label, this.adminOnly);
}

const List<KmePerm> kmePermissions = [
  KmePerm('pos_billing', 'POS Billing & Checkout', false),
  KmePerm('direct_sell', 'Direct Sell POS (isolated mode)', false),
  KmePerm('direct_sell_recon', 'Direct Sell Reconciliation Post 🔒', true),
  KmePerm('clients_dir', 'Clients Directory', false),
  KmePerm('due_manager', 'Customer Due Collection', false),
  KmePerm('quotations', 'Quotations / Estimates', false),
  KmePerm('sales_return', 'Sales Return & Refund', false),
  KmePerm('repair_service', 'Repair & Service Desk', false),
  KmePerm('expenses', 'Daily Expense Entry', false),
  KmePerm('eod_close', 'End-of-Day Close & Sign-Off 🌙', false),
  KmePerm('stock_view', 'View Stock, Low Stock & Serials', false),
  KmePerm('reports_basic', 'Sales / Purchase / Reports Center', false),
  KmePerm('dashboard', 'Dashboard', false),
  KmePerm('vendor_grn', 'Vendor Ledger & GRN Entry', false),
  KmePerm('accounts_ledger', 'Cash & Bank Ledger (Contra)', false),
  KmePerm('admin_stock_edit', 'Add / Edit / Delete / Import Products & Prices 🔒', true),
  KmePerm('admin_financial_reports', 'P&L, Balance Sheet, Ledger & Audit Log 🔒', true),
  KmePerm('admin_delete_records', 'Delete Expenses / GRN / Backups / Categories 🔒', true),
  KmePerm('admin_settings_backup', 'Settings, Backup/Restore & User Manager 🔒', true),
];

const List<String> kStaffRoles = ['Admin', 'Manager', 'Cashier'];

Map<String, bool> roleDefaultPerms(String role) {
  final adm = role.trim() == 'Admin';
  return {for (final p in kmePermissions) p.key: adm ? true : !p.adminOnly};
}

Map<String, bool> parsePerms(String role, String json) {
  final base = roleDefaultPerms(role);
  if (role.trim() == 'Admin') return base;
  try {
    if (json.trim().isNotEmpty) {
      final o = jsonDecode(json);
      if (o is Map) {
        for (final p in kmePermissions) {
          if (o.containsKey(p.key)) base[p.key] = o[p.key] == true;
        }
      }
    }
  } catch (_) {}
  return base;
}

class KmeSession extends ChangeNotifier {
  KmeSession._();
  static final KmeSession instance = KmeSession._();

  /// How long one correct admin password keeps admin-only things open.
  static const Duration adminTtl = Duration(minutes: 10);

  String username = 'admin';
  String fullName = 'Administrator';
  String role = 'Admin';
  Map<String, bool> perms = roleDefaultPerms('Admin');
  DateTime? _adminUntil;

  bool has(String perm) {
    if (role == 'Admin') return true;
    return perms[perm] ?? false;
  }

  bool get adminUnlocked => _adminUntil != null && DateTime.now().isBefore(_adminUntil!);

  void unlockAdmin() {
    _adminUntil = DateTime.now().add(adminTtl);
    notifyListeners();
  }

  void lockAdmin() {
    _adminUntil = null;
    notifyListeners();
  }

  void signIn(String user, String name, String r, Map<String, bool> p) {
    username = user;
    fullName = name;
    role = r;
    perms = p;
    _adminUntil = null;
    notifyListeners();
  }

  void signOutToAdmin() => signIn('admin', 'Administrator', 'Admin', roleDefaultPerms('Admin'));
}
