import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_theme.dart';

/// Talks to the native permission helper (AppPermissions.kt): Android's own "Allow" dialogs, or the exact
/// settings page when Android can't show one.
class AppPermissions {
  static const _channel = MethodChannel('org.traccar.client/permissions');

  static Future<Map<String, dynamic>> status() async {
    try {
      return await _channel.invokeMapMethod<String, dynamic>('status') ?? {};
    } catch (_) {
      return {};
    }
  }

  /// "granted", "denied", "settings" (a settings page was opened) or "need_location"
  static Future<String> request(String what) async {
    try {
      return await _channel.invokeMethod<String>(what) ?? '';
    } catch (_) {
      return 'error';
    }
  }

  /// The steps still to do, in order.
  static List<PermissionStep> missing(Map<String, dynamic> s) =>
      PermissionStep.all.where((p) => p.applies(s) && !p.done(s)).toList();

  static Future<bool> allGood() async {
    final s = await status();
    if (s.isEmpty) return true; // not Android, or the helper isn't there
    return missing(s).isEmpty;
  }
}

class PermissionStep {
  const PermissionStep({
    required this.key,
    required this.icon,
    required this.title,
    required this.why,
    required this.button,
    required this.hint,
    this.minSdk = 0,
  });

  final String key;
  final IconData icon;
  final String title;
  final String why;
  final String button;
  final String hint; // shown when a settings page is opened instead of a dialog
  final int minSdk;

  bool applies(Map<String, dynamic> s) => ((s['sdk'] as num?) ?? 0) >= minSdk;

  bool done(Map<String, dynamic> s) {
    switch (key) {
      case 'gps':
        return s['gps'] == true;
      case 'location':
        return s['location'] == true && s['precise'] == true;
      default:
        return s[key] == true;
    }
  }

  static const all = <PermissionStep>[
    PermissionStep(
      key: 'gps',
      icon: Icons.my_location,
      title: 'Turn on location',
      why: 'The phone\'s location (GPS) has to be on for tracking and check in.',
      button: 'Turn on',
      hint: 'Switch on "Use location", then come back to HiperTracker.',
    ),
    PermissionStep(
      key: 'location',
      icon: Icons.location_on_outlined,
      title: 'Allow location',
      why: 'HiperTracker collects your location to record check in, check out, trips and visits. '
          'Choose "Precise" and "While using the app".',
      button: 'Allow',
      hint: 'Tap Permissions > Location > "Allow only while using the app" and turn on "Use precise location", then come back.',
    ),
    PermissionStep(
      key: 'background',
      icon: Icons.share_location,
      title: 'Allow all the time',
      why: 'HiperTracker collects location data to track your work trips even when the app is closed or not in use, '
          'only between check in and check out. It is shared only with your company.',
      button: 'Allow',
      hint: 'Choose "Allow all the time", then press back to return to HiperTracker.',
      minSdk: 29,
    ),
    PermissionStep(
      key: 'notifications',
      icon: Icons.notifications_active_outlined,
      title: 'Allow notifications',
      why: 'For the tracking notice, GPS-off alarm, approvals and navigation.',
      button: 'Allow',
      hint: 'Turn on "All HiperTracker notifications", then come back.',
    ),
    PermissionStep(
      key: 'battery',
      icon: Icons.battery_charging_full,
      title: 'Don\'t stop HiperTracker',
      why: 'Stops the phone from closing HiperTracker to save battery during work.',
      button: 'Allow',
      hint: 'Choose "Allow" (or "Unrestricted" / "Don\'t optimise"), then come back.',
    ),
    PermissionStep(
      key: 'fullScreen',
      icon: Icons.alarm,
      title: 'Allow alarm pop-ups',
      why: 'The GPS-off alarm can show over the lock screen.',
      button: 'Allow',
      hint: 'Turn on "Allow full screen notifications", then come back.',
      minSdk: 34,
    ),
  ];
}

/// Step by step: each step's button shows Android's "Allow" dialog, or opens the right settings page.
/// Steps tick off by themselves when the user comes back.
class PermissionsScreen extends StatefulWidget {
  const PermissionsScreen({super.key});

  static bool _shownThisRun = false;

  /// On app open: show the setup if anything is missing (once per app start).
  static Future<void> showIfNeeded(BuildContext context) async {
    if (_shownThisRun) return;
    _shownThisRun = true;
    if (await AppPermissions.allGood()) return;
    if (!context.mounted) return;
    await open(context);
  }

  static Future<void> open(BuildContext context) => Navigator.of(context).push(
        MaterialPageRoute(fullscreenDialog: true, builder: (_) => const PermissionsScreen()),
      );

  @override
  State<PermissionsScreen> createState() => _PermissionsScreenState();
}

class _PermissionsScreenState extends State<PermissionsScreen> with WidgetsBindingObserver {
  Map<String, dynamic> _s = {};
  bool _busy = false;
  String? _hintFor; // step whose settings page is open

  List<PermissionStep> get _steps => PermissionStep.all.where((p) => p.applies(_s)).toList();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // back from a settings page
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    final s = await AppPermissions.status();
    if (!mounted) return;
    setState(() {
      _s = s;
      if (_hintFor != null && PermissionStep.all.firstWhere((p) => p.key == _hintFor).done(s)) _hintFor = null;
    });
  }

  PermissionStep? get _current {
    for (final p in _steps) {
      if (!p.done(_s)) return p;
    }
    return null;
  }

  Future<void> _allow(PermissionStep p) async {
    setState(() => _busy = true);
    final r = await AppPermissions.request(p.key);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _hintFor = r == 'settings' ? p.key : null;
    });
    if (r == 'denied' && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('${p.title} is needed for tracking. Tap ${p.button} again.'),
      ));
    }
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final steps = _steps;
    final doneCount = steps.where((p) => p.done(_s)).length;
    final current = _current;
    final allDone = _s.isNotEmpty && current == null;
    return Scaffold(
      backgroundColor: HsColors.background,
      body: SafeArea(
        child: Column(children: [
          Expanded(
            child: ListView(padding: const EdgeInsets.fromLTRB(20, 24, 20, 12), children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: allDone ? HsColors.onDutyBg : HsColors.cardHigh,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Icon(allDone ? Icons.verified : Icons.shield_outlined,
                    size: 34, color: allDone ? HsColors.onDuty : HsColors.navy),
              ),
              const SizedBox(height: 16),
              Text(allDone ? 'All set' : 'Set up HiperTracker',
                  style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: HsColors.navy)),
              const SizedBox(height: 6),
              Text(
                allDone
                    ? 'Every permission is allowed. Tracking and check in will work all day.'
                    : 'Allow these one by one so tracking works all day. Just tap the button on each step.',
                style: const TextStyle(fontSize: 15, color: HsColors.textSecondary),
              ),
              const SizedBox(height: 16),
              if (steps.isNotEmpty) ...[
                Row(children: [
                  Text('$doneCount of ${steps.length} done',
                      style: const TextStyle(fontWeight: FontWeight.w700, color: HsColors.navy)),
                  const Spacer(),
                  if (current != null)
                    Text('Step ${steps.indexOf(current) + 1}',
                        style: const TextStyle(color: HsColors.textSecondary)),
                ]),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(99),
                  child: LinearProgressIndicator(
                    value: steps.isEmpty ? 0 : doneCount / steps.length,
                    minHeight: 8,
                    backgroundColor: HsColors.cardHigh,
                    color: allDone ? HsColors.onDuty : HsColors.blue,
                  ),
                ),
                const SizedBox(height: 18),
              ],
              for (var i = 0; i < steps.length; i++) _stepCard(i + 1, steps[i], steps[i] == current),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
            child: allDone
                ? SizedBox(
                    width: double.infinity,
                    height: 52,
                    child: FilledButton(
                      style: FilledButton.styleFrom(backgroundColor: HsColors.onDuty),
                      onPressed: () => Navigator.of(context).maybePop(),
                      child: const Text('Continue', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                    ),
                  )
                : TextButton(
                    onPressed: () => Navigator.of(context).maybePop(),
                    child: const Text('Not now', style: TextStyle(color: HsColors.textSecondary)),
                  ),
          ),
        ]),
      ),
    );
  }

  Widget _stepCard(int n, PermissionStep p, bool isCurrent) {
    final done = p.done(_s);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isCurrent ? Colors.white : HsColors.card,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: isCurrent ? HsColors.blue : HsColors.border, width: isCurrent ? 2 : 1),
        boxShadow: isCurrent
            ? [BoxShadow(color: HsColors.blue.withValues(alpha: 0.15), blurRadius: 18, offset: const Offset(0, 6))]
            : null,
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: done ? HsColors.onDuty : (isCurrent ? HsColors.blue : HsColors.cardHigh),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(done ? Icons.check : p.icon, color: done || isCurrent ? Colors.white : HsColors.textSecondary),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('$n. ${p.title}',
                  style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: done ? HsColors.onDuty : HsColors.textPrimary)),
              if (!done || isCurrent)
                Text(p.why, style: const TextStyle(fontSize: 13, color: HsColors.textSecondary)),
            ]),
          ),
          if (done)
            const Padding(
              padding: EdgeInsets.only(left: 8),
              child: Text('Allowed', style: TextStyle(color: HsColors.onDuty, fontWeight: FontWeight.w700)),
            ),
        ]),
        if (isCurrent) ...[
          if (_hintFor == p.key) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: HsColors.warningBg, borderRadius: BorderRadius.circular(12)),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Icon(Icons.info_outline, size: 18, color: HsColors.warning),
                const SizedBox(width: 8),
                Expanded(child: Text(p.hint, style: const TextStyle(fontSize: 13, color: HsColors.textPrimary))),
              ]),
            ),
          ],
          const SizedBox(height: 12),
          SizedBox(
            height: 48,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: HsColors.blue),
              onPressed: _busy ? null : () => _allow(p),
              icon: _busy
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.check_circle_outline),
              label: Text(_hintFor == p.key ? 'Open settings again' : p.button,
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            ),
          ),
        ],
      ]),
    );
  }
}
