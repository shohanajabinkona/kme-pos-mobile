import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../common/kme_theme.dart';
import '../db/database_helper.dart';
import '../sync/sync_engine.dart';

const kGrnPolicyText = '''GRN-WISE PURCHASE & PAYMENT POLICY  (ক্রয় ও পেমেন্ট নীতি)
১. প্রতিটি ক্রয় (stock in) অবশ্যই একটি GRN (Goods Received Note)-এর মাধ্যমে হবে। GRN ছাড়া কোনো পণ্য স্টকে ঢুকতে পারবে না।
২. GRN-এ থাকবে: GRN নম্বর (auto), তারিখ, ভেন্ডর, ভেন্ডর ফোন, ইনভয়েস নম্বর, চালান নম্বর, পণ্যের তালিকা (কোড, পরিমাণ, ক্রয়মূল্য), ডিসকাউন্ট, মোট, পরিশোধিত, বাকি এবং স্ট্যাটাস (Unpaid / Partial / Paid)।
৩. GRN সেভ করলেই: স্টক বাড়বে, পণ্যের ক্রয়মূল্য হালনাগাদ হবে, ভেন্ডর লেজারে সবসময় GRN নম্বর দিয়ে এন্ট্রি হবে।
৪. সব ভেন্ডর পেমেন্ট হবে GRN-ভিত্তিক (GRN-wise) — পেমেন্ট কোনো বিলের সাথে নয়, বরং নির্দিষ্ট GRN-এর বিপরীতে। এক GRN-এ একাধিকবার (partial) পেমেন্ট দেওয়া যাবে।
৫. কোনো GRN-এর বাকির চেয়ে বেশি টাকা পেমেন্ট হিসেবে নেওয়া যাবে না।
৬. ডেলিভারি/মাল গ্রহণের সময় GRN প্রিন্ট করে সই নিতে হবে: Received By / Store Keeper / Manager।
৭. GRN-এ দেওয়া ক্রয়মূল্যই ওই পণ্যের সর্বশেষ ক্রয়মূল্য (valuation ও profit হিসাবে ব্যবহৃত হবে)।
৮. পুরোনো (GRN ছাড়া) ক্রয়গুলো সিস্টেম স্বয়ংক্রিয়ভাবে GRN-এ রূপান্তর করে, তাই পুরো ইতিহাস GRN-wise থাকে।
৯. সব GRN ও পেমেন্ট Audit Log-এ থাকে — কে, কখন, কত টাকা করেছে তার হিসাব থাকে।
১০. রিপোর্ট: GRN Register, GRN-wise Payment, GRN Outstanding/Payable।''';

Widget _scaffold(String title, Widget body, {List<Widget>? actions}) => Scaffold(
      appBar: AppBar(title: Text(title), actions: actions),
      body: SafeArea(child: body),
    );

class GrnPolicyScreen extends StatelessWidget {
  const GrnPolicyScreen({super.key});
  @override
  Widget build(BuildContext context) => _scaffold(
        '📜 GRN Purchase & Payment Policy',
        ListView(key: const Key('grn-policy-scroll'), padding: const EdgeInsets.all(14), children: [
          for (final l in kGrnPolicyText.split('\n'))
            Padding(padding: const EdgeInsets.symmetric(vertical: 5), child: Text(l, style: const TextStyle(fontSize: 14, height: 1.4))),
        ]),
        actions: [
          IconButton(
            key: const Key('grn-policy-copy'),
            icon: const Icon(Icons.copy),
            onPressed: () async {
              await Clipboard.setData(const ClipboardData(text: kGrnPolicyText));
              if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('কপি হয়েছে')));
            },
          ),
        ],
      );
}

// ------------------------------------------------------------------ User guide
List<MapEntry<String, String>> parseGuide(String md) {
  final parts = md.trim().split(RegExp(r'^## ', multiLine: true));
  final out = <MapEntry<String, String>>[MapEntry('ভূমিকা', parts.first)];
  for (final p in parts.skip(1)) {
    out.add(MapEntry(p.split('\n').first.trim(), p));
  }
  return out;
}

class UserGuideScreen extends StatefulWidget {
  const UserGuideScreen({super.key});
  @override
  State<UserGuideScreen> createState() => _UserGuideState();
}

class _UserGuideState extends State<UserGuideScreen> {
  List<MapEntry<String, String>> _all = [];
  String _q = '';
  int _sel = 0;
  @override
  void initState() {
    super.initState();
    rootBundle.loadString('assets/user_guide.md').then((s) {
      if (mounted) setState(() => _all = parseGuide(s));
    });
  }

  List<MapEntry<String, String>> get _shown =>
      _all.where((c) => _q.isEmpty || c.value.toLowerCase().contains(_q.toLowerCase())).toList();

  @override
  Widget build(BuildContext context) {
    final shown = _shown;
    if (_sel >= shown.length) _sel = 0;
    return _scaffold(
      '📘 User Guide (Bangla)',
      Column(children: [
        Padding(
          padding: const EdgeInsets.all(8),
          child: TextField(
            key: const Key('guide-search'),
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'খুঁজুন', border: OutlineInputBorder(), isDense: true),
            onChanged: (v) => setState(() {
              _q = v.trim();
              _sel = 0;
            }),
          ),
        ),
        SizedBox(
          height: 46,
          child: ListView(scrollDirection: Axis.horizontal, children: [
            for (var i = 0; i < shown.length; i++)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: ChoiceChip(
                  key: Key('guide-ch-$i'),
                  label: Text(shown[i].key),
                  selected: i == _sel,
                  onSelected: (_) => setState(() => _sel = i),
                ),
              ),
          ]),
        ),
        const Divider(height: 1),
        Expanded(
          child: shown.isEmpty
              ? const Center(child: Text('এই শব্দে কিছু পাওয়া যায়নি।', key: Key('guide-empty')))
              : SingleChildScrollView(
                  key: const Key('guide-body'),
                  padding: const EdgeInsets.all(14),
                  child: SelectableText(shown[_sel].value.trim(), style: const TextStyle(fontSize: 14, height: 1.5)),
                ),
        ),
      ]),
    );
  }
}

// ------------------------------------------------------------------ Books Doctor
class DoctorFinding {
  final String sev, check, detail;
  const DoctorFinding(this.sev, this.check, this.detail);
}

Future<List<DoctorFinding>> runBooksDoctor() async {
  final db = await DatabaseHelper.instance.database;
  final out = <DoctorFinding>[];
  Future<void> step(String name, Future<void> Function() f) async {
    try {
      await f();
    } catch (e) {
      out.add(DoctorFinding('SKIP', name, '$e'.split('\n').first));
    }
  }

  await step('বিল গণিত', () async {
    final r = await db.rawQuery(
        "SELECT bill_no,total,COALESCE(paid_amount,0) p,COALESCE(due_amount,0) d FROM sales "
        "WHERE COALESCE(sale_mode,'STOCK_SELL')='STOCK_SELL' AND COALESCE(status,'Completed')!='Cancelled' "
        "AND (ABS(total-(COALESCE(paid_amount,0)+COALESCE(due_amount,0)))>1 OR total<0 OR COALESCE(paid_amount,0)<0) LIMIT 15");
    for (final x in r) {
      out.add(DoctorFinding('ERROR', 'বিল গণিত গরমিল', '${x['bill_no']}: total=${x['total']} paid=${x['p']} due=${x['d']}'));
    }
    if (r.isEmpty) out.add(const DoctorFinding('OK', 'বিল গণিত সঠিক', 'total = paid + due (সব বিল)'));
  });
  await step('কাস্টমার বকেয়া', () async {
    final r = await db.rawQuery(
        "SELECT c.phone,c.name,COALESCE(c.due_amount,0) t,"
        "(SELECT COALESCE(SUM(s.due_amount),0) FROM sales s WHERE s.customer_phone=c.phone AND COALESCE(s.sale_mode,'STOCK_SELL')='STOCK_SELL' AND COALESCE(s.status,'Completed')!='Cancelled')"
        "-(SELECT COALESCE(SUM(dc.amount_paid+COALESCE(dc.due_discount,0)),0) FROM customer_due_collections dc WHERE dc.customer_phone=c.phone) l FROM clients c LIMIT 500");
    var bad = 0;
    for (final x in r) {
      final t = (x['t'] as num).toDouble(), l = (x['l'] as num).toDouble();
      if ((t - l).abs() > 1) {
        bad++;
        if (bad <= 15) out.add(DoctorFinding('WARN', 'কাস্টমার বকেয়া গরমিল', '${x['phone']} ${x['name']}: টেবিল=$t vs লাইভ=${l.toStringAsFixed(2)}'));
      }
    }
    if (bad == 0) out.add(DoctorFinding('OK', 'কাস্টমার বকেয়া মিলছে', '${r.length} কাস্টমার যাচাই হয়েছে'));
  });
  await step('স্টক', () async {
    final r = await db.rawQuery(
        "SELECT p.code,p.name,COALESCE(p.stock,0) s,(SELECT COALESCE(SUM(b.qty_remaining),0) FROM product_batches b WHERE b.product_id=p.code) b FROM products p LIMIT 2000");
    var bad = 0;
    for (final x in r) {
      if (((x['s'] as num) - (x['b'] as num)).abs() > 0.01) {
        bad++;
        if (bad <= 15) out.add(DoctorFinding('WARN', 'স্টক গরমিল', '${x['code']} ${x['name']}: stock=${x['s']} vs batches=${x['b']}'));
      }
    }
    if (bad == 0) out.add(DoctorFinding('OK', 'স্টক মিলছে', '${r.length} প্রোডাক্ট যাচাই হয়েছে'));
  });
  await step('নেগেটিভ স্টক', () async {
    final r = await db.rawQuery('SELECT product_id,qty_remaining FROM product_batches WHERE qty_remaining < -0.001 LIMIT 10');
    for (final x in r) {
      out.add(DoctorFinding('ERROR', 'নেগেটিভ স্টক', '${x['product_id']}: qty=${x['qty_remaining']}'));
    }
    if (r.isEmpty) out.add(const DoctorFinding('OK', 'নেগেটিভ স্টক নেই', ''));
  });
  await step('ডুপ্লিকেট বিল', () async {
    final r = await db.rawQuery('SELECT bill_no,COUNT(*) n FROM sales GROUP BY bill_no HAVING COUNT(*)>1 LIMIT 10');
    for (final x in r) {
      out.add(DoctorFinding('ERROR', 'ডুপ্লিকেট বিল নম্বর', '${x['bill_no']} x${x['n']}'));
    }
    if (r.isEmpty) out.add(const DoctorFinding('OK', 'বিল নম্বর ইউনিক', ''));
  });
  await step('ট্রায়াল ব্যালান্স', () async {
    final r = await db.rawQuery('SELECT COALESCE(SUM(debit),0) d, COALESCE(SUM(credit),0) c FROM kme_gl_line');
    final d = (r.first['d'] as num).toDouble(), c = (r.first['c'] as num).toDouble();
    if ((d - c).abs() > 1) {
      out.add(DoctorFinding('ERROR', 'GL ডেবিট ≠ ক্রেডিট', 'Dr=${d.toStringAsFixed(2)} Cr=${c.toStringAsFixed(2)}'));
    } else {
      out.add(DoctorFinding('OK', 'GL ডেবিট = ক্রেডিট', d.toStringAsFixed(2)));
    }
  });
  await step('ভেন্ডর বকেয়া', () async {
    final r = await db.rawQuery("SELECT grn_no,total,paid_amount,due_amount FROM grn_header WHERE ABS(total-(COALESCE(paid_amount,0)+COALESCE(due_amount,0)))>1 LIMIT 15");
    for (final x in r) {
      out.add(DoctorFinding('ERROR', 'GRN গণিত গরমিল', '${x['grn_no']}: total=${x['total']} paid=${x['paid_amount']} due=${x['due_amount']}'));
    }
    if (r.isEmpty) out.add(const DoctorFinding('OK', 'GRN গণিত সঠিক', 'total = paid + due'));
  });
  return out;
}

class BooksDoctorScreen extends StatefulWidget {
  const BooksDoctorScreen({super.key});
  @override
  State<BooksDoctorScreen> createState() => _BooksDoctorState();
}

class _BooksDoctorState extends State<BooksDoctorScreen> {
  List<DoctorFinding>? _rows;
  bool _busy = false;
  Future<void> _run() async {
    setState(() => _busy = true);
    final r = await runBooksDoctor();
    if (mounted) setState(() {
      _rows = r;
      _busy = false;
    });
  }

  @override
  void initState() {
    super.initState();
    _run();
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows ?? const <DoctorFinding>[];
    final err = rows.where((r) => r.sev == 'ERROR').length, warn = rows.where((r) => r.sev == 'WARN').length;
    Color col(String s) => switch (s) { 'OK' => const Color(0xFF059669), 'WARN' => const Color(0xFFB45309), 'ERROR' => const Color(0xFFDC2626), _ => KmeColors.muted };
    return _scaffold(
      '🩺 Books Doctor',
      Column(children: [
        Padding(
          padding: const EdgeInsets.all(10),
          child: Row(children: [
            Expanded(child: Text(_busy ? 'যাচাই চলছে...' : 'সম্পন্ন: $err ত্রুটি, $warn সতর্কতা, ${rows.length} চেক', key: const Key('doctor-status'))),
            FilledButton(key: const Key('doctor-run'), onPressed: _busy ? null : _run, child: const Text('🔄 আবার যাচাই')),
          ]),
        ),
        Expanded(
          child: ListView.separated(
            key: const Key('doctor-list'),
            itemCount: rows.length,
            separatorBuilder: (_, __) => const Divider(height: 1),
            itemBuilder: (_, i) => ListTile(
              dense: true,
              leading: Text(rows[i].sev, style: TextStyle(fontWeight: FontWeight.w700, color: col(rows[i].sev))),
              title: Text(rows[i].check),
              subtitle: rows[i].detail.isEmpty ? null : Text(rows[i].detail),
            ),
          ),
        ),
      ]),
    );
  }
}

// ------------------------------------------------------------------ Update from file
class UpdateInfoScreen extends StatelessWidget {
  const UpdateInfoScreen({super.key});
  @override
  Widget build(BuildContext context) => _scaffold(
        '📦 Update From File',
        ListView(key: const Key('update-scroll'), padding: const EdgeInsets.all(16), children: const [
          Text('মোবাইলে সফটওয়্যার আপডেট', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          SizedBox(height: 10),
          Text('ডেস্কটপে এই অপশন আপডেট ZIP বসায়। অ্যান্ড্রয়েডে আপডেট হয় নতুন APK ফাইল ইনস্টল করে: ফাইলটি ফোনে খুলে "Install/Update" চাপুন। একই অ্যাপের ওপর ইনস্টল করলে আপনার ডাটা (বিল, স্টক, হিসাব) মুছে যায় না।', style: TextStyle(height: 1.5)),
          SizedBox(height: 10),
          Text('আপডেটের আগে:\n১. Settings → Backup থেকে ডাটাবেস ব্যাকআপ নিন।\n২. চলমান বিল/GRN শেষ করুন।\n৩. শুধু ডেভেলপারের পাঠানো বিশ্বস্ত APK ইনস্টল করুন।\n৪. ইনস্টল শেষে অ্যাপ খুলে Books Doctor চালিয়ে দেখুন সব মিলছে কিনা।', style: TextStyle(height: 1.6)),
          SizedBox(height: 10),
          Text('ডেটা অন্য ফোনে নিতে: পুরোনো ফোনে Backup নিয়ে ফাইলটি নতুন ফোনে Restore করুন।', style: TextStyle(height: 1.5)),
        ]),
      );
}

// ------------------------------------------------------------------ Cloud Sync settings
class CloudCfg {
  final String server, tenant, token, device;
  final bool enabled;
  const CloudCfg(this.server, this.tenant, this.device, this.token, this.enabled);
  bool get registered => token.isNotEmpty && device.isNotEmpty;
}

class CloudSyncRepository {
  Future<String> _get(String k) async {
    final db = await DatabaseHelper.instance.database;
    final r = await db.query('meta', where: 'key=?', whereArgs: [k], limit: 1);
    return r.isEmpty ? '' : '${r.first['value'] ?? ''}';
  }

  Future<void> _set(String k, String v) async {
    final db = await DatabaseHelper.instance.database;
    await db.rawInsert('INSERT OR REPLACE INTO meta (key,value) VALUES (?,?)', [k, v]);
  }

  Future<CloudCfg> load() async => CloudCfg(await _get('cloud_server'), await _get('cloud_tenant'), await _get('cloud_device_no'),
      await _get('cloud_token'), (await _get('cloud_enabled')) == '1');

  static String cleanServer(String s) {
    var v = s.trim();
    while (v.endsWith('/')) {
      v = v.substring(0, v.length - 1);
    }
    return v;
  }

  void validate(String server, String tenant) {
    final s = cleanServer(server);
    if (!s.startsWith('https://')) throw 'সার্ভারের ঠিকানা https:// দিয়ে শুরু হতে হবে (HTTPS ছাড়া চলবে না)।';
    if (Uri.tryParse(s)?.host.isEmpty ?? true) throw 'সার্ভারের ঠিকানা ঠিক নয়।';
    if (!RegExp(r'^[a-z0-9][a-z0-9-]{0,30}$').hasMatch(tenant.trim().toLowerCase())) throw 'Company ID শুধু ইংরেজি ছোট অক্ষর, সংখ্যা ও - দিয়ে হবে।';
  }

  Future<void> saveConn(String server, String tenant) async {
    validate(server, tenant);
    await _set('cloud_server', cleanServer(server));
    await _set('cloud_tenant', tenant.trim().toLowerCase());
  }

  Future<void> setEnabled(bool on) async {
    if (on && !(await load()).registered) throw 'আগে এই ফোন সার্ভারে রেজিস্টার করুন।';
    await _set('cloud_enabled', on ? '1' : '0');
    if (on) {
      await CloudSyncEngine.instance.start();
    } else {
      CloudSyncEngine.instance.stop();
    }
  }

  Future<void> disconnect() async {
    await _set('cloud_token', '');
    await _set('cloud_device_no', '');
    await _set('cloud_enabled', '0');
    CloudSyncEngine.instance.stop();
    await CloudSyncEngine.instance.uninstall(await DatabaseHelper.instance.database);
  }

  Future<Map<String, dynamic>> request(CloudCfg c, String method, String path, {Map<String, dynamic>? body}) => _http(c, method, path, body: body);

  Future<Map<String, dynamic>> _http(CloudCfg c, String method, String path, {Map<String, dynamic>? body, bool auth = true}) async {
    final cl = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final req = await cl.openUrl(method, Uri.parse(c.server + path));
      req.headers.set('Content-Type', 'application/json');
      req.headers.set('X-Tenant', c.tenant);
      if (auth) {
        req.headers.set('X-Device', c.device);
        req.headers.set('Authorization', 'Bearer ${c.token}');
      }
      if (body != null) req.add(utf8.encode(jsonEncode(body)));
      final res = await req.close().timeout(const Duration(seconds: 25));
      final txt = await res.transform(utf8.decoder).join();
      final j = txt.isEmpty ? <String, dynamic>{} : (jsonDecode(txt) as Map<String, dynamic>);
      if (res.statusCode >= 400) throw '${j['error'] ?? 'সার্ভার ত্রুটি ${res.statusCode}'}';
      return j;
    } finally {
      cl.close(force: true);
    }
  }

  /// Company admin logs in once; this phone gets a device number + secret token.
  Future<void> register(String server, String tenant, String user, String pass, String name) async {
    validate(server, tenant);
    if (user.trim().isEmpty || pass.isEmpty) throw 'ইউজারনেম ও পাসওয়ার্ড দিন।';
    final c = CloudCfg(cleanServer(server), tenant.trim().toLowerCase(), '', '', false);
    final r = await _http(c, 'POST', '/api/device/register',
        body: {'tenant': c.tenant, 'username': user.trim(), 'password': pass, 'name': name.trim().isEmpty ? 'Mobile' : name.trim()}, auth: false);
    await saveConn(server, tenant);
    await _set('cloud_device_no', '${r['device_no']}');
    await _set('cloud_token', '${r['token']}');
  }

  Future<String> status() async {
    final c = await load();
    if (!c.registered) throw 'রেজিস্টার করা নেই।';
    final r = await _http(c, 'GET', '/api/status');
    final devs = (r['devices'] as List?)?.length ?? 0;
    return 'সংযোগ ঠিক আছে · আপনি কাউন্টার ${r['you']} · মোট $devs কাউন্টার · সার্ভার পজিশন ${r['head']}';
  }
}

class CloudSyncScreen extends StatefulWidget {
  const CloudSyncScreen({super.key});
  @override
  State<CloudSyncScreen> createState() => _CloudSyncState();
}

class _CloudSyncState extends State<CloudSyncScreen> {
  final _repo = CloudSyncRepository();
  final _server = TextEditingController(), _tenant = TextEditingController(), _user = TextEditingController(), _pass = TextEditingController(), _name = TextEditingController(text: 'Mobile');
  CloudCfg? _cfg;
  String _msg = '';
  bool _busy = false;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final c = await _repo.load();
    if (!mounted) return;
    setState(() {
      _cfg = c;
      _server.text = c.server;
      _tenant.text = c.tenant;
    });
  }

  Future<void> _do(Future<String?> Function() f) async {
    setState(() => _busy = true);
    try {
      final m = await f();
      _msg = m ?? '';
    } catch (e) {
      _msg = '⚠ $e';
    }
    await _load();
    if (mounted) setState(() => _busy = false);
  }

  InputDecoration _d(String l) => InputDecoration(labelText: l, border: const OutlineInputBorder(), isDense: true);

  @override
  Widget build(BuildContext context) {
    final c = _cfg;
    return _scaffold(
      '☁ Cloud Sync (Multi-Counter)',
      ListView(key: const Key('cloud-scroll'), padding: const EdgeInsets.all(14), children: [
        Text(c == null ? '...' : (c.registered ? '✅ রেজিস্টার্ড — কাউন্টার ${c.device}${c.enabled ? ' · সিঙ্ক চালু' : ' · সিঙ্ক বন্ধ'}' : 'এখনো রেজিস্টার করা নেই'),
            key: const Key('cloud-state'), style: const TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 10),
        TextField(key: const Key('cloud-server'), controller: _server, decoration: _d('সার্ভার (https://r2.example.com)')),
        const SizedBox(height: 8),
        TextField(key: const Key('cloud-tenant'), controller: _tenant, decoration: _d('Company ID')),
        const SizedBox(height: 8),
        if (c != null && !c.registered) ...[
          TextField(key: const Key('cloud-user'), controller: _user, decoration: _d('কোম্পানি অ্যাডমিন ইউজার')),
          const SizedBox(height: 8),
          TextField(key: const Key('cloud-pass'), controller: _pass, obscureText: true, decoration: _d('পাসওয়ার্ড (একবারই লাগবে, সেভ হয় না)')),
          const SizedBox(height: 8),
          TextField(key: const Key('cloud-name'), controller: _name, decoration: _d('এই ফোনের নাম')),
          const SizedBox(height: 10),
          FilledButton(
            key: const Key('cloud-register'),
            onPressed: _busy
                ? null
                : () => _do(() async {
                      await _repo.register(_server.text, _tenant.text, _user.text, _pass.text, _name.text);
                      _pass.clear();
                      return 'রেজিস্ট্রেশন সফল';
                    }),
            child: const Text('এই ফোন রেজিস্টার করুন'),
          ),
        ],
        if (c != null && c.registered) ...[
          SwitchListTile(
            key: const Key('cloud-enable'),
            title: const Text('সিঙ্ক চালু'),
            value: c.enabled,
            onChanged: _busy ? null : (v) => _do(() async {
                  await _repo.setEnabled(v);
                  return null;
                }),
          ),
          Row(children: [
            Expanded(child: OutlinedButton(key: const Key('cloud-test'), onPressed: _busy ? null : () => _do(_repo.status), child: const Text('সংযোগ পরীক্ষা'))),
            const SizedBox(width: 8),
            Expanded(
                child: OutlinedButton(
                    key: const Key('cloud-disconnect'),
                    onPressed: _busy ? null : () => _do(() async {
                          await _repo.disconnect();
                          return 'সংযোগ বিচ্ছিন্ন';
                        }),
                    child: const Text('বিচ্ছিন্ন করুন'))),
          ]),
        ],
        if (c != null && c.registered)
          ValueListenableBuilder<SyncStatus>(
            valueListenable: CloudSyncEngine.instance.status,
            builder: (_, st, __) => Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('অবস্থা: ${const {'off': 'বন্ধ', 'online': '🟢 অনলাইন', 'offline': '🟠 অফলাইন', 'error': '🔴 সমস্যা'}[st.state] ?? st.state}  ·  পাঠানোর অপেক্ষায় ${st.pending}  ·  পাঠানো ${st.pushed}  ·  আনা ${st.pulled}', key: const Key('cloud-live')),
                if (st.lastOk.isNotEmpty) Text('শেষ সফল সিঙ্ক: ${st.lastOk}', style: const TextStyle(fontSize: 12)),
                if (st.lastError.isNotEmpty) Text('⚠ ${st.lastError}', style: const TextStyle(fontSize: 12, color: Colors.red)),
                if (st.negStock.isNotEmpty) Text('নেগেটিভ স্টক (অফলাইনে দুই কাউন্টারে বিক্রি): ${st.negStock.take(5).join('; ')}', style: const TextStyle(fontSize: 12, color: Colors.deepOrange)),
              ]),
            ),
          ),
        if (c != null && c.registered && c.enabled)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(children: [
              Expanded(
                  child: FilledButton(
                      key: const Key('cloud-now'),
                      onPressed: _busy ? null : () => _do(() async {
                            final (p, n) = await CloudSyncEngine.instance.syncNow();
                            return 'সিঙ্ক হয়েছে: পাঠানো $p, আনা $n';
                          }),
                      child: const Text('এখনই সিঙ্ক'))),
              const SizedBox(width: 8),
              Expanded(
                  child: OutlinedButton(
                      key: const Key('cloud-snapshot'),
                      onPressed: _busy ? null : () => _do(() async {
                            final n = await CloudSyncEngine.instance.snapshotToOutbox(await DatabaseHelper.instance.database);
                            return '$n টি রেকর্ড পাঠানোর লাইনে দেওয়া হয়েছে (শুধু প্রথম ডিভাইসে একবার করুন)';
                          }),
                      child: const Text('পুরো ডেটা পাঠান'))),
            ]),
          ),
        const SizedBox(height: 12),
        if (_msg.isNotEmpty) Text(_msg, key: const Key('cloud-msg')),
        const SizedBox(height: 12),
        const Text('ডেটা অফলাইনে ফোনেই থাকে; ইন্টারনেট থাকলে অন্য কাউন্টারের সাথে মেলে। HTTPS ছাড়া সংযোগ নেওয়া হয় না।', style: TextStyle(color: KmeColors.muted, fontSize: 12)),
      ]),
    );
  }
}
