import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:sqflite/sqflite.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const DebtsLedgerApp());
}

class DebtsLedgerApp extends StatelessWidget {
  const DebtsLedgerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'إدارة الديون والذمم',
      debugShowCheckedModeBanner: false,
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: const Color(0xFF0F4C5C),
        fontFamily: 'Roboto',
      ),
      home: const HomeShell(),
    );
  }
}

enum PartyType { customer, supplier }

enum TxKind { debt, payment }

enum PeriodFilter { month, threeMonths, year, all }

class CustomPageModel {
  final int id;
  final String name;
  CustomPageModel({required this.id, required this.name});
  factory CustomPageModel.fromMap(Map<String, dynamic> m) =>
      CustomPageModel(id: m['id'] as int, name: m['name'] as String);
}

class PartyModel {
  final int id;
  final String name;
  final String phone;
  final PartyType type;
  final int? pageId;
  final String? pageName;
  PartyModel({
    required this.id,
    required this.name,
    required this.phone,
    required this.type,
    this.pageId,
    this.pageName,
  });
  factory PartyModel.fromMap(Map<String, dynamic> m) => PartyModel(
        id: m['id'] as int,
        name: m['name'] as String,
        phone: (m['phone'] as String?) ?? '',
        type: (m['type'] as String) == 'supplier'
            ? PartyType.supplier
            : PartyType.customer,
        pageId: m['page_id'] as int?,
        pageName: m['page_name'] as String?,
      );
}

class TxItemModel {
  final int? id;
  final int? txId;
  final String itemLabel;
  final double amount;
  TxItemModel({
    this.id,
    this.txId,
    required this.itemLabel,
    required this.amount,
  });
  factory TxItemModel.fromMap(Map<String, dynamic> m) => TxItemModel(
        id: m['id'] as int?,
        txId: m['tx_id'] as int?,
        itemLabel: m['item_label'] as String,
        amount: (m['amount'] as num).toDouble(),
      );
}

class TxRecordModel {
  final int id;
  final int partyId;
  final String partyName;
  final PartyType partyType;
  final TxKind kind;
  final String currency;
  final double totalAmount;
  final String? imagePath;
  final String createdAt;
  final List<TxItemModel> items;
  TxRecordModel({
    required this.id,
    required this.partyId,
    required this.partyName,
    required this.partyType,
    required this.kind,
    required this.currency,
    required this.totalAmount,
    this.imagePath,
    required this.createdAt,
    required this.items,
  });
}

class QuickChipModel {
  final int id;
  final String label;
  final String scope; // 'item' or 'payment'
  QuickChipModel({required this.id, required this.label, required this.scope});
  factory QuickChipModel.fromMap(Map<String, dynamic> m) => QuickChipModel(
        id: m['id'] as int,
        label: m['label'] as String,
        scope: m['scope'] as String,
      );
}

class ItemStatModel {
  final String label;
  final double totalAmount;
  final int count;
  ItemStatModel({
    required this.label,
    required this.totalAmount,
    required this.count,
  });
}

class LedgerDb {
  static final LedgerDb instance = LedgerDb._();
  LedgerDb._();
  Database? _db;

  Future<Database> get db async {
    if (_db != null) return _db!;
    final dir = await getDatabasesPath();
    final path = p.join(dir, 'debts_ledger.db');
    _db = await openDatabase(
      path,
      version: 1,
      onCreate: (database, version) async {
        await database.execute('''
          CREATE TABLE custom_pages (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            name TEXT NOT NULL UNIQUE
          );
        ''');
        await database.execute('''
          CREATE TABLE parties (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            name TEXT NOT NULL,
            phone TEXT DEFAULT '',
            type TEXT NOT NULL,
            page_id INTEGER REFERENCES custom_pages(id) ON DELETE SET NULL
          );
        ''');
        await database.execute('''
          CREATE TABLE transactions_hdr (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            party_id INTEGER NOT NULL REFERENCES parties(id) ON DELETE CASCADE,
            kind TEXT NOT NULL,
            currency TEXT NOT NULL,
            total_amount REAL NOT NULL,
            image_path TEXT,
            created_at TEXT NOT NULL
          );
        ''');
        await database.execute('''
          CREATE TABLE transaction_lines (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            tx_id INTEGER NOT NULL REFERENCES transactions_hdr(id) ON DELETE CASCADE,
            item_label TEXT NOT NULL,
            amount REAL NOT NULL
          );
        ''');
        await database.execute('''
          CREATE TABLE quick_chips (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            label TEXT NOT NULL,
            scope TEXT NOT NULL
          );
        ''');

        for (final page in ['الديون المتأخرة', 'حسابات نشطة']) {
          await database.insert('custom_pages', {'name': page});
        }
        for (final chip in [
          {'label': 'نقدي', 'scope': 'payment'},
          {'label': 'تحويل بنكي', 'scope': 'payment'},
          {'label': 'شيك', 'scope': 'payment'},
          {'label': 'دفعة جزئية', 'scope': 'payment'},
          {'label': 'بضاعة', 'scope': 'item'},
          {'label': 'سلفة', 'scope': 'item'},
        ]) {
          await database.insert('quick_chips', chip);
        }
      },
    );
    return _db!;
  }

  Future<List<CustomPageModel>> getPages() async {
    final d = await db;
    final rows = await d.query('custom_pages', orderBy: 'id ASC');
    return rows.map(CustomPageModel.fromMap).toList();
  }

  Future<void> addPage(String name) async {
    final d = await db;
    await d.insert(
      'custom_pages',
      {'name': name.trim()},
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  Future<List<PartyModel>> getParties({
    PartyType? type,
    int? pageId,
    bool unassignedOnly = false,
  }) async {
    final d = await db;
    final where = <String>[];
    final args = <dynamic>[];
    if (type != null) {
      where.add('p.type = ?');
      args.add(type == PartyType.supplier ? 'supplier' : 'customer');
    }
    if (pageId != null) {
      where.add('p.page_id = ?');
      args.add(pageId);
    } else if (unassignedOnly) {
      where.add('p.page_id IS NULL');
    }
    final sql = '''
      SELECT p.*, cp.name AS page_name
      FROM parties p
      LEFT JOIN custom_pages cp ON p.page_id = cp.id
      ${where.isEmpty ? '' : 'WHERE ${where.join(' AND ')}'}
      ORDER BY p.id DESC
    ''';
    final rows = await d.rawQuery(sql, args);
    return rows.map(PartyModel.fromMap).toList();
  }

  Future<void> addParty({
    required String name,
    required String phone,
    required PartyType type,
    int? pageId,
  }) async {
    final d = await db;
    await d.insert('parties', {
      'name': name.trim(),
      'phone': phone.trim(),
      'type': type == PartyType.supplier ? 'supplier' : 'customer',
      'page_id': pageId,
    });
  }

  Future<void> movePartyToPage(int partyId, int? pageId) async {
    final d = await db;
    await d.update(
      'parties',
      {'page_id': pageId},
      where: 'id = ?',
      whereArgs: [partyId],
    );
  }

  Future<List<QuickChipModel>> getChips({String? scope}) async {
    final d = await db;
    final rows = await d.query(
      'quick_chips',
      where: scope == null ? null : 'scope = ?',
      whereArgs: scope == null ? null : [scope],
      orderBy: 'id ASC',
    );
    return rows.map(QuickChipModel.fromMap).toList();
  }

  Future<void> addChip(String label, String scope) async {
    final clean = label.trim();
    if (clean.isEmpty) return;
    final d = await db;
    final existing = await d.query(
      'quick_chips',
      where: 'label = ? AND scope = ?',
      whereArgs: [clean, scope],
    );
    if (existing.isEmpty) {
      await d.insert('quick_chips', {'label': clean, 'scope': scope});
    }
  }

  Future<void> addTransaction({
    required int partyId,
    required TxKind kind,
    required String currency,
    required List<TxItemModel> lines,
    String? imagePath,
    String? createdAtIso,
  }) async {
    final d = await db;
    final total = lines.fold<double>(0, (sum, l) => sum + l.amount);
    final now = createdAtIso ?? DateTime.now().toIso8601String();
    await d.transaction((txn) async {
      final txId = await txn.insert('transactions_hdr', {
        'party_id': partyId,
        'kind': kind == TxKind.payment ? 'payment' : 'debt',
        'currency': currency.trim(),
        'total_amount': total,
        'image_path': imagePath,
        'created_at': now,
      });
      for (final line in lines) {
        if (line.amount > 0) {
          await txn.insert('transaction_lines', {
            'tx_id': txId,
            'item_label': line.itemLabel.trim().isEmpty
                ? (kind == TxKind.payment ? 'سداد' : 'بند')
                : line.itemLabel.trim(),
            'amount': line.amount,
          });
        }
      }
    });
  }

  Future<List<TxRecordModel>> getTransactions({
    int? partyId,
    PartyType? partyType,
    DateTime? since,
  }) async {
    final d = await db;
    final where = <String>[];
    final args = <dynamic>[];
    if (partyId != null) {
      where.add('t.party_id = ?');
      args.add(partyId);
    }
    if (partyType != null) {
      where.add('p.type = ?');
      args.add(partyType == PartyType.supplier ? 'supplier' : 'customer');
    }
    if (since != null) {
      where.add('t.created_at >= ?');
      args.add(since.toIso8601String());
    }
    final hdrs = await d.rawQuery('''
      SELECT t.*, p.name AS party_name, p.type AS party_type
      FROM transactions_hdr t
      JOIN parties p ON t.party_id = p.id
      ${where.isEmpty ? '' : 'WHERE ${where.join(' AND ')}'}
      ORDER BY t.created_at ASC, t.id ASC
    ''', args);

    final result = <TxRecordModel>[];
    for (final h in hdrs) {
      final txId = h['id'] as int;
      final lineRows = await d.query(
        'transaction_lines',
        where: 'tx_id = ?',
        whereArgs: [txId],
        orderBy: 'id ASC',
      );
      result.add(
        TxRecordModel(
          id: txId,
          partyId: h['party_id'] as int,
          partyName: h['party_name'] as String,
          partyType: (h['party_type'] as String) == 'supplier'
              ? PartyType.supplier
              : PartyType.customer,
          kind: (h['kind'] as String) == 'payment'
              ? TxKind.payment
              : TxKind.debt,
          currency: h['currency'] as String,
          totalAmount: (h['total_amount'] as num).toDouble(),
          imagePath: h['image_path'] as String?,
          createdAt: h['created_at'] as String,
          items: lineRows.map(TxItemModel.fromMap).toList(),
        ),
      );
    }
    return result;
  }

  Map<String, double> computeBalancesByCurrency(List<TxRecordModel> txs) {
    final debtMap = <String, double>{};
    final payMap = <String, double>{};
    for (final t in txs) {
      if (t.kind == TxKind.debt) {
        debtMap[t.currency] = (debtMap[t.currency] ?? 0) + t.totalAmount;
      } else {
        payMap[t.currency] = (payMap[t.currency] ?? 0) + t.totalAmount;
      }
    }
    final currencies = {...debtMap.keys, ...payMap.keys};
    final balances = <String, double>{};
    for (final c in currencies) {
      balances[c] = (debtMap[c] ?? 0) - (payMap[c] ?? 0);
    }
    return balances;
  }

  List<ItemStatModel> computeItemStats(List<TxRecordModel> txs) {
    final map = <String, ItemStatModel>{};
    for (final tx in txs) {
      for (final line in tx.items) {
        final key = '${line.itemLabel} (${tx.currency})';
        final prev = map[key];
        map[key] = ItemStatModel(
          label: key,
          totalAmount: (prev?.totalAmount ?? 0) + line.amount,
          count: (prev?.count ?? 0) + 1,
        );
      }
    }
    final list = map.values.toList()
      ..sort((a, b) => b.totalAmount.compareTo(a.totalAmount));
    return list;
  }

  Future<File> exportBackupJson() async {
    final d = await db;
    final pages = await d.query('custom_pages');
    final parties = await d.query('parties');
    final hdrs = await d.query('transactions_hdr');
    final lines = await d.query('transaction_lines');
    final chips = await d.query('quick_chips');

    final attachments = <String, String>{};
    for (final h in hdrs) {
      final imgPath = h['image_path'] as String?;
      if (imgPath != null && imgPath.isNotEmpty) {
        final f = File(imgPath);
        if (await f.exists()) {
          final bytes = await f.readAsBytes();
          attachments[p.basename(imgPath)] = base64Encode(bytes);
        }
      }
    }

    final payload = {
      'version': 1,
      'exported_at': DateTime.now().toIso8601String(),
      'custom_pages': pages,
      'parties': parties,
      'transactions_hdr': hdrs,
      'transaction_lines': lines,
      'quick_chips': chips,
      'attachments': attachments,
    };

    final dir = await getTemporaryDirectory();
    final file = File(
      p.join(
        dir.path,
        'debts_backup_${DateTime.now().millisecondsSinceEpoch}.json',
      ),
    );
    await file.writeAsString(jsonEncode(payload), encoding: utf8);
    return file;
  }

  Future<void> importBackupJson(File sourceFile) async {
    final content = await sourceFile.readAsString(encoding: utf8);
    final data = jsonDecode(content) as Map<String, dynamic>;
    final d = await db;

    final appDocDir = await getApplicationDocumentsDirectory();
    final attDir = Directory(p.join(appDocDir.path, 'attachments'));
    if (!await attDir.exists()) {
      await attDir.create(recursive: true);
    }

    final restoredPaths = <String, String>{};
    final rawAtt = (data['attachments'] as Map<String, dynamic>?) ?? {};
    for (final entry in rawAtt.entries) {
      final bytes = base64Decode(entry.value as String);
      final target = File(p.join(attDir.path, entry.key));
      await target.writeAsBytes(bytes);
      restoredPaths[entry.key] = target.path;
    }

    await d.transaction((txn) async {
      await txn.delete('transaction_lines');
      await txn.delete('transactions_hdr');
      await txn.delete('parties');
      await txn.delete('custom_pages');
      await txn.delete('quick_chips');

      for (final row in (data['custom_pages'] as List? ?? [])) {
        await txn.insert('custom_pages', Map<String, dynamic>.from(row));
      }
      for (final row in (data['parties'] as List? ?? [])) {
        await txn.insert('parties', Map<String, dynamic>.from(row));
      }
      for (final row in (data['transactions_hdr'] as List? ?? [])) {
        final map = Map<String, dynamic>.from(row);
        final oldPath = map['image_path'] as String?;
        if (oldPath != null && oldPath.isNotEmpty) {
          final baseName = p.basename(oldPath);
          if (restoredPaths.containsKey(baseName)) {
            map['image_path'] = restoredPaths[baseName];
          }
        }
        await txn.insert('transactions_hdr', map);
      }
      for (final row in (data['transaction_lines'] as List? ?? [])) {
        await txn.insert('transaction_lines', Map<String, dynamic>.from(row));
      }
      for (final row in (data['quick_chips'] as List? ?? [])) {
        await txn.insert('quick_chips', Map<String, dynamic>.from(row));
      }
    });
  }
}

String fmtNum(double val) {
  final f = NumberFormat('#,##0.##', 'en_US');
  return f.format(val);
}

DateTime? periodStart(PeriodFilter filter) {
  final now = DateTime.now();
  switch (filter) {
    case PeriodFilter.month:
      return now.subtract(const Duration(days: 30));
    case PeriodFilter.threeMonths:
      return now.subtract(const Duration(days: 90));
    case PeriodFilter.year:
      return now.subtract(const Duration(days: 365));
    case PeriodFilter.all:
      return null;
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;
  int _refreshTick = 0;

  void _refreshAll() {
    setState(() {
      _refreshTick++;
    });
  }

  Future<void> _exportBackup() async {
    try {
      final file = await LedgerDb.instance.exportBackupJson();
      await Share.shareXFiles(
        [XFile(file.path)],
        text: 'نسخة احتياطية لنظام إدارة الديون والذمم',
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذر تصدير النسخة الاحتياطية: $e')),
      );
    }
  }

  Future<void> _importBackup() async {
    try {
      final res = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
      if (res == null || res.files.single.path == null) return;
      await LedgerDb.instance.importBackupJson(File(res.files.single.path!));
      _refreshAll();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تمت استعادة النسخة الاحتياطية بنجاح')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذر استعادة النسخة الاحتياطية: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final titles = [
      'العملاء والصفحات',
      'الموردون',
      'الإحصاءات والتحليل',
    ];
    final pages = [
      PartiesTab(
        key: ValueKey('cust_$_refreshTick'),
        type: PartyType.customer,
        onChanged: _refreshAll,
      ),
      PartiesTab(
        key: ValueKey('supp_$_refreshTick'),
        type: PartyType.supplier,
        onChanged: _refreshAll,
      ),
      StatsTab(key: ValueKey('stats_$_refreshTick')),
    ];

    return Scaffold(
      appBar: AppBar(
        title: Text(titles[_index]),
        actions: [
          PopupMenuButton<String>(
            onSelected: (val) {
              if (val == 'export') _exportBackup();
              if (val == 'import') _importBackup();
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'export',
                child: Row(
                  children: [
                    Icon(Icons.upload_file),
                    SizedBox(width: 8),
                    Text('تصدير نسخة احتياطية'),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'import',
                child: Row(
                  children: [
                    Icon(Icons.download),
                    SizedBox(width: 8),
                    Text('استعادة نسخة احتياطية'),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      body: pages[_index],
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () async {
          final created = await Navigator.of(context).push<bool>(
            MaterialPageRoute(
              builder: (_) => TransactionFormScreen(
                defaultType:
                    _index == 1 ? PartyType.supplier : PartyType.customer,
              ),
            ),
          );
          if (created == true) _refreshAll();
        },
        icon: const Icon(Icons.add),
        label: const Text('حركة جديدة'),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.people_outline),
            selectedIcon: Icon(Icons.people),
            label: 'العملاء',
          ),
          NavigationDestination(
            icon: Icon(Icons.local_shipping_outlined),
            selectedIcon: Icon(Icons.local_shipping),
            label: 'الموردون',
          ),
          NavigationDestination(
            icon: Icon(Icons.bar_chart_outlined),
            selectedIcon: Icon(Icons.bar_chart),
            label: 'الإحصاءات',
          ),
        ],
      ),
    );
  }
}

class PartiesTab extends StatefulWidget {
  final PartyType type;
  final VoidCallback onChanged;
  const PartiesTab({super.key, required this.type, required this.onChanged});

  @override
  State<PartiesTab> createState() => _PartiesTabState();
}

class _PartiesTabState extends State<PartiesTab> {
  List<CustomPageModel> _pages = [];
  int? _selectedPageId;
  bool _unassignedFilter = false;
  List<PartyModel> _parties = [];
  Map<int, Map<String, double>> _partyBalances = {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final pages = await LedgerDb.instance.getPages();
    final parties = await LedgerDb.instance.getParties(
      type: widget.type,
      pageId: _selectedPageId,
      unassignedOnly: _unassignedFilter,
    );
    final allTxs = await LedgerDb.instance.getTransactions(partyType: widget.type);
    final balances = <int, Map<String, double>>{};
    for (final pModel in parties) {
      final pTxs = allTxs.where((t) => t.partyId == pModel.id).toList();
      balances[pModel.id] = LedgerDb.instance.computeBalancesByCurrency(pTxs);
    }
    if (!mounted) return;
    setState(() {
      _pages = pages;
      _parties = parties;
      _partyBalances = balances;
      _loading = false;
    });
  }

  Future<void> _showAddPageDialog() async {
    final ctrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('إنشاء صفحة أو قسم جديد'),
        content: TextField(
          controller: ctrl,
          decoration: const InputDecoration(
            labelText: 'اسم الصفحة (مثال: الديون المتأخرة)',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('حفظ'),
          ),
        ],
      ),
    );
    if (ok == true && ctrl.text.trim().isNotEmpty) {
      await LedgerDb.instance.addPage(ctrl.text);
      await _load();
      widget.onChanged();
    }
  }

  Future<void> _showAddPartyDialog() async {
    final nameCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    int? chosenPageId = _selectedPageId;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(
            widget.type == PartyType.customer
                ? 'إضافة عميل جديد'
                : 'إضافة مورد جديد',
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'الاسم',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: phoneCtrl,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(
                    labelText: 'رقم الهاتف (اختياري)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<int?>(
                  value: chosenPageId,
                  decoration: const InputDecoration(
                    labelText: 'الصفحة المخصصة',
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    const DropdownMenuItem<int?>(
                      value: null,
                      child: Text('بدون صفحة محددة'),
                    ),
                    ..._pages.map(
                      (pg) => DropdownMenuItem<int?>(
                        value: pg.id,
                        child: Text(pg.name),
                      ),
                    ),
                  ],
                  onChanged: (v) => setLocal(() => chosenPageId = v),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('إضافة'),
            ),
          ],
        ),
      ),
    );

    if (ok == true && nameCtrl.text.trim().isNotEmpty) {
      await LedgerDb.instance.addParty(
        name: nameCtrl.text,
        phone: phoneCtrl.text,
        type: widget.type,
        pageId: chosenPageId,
      );
      await _load();
      widget.onChanged();
    }
  }

  Future<void> _showMoveDialog(PartyModel party) async {
    int? targetPageId = party.pageId;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text('نقل ${party.name} إلى صفحة'),
          content: DropdownButtonFormField<int?>(
            value: targetPageId,
            decoration: const InputDecoration(border: OutlineInputBorder()),
            items: [
              const DropdownMenuItem<int?>(
                value: null,
                child: Text('بدون صفحة محددة'),
              ),
              ..._pages.map(
                (pg) => DropdownMenuItem<int?>(
                  value: pg.id,
                  child: Text(pg.name),
                ),
              ),
            ],
            onChanged: (v) => setLocal(() => targetPageId = v),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('نقل'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      await LedgerDb.instance.movePartyToPage(party.id, targetPageId);
      await _load();
      widget.onChanged();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }

    return Column(
      children: [
        SizedBox(
          height: 52,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            children: [
              FilterChip(
                label: const Text('الكل'),
                selected: _selectedPageId == null && !_unassignedFilter,
                onSelected: (_) {
                  setState(() {
                    _selectedPageId = null;
                    _unassignedFilter = false;
                  });
                  _load();
                },
              ),
              const SizedBox(width: 8),
              FilterChip(
                label: const Text('غير مصنف'),
                selected: _unassignedFilter,
                onSelected: (_) {
                  setState(() {
                    _selectedPageId = null;
                    _unassignedFilter = true;
                  });
                  _load();
                },
              ),
              const SizedBox(width: 8),
              ..._pages.map(
                (pg) => Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: FilterChip(
                    label: Text(pg.name),
                    selected: _selectedPageId == pg.id,
                    onSelected: (_) {
                      setState(() {
                        _selectedPageId = pg.id;
                        _unassignedFilter = false;
                      });
                      _load();
                    },
                  ),
                ),
              ),
              ActionChip(
                avatar: const Icon(Icons.create_new_folder_outlined, size: 18),
                label: const Text('صفحة جديدة'),
                onPressed: _showAddPageDialog,
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _showAddPartyDialog,
                  icon: const Icon(Icons.person_add_alt_1),
                  label: Text(
                    widget.type == PartyType.customer
                        ? 'إضافة عميل'
                        : 'إضافة مورد',
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Expanded(
          child: _parties.isEmpty
              ? const Center(child: Text('لا توجد حسابات مسجلة في هذا القسم'))
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 90),
                  itemCount: _parties.length,
                  itemBuilder: (ctx, i) {
                    final party = _parties[i];
                    final balMap = _partyBalances[party.id] ?? {};
                    return Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      child: ListTile(
                        title: Text(
                          party.name,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (party.pageName != null)
                              Text('الصفحة: ${party.pageName}'),
                            if (party.phone.isNotEmpty)
                              Text('الهاتف: ${party.phone}'),
                            const SizedBox(height: 4),
                            if (balMap.isEmpty)
                              const Text('الرصيد: 0')
                            else
                              Wrap(
                                spacing: 8,
                                runSpacing: 4,
                                children: balMap.entries
                                    .map(
                                      (e) => Chip(
                                        visualDensity: VisualDensity.compact,
                                        label: Text(
                                          '${e.key}: ${fmtNum(e.value)}',
                                        ),
                                      ),
                                    )
                                    .toList(),
                              ),
                          ],
                        ),
                        trailing: PopupMenuButton<String>(
                          onSelected: (v) async {
                            if (v == 'move') {
                              await _showMoveDialog(party);
                            } else if (v == 'tx') {
                              final added =
                                  await Navigator.of(context).push<bool>(
                                MaterialPageRoute(
                                  builder: (_) => TransactionFormScreen(
                                    initialPartyId: party.id,
                                    defaultType: party.type,
                                  ),
                                ),
                              );
                              if (added == true) {
                                _load();
                                widget.onChanged();
                              }
                            }
                          },
                          itemBuilder: (_) => const [
                            PopupMenuItem(
                              value: 'tx',
                              child: Text('تسجيل حركة'),
                            ),
                            PopupMenuItem(
                              value: 'move',
                              child: Text('نقل إلى صفحة'),
                            ),
                          ],
                        ),
                        onTap: () async {
                          await Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => StatementScreen(party: party),
                            ),
                          );
                          _load();
                          widget.onChanged();
                        },
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class StatementScreen extends StatefulWidget {
  final PartyModel party;
  const StatementScreen({super.key, required this.party});

  @override
  State<StatementScreen> createState() => _StatementScreenState();
}

class _StatementScreenState extends State<StatementScreen> {
  List<TxRecordModel> _txs = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final list =
        await LedgerDb.instance.getTransactions(partyId: widget.party.id);
    if (!mounted) return;
    setState(() {
      _txs = list;
      _loading = false;
    });
  }

  String _buildStatementText() {
    final buf = StringBuffer();
    buf.writeln('كشف حساب: ${widget.party.name}');
    buf.writeln(
      'النوع: ${widget.party.type == PartyType.customer ? "عميل" : "مورد"}',
    );
    final balances = LedgerDb.instance.computeBalancesByCurrency(_txs);
    buf.writeln('الأرصدة المتبقية (الدين − السداد):');
    balances.forEach((cur, val) {
      buf.writeln('- $cur: ${fmtNum(val)}');
    });
    buf.writeln('----------------------------------------');

    final running = <String, double>{};
    for (final tx in _txs) {
      final delta =
          tx.kind == TxKind.debt ? tx.totalAmount : -tx.totalAmount;
      running[tx.currency] = (running[tx.currency] ?? 0) + delta;
      final kindLabel = tx.kind == TxKind.debt ? 'دين' : 'سداد';
      buf.writeln(
        '${tx.createdAt.substring(0, 10)} | $kindLabel | ${fmtNum(tx.totalAmount)} ${tx.currency} | رصيد: ${fmtNum(running[tx.currency]!)}',
      );
      for (final line in tx.items) {
        buf.writeln('   • ${line.itemLabel}: ${fmtNum(line.amount)}');
      }
    }
    return buf.toString();
  }

  void _copyStatement() {
    Clipboard.setData(ClipboardData(text: _buildStatementText()));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('تم نسخ كشف الحساب')),
    );
  }

  void _shareStatement() {
    Share.share(_buildStatementText(), subject: 'كشف حساب ${widget.party.name}');
  }

  @override
  Widget build(BuildContext context) {
    final balances = LedgerDb.instance.computeBalancesByCurrency(_txs);
    final running = <String, double>{};
    final rowsWithRunning = <Map<String, dynamic>>[];

    for (final tx in _txs) {
      final delta =
          tx.kind == TxKind.debt ? tx.totalAmount : -tx.totalAmount;
      running[tx.currency] = (running[tx.currency] ?? 0) + delta;
      rowsWithRunning.add({
        'tx': tx,
        'running': running[tx.currency]!,
      });
    }
    final displayRows = rowsWithRunning.reversed.toList();

    return Scaffold(
      appBar: AppBar(
        title: Text('كشف حساب: ${widget.party.name}'),
        actions: [
          IconButton(
            onPressed: _copyStatement,
            icon: const Icon(Icons.copy),
            tooltip: 'نسخ الكشف',
          ),
          IconButton(
            onPressed: _shareStatement,
            icon: const Icon(Icons.share),
            tooltip: 'مشاركة أو طباعة',
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () async {
          final added = await Navigator.of(context).push<bool>(
            MaterialPageRoute(
              builder: (_) => TransactionFormScreen(
                initialPartyId: widget.party.id,
                defaultType: widget.party.type,
              ),
            ),
          );
          if (added == true) _load();
        },
        child: const Icon(Icons.add),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                Card(
                  margin: const EdgeInsets.all(12),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'الرصيد المتبقي = إجمالي الدين − إجمالي السداد',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 8),
                        if (balances.isEmpty)
                          const Text('لا توجد حركات مسجلة بعد')
                        else
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: balances.entries
                                .map(
                                  (e) => Chip(
                                    label: Text('${e.key}: ${fmtNum(e.value)}'),
                                  ),
                                )
                                .toList(),
                          ),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: displayRows.isEmpty
                      ? const Center(child: Text('لا توجد حركات لهذا الحساب'))
                      : ListView.builder(
                          padding: const EdgeInsets.fromLTRB(12, 0, 12, 90),
                          itemCount: displayRows.length,
                          itemBuilder: (ctx, i) {
                            final tx = displayRows[i]['tx'] as TxRecordModel;
                            final runBal = displayRows[i]['running'] as double;
                            final isDebt = tx.kind == TxKind.debt;
                            return Card(
                              margin: const EdgeInsets.only(bottom: 10),
                              child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      children: [
                                        Text(
                                          isDebt ? 'دين / التزام' : 'سداد',
                                          style: TextStyle(
                                            fontWeight: FontWeight.bold,
                                            color: isDebt
                                                ? Colors.red.shade700
                                                : Colors.green.shade700,
                                          ),
                                        ),
                                        Text(
                                          '${fmtNum(tx.totalAmount)} ${tx.currency}',
                                          style: const TextStyle(
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      'التاريخ: ${tx.createdAt.substring(0, 10)} | الرصيد التراكمي (${tx.currency}): ${fmtNum(runBal)}',
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall,
                                    ),
                                    const Divider(),
                                    ...tx.items.map(
                                      (line) => Padding(
                                        padding: const EdgeInsets.symmetric(
                                          vertical: 2,
                                        ),
                                        child: Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.spaceBetween,
                                          children: [
                                            Text(line.itemLabel),
                                            Text(
                                              '${fmtNum(line.amount)} ${tx.currency}',
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                    if (tx.imagePath != null &&
                                        tx.imagePath!.isNotEmpty) ...[
                                      const SizedBox(height: 8),
                                      OutlinedButton.icon(
                                        onPressed: () {
                                          Navigator.of(context).push(
                                            MaterialPageRoute(
                                              builder: (_) => ImageViewerScreen(
                                                imagePath: tx.imagePath!,
                                              ),
                                            ),
                                          );
                                        },
                                        icon: const Icon(Icons.image_outlined),
                                        label: const Text(
                                          'استعراض وتكبير المرفق',
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
    );
  }
}

class ImageViewerScreen extends StatelessWidget {
  final String imagePath;
  const ImageViewerScreen({super.key, required this.imagePath});

  @override
  Widget build(BuildContext context) {
    final file = File(imagePath);
    return Scaffold(
      appBar: AppBar(title: const Text('صورة السند أو الفاتورة')),
      body: Center(
        child: file.existsSync()
            ? InteractiveViewer(
                minScale: 0.8,
                maxScale: 5.0,
                child: Image.file(file),
              )
            : const Text('الملف غير موجود'),
      ),
    );
  }
}

class _LineDraft {
  final TextEditingController labelCtrl;
  final TextEditingController amountCtrl;
  _LineDraft({String label = '', String amount = ''})
      : labelCtrl = TextEditingController(text: label),
        amountCtrl = TextEditingController(text: amount);

  double get amountVal => double.tryParse(amountCtrl.text.trim()) ?? 0;

  void dispose() {
    labelCtrl.dispose();
    amountCtrl.dispose();
  }
}

class TransactionFormScreen extends StatefulWidget {
  final int? initialPartyId;
  final PartyType defaultType;
  const TransactionFormScreen({
    super.key,
    this.initialPartyId,
    required this.defaultType,
  });

  @override
  State<TransactionFormScreen> createState() => _TransactionFormScreenState();
}

class _TransactionFormScreenState extends State<TransactionFormScreen> {
  List<PartyModel> _parties = [];
  int? _selectedPartyId;
  TxKind _kind = TxKind.debt;
  final TextEditingController _currencyCtrl =
      TextEditingController(text: 'ريال');
  final List<_LineDraft> _lines = [_LineDraft()];
  List<QuickChipModel> _chips = [];
  String? _savedImagePath;
  bool _saving = false;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _initData();
  }

  Future<void> _initData() async {
    final parties = await LedgerDb.instance.getParties();
    final chips = await LedgerDb.instance.getChips();
    int? chosen = widget.initialPartyId;
    if (chosen == null && parties.isNotEmpty) {
      final matching = parties.where((p) => p.type == widget.defaultType);
      chosen = matching.isNotEmpty ? matching.first.id : parties.first.id;
    }
    for (final l in _lines) {
      l.amountCtrl.addListener(_recalc);
    }
    if (!mounted) return;
    setState(() {
      _parties = parties;
      _selectedPartyId = chosen;
      _chips = chips;
      _loading = false;
    });
  }

  void _recalc() {
    setState(() {});
  }

  double get _total =>
      _lines.fold<double>(0, (sum, l) => sum + l.amountVal);

  void _addLine() {
    final d = _LineDraft();
    d.amountCtrl.addListener(_recalc);
    setState(() => _lines.add(d));
  }

  void _removeLine(int index) {
    if (_lines.length <= 1) return;
    final removed = _lines.removeAt(index);
    removed.dispose();
    setState(() {});
  }

  Future<void> _pickAndCompressImage(ImageSource source) async {
    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(source: source, imageQuality: 85);
      if (picked == null) return;

      final appDocDir = await getApplicationDocumentsDirectory();
      final attDir = Directory(p.join(appDocDir.path, 'attachments'));
      if (!await attDir.exists()) {
        await attDir.create(recursive: true);
      }
      final targetPath = p.join(
        attDir.path,
        'att_${DateTime.now().millisecondsSinceEpoch}.jpg',
      );

      final Uint8List? compressed =
          await FlutterImageCompress.compressWithFile(
        picked.path,
        quality: 65,
        minWidth: 1280,
        minHeight: 1280,
      );

      final outFile = File(targetPath);
      if (compressed != null) {
        await outFile.writeAsBytes(compressed);
      } else {
        await File(picked.path).copy(targetPath);
      }

      setState(() => _savedImagePath = outFile.path);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذر إرفاق الصورة: $e')),
      );
    }
  }

  Future<void> _showAddQuickChipDialog() async {
    final ctrl = TextEditingController();
    String scope = _kind == TxKind.payment ? 'payment' : 'item';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('إضافة زر اختيار سريع'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: ctrl,
                decoration: const InputDecoration(
                  labelText: 'نص الزر السريع',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                value: scope,
                decoration: const InputDecoration(
                  labelText: 'التصنيف',
                  border: OutlineInputBorder(),
                ),
                items: const [
                  DropdownMenuItem(value: 'item', child: Text('مادة / بند')),
                  DropdownMenuItem(
                    value: 'payment',
                    child: Text('طريقة سداد'),
                  ),
                ],
                onChanged: (v) {
                  if (v != null) setLocal(() => scope = v);
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('حفظ'),
            ),
          ],
        ),
      ),
    );
    if (ok == true && ctrl.text.trim().isNotEmpty) {
      await LedgerDb.instance.addChip(ctrl.text, scope);
      final updated = await LedgerDb.instance.getChips();
      setState(() => _chips = updated);
    }
  }

  Future<void> _save() async {
    if (_selectedPartyId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('اختر عميلًا أو موردًا أولًا')),
      );
      return;
    }
    final validLines = _lines
        .where((l) => l.amountVal > 0)
        .map(
          (l) => TxItemModel(
            itemLabel: l.labelCtrl.text,
            amount: l.amountVal,
          ),
        )
        .toList();
    if (validLines.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('أدخل مبلغًا أكبر من الصفر في سطر واحد على الأقل')),
      );
      return;
    }

    setState(() => _saving = true);
    try {
      await LedgerDb.instance.addTransaction(
        partyId: _selectedPartyId!,
        kind: _kind,
        currency: _currencyCtrl.text.trim().isEmpty
            ? 'ريال'
            : _currencyCtrl.text.trim(),
        lines: validLines,
        imagePath: _savedImagePath,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('حدث خطأ أثناء الحفظ: $e')),
      );
    }
  }

  @override
  void dispose() {
    _currencyCtrl.dispose();
    for (final l in _lines) {
      l.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    return Scaffold(
      appBar: AppBar(title: const Text('بطاقة تسجيل الحركة المالية')),
      body: _parties.isEmpty
          ? const Center(
              child: Text('أضف عميلًا أو موردًا أولًا قبل تسجيل حركة'),
            )
          : ListView(
              padding: const EdgeInsets.all(12),
              children: [
                DropdownButtonFormField<int>(
                  value: _selectedPartyId,
                  decoration: const InputDecoration(
                    labelText: 'الطرف (عميل / مورد)',
                    border: OutlineInputBorder(),
                  ),
                  items: _parties
                      .map(
                        (pModel) => DropdownMenuItem<int>(
                          value: pModel.id,
                          child: Text(
                            '${pModel.name} (${pModel.type == PartyType.customer ? "عميل" : "مورد"})',
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: (v) => setState(() => _selectedPartyId = v),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: SegmentedButton<TxKind>(
                        segments: const [
                          ButtonSegment(
                            value: TxKind.debt,
                            label: Text('دين / التزام'),
                          ),
                          ButtonSegment(
                            value: TxKind.payment,
                            label: Text('سداد'),
                          ),
                        ],
                        selected: {_kind},
                        onSelectionChanged: (s) =>
                            setState(() => _kind = s.first),
                      ),
                    ),
                    const SizedBox(width: 10),
                    SizedBox(
                      width: 115,
                      child: TextField(
                        controller: _currencyCtrl,
                        decoration: const InputDecoration(
                          labelText: 'العملة',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'بنود الحركة',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    TextButton.icon(
                      onPressed: _showAddQuickChipDialog,
                      icon: const Icon(Icons.add_circle_outline, size: 18),
                      label: const Text('زر سريع جديد'),
                    ),
                  ],
                ),
                ...List.generate(_lines.length, (idx) {
                  final line = _lines[idx];
                  return Card(
                    margin: const EdgeInsets.only(bottom: 10),
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                flex: 2,
                                child: TextField(
                                  controller: line.labelCtrl,
                                  decoration: const InputDecoration(
                                    labelText: 'التفاصيل / المادة',
                                    isDense: true,
                                    border: OutlineInputBorder(),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                flex: 1,
                                child: TextField(
                                  controller: line.amountCtrl,
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                                  decoration: const InputDecoration(
                                    labelText: 'المبلغ',
                                    isDense: true,
                                    border: OutlineInputBorder(),
                                  ),
                                ),
                              ),
                              if (_lines.length > 1)
                                IconButton(
                                  onPressed: () => _removeLine(idx),
                                  icon: const Icon(
                                    Icons.delete_outline,
                                    color: Colors.red,
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            children: _chips
                                .map(
                                  (ch) => ActionChip(
                                    visualDensity: VisualDensity.compact,
                                    label: Text(ch.label),
                                    onPressed: () {
                                      line.labelCtrl.text = ch.label;
                                    },
                                  ),
                                )
                                .toList(),
                          ),
                        ],
                      ),
                    ),
                  );
                }),
                OutlinedButton.icon(
                  onPressed: _addLine,
                  icon: const Icon(Icons.add),
                  label: const Text('إضافة سطر (+)'),
                ),
                const SizedBox(height: 12),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'إجمالي الحركة',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                        Text(
                          '${fmtNum(_total)} ${_currencyCtrl.text.trim()}',
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () =>
                            _pickAndCompressImage(ImageSource.camera),
                        icon: const Icon(Icons.camera_alt_outlined),
                        label: const Text('تصوير سند'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () =>
                            _pickAndCompressImage(ImageSource.gallery),
                        icon: const Icon(Icons.photo_library_outlined),
                        label: const Text('اختيار صورة'),
                      ),
                    ),
                  ],
                ),
                if (_savedImagePath != null) ...[
                  const SizedBox(height: 10),
                  Stack(
                    alignment: Alignment.topLeft,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.file(
                          File(_savedImagePath!),
                          height: 150,
                          width: double.infinity,
                          fit: BoxFit.cover,
                        ),
                      ),
                      IconButton.filled(
                        onPressed: () =>
                            setState(() => _savedImagePath = null),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: _saving ? null : _save,
                  child: _saving
                      ? const SizedBox(
                          height: 20,
                          width: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('حفظ الحركة'),
                ),
              ],
            ),
    );
  }
}

class StatsTab extends StatefulWidget {
  const StatsTab({super.key});

  @override
  State<StatsTab> createState() => _StatsTabState();
}

class _StatsTabState extends State<StatsTab> {
  PeriodFilter _period = PeriodFilter.all;
  String _scope = 'all'; // 'all', 'customer', 'supplier', 'party'
  List<PartyModel> _parties = [];
  int? _selectedPartyId;
  List<TxRecordModel> _txs = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final parties = await LedgerDb.instance.getParties();
    int? pId = _selectedPartyId;
    if (pId == null && parties.isNotEmpty) {
      pId = parties.first.id;
    }
    final since = periodStart(_period);
    List<TxRecordModel> txs;
    if (_scope == 'customer') {
      txs = await LedgerDb.instance
          .getTransactions(partyType: PartyType.customer, since: since);
    } else if (_scope == 'supplier') {
      txs = await LedgerDb.instance
          .getTransactions(partyType: PartyType.supplier, since: since);
    } else if (_scope == 'party' && pId != null) {
      txs =
          await LedgerDb.instance.getTransactions(partyId: pId, since: since);
    } else {
      txs = await LedgerDb.instance.getTransactions(since: since);
    }
    if (!mounted) return;
    setState(() {
      _parties = parties;
      _selectedPartyId = pId;
      _txs = txs;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final balances = LedgerDb.instance.computeBalancesByCurrency(_txs);
    final itemStats = LedgerDb.instance.computeItemStats(_txs);

    return _loading
        ? const Center(child: CircularProgressIndicator())
        : ListView(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 90),
            children: [
              DropdownButtonFormField<String>(
                value: _scope,
                decoration: const InputDecoration(
                  labelText: 'نطاق الإحصاء',
                  border: OutlineInputBorder(),
                ),
                items: const [
                  DropdownMenuItem(value: 'all', child: Text('الإحصاء الشامل')),
                  DropdownMenuItem(
                    value: 'customer',
                    child: Text('إحصاء العملاء'),
                  ),
                  DropdownMenuItem(
                    value: 'supplier',
                    child: Text('إحصاء الموردين'),
                  ),
                  DropdownMenuItem(
                    value: 'party',
                    child: Text('إحصاء عميل أو مورد محدد'),
                  ),
                ],
                onChanged: (v) {
                  if (v != null) {
                    setState(() => _scope = v);
                    _load();
                  }
                },
              ),
              if (_scope == 'party' && _parties.isNotEmpty) ...[
                const SizedBox(height: 10),
                DropdownButtonFormField<int>(
                  value: _selectedPartyId,
                  decoration: const InputDecoration(
                    labelText: 'اختر الطرف',
                    border: OutlineInputBorder(),
                  ),
                  items: _parties
                      .map(
                        (pModel) => DropdownMenuItem<int>(
                          value: pModel.id,
                          child: Text(pModel.name),
                        ),
                      )
                      .toList(),
                  onChanged: (v) {
                    setState(() => _selectedPartyId = v);
                    _load();
                  },
                ),
              ],
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    ChoiceChip(
                      label: const Text('شهر'),
                      selected: _period == PeriodFilter.month,
                      onSelected: (_) {
                        setState(() => _period = PeriodFilter.month);
                        _load();
                      },
                    ),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: const Text('عدة شهور'),
                      selected: _period == PeriodFilter.threeMonths,
                      onSelected: (_) {
                        setState(() => _period = PeriodFilter.threeMonths);
                        _load();
                      },
                    ),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: const Text('سنة'),
                      selected: _period == PeriodFilter.year,
                      onSelected: (_) {
                        setState(() => _period = PeriodFilter.year);
                        _load();
                      },
                    ),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: const Text('كامل السجل'),
                      selected: _period == PeriodFilter.all,
                      onSelected: (_) {
                        setState(() => _period = PeriodFilter.all);
                        _load();
                      },
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'صافي الأرصدة حسب العملة',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 8),
                      if (balances.isEmpty)
                        const Text('لا توجد بيانات للفترة المحددة')
                      else
                        ...balances.entries.map(
                          (e) => Padding(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: Text('${e.key}: ${fmtNum(e.value)}'),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'حركة واستهلاك المواد والبنود',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 6),
              if (itemStats.isEmpty)
                const Card(
                  child: Padding(
                    padding: EdgeInsets.all(12),
                    child: Text('لا توجد بنود مسجلة بعد'),
                  ),
                )
              else
                ...itemStats.map(
                  (st) => Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      title: Text(st.label),
                      subtitle: Text('عدد مرات التكرار: ${st.count}'),
                      trailing: Text(
                        fmtNum(st.totalAmount),
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                ),
            ],
          );
  }
}
