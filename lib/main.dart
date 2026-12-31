import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:sqflite/sqflite.dart';

import 'Config/firebase_options.dart';

const owmKey = String.fromEnvironment('OWM_KEY');
const itemsUrl = '${String.fromEnvironment('MOCKAPI_URL')}/PackingItems';
const jsonHeader = {'Content-Type': 'application/json'};

// Tên địa điểm: (vĩ độ, kinh độ)
const places = {
  'Đà Lạt': (11.94, 108.44),
  'Hà Nội': (21.03, 105.85),
  'TP. Hồ Chí Minh': (10.78, 106.70),
  'Đà Nẵng': (16.05, 108.22),
  'Hội An': (15.88, 108.33),
  'Huế': (16.46, 107.59),
  'Nha Trang': (12.24, 109.19),
  'Vũng Tàu': (10.35, 107.08),
  'Phú Quốc': (10.22, 103.96),
  'Cần Thơ': (10.03, 105.79),
  'Sa Pa': (22.34, 103.84),
  'Hạ Long': (20.95, 107.07),
};

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  runApp(const MaterialApp(home: HomeScreen()));
}

// ===== TEST FIREBASE VÀ SQLITE =====
Future<String> testAuth() async {
  const email = 'test@nhom10.vn', password = '12345678';
  final auth = FirebaseAuth.instance;
  try {
    await auth.createUserWithEmailAndPassword(email: email, password: password);
  } on FirebaseAuthException catch (e) {
    if (e.code != 'email-already-in-use') rethrow;
    await auth.signInWithEmailAndPassword(email: email, password: password);
  }
  return 'Đăng nhập: ${auth.currentUser?.email}';
}

Future<String> testDatabase() async {
  final user = FirebaseAuth.instance.currentUser;
  if (user == null) throw 'Bấm Auth trước';
  final ref = FirebaseDatabase.instance.ref('users/${user.uid}/test');
  await ref.set(DateTime.now().toString());
  return 'Đọc được: ${(await ref.get()).value}';
}

Future<String> testSqlite() async {
  final db = await openDatabase(
    'test.db',
    version: 1,
    onCreate: (db, v) =>
        db.execute('CREATE TABLE t(id INTEGER PRIMARY KEY, name TEXT)'),
  );
  await db.insert('t', {'name': 'Đà Lạt'});
  final rows = await db.query('t');
  await db.close();
  return 'Bảng có ${rows.length} dòng';
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final results = <String, String>{};
  final tests = {
    'Auth': testAuth,
    'Realtime Database': testDatabase,
    'SQLite': testSqlite,
  };

  Future<void> run(String name) async {
    String text;
    try {
      text = '✅ ${await tests[name]!().timeout(const Duration(seconds: 20))}';
    } catch (e) {
      text = '❌ $e';
    }
    if (mounted) setState(() => results[name] = text);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Kiểm tra cấu hình')),
      body: ListView(
        children: [
          for (final name in tests.keys)
            ListTile(
              title: Text(name),
              subtitle: Text(results[name] ?? 'Bấm để kiểm tra'),
              onTap: () => run(name),
            ),
          ListTile(
            title: const Text('Thời tiết và đồ cần mang'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const PackingScreen()),
            ),
          ),
        ],
      ),
    );
  }
}

// ===== THỜI TIẾT VÀ ĐỒ CẦN MANG =====
class PackingScreen extends StatefulWidget {
  const PackingScreen({super.key});
  @override
  State<PackingScreen> createState() => _PackingScreenState();
}

class _PackingScreenState extends State<PackingScreen> {
  String city = 'Đà Lạt';
  late Future<(String, List)> data = load();

  Future<(String, List)> load() async {
    final (lat, lon) = places[city]!;
    final w = await http.get(
      Uri.https('api.openweathermap.org', '/data/2.5/weather', {
        'lat': '$lat',
        'lon': '$lon',
        'units': 'metric',
        'lang': 'vi',
        'appid': owmKey,
      }),
    );
    if (w.statusCode != 200) throw 'Lỗi thời tiết ${w.statusCode}';
    final j = jsonDecode(w.body);
    final main = j['weather'][0]['main'];
    final type = ['Rain', 'Drizzle', 'Thunderstorm'].contains(main)
        ? 'Rain'
        : main == 'Clear'
        ? 'Clear'
        : 'Clouds';

    final res = await http.get(Uri.parse(itemsUrl));
    if (res.statusCode != 200) throw 'Lỗi MockAPI ${res.statusCode}';
    final items = (jsonDecode(res.body) as List)
        .where((i) => i['weatherType'] == 'All' || i['weatherType'] == type)
        .toList();
    final title =
        '$city: ${j['main']['temp']}°C, '
        '${j['weather'][0]['description']}';
    return (title, items);
  }

  void reload() => setState(() {
    data = load();
  });

  Future<void> send(Future<http.Response> request) async {
    final res = await request;
    if (!mounted) return;
    if (res.statusCode >= 300) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Lỗi ${res.statusCode}')));
    }
    reload();
  }

  // old == null: thêm mới (POST), ngược lại: sửa (PUT)
  Future<void> edit([Map? old]) async {
    final item = {
      'name': old?['name'] ?? '',
      'weatherType': old?['weatherType'] ?? 'All',
      'category': old?['category'] ?? '',
      'note': old?['note'] ?? '',
    };
    Widget field(String key, String label) => TextFormField(
      initialValue: item[key],
      decoration: InputDecoration(labelText: label),
      onChanged: (v) => item[key] = v,
    );

    final save = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(old == null ? 'Thêm món đồ' : 'Sửa món đồ'),
        content: Column(
          children: [
            field('name', 'Tên đồ'),
            field('category', 'Nhóm đồ'),
            field('note', 'Ghi chú'),
            DropdownButtonFormField<String>(
              initialValue: item['weatherType'],
              items: [
                for (final t in ['All', 'Rain', 'Clouds', 'Clear'])
                  DropdownMenuItem(value: t, child: Text(t)),
              ],
              onChanged: (v) => item['weatherType'] = v,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Lưu'),
          ),
        ],
      ),
    );
    if (save != true || '${item['name']}'.trim().isEmpty) return;
    final body = jsonEncode(item);
    await send(
      old == null
          ? http.post(Uri.parse(itemsUrl), headers: jsonHeader, body: body)
          : http.put(
              Uri.parse('$itemsUrl/${old['id']}'),
              headers: jsonHeader,
              body: body,
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Đồ cần mang')),
      floatingActionButton: FloatingActionButton(
        onPressed: edit,
        child: const Icon(Icons.add),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: DropdownButtonFormField<String>(
              initialValue: city,
              decoration: const InputDecoration(labelText: 'Địa điểm'),
              items: [
                for (final name in places.keys)
                  DropdownMenuItem(value: name, child: Text(name)),
              ],
              onChanged: (v) {
                city = v!;
                reload();
              },
            ),
          ),
          Expanded(
            child: FutureBuilder(
              future: data,
              builder: (context, snap) {
                if (snap.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snap.hasError) return Center(child: Text('${snap.error}'));
                final (title, items) = snap.data!;
                return ListView(
                  padding: const EdgeInsets.only(bottom: 88),
                  children: [
                    Card(child: ListTile(title: Text(title))),
                    for (final i in items)
                      ListTile(
                        leading: const Icon(Icons.luggage),
                        title: Text('${i['name']}'),
                        subtitle: Text(
                          '${i['category'] ?? ''}: ${i['note'] ?? ''}',
                        ),
                        onTap: () => edit(i),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () => send(
                            http.delete(Uri.parse('$itemsUrl/${i['id']}')),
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
