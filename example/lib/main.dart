import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:signalpost_flutter/signalpost_flutter.dart';

const _ink = Color(0xFF14213D);
const _accent = Color(0xFF2A9D8F);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final config = await TesterConfig.load();
  Signalpost.Debug.setLogLevel(SPLogLevel.debug);
  Signalpost.consentRequired(config.requireConsent);
  final log = EventLog();
  _listen(log);
  if (config.complete) {
    await Signalpost.initialize(
      config.appId,
      clientKey: config.clientKey,
      apiUrl: config.apiUrl,
    );
  }
  runApp(TesterApp(config: config, log: log));
}

/// Wires every SDK listener into the on-screen log. Listeners work before initialize.
void _listen(EventLog log) {
  Signalpost.Notifications.addForegroundWillDisplayListener((event) {
    log.add(
      'Foreground',
      event.notification,
      extra: log.pauseForeground ? 'held back (paused)' : 'shown',
    );
    if (log.pauseForeground) event.preventDefault();
  });
  Signalpost.Notifications.addClickListener((event) {
    final r = event.result;
    log.add(
      'Clicked',
      event.notification,
      extra: 'action: ${r.actionId ?? 'body'}, url: ${r.url ?? 'none'}',
    );
  });
  Signalpost.Notifications.addReceivedListener((n) => log.add('Received', n));
  Signalpost.Notifications.addPermissionObserver(
    (granted) => log.note('Permission ${granted ? 'granted' : 'not granted'}'),
  );
  Signalpost.User.pushSubscription.addObserver(
    (s) => log.note('Subscription: ${s.current}'),
  );
  Signalpost.User.addObserver(
    (s) => log.note('User: external id ${s.current.externalId ?? 'none'}'),
  );
  Signalpost.InAppMessages.addClickListener(
    (e) => log.note(
      'In-app click: ${e.message.messageId}, ${e.result.actionId}, '
      'url: ${e.result.url ?? 'none'}',
    ),
  );
  Signalpost.InAppMessages.addWillDisplayListener(
    (e) => log.note('In-app will display: ${e.message.messageId}'),
  );
  Signalpost.InAppMessages.addDidDisplayListener(
    (e) => log.note('In-app displayed: ${e.message.messageId}'),
  );
  Signalpost.InAppMessages.addWillDismissListener(
    (e) => log.note('In-app will dismiss: ${e.message.messageId}'),
  );
  Signalpost.InAppMessages.addDidDismissListener(
    (e) => log.note('In-app dismissed: ${e.message.messageId}'),
  );
}

class TesterConfig {
  TesterConfig({
    this.apiUrl = '',
    this.appId = '',
    this.clientKey = '',
    this.requireConsent = false,
  });

  String apiUrl;
  String appId;
  String clientKey;
  bool requireConsent;

  bool get complete =>
      apiUrl.isNotEmpty && appId.isNotEmpty && clientKey.startsWith('pk_');

  /// Build-time defaults, so a developer can install a connected build without typing on the phone:
  /// `flutter run --dart-define=SIGNALPOST_API_URL=http://192.168.1.20:8081
  /// --dart-define=SIGNALPOST_APP_ID=hrms --dart-define=SIGNALPOST_CLIENT_KEY=pk_...`.
  /// Values saved on the Settings tab win over them.
  static const _defaultApiUrl = String.fromEnvironment('SIGNALPOST_API_URL');
  static const _defaultAppId = String.fromEnvironment('SIGNALPOST_APP_ID');
  static const _defaultClientKey = String.fromEnvironment(
    'SIGNALPOST_CLIENT_KEY',
  );

  static Future<TesterConfig> load() async {
    final p = SharedPreferencesAsync();
    return TesterConfig(
      apiUrl: await p.getString('tester.api_url') ?? _defaultApiUrl,
      appId: await p.getString('tester.app_id') ?? _defaultAppId,
      clientKey: await p.getString('tester.client_key') ?? _defaultClientKey,
      requireConsent: await p.getBool('tester.require_consent') ?? false,
    );
  }

  Future<void> save() async {
    final p = SharedPreferencesAsync();
    await p.setString('tester.api_url', apiUrl.trim());
    await p.setString('tester.app_id', appId.trim());
    await p.setString('tester.client_key', clientKey.trim());
    await p.setBool('tester.require_consent', requireConsent);
  }
}

class LogEntry {
  LogEntry(this.title, this.detail) : at = DateTime.now();
  final String title;
  final String detail;
  final DateTime at;
}

class EventLog extends ChangeNotifier {
  final entries = <LogEntry>[];
  bool pauseForeground = false;

  void add(String kind, SPNotification n, {String? extra}) {
    final lines = [
      if (n.title != null) 'Title: ${n.title}',
      if (n.body != null) 'Body: ${n.body}',
      'Notification id: ${n.notificationId.isEmpty ? 'none (other sender)' : n.notificationId}',
      if (n.launchUrl != null) 'Deep link: ${n.launchUrl}',
      if (n.buttons case final buttons?)
        'Buttons: ${buttons.map((b) => b.text).join(', ')}',
      if (n.additionalData case final data?) 'Data: ${jsonEncode(data)}',
      ?extra,
    ];
    _push(LogEntry(kind, lines.join('\n')));
  }

  void note(String text) => _push(LogEntry('Info', text));

  void _push(LogEntry e) {
    entries.insert(0, e);
    notifyListeners();
  }
}

class TesterApp extends StatelessWidget {
  const TesterApp({super.key, required this.config, required this.log});

  final TesterConfig config;
  final EventLog log;

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.fromSeed(
      seedColor: _accent,
      primary: _accent,
      surface: const Color(0xFFF7F7F2),
    );
    return MaterialApp(
      title: 'Signalpost Tester',
      theme: ThemeData(
        colorScheme: scheme,
        appBarTheme: const AppBarTheme(
          backgroundColor: _ink,
          foregroundColor: Colors.white,
        ),
        cardTheme: const CardThemeData(
          elevation: 0,
          margin: EdgeInsets.symmetric(vertical: 6),
        ),
        inputDecorationTheme: const InputDecorationTheme(
          border: OutlineInputBorder(),
          isDense: true,
        ),
      ),
      home: HomePage(config: config, log: log),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.config, required this.log});

  final TesterConfig config;
  final EventLog log;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    final pages = [
      StatusPage(config: widget.config),
      ActionsPage(log: widget.log),
      const InAppPage(),
      LogPage(log: widget.log),
      SettingsPage(config: widget.config),
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('Signalpost Tester')),
      body: SafeArea(child: pages[_tab]),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.phone_iphone),
            label: 'Device',
          ),
          NavigationDestination(icon: Icon(Icons.tune), label: 'Actions'),
          NavigationDestination(icon: Icon(Icons.web_asset), label: 'In-app'),
          NavigationDestination(icon: Icon(Icons.receipt_long), label: 'Log'),
          NavigationDestination(icon: Icon(Icons.settings), label: 'Settings'),
        ],
      ),
    );
  }
}

class Section extends StatelessWidget {
  const Section({super.key, required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              color: _ink,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 10),
          ...children,
        ],
      ),
    ),
  );
}

void _toast(BuildContext context, String text) =>
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(text), duration: const Duration(seconds: 2)),
    );

class StatusPage extends StatefulWidget {
  const StatusPage({super.key, required this.config});

  final TesterConfig config;

  @override
  State<StatusPage> createState() => _StatusPageState();
}

class _StatusPageState extends State<StatusPage> {
  SPNotificationPermission? _permission;
  String? _externalId;

  Future<void> _refresh(Object? _) async {
    final permission = await Signalpost.Notifications.permissionNative();
    final externalId = await Signalpost.User.getExternalId();
    if (!mounted) return;
    setState(() {
      _permission = permission;
      _externalId = externalId;
    });
  }

  @override
  void initState() {
    super.initState();
    _refresh(null);
    Signalpost.User.pushSubscription.addObserver(_refresh);
    Signalpost.Notifications.addPermissionObserver(_refresh);
    Signalpost.User.addObserver(_refresh);
  }

  @override
  void dispose() {
    Signalpost.User.pushSubscription.removeObserver(_refresh);
    Signalpost.Notifications.removePermissionObserver(_refresh);
    Signalpost.User.removeObserver(_refresh);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sub = Signalpost.User.pushSubscription;
    final rows = <(String, String)>[
      ('Device id', sub.id ?? 'not registered yet'),
      ('Push token', sub.token ?? 'none yet'),
      ('Permission', _permission?.name ?? 'unknown'),
      ('Opted in', sub.optedIn ?? false ? 'yes' : 'no'),
      ('External id', _externalId ?? 'none'),
    ];
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        if (!widget.config.complete)
          const Card(
            color: Color(0xFFFFF3CD),
            child: Padding(
              padding: EdgeInsets.all(14),
              child: Text(
                'Not connected. Open Settings, enter the API URL, app id and client key, then restart the app.',
              ),
            ),
          ),
        Section(
          title: 'This device',
          children: [
            for (final (label, value) in rows)
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(label),
                subtitle: SelectableText(value),
                trailing: IconButton(
                  tooltip: 'Copy',
                  icon: const Icon(Icons.copy, size: 18),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: value));
                    _toast(context, '$label copied');
                  },
                ),
              ),
            OutlinedButton.icon(
              onPressed: () => setState(() {}),
              icon: const Icon(Icons.refresh),
              label: const Text('Refresh'),
            ),
          ],
        ),
      ],
    );
  }
}

class ActionsPage extends StatefulWidget {
  const ActionsPage({super.key, required this.log});

  final EventLog log;

  @override
  State<ActionsPage> createState() => _ActionsPageState();
}

class _ActionsPageState extends State<ActionsPage> {
  final _externalId = TextEditingController();
  final _tagKey = TextEditingController();
  final _tagValue = TextEditingController();
  final _outcome = TextEditingController(text: 'payslip_viewed');
  final _outcomeValue = TextEditingController();
  Map<String, String> _tags = {};
  bool _consent = false;

  @override
  void initState() {
    super.initState();
    _loadTags();
  }

  Future<void> _loadTags() async {
    final tags = await Signalpost.User.getTags();
    if (mounted) setState(() => _tags = tags);
  }

  Future<void> _run(String done, Future<void> Function() action) async {
    await action();
    await _loadTags();
    if (mounted) _toast(context, done);
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Section(
          title: 'Permission and subscription',
          children: [
            FilledButton(
              onPressed: () async {
                final ok = await Signalpost.Notifications.requestPermission(
                  true,
                );
                if (context.mounted) {
                  _toast(
                    context,
                    ok ? 'Permission granted' : 'Permission not granted',
                  );
                }
              },
              child: const Text('Request permission'),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => _run(
                      'Opted in',
                      Signalpost.User.pushSubscription.optIn,
                    ),
                    child: const Text('Opt in'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => _run(
                      'Opted out',
                      Signalpost.User.pushSubscription.optOut,
                    ),
                    child: const Text('Opt out'),
                  ),
                ),
              ],
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Pause foreground display'),
              subtitle: const Text(
                'Hold back pushes while the app is open. They still appear in the log.',
              ),
              value: widget.log.pauseForeground,
              onChanged: (v) => setState(() => widget.log.pauseForeground = v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Privacy consent given'),
              subtitle: const Text(
                'Only matters when "Require consent" is on in Settings.',
              ),
              value: _consent,
              onChanged: (v) {
                Signalpost.consentGiven(v);
                setState(() => _consent = v);
              },
            ),
            TextButton(
              onPressed: Signalpost.Notifications.clearAll,
              child: const Text('Clear all notifications'),
            ),
          ],
        ),
        Section(
          title: 'User',
          children: [
            TextField(
              controller: _externalId,
              decoration: const InputDecoration(
                labelText: 'External id, e.g. emp_1042',
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: FilledButton(
                    onPressed: () => _run(
                      'Logged in',
                      () => Signalpost.login(_externalId.text.trim()),
                    ),
                    child: const Text('Log in'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => _run('Logged out', Signalpost.logout),
                    child: const Text('Log out'),
                  ),
                ),
              ],
            ),
          ],
        ),
        Section(
          title: 'Tags',
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _tagKey,
                    decoration: const InputDecoration(labelText: 'Key'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _tagValue,
                    decoration: const InputDecoration(labelText: 'Value'),
                  ),
                ),
                IconButton(
                  tooltip: 'Add tag',
                  icon: const Icon(Icons.add_circle, color: _accent),
                  onPressed: () => _run(
                    'Tag added',
                    () => Signalpost.User.addTagWithKey(
                      _tagKey.text.trim(),
                      _tagValue.text,
                    ),
                  ),
                ),
              ],
            ),
            if (_tags.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text('No tags'),
              ),
            for (final e in _tags.entries)
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(e.key),
                subtitle: Text(e.value),
                trailing: IconButton(
                  tooltip: 'Remove tag',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => _run(
                    'Tag removed',
                    () => Signalpost.User.removeTag(e.key),
                  ),
                ),
              ),
          ],
        ),
        Section(
          title: 'Outcomes',
          children: [
            TextField(
              controller: _outcome,
              decoration: const InputDecoration(
                labelText: 'Name (a-z, 0-9, _ . -)',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _outcomeValue,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(labelText: 'Value (optional)'),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: FilledButton(
                    onPressed: () {
                      final value = double.tryParse(_outcomeValue.text);
                      final name = _outcome.text.trim();
                      _run(
                        'Outcome queued',
                        () => value == null
                            ? Signalpost.Session.addOutcome(name)
                            : Signalpost.Session.addOutcomeWithValue(
                                name,
                                value,
                              ),
                      );
                    },
                    child: const Text('Send outcome'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => _run(
                      'Unique outcome queued',
                      () => Signalpost.Session.addUniqueOutcome(
                        _outcome.text.trim(),
                      ),
                    ),
                    child: const Text('Send once'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }
}

/// Drives in-app messages: triggers, custom events and pausing.
class InAppPage extends StatefulWidget {
  const InAppPage({super.key});

  @override
  State<InAppPage> createState() => _InAppPageState();
}

class _InAppPageState extends State<InAppPage> {
  final _key = TextEditingController();
  final _value = TextEditingController();
  final _event = TextEditingController(text: 'checkout_done');

  final _triggers = <String, String>{};
  bool _paused = false;

  void _change(String done, void Function() action) {
    action();
    setState(() {});
    _toast(context, done);
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Section(
          title: 'Triggers',
          children: [
            const Text(
              'Messages with a custom trigger compare its key with the value set here. '
              'A numeric comparison reads the value as a number.',
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _key,
                    decoration: const InputDecoration(labelText: 'Key'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _value,
                    decoration: const InputDecoration(labelText: 'Value'),
                  ),
                ),
                IconButton(
                  tooltip: 'Set trigger',
                  icon: const Icon(Icons.add),
                  onPressed: () {
                    final key = _key.text.trim();
                    if (key.isEmpty) return;
                    final text = _value.text.trim();
                    _change('Trigger set', () {
                      _triggers[key] = text;
                      Signalpost.InAppMessages.addTrigger(key, text);
                    });
                  },
                ),
              ],
            ),
            for (final e in _triggers.entries)
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(e.key),
                subtitle: Text(e.value),
                trailing: IconButton(
                  tooltip: 'Remove trigger',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => _change('Trigger removed', () {
                    _triggers.remove(e.key);
                    Signalpost.InAppMessages.removeTrigger(e.key);
                  }),
                ),
              ),
            if (_triggers.isNotEmpty)
              TextButton(
                onPressed: () => _change('Triggers cleared', () {
                  _triggers.clear();
                  Signalpost.InAppMessages.clearTriggers();
                }),
                child: const Text('Clear all triggers'),
              ),
          ],
        ),
        Section(
          title: 'Custom events',
          children: [
            const Text(
              'Fires a custom event. Messages with a matching event trigger show now.',
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _event,
              decoration: const InputDecoration(
                labelText: 'Event name (a-z, 0-9, _ . -)',
              ),
            ),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: () {
                Signalpost.Session.addOutcome(_event.text.trim());
                _toast(context, 'Event fired');
              },
              child: const Text('Fire event'),
            ),
          ],
        ),
        Section(
          title: 'Display',
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Pause in-app messages'),
              subtitle: const Text(
                'No new message shows while paused. Turning it off checks again.',
              ),
              value: _paused,
              onChanged: (v) {
                setState(() => _paused = v);
                Signalpost.InAppMessages.paused(v);
              },
            ),
          ],
        ),
      ],
    );
  }

  @override
  void dispose() {
    _key.dispose();
    _value.dispose();
    _event.dispose();
    super.dispose();
  }
}

class LogPage extends StatelessWidget {
  const LogPage({super.key, required this.log});

  final EventLog log;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: log,
    builder: (context, _) => log.entries.isEmpty
        ? const Center(
            child: Text('Nothing yet. Send a push from the console.'),
          )
        : ListView.separated(
            padding: const EdgeInsets.all(12),
            itemCount: log.entries.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (context, i) {
              final e = log.entries[i];
              final time = TimeOfDay.fromDateTime(e.at).format(context);
              return ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  '${e.title}  ·  $time',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: SelectableText(e.detail),
              );
            },
          ),
  );
}

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.config});

  final TesterConfig config;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late final _url = TextEditingController(text: widget.config.apiUrl);
  late final _app = TextEditingController(text: widget.config.appId);
  late final _key = TextEditingController(text: widget.config.clientKey);

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Section(
          title: 'Connection',
          children: [
            TextField(
              controller: _url,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'API URL, e.g. https://push.example.com',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _app,
              decoration: const InputDecoration(labelText: 'App id, e.g. hrms'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _key,
              decoration: const InputDecoration(
                labelText: 'Client key (pk_...)',
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Require consent'),
              subtitle: const Text(
                'Send nothing until consent is given on the Actions tab.',
              ),
              value: widget.config.requireConsent,
              onChanged: (v) =>
                  setState(() => widget.config.requireConsent = v),
            ),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: () async {
                if (!_key.text.trim().startsWith('pk_')) {
                  _toast(context, 'Use a client key. It starts with pk_.');
                  return;
                }
                widget.config
                  ..apiUrl = _url.text
                  ..appId = _app.text
                  ..clientKey = _key.text;
                await widget.config.save();
                if (context.mounted) {
                  _toast(
                    context,
                    'Saved. Close and reopen the app to connect.',
                  );
                }
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ],
    );
  }
}
