import 'dart:convert';
import 'dart:io';
import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sqflite_common_ffi_web/sqflite_ffi_web.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

String _uuidV4() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex =
      bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
      '${hex.substring(16, 20)}-${hex.substring(20)}';
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (kIsWeb) {
    databaseFactory = databaseFactoryFfiWeb;
  } else if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  }
  final store = StudyStore();
  await store.open();
  const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  const supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');
  CloudService? cloud;
  if (supabaseUrl.isNotEmpty && supabaseAnonKey.isNotEmpty) {
    await Supabase.initialize(
        url: supabaseUrl, publishableKey: supabaseAnonKey);
    cloud = CloudService(Supabase.instance.client);
  }
  runApp(PlacementApp(store: store, cloud: cloud));
}

class StudyTask {
  const StudyTask({
    required this.id,
    required this.subject,
    required this.topic,
    required this.minutes,
    required this.done,
    required this.status,
    required this.notes,
  });
  final String id;
  final String subject;
  final String topic;
  final int minutes;
  final bool done;
  final String status;
  final String notes;
}

const _subjects = <String, List<String>>{
  'DSA · C++': [
    'C++ fundamentals',
    'Variables and data types',
    'Conditions and loops',
    'Functions',
    'Time and space complexity',
    'Arrays',
    'Strings',
    'Searching algorithms',
    'Sorting algorithms',
    'C++ STL',
    'Basic recursion',
    'Linked Lists',
    'Stacks',
    'Queues',
    'Trees',
    'Binary Search Trees',
    'Backtracking fundamentals',
    'Heaps and Priority Queues',
    'Greedy Algorithms',
    'Graphs',
    'BFS and DFS',
    'Dynamic Programming',
    'Mixed DSA problems',
    'Timed coding assessments',
    'DSA revision'
  ],
  'Core CS': [
    'OOP introduction',
    'OOP in depth',
    'DBMS',
    'SQL and joins',
    'Normalization and ACID',
    'Operating Systems',
    'Processes and threads',
    'CPU scheduling',
    'Deadlocks and memory',
    'Computer Networks',
    'TCP, UDP, HTTP and DNS',
    'Core CS interview revision'
  ],
  'Development': [
    'C programming fundamentals',
    'Pointers and arrays',
    'Git and GitHub',
    'APIs and database integration',
    'Debugging and testing',
    'ATS Resume Analyzer project',
    'IoT/software project milestone',
    'Documentation and project polish'
  ],
  'Aptitude': [
    'Number systems and arithmetic',
    'Quantitative aptitude',
    'Logical reasoning',
    'Verbal ability'
  ],
  'Soft Skills': [
    'English speaking practice',
    'Technical explanation',
    'Self-introduction and HR',
    'STAR interview practice'
  ],
  'Daily Revision': ['Review notes and recall key ideas'],
};

class StudyStore {
  Database? _db;
  Future<void> open() async {
    final path = kIsWeb
        ? 'placement_os.db'
        : p.join(
            (await getApplicationSupportDirectory()).path,
            'placement_os.db',
          );
    _db = await openDatabase(path, version: 3, onCreate: (db, _) async {
      await db.execute('''CREATE TABLE tasks (
          id TEXT PRIMARY KEY, date TEXT NOT NULL, subject TEXT NOT NULL,
          topic TEXT NOT NULL, minutes INTEGER NOT NULL, done INTEGER NOT NULL DEFAULT 0,
          status TEXT NOT NULL DEFAULT 'pending', notes TEXT NOT NULL DEFAULT '',
          cloud_id TEXT NOT NULL
        )''');
      await db.execute('CREATE INDEX tasks_date_idx ON tasks(date)');
      await db.execute('''CREATE TABLE sessions (
          id TEXT PRIMARY KEY, task_id TEXT NOT NULL, started_at TEXT NOT NULL,
          ended_at TEXT, actual_seconds INTEGER NOT NULL DEFAULT 0
        )''');
      await _createTrackerTables(db);
    }, onUpgrade: (db, oldVersion, _) async {
      if (oldVersion < 2) await _createTrackerTables(db);
      if (oldVersion < 3) {
        await db.execute('ALTER TABLE tasks ADD COLUMN cloud_id TEXT');
        final rows = await db.query('tasks', columns: ['id']);
        for (final row in rows) {
          await db.update('tasks', {'cloud_id': _uuidV4()},
              where: 'id = ?', whereArgs: [row['id']]);
        }
      }
    });
    await _seedIfEmpty();
  }

  static Future<void> _createTrackerTables(Database db) async {
    await db.execute('''CREATE TABLE IF NOT EXISTS dsa_problems (
      id TEXT PRIMARY KEY, name TEXT NOT NULL, platform TEXT NOT NULL,
      problem_url TEXT NOT NULL DEFAULT '', topic TEXT NOT NULL,
      difficulty TEXT NOT NULL, solved INTEGER NOT NULL DEFAULT 0,
      attempted_on TEXT NOT NULL, time_minutes INTEGER NOT NULL DEFAULT 0,
      time_complexity TEXT NOT NULL DEFAULT '', space_complexity TEXT NOT NULL DEFAULT '',
      notes TEXT NOT NULL DEFAULT '', revision_due TEXT
    )''');
    await db.execute('''CREATE TABLE IF NOT EXISTS projects (
      id TEXT PRIMARY KEY, name TEXT NOT NULL, description TEXT NOT NULL DEFAULT '',
      repository_url TEXT NOT NULL DEFAULT '', completion_percent INTEGER NOT NULL DEFAULT 0,
      updated_at TEXT NOT NULL
    )''');
    await db.execute('''CREATE TABLE IF NOT EXISTS soft_skills (
      id TEXT PRIMARY KEY, category TEXT NOT NULL, practiced_at TEXT NOT NULL,
      duration_minutes INTEGER NOT NULL DEFAULT 0, recording_url TEXT NOT NULL DEFAULT '',
      feedback TEXT NOT NULL DEFAULT ''
    )''');
    await db.execute('''CREATE TABLE IF NOT EXISTS preferences (
      key TEXT PRIMARY KEY, value TEXT NOT NULL
    )''');
    await db.execute('''CREATE TABLE IF NOT EXISTS sync_outbox (
      id TEXT PRIMARY KEY, entity TEXT NOT NULL, entity_id TEXT NOT NULL,
      operation TEXT NOT NULL, payload TEXT NOT NULL, created_at TEXT NOT NULL,
      attempts INTEGER NOT NULL DEFAULT 0
    )''');
  }

  Future<void> _seedIfEmpty() async {
    final db = _db!;
    if (Sqflite.firstIntValue(
            await db.rawQuery('SELECT COUNT(*) FROM tasks'))! >
        0) return;
    final batch = db.batch();
    final start = DateTime(2026, 12, 20);
    final end = DateTime(2027, 6, 19);
    for (var day = start;
        !day.isAfter(end);
        day = day.add(const Duration(days: 1))) {
      final dayNumber = day.difference(start).inDays;
      final phase = dayNumber < 31
          ? 0
          : dayNumber < 62
              ? 1
              : dayNumber < 90
                  ? 2
                  : dayNumber < 121
                      ? 3
                      : dayNumber < 151
                          ? 4
                          : 5;
      final date = DateFormat('yyyy-MM-dd').format(day);
      var index = 0;
      for (final entry in _subjects.entries) {
        final topics = entry.value;
        final topicIndex = switch (entry.key) {
          'DSA · C++' => phase == 0
              ? (dayNumber ~/ 3) % 11
              : phase == 1
                  ? 11 + (dayNumber ~/ 5) % 6
                  : phase == 2
                      ? 17 + (dayNumber ~/ 5) % 5
                      : phase == 3
                          ? 21 + (dayNumber ~/ 10) % 3
                          : phase == 4
                              ? 22 + (dayNumber ~/ 5) % 2
                              : 24,
          'Core CS' =>
            phase < 1 ? (dayNumber ~/ 3) % 2 : (dayNumber ~/ 2) % topics.length,
          'Development' => phase < 3
              ? (dayNumber ~/ 10) % 2
              : 2 + (dayNumber ~/ 3) % (topics.length - 2),
          'Aptitude' => (dayNumber ~/ 2) % topics.length,
          'Soft Skills' => dayNumber % topics.length,
          _ => 0,
        };
        final mins = switch (entry.key) {
          'DSA · C++' => 90,
          'Core CS' => 60,
          'Development' => 75,
          'Aptitude' => 45,
          'Soft Skills' => 30,
          _ => 30,
        };
        final id = '${date}_${index++}';
        batch.insert('tasks', {
          'id': id,
          'date': date,
          'subject': entry.key,
          'topic': topics[topicIndex],
          'minutes': mins,
          'cloud_id': _uuidV4()
        });
      }
    }
    await batch.commit(noResult: true);
  }

  Future<List<StudyTask>> tasksFor(DateTime date) async {
    final rows = await _db!.query('tasks',
        where: 'date = ?',
        whereArgs: [DateFormat('yyyy-MM-dd').format(date)],
        orderBy: 'rowid');
    return rows
        .map((r) => StudyTask(
              id: r['id'] as String,
              subject: r['subject'] as String,
              topic: r['topic'] as String,
              minutes: r['minutes'] as int,
              done: r['done'] == 1,
              status: r['status'] as String,
              notes: r['notes'] as String,
            ))
        .toList();
  }

  Future<void> _updateTask(String taskId, Map<String, Object?> values) async {
    await _db!.transaction((txn) async {
      await txn.update('tasks', values, where: 'id = ?', whereArgs: [taskId]);
      await _enqueueTask(txn, taskId);
    });
  }

  Future<void> toggle(StudyTask task) async => _updateTask(task.id, {
        'done': task.done ? 0 : 1,
        'status': task.done ? 'pending' : 'completed'
      });

  Future<void> skip(StudyTask task) async =>
      _updateTask(task.id, {'done': 0, 'status': 'skipped'});

  Future<void> reschedule(StudyTask task, DateTime targetDate) async =>
      _updateTask(task.id, {
        'date': DateFormat('yyyy-MM-dd').format(targetDate),
        'done': 0,
        'status': 'pending',
      });

  Future<void> updateNotes(StudyTask task, String notes) async =>
      _updateTask(task.id, {'notes': notes});

  Future<void> _enqueueTask(DatabaseExecutor db, String taskId) async {
    final rows = await db.query('tasks', where: 'id = ?', whereArgs: [taskId]);
    if (rows.isEmpty) return;
    final row = rows.first;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.insert('sync_outbox', {
      'id': _uuidV4(),
      'entity': 'task',
      'entity_id': row['cloud_id'],
      'operation': 'upsert',
      'payload': jsonEncode({
        'id': row['cloud_id'],
        'local_date': row['date'],
        'subject': row['subject'],
        'topic': row['topic'],
        'description': '',
        'planned_minutes': row['minutes'],
        'priority': 'normal',
        'status': row['status'],
        'notes': row['notes'],
        'client_updated_at': now,
      }),
      'created_at': now,
      'attempts': 0,
    });
  }

  Future<void> logSession({
    required String taskId,
    required int actualSeconds,
  }) async {
    final endedAt = DateTime.now().toUtc();
    final sessionId = _uuidV4();
    await _db!.transaction((txn) async {
      await txn.insert('sessions', {
        'id': sessionId,
        'task_id': taskId,
        'started_at': endedAt
            .subtract(Duration(seconds: actualSeconds))
            .toIso8601String(),
        'ended_at': endedAt.toIso8601String(),
        'actual_seconds': actualSeconds,
      });
      await _enqueueSession(txn, sessionId);
    });
  }

  Future<void> _enqueueSession(DatabaseExecutor db, String sessionId) async {
    final sessions =
        await db.query('sessions', where: 'id = ?', whereArgs: [sessionId]);
    if (sessions.isEmpty) return;
    final session = sessions.first;
    await _enqueueTask(db, session['task_id'] as String);
    final tasks = await db.query('tasks',
        where: 'id = ?',
        whereArgs: [session['task_id']],
        columns: ['cloud_id']);
    if (tasks.isEmpty) return;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.insert('sync_outbox', {
      'id': _uuidV4(),
      'entity': 'session',
      'entity_id': sessionId,
      'operation': 'upsert',
      'payload': jsonEncode({
        'id': sessionId,
        'task_id': tasks.first['cloud_id'],
        'started_at': session['started_at'],
        'ended_at': session['ended_at'],
        'actual_seconds': session['actual_seconds'],
        'mode': 'continuous',
        'note': '',
        'client_updated_at': now,
      }),
      'created_at': now,
      'attempts': 0,
    });
  }

  Future<List<Map<String, Object?>>> pendingOutbox() async =>
      _db!.query('sync_outbox', orderBy: 'created_at ASC');

  Future<void> completeOutbox(String id) async =>
      _db!.delete('sync_outbox', where: 'id = ?', whereArgs: [id]);

  Future<void> failOutbox(String id) async {
    await _db!.rawUpdate(
      'UPDATE sync_outbox SET attempts = attempts + 1 WHERE id = ?',
      [id],
    );
  }

  Future<int> focusedSecondsOn(DateTime date) async {
    final prefix = DateFormat('yyyy-MM-dd').format(date);
    final rows = await _db!.rawQuery(
      "SELECT COALESCE(SUM(actual_seconds), 0) AS seconds FROM sessions WHERE substr(started_at, 1, 10) = ?",
      [prefix],
    );
    return (rows.first['seconds'] as num).toInt();
  }

  Future<List<Map<String, Object?>>> dsaProblems() async =>
      await _db!.query('dsa_problems', orderBy: 'attempted_on DESC');

  Future<void> addDsaProblem({
    required String name,
    required String platform,
    required String topic,
    required String difficulty,
  }) async {
    await _db!.insert('dsa_problems', {
      'id': '${DateTime.now().microsecondsSinceEpoch}',
      'name': name,
      'platform': platform,
      'topic': topic,
      'difficulty': difficulty,
      'attempted_on': DateFormat('yyyy-MM-dd').format(DateTime.now()),
    });
  }

  Future<void> toggleDsaProblem(Map<String, Object?> problem) async =>
      _db!.update(
        'dsa_problems',
        {'solved': problem['solved'] == 1 ? 0 : 1},
        where: 'id = ?',
        whereArgs: [problem['id']],
      );

  Future<List<Map<String, Object?>>> projects() async =>
      await _db!.query('projects', orderBy: 'updated_at DESC');

  Future<void> addProject(String name, String description) async {
    await _db!.insert('projects', {
      'id': '${DateTime.now().microsecondsSinceEpoch}',
      'name': name,
      'description': description,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    });
  }

  Future<List<Map<String, Object?>>> softSkillRecords() async =>
      await _db!.query('soft_skills', orderBy: 'practiced_at DESC');

  Future<void> addSoftSkill(
      String category, int minutes, String feedback) async {
    await _db!.insert('soft_skills', {
      'id': '${DateTime.now().microsecondsSinceEpoch}',
      'category': category,
      'practiced_at': DateTime.now().toUtc().toIso8601String(),
      'duration_minutes': minutes,
      'feedback': feedback,
    });
  }
}

class SyncResult {
  const SyncResult({
    required this.succeeded,
    required this.failed,
    required this.error,
  });

  final int succeeded;
  final int failed;
  final String error;
}

class CloudService {
  CloudService(this.client);

  final SupabaseClient client;

  User? get currentUser => client.auth.currentUser;

  Future<void> signIn(String email, String password) async {
    await client.auth.signInWithPassword(email: email, password: password);
  }

  Future<void> signUp(String email, String password) async {
    await client.auth.signUp(email: email, password: password);
  }

  Future<void> signOut() async => client.auth.signOut();

  Future<SyncResult> sync(StudyStore store) async {
    final user = currentUser;
    if (user == null) throw StateError('Sign in before syncing.');
    final pending = await store.pendingOutbox();
    var succeeded = 0;
    var failed = 0;
    final errors = <String>[];
    for (final row in pending) {
      final id = row['id'] as String;
      try {
        final entity = row['entity'] as String;
        final payload = Map<String, dynamic>.from(
          jsonDecode(row['payload'] as String) as Map,
        );
        final table = switch (entity) {
          'task' => 'study_tasks',
          'session' => 'study_sessions',
          _ => throw StateError('Unknown sync entity: $entity'),
        };
        await client.from(table).upsert(
          {...payload, 'user_id': user.id},
          onConflict: 'id',
        );
        await store.completeOutbox(id);
        succeeded++;
      } catch (error) {
        await store.failOutbox(id);
        failed++;
        errors.add(error.toString());
      }
    }
    return SyncResult(
      succeeded: succeeded,
      failed: failed,
      error: errors.join('\n'),
    );
  }
}

class PlacementApp extends StatelessWidget {
  const PlacementApp({super.key, required this.store, this.cloud});
  final StudyStore store;
  final CloudService? cloud;
  @override
  Widget build(BuildContext context) => MaterialApp(
      title: 'PlacementOS',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(
              seedColor: const Color(0xff78a9ff),
              brightness: Brightness.dark,
              surface: const Color(0xff111827)),
          useMaterial3: true,
          scaffoldBackgroundColor: const Color(0xff0b1120),
          cardTheme: const CardThemeData(
              color: Color(0xff111b2e), margin: EdgeInsets.zero)),
      home: AppShell(store: store, cloud: cloud));
}

class AppShell extends StatefulWidget {
  const AppShell({super.key, required this.store, this.cloud});
  final StudyStore store;
  final CloudService? cloud;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _selectedIndex = 0;

  List<Widget> get _pages => [
        Dashboard(store: widget.store),
        Dashboard(store: widget.store),
        RoadmapPage(store: widget.store),
        CalendarPage(store: widget.store),
        DsaPage(store: widget.store),
        ProjectsPage(store: widget.store),
        SoftSkillsPage(store: widget.store),
        AnalyticsPage(store: widget.store),
        SettingsPage(store: widget.store, cloud: widget.cloud),
      ];

  static const _navItems = [
    (Icons.grid_view_rounded, 'Dashboard'),
    (Icons.checklist_rounded, 'Today’s Study'),
    (Icons.route_rounded, 'Roadmap'),
    (Icons.calendar_month_outlined, 'Calendar'),
    (Icons.code_rounded, 'DSA Tracker'),
    (Icons.work_outline_rounded, 'Projects'),
    (Icons.record_voice_over_outlined, 'Soft Skills'),
    (Icons.insights_rounded, 'Analytics'),
    (Icons.settings_outlined, 'Settings'),
  ];

  @override
  Widget build(BuildContext context) {
    final isDesktop = MediaQuery.sizeOf(context).width > 760;
    final page = _pages[_selectedIndex];
    return Scaffold(
      body: SafeArea(
        child: Row(
          children: [
            if (isDesktop)
              Container(
                width: 228,
                padding: const EdgeInsets.all(20),
                decoration: const BoxDecoration(
                  border: Border(right: BorderSide(color: Color(0xff202b3f))),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(children: [
                      Icon(Icons.bolt, color: Color(0xff78a9ff)),
                      SizedBox(width: 8),
                      Text('PlacementOS',
                          style: TextStyle(
                              fontSize: 19, fontWeight: FontWeight.w700)),
                    ]),
                    const SizedBox(height: 28),
                    for (var i = 0; i < _navItems.length; i++)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: ListTile(
                          dense: true,
                          selected: i == _selectedIndex,
                          leading: Icon(_navItems[i].$1, size: 19),
                          title: Text(_navItems[i].$2),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12)),
                          onTap: () => setState(() => _selectedIndex = i),
                        ),
                      ),
                  ],
                ),
              ),
            Expanded(child: page),
          ],
        ),
      ),
      bottomNavigationBar: isDesktop
          ? null
          : NavigationBar(
              selectedIndex: _selectedIndex > 4 ? 4 : _selectedIndex,
              onDestinationSelected: (index) =>
                  setState(() => _selectedIndex = index),
              destinations: const [
                NavigationDestination(
                    icon: Icon(Icons.grid_view_rounded), label: 'Dashboard'),
                NavigationDestination(
                    icon: Icon(Icons.checklist_rounded), label: 'Today'),
                NavigationDestination(
                    icon: Icon(Icons.route_rounded), label: 'Roadmap'),
                NavigationDestination(
                    icon: Icon(Icons.calendar_month_outlined),
                    label: 'Calendar'),
                NavigationDestination(
                    icon: Icon(Icons.code_rounded), label: 'DSA'),
              ],
            ),
    );
  }
}

class Dashboard extends StatefulWidget {
  const Dashboard({super.key, required this.store});
  final StudyStore store;
  @override
  State<Dashboard> createState() => _DashboardState();
}

class _DashboardState extends State<Dashboard> {
  late Future<List<StudyTask>> _tasks;
  int _focusedSeconds = 0;
  DateTime _selected = DateTime.now();
  @override
  void initState() {
    super.initState();
    _refresh();
  }

  void _refresh() {
    _tasks = widget.store.tasksFor(_selected);
    widget.store.focusedSecondsOn(_selected).then((seconds) {
      if (mounted) setState(() => _focusedSeconds = seconds);
    });
  }

  int get _day => _selected.difference(DateTime(2026, 12, 20)).inDays + 1;
  @override
  Widget build(BuildContext context) => Scaffold(
      body: SafeArea(
          child: FutureBuilder<List<StudyTask>>(
              future: _tasks,
              builder: (context, snapshot) {
                final tasks = snapshot.data ?? const <StudyTask>[];
                final complete = tasks.where((t) => t.done).length;
                final totalMinutes =
                    tasks.fold<int>(0, (sum, t) => sum + t.minutes);
                return ListView(
                    padding: const EdgeInsets.fromLTRB(28, 24, 28, 40),
                    children: [
                      Row(children: [
                        Expanded(
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                              Text(_greeting(),
                                  style: const TextStyle(
                                      color: Color(0xff9aaac2))),
                              const SizedBox(height: 5),
                              Text(DateFormat('EEEE, d MMMM').format(_selected),
                                  style: const TextStyle(
                                      fontSize: 26,
                                      fontWeight: FontWeight.w700)),
                            ])),
                        IconButton(
                            onPressed: () => setState(() {
                                  _selected = _selected
                                      .subtract(const Duration(days: 1));
                                  _refresh();
                                }),
                            tooltip: 'Previous day',
                            icon: const Icon(Icons.chevron_left)),
                        IconButton(
                            onPressed: () => setState(() {
                                  _selected = DateTime.now();
                                  _refresh();
                                }),
                            tooltip: 'Today',
                            icon: const Icon(Icons.today_outlined)),
                        IconButton(
                            onPressed: () => setState(() {
                                  _selected =
                                      _selected.add(const Duration(days: 1));
                                  _refresh();
                                }),
                            tooltip: 'Next day',
                            icon: const Icon(Icons.chevron_right))
                      ]),
                      const SizedBox(height: 22),
                      _hero(complete, tasks.length),
                      const SizedBox(height: 16),
                      Wrap(spacing: 12, runSpacing: 12, children: [
                        _metric(
                            'TODAY’S TARGET',
                            '${(totalMinutes / 60).floor()}h ${totalMinutes % 60}m',
                            Icons.flag_outlined),
                        _metric(
                            'FOCUSED TODAY',
                            '${(_focusedSeconds / 3600).floor()}h ${(_focusedSeconds % 3600 ~/ 60).toString().padLeft(2, '0')}m',
                            Icons.timer_outlined),
                        _metric('PENDING TASKS', '${tasks.length - complete}',
                            Icons.pending_actions_outlined),
                      ]),
                      const SizedBox(height: 26),
                      Row(children: [
                        const Expanded(
                            child: Text('Today’s study plan',
                                style: TextStyle(
                                    fontSize: 20,
                                    fontWeight: FontWeight.w700))),
                        TextButton(
                            onPressed: () => setState(() {
                                  _selected =
                                      _selected.add(const Duration(days: 1));
                                  _refresh();
                                }),
                            child: const Text('Next day  →'))
                      ]),
                      const SizedBox(height: 12),
                      if (snapshot.connectionState == ConnectionState.waiting)
                        const Center(
                            child: Padding(
                                padding: EdgeInsets.all(32),
                                child: CircularProgressIndicator()))
                      else if (tasks.isEmpty)
                        const Card(
                            child: Padding(
                                padding: EdgeInsets.all(22),
                                child: Text(
                                    'No tasks on this date. Your rest days remain yours.')))
                      else
                        ...tasks.map(_taskCard),
                    ]);
              })));

  Widget _hero(int done, int total) {
    final progress = total == 0 ? 0.0 : done / total;
    final day = _day.clamp(1, 182);
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: const LinearGradient(
          colors: [Color(0xff172b4b), Color(0xff162138)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'YOUR PREPARATION JOURNEY',
                  style: TextStyle(
                      fontSize: 11,
                      letterSpacing: 1.4,
                      color: Color(0xff9fb8df)),
                ),
                const SizedBox(height: 12),
                Text('Day $day of 182',
                    style: const TextStyle(
                        fontSize: 26, fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                Text('${(182 - day).clamp(0, 181)} days to your target',
                    style: const TextStyle(color: Color(0xffb8c5d9))),
                const SizedBox(height: 16),
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 8,
                    backgroundColor: const Color(0xff2a3b56),
                  ),
                ),
                const SizedBox(height: 8),
                Text('$done of $total tasks completed today',
                    style: const TextStyle(
                        color: Color(0xffb8c5d9), fontSize: 12)),
              ],
            ),
          ),
          const SizedBox(width: 20),
          SizedBox(
            width: 78,
            height: 78,
            child: Stack(
              alignment: Alignment.center,
              children: [
                CircularProgressIndicator(
                  value: progress,
                  strokeWidth: 7,
                  backgroundColor: const Color(0xff2a3b56),
                ),
                Text('${(progress * 100).round()}%',
                    style: const TextStyle(fontWeight: FontWeight.w700)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _metric(String label, String value, IconData icon) => SizedBox(
      width: 190,
      child: Card(
          child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(icon, size: 18, color: const Color(0xff85adf5)),
                    const SizedBox(height: 12),
                    Text(value,
                        style: const TextStyle(
                            fontSize: 21, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 4),
                    Text(label,
                        style: const TextStyle(
                            fontSize: 10,
                            letterSpacing: 1.1,
                            color: Color(0xff9aaac2))),
                  ]))));

  Widget _taskCard(StudyTask task) {
    final color = switch (task.subject) {
      'DSA · C++' => const Color(0xff78a9ff),
      'Core CS' => const Color(0xffc5a2ff),
      'Development' => const Color(0xff54d6b1),
      'Aptitude' => const Color(0xffffc66d),
      _ => const Color(0xffff8f9b),
    };
    return Padding(
        padding: const EdgeInsets.only(bottom: 9),
        child: Card(
            child: ListTile(
          leading: Container(
              width: 4,
              height: 42,
              decoration: BoxDecoration(
                  color: color, borderRadius: BorderRadius.circular(4))),
          title: Text(task.topic,
              style: TextStyle(
                  fontWeight: FontWeight.w600,
                  decoration: task.done ? TextDecoration.lineThrough : null,
                  color: task.done ? const Color(0xff8490a3) : null)),
          subtitle: Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Text(
                '${task.subject}   ·   ${task.minutes} min'
                '${task.status == 'skipped' ? '   ·   Skipped' : ''}',
              )),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(
              tooltip: 'Start study timer',
              icon: const Icon(Icons.play_circle_outline),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => TimerPage(store: widget.store, task: task),
                ),
              ),
            ),
            Checkbox(
                value: task.done,
                onChanged: (_) async {
                  await widget.store.toggle(task);
                  setState(_refresh);
                }),
            PopupMenuButton<String>(
              tooltip: 'Task actions',
              onSelected: (action) async {
                if (action == 'skip') {
                  await widget.store.skip(task);
                } else if (action == 'reschedule') {
                  await widget.store
                      .reschedule(task, _selected.add(const Duration(days: 1)));
                } else if (action == 'notes') {
                  final controller = TextEditingController(text: task.notes);
                  final accepted = await showDialog<bool>(
                    context: context,
                    builder: (dialogContext) => AlertDialog(
                      title: const Text('Personal notes'),
                      content: TextField(
                        controller: controller,
                        maxLines: 5,
                        decoration: const InputDecoration(
                            hintText: 'Add notes for this study task'),
                      ),
                      actions: [
                        TextButton(
                            onPressed: () =>
                                Navigator.pop(dialogContext, false),
                            child: const Text('Cancel')),
                        FilledButton(
                            onPressed: () => Navigator.pop(dialogContext, true),
                            child: const Text('Save')),
                      ],
                    ),
                  );
                  if (accepted == true)
                    await widget.store
                        .updateNotes(task, controller.text.trim());
                }
                setState(_refresh);
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'skip', child: Text('Skip')),
                PopupMenuItem(
                    value: 'reschedule', child: Text('Reschedule to next day')),
                PopupMenuItem(value: 'notes', child: Text('Personal notes')),
              ],
            ),
          ]),
        )));
  }

  String _greeting() {
    final hour = DateTime.now().hour;
    return hour < 12
        ? 'Good morning'
        : hour < 17
            ? 'Good afternoon'
            : 'Good evening';
  }
}

class TimerPage extends StatefulWidget {
  const TimerPage({super.key, required this.store, required this.task});
  final StudyStore store;
  final StudyTask task;

  @override
  State<TimerPage> createState() => _TimerPageState();
}

class _TimerPageState extends State<TimerPage> {
  Timer? _timer;
  bool _running = false;
  bool _pomodoro = false;
  int _remaining = 25 * 60;
  int _totalSeconds = 25 * 60;

  void _start() {
    _running = true;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_remaining <= 1) {
        _timer?.cancel();
        setState(() {
          _remaining = 0;
          _running = false;
        });
        _finish();
      } else {
        setState(() => _remaining--);
      }
    });
    setState(() {});
  }

  void _pause() {
    _timer?.cancel();
    setState(() => _running = false);
  }

  Future<void> _finish() async {
    _timer?.cancel();
    if (mounted) setState(() => _running = false);
    final elapsed = _totalSeconds - _remaining;
    if (elapsed > 0) {
      await widget.store
          .logSession(taskId: widget.task.id, actualSeconds: elapsed);
    }
  }

  String get _clock {
    final minutes = (_remaining ~/ 60).toString().padLeft(2, '0');
    final seconds = (_remaining % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final progress = _totalSeconds == 0 ? 0.0 : _remaining / _totalSeconds;
    return Scaffold(
      appBar: AppBar(title: const Text('Focus Timer')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(widget.task.subject,
                  style: const TextStyle(color: Color(0xff9aaac2))),
              const SizedBox(height: 8),
              Text(widget.task.topic,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 24, fontWeight: FontWeight.w700)),
              const SizedBox(height: 32),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: false, label: Text('Continuous')),
                  ButtonSegment(value: true, label: Text('Pomodoro')),
                ],
                selected: {_pomodoro},
                onSelectionChanged: _running
                    ? null
                    : (values) {
                        setState(() {
                          _pomodoro = values.first;
                          _totalSeconds =
                              _pomodoro ? 25 * 60 : widget.task.minutes * 60;
                          _remaining = _totalSeconds;
                        });
                      },
              ),
              const SizedBox(height: 28),
              SizedBox(
                width: 220,
                height: 220,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    CircularProgressIndicator(
                      value: progress,
                      strokeWidth: 10,
                      backgroundColor: const Color(0xff26344b),
                    ),
                    Text(_clock,
                        style: const TextStyle(
                            fontSize: 42, fontWeight: FontWeight.w700)),
                  ],
                ),
              ),
              const SizedBox(height: 28),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  FilledButton.icon(
                    onPressed: _running ? null : _start,
                    icon: const Icon(Icons.play_arrow),
                    label: const Text('Start'),
                  ),
                  const SizedBox(width: 12),
                  OutlinedButton.icon(
                    onPressed: _running ? _pause : null,
                    icon: const Icon(Icons.pause),
                    label: const Text('Pause'),
                  ),
                  const SizedBox(width: 12),
                  TextButton(
                    onPressed: _remaining == 0 ? null : _finish,
                    child: const Text('Finish & log'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class RoadmapPage extends StatelessWidget {
  const RoadmapPage({super.key, required this.store});
  final StudyStore store;

  @override
  Widget build(BuildContext context) {
    const phases = [
      ('Month 1', '20 Dec – 19 Jan', 'Programming and DSA foundations'),
      ('Month 2', '20 Jan – 19 Feb', 'Intermediate DSA and core CS'),
      ('Month 3', '20 Feb – 19 Mar', 'Advanced DSA and core CS'),
      ('Month 4', '20 Mar – 19 Apr', 'Development and practical projects'),
      ('Month 5', '20 Apr – 19 May', 'Placement-specific preparation'),
      ('Month 6', '20 May – 19 Jun', 'Final placement preparation'),
    ];
    return ListView(
      padding: const EdgeInsets.all(28),
      children: [
        const Text('Six-month roadmap',
            style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700)),
        const SizedBox(height: 18),
        for (final phase in phases)
          Card(
            child: ListTile(
              leading:
                  CircleAvatar(child: Text(phase.$1.replaceAll('Month ', ''))),
              title: Text(phase.$1),
              subtitle: Text('${phase.$2}  ·  ${phase.$3}'),
            ),
          ),
      ],
    );
  }
}

class CalendarPage extends StatefulWidget {
  const CalendarPage({super.key, required this.store});
  final StudyStore store;

  @override
  State<CalendarPage> createState() => _CalendarPageState();
}

class _CalendarPageState extends State<CalendarPage> {
  DateTime _selected = DateTime.now();

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<StudyTask>>(
      future: widget.store.tasksFor(_selected),
      builder: (context, snapshot) {
        final tasks = snapshot.data ?? const <StudyTask>[];
        return ListView(
          padding: const EdgeInsets.all(28),
          children: [
            Text(DateFormat('MMMM yyyy').format(_selected),
                style:
                    const TextStyle(fontSize: 26, fontWeight: FontWeight.w700)),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (var i = 0; i < 30; i++)
                  SizedBox(
                    width: 88,
                    child: OutlinedButton(
                      onPressed: () => setState(() => _selected =
                          DateTime(_selected.year, _selected.month, i + 1)),
                      child: Text('${i + 1}'),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 24),
            Text(DateFormat('EEEE, d MMMM').format(_selected),
                style:
                    const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
            const SizedBox(height: 10),
            if (tasks.isEmpty)
              const Card(
                  child: Padding(
                      padding: EdgeInsets.all(20),
                      child: Text('No study tasks scheduled.')))
            else
              ...tasks.map((task) {
                return Card(
                    child: ListTile(
                        title: Text(task.topic),
                        subtitle:
                            Text('${task.subject} · ${task.minutes} min')));
              }),
          ],
        );
      },
    );
  }
}

class DsaPage extends StatefulWidget {
  const DsaPage({super.key, required this.store});
  final StudyStore store;

  @override
  State<DsaPage> createState() => _DsaPageState();
}

class _DsaPageState extends State<DsaPage> {
  late Future<List<Map<String, Object?>>> _problems;

  @override
  void initState() {
    super.initState();
    _problems = widget.store.dsaProblems();
  }

  Future<void> _addProblem() async {
    final name = TextEditingController();
    final topic = TextEditingController();
    var platform = 'LeetCode';
    var difficulty = 'easy';
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Add DSA problem'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                  controller: name,
                  decoration: const InputDecoration(labelText: 'Problem name')),
              TextField(
                  controller: topic,
                  decoration: const InputDecoration(labelText: 'Topic')),
              DropdownButtonFormField<String>(
                initialValue: platform,
                decoration: const InputDecoration(labelText: 'Platform'),
                items: const [
                  DropdownMenuItem(value: 'LeetCode', child: Text('LeetCode')),
                  DropdownMenuItem(
                      value: 'GeeksforGeeks', child: Text('GeeksforGeeks')),
                  DropdownMenuItem(
                      value: 'CodeStudio', child: Text('CodeStudio')),
                  DropdownMenuItem(value: 'Other', child: Text('Other')),
                ],
                onChanged: (value) => platform = value ?? platform,
              ),
              DropdownButtonFormField<String>(
                initialValue: difficulty,
                decoration: const InputDecoration(labelText: 'Difficulty'),
                items: const [
                  DropdownMenuItem(value: 'easy', child: Text('Easy')),
                  DropdownMenuItem(value: 'medium', child: Text('Medium')),
                  DropdownMenuItem(value: 'hard', child: Text('Hard')),
                ],
                onChanged: (value) => difficulty = value ?? difficulty,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Add')),
        ],
      ),
    );
    if (accepted == true && name.text.trim().isNotEmpty) {
      await widget.store.addDsaProblem(
        name: name.text.trim(),
        platform: platform,
        topic: topic.text.trim().isEmpty ? 'General' : topic.text.trim(),
        difficulty: difficulty,
      );
      setState(() => _problems = widget.store.dsaProblems());
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('DSA Tracker'), actions: [
        IconButton(onPressed: _addProblem, icon: const Icon(Icons.add)),
      ]),
      body: FutureBuilder<List<Map<String, Object?>>>(
        future: _problems,
        builder: (context, snapshot) {
          final problems = snapshot.data ?? const [];
          if (problems.isEmpty) {
            return const Center(child: Text('No DSA problems tracked yet.'));
          }
          return ListView(
            padding: const EdgeInsets.all(28),
            children: [
              for (final problem in problems)
                Card(
                  child: CheckboxListTile(
                    value: problem['solved'] == 1,
                    title: Text(problem['name'] as String),
                    subtitle: Text(
                        '${problem['platform']} · ${problem['topic']} · ${problem['difficulty']}'),
                    onChanged: (_) async {
                      await widget.store.toggleDsaProblem(problem);
                      setState(() => _problems = widget.store.dsaProblems());
                    },
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class ProjectsPage extends StatefulWidget {
  const ProjectsPage({super.key, required this.store});
  final StudyStore store;

  @override
  State<ProjectsPage> createState() => _ProjectsPageState();
}

class _ProjectsPageState extends State<ProjectsPage> {
  late Future<List<Map<String, Object?>>> _projects;

  @override
  void initState() {
    super.initState();
    _projects = widget.store.projects();
  }

  Future<void> _addProject() async {
    final name = TextEditingController();
    final description = TextEditingController();
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Add project'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
                controller: name,
                decoration: const InputDecoration(labelText: 'Project name')),
            TextField(
                controller: description,
                decoration: const InputDecoration(labelText: 'Description')),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Add')),
        ],
      ),
    );
    if (accepted == true && name.text.trim().isNotEmpty) {
      await widget.store.addProject(name.text.trim(), description.text.trim());
      setState(() => _projects = widget.store.projects());
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Projects'),
        actions: [
          IconButton(onPressed: _addProject, icon: const Icon(Icons.add))
        ],
      ),
      body: FutureBuilder<List<Map<String, Object?>>>(
        future: _projects,
        builder: (context, snapshot) {
          final projects = snapshot.data ?? const [];
          if (projects.isEmpty)
            return const Center(child: Text('No projects created yet.'));
          return ListView(
            padding: const EdgeInsets.all(28),
            children: [
              for (final project in projects)
                Card(
                  child: ListTile(
                    title: Text(project['name'] as String),
                    subtitle: Text(project['description'] as String),
                    trailing: Text('${project['completion_percent']}%'),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class SoftSkillsPage extends StatefulWidget {
  const SoftSkillsPage({super.key, required this.store});
  final StudyStore store;

  @override
  State<SoftSkillsPage> createState() => _SoftSkillsPageState();
}

class _SoftSkillsPageState extends State<SoftSkillsPage> {
  late Future<List<Map<String, Object?>>> _records;

  @override
  void initState() {
    super.initState();
    _records = widget.store.softSkillRecords();
  }

  Future<void> _addRecord() async {
    final feedback = TextEditingController();
    var category = 'English speaking practice';
    var minutes = 30;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Log soft skills practice'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                initialValue: category,
                items: const [
                  DropdownMenuItem(
                      value: 'English speaking practice',
                      child: Text('English speaking')),
                  DropdownMenuItem(
                      value: 'Self-introduction',
                      child: Text('Self-introduction')),
                  DropdownMenuItem(
                      value: 'Technical explanation',
                      child: Text('Technical explanation')),
                  DropdownMenuItem(
                      value: 'Group discussion',
                      child: Text('Group discussion')),
                  DropdownMenuItem(
                      value: 'HR interview', child: Text('HR interview')),
                ],
                onChanged: (value) =>
                    setDialogState(() => category = value ?? category),
              ),
              DropdownButtonFormField<int>(
                initialValue: minutes,
                items: const [
                  DropdownMenuItem(value: 15, child: Text('15 minutes')),
                  DropdownMenuItem(value: 30, child: Text('30 minutes')),
                  DropdownMenuItem(value: 45, child: Text('45 minutes')),
                  DropdownMenuItem(value: 60, child: Text('60 minutes')),
                ],
                onChanged: (value) =>
                    setDialogState(() => minutes = value ?? minutes),
              ),
              TextField(
                  controller: feedback,
                  decoration:
                      const InputDecoration(labelText: 'Personal feedback'),
                  maxLines: 3),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Save')),
          ],
        ),
      ),
    );
    if (accepted == true) {
      await widget.store.addSoftSkill(category, minutes, feedback.text.trim());
      setState(() => _records = widget.store.softSkillRecords());
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Soft Skills'),
        actions: [
          IconButton(onPressed: _addRecord, icon: const Icon(Icons.add))
        ],
      ),
      body: FutureBuilder<List<Map<String, Object?>>>(
        future: _records,
        builder: (context, snapshot) {
          final records = snapshot.data ?? const [];
          if (records.isEmpty)
            return const Center(
                child: Text('No communication practice logged yet.'));
          return ListView(
            padding: const EdgeInsets.all(28),
            children: [
              for (final record in records)
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.record_voice_over_outlined),
                    title: Text(record['category'] as String),
                    subtitle: Text(
                        '${record['duration_minutes']} minutes · ${record['feedback']}'),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class AnalyticsPage extends StatelessWidget {
  const AnalyticsPage({super.key, required this.store});
  final StudyStore store;

  @override
  Widget build(BuildContext context) {
    final today = DateTime.now();
    return FutureBuilder<int>(
      future: store.focusedSecondsOn(today),
      builder: (context, focusedSnapshot) {
        final focused = focusedSnapshot.data ?? 0;
        return FutureBuilder<List<StudyTask>>(
          future: store.tasksFor(today),
          builder: (context, taskSnapshot) {
            final tasks = taskSnapshot.data ?? const <StudyTask>[];
            final completed = tasks.where((task) => task.done).length;
            final progress = tasks.isEmpty ? 0.0 : completed / tasks.length;
            return ListView(
              padding: const EdgeInsets.all(28),
              children: [
                const Text('Progress analytics',
                    style:
                        TextStyle(fontSize: 26, fontWeight: FontWeight.w700)),
                const SizedBox(height: 18),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    _AnalyticsMetric(
                        'Daily completion',
                        '${(progress * 100).round()}%',
                        Icons.pie_chart_outline),
                    _AnalyticsMetric(
                        'Focused today',
                        '${(focused / 3600).floor()}h ${(focused % 3600 ~/ 60)}m',
                        Icons.timer_outlined),
                    _AnalyticsMetric('Completed tasks', '$completed',
                        Icons.check_circle_outline),
                    _AnalyticsMetric(
                        'Missed today',
                        '${tasks.where((task) => task.status == 'skipped').length}',
                        Icons.warning_amber_outlined),
                  ],
                ),
              ],
            );
          },
        );
      },
    );
  }
}

class _AnalyticsMetric extends StatelessWidget {
  const _AnalyticsMetric(this.label, this.value, this.icon);
  final String label;
  final String value;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 210,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: const Color(0xff78a9ff)),
              const SizedBox(height: 10),
              Text(value,
                  style: const TextStyle(
                      fontSize: 22, fontWeight: FontWeight.w700)),
              Text(label, style: const TextStyle(color: Color(0xff9aaac2))),
            ],
          ),
        ),
      ),
    );
  }
}

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.store, this.cloud});
  final StudyStore store;
  final CloudService? cloud;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  String _message = '';

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _authenticate(bool signUp) async {
    final email = _email.text.trim();
    final password = _password.text;
    if (email.isEmpty || password.isEmpty) {
      setState(() => _message = 'Enter your email and password.');
      return;
    }
    setState(() {
      _busy = true;
      _message = '';
    });
    try {
      if (signUp) {
        await widget.cloud!.signUp(email, password);
        _message = 'Sign-up complete. Confirm your email if prompted.';
      } else {
        await widget.cloud!.signIn(email, password);
        _message = 'Signed in successfully.';
      }
    } catch (error) {
      _message = error.toString();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sync() async {
    setState(() {
      _busy = true;
      _message = '';
    });
    try {
      final result = await widget.cloud!.sync(widget.store);
      _message = result.failed == 0
          ? 'Synced ${result.succeeded} pending record(s).'
          : 'Synced ${result.succeeded}; ${result.failed} failed.\n${result.error}';
    } catch (error) {
      _message = error.toString();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _signOut() async {
    setState(() {
      _busy = true;
      _message = '';
    });
    try {
      await widget.cloud!.signOut();
      _message = 'Signed out.';
    } catch (error) {
      _message = error.toString();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cloud = widget.cloud;
    return ListView(
      padding: const EdgeInsets.all(28),
      children: [
        const Text('Settings',
            style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700)),
        const SizedBox(height: 18),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.cloud_outlined),
                  title: Text('Cloud synchronization'),
                  subtitle: Text(
                      'Manual task and focus-session sync through Supabase.'),
                ),
                if (cloud == null)
                  const Text(
                      'Supabase credentials are not configured. Local tracking remains available.')
                else if (cloud.currentUser == null) ...[
                  TextField(
                    controller: _email,
                    decoration: const InputDecoration(labelText: 'Email'),
                    keyboardType: TextInputType.emailAddress,
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _password,
                    decoration: const InputDecoration(labelText: 'Password'),
                    obscureText: true,
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      FilledButton(
                        onPressed: _busy ? null : () => _authenticate(false),
                        child: const Text('Sign in'),
                      ),
                      const SizedBox(width: 12),
                      OutlinedButton(
                        onPressed: _busy ? null : () => _authenticate(true),
                        child: const Text('Create account'),
                      ),
                    ],
                  ),
                ] else ...[
                  Text(
                      'Signed in as ${cloud.currentUser!.email ?? cloud.currentUser!.id}'),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      FilledButton.icon(
                        onPressed: _busy ? null : _sync,
                        icon: const Icon(Icons.cloud_upload_outlined),
                        label: const Text('Sync now'),
                      ),
                      const SizedBox(width: 12),
                      OutlinedButton(
                        onPressed: _busy ? null : _signOut,
                        child: const Text('Sign out'),
                      ),
                    ],
                  ),
                ],
                if (_busy) ...[
                  const SizedBox(height: 16),
                  const LinearProgressIndicator(),
                ],
                if (_message.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text(_message),
                ],
              ],
            ),
          ),
        ),
        const Card(
            child: ListTile(
          leading: Icon(Icons.notifications_outlined),
          title: Text('Notifications'),
          subtitle: Text(
              'Configure device permissions and notification times after release setup.'),
        )),
        const Card(
            child: ListTile(
          leading: Icon(Icons.schedule_outlined),
          title: Text('Preparation profile'),
          subtitle: Text(
              '20 Dec 2026 – 19 Jun 2027 · Asia/Kolkata · 5h 30m daily target'),
        )),
      ],
    );
  }
}
