import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const _ch = MethodChannel('km');

void main() => runApp(const App());

class App extends StatelessWidget {
  const App({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'G Game Pro',
        theme: ThemeData(
          useMaterial3: true,
          colorSchemeSeed: const Color(0xFF6C5CE7),
          brightness: Brightness.dark,
        ),
        builder: (ctx, child) =>
            Directionality(textDirection: TextDirection.rtl, child: child!),
        home: const Home(),
      );
}

class KeyBind {
  KeyBind(this.code, this.name, this.x, this.y);
  final int code;
  final String name;
  double x, y;
}

enum Tool { none, joy, look, ml, mr }

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> with WidgetsBindingObserver {
  final keys = <KeyBind>[];
  Offset? joy, look, ml, mr;
  double joyR = 0.18, lookR = 0.2, sens = 1.5;
  Tool tool = Tool.none;
  KeyBind? pending;
  bool enabled = false, active = true, floatOn = false;
  Map<String, String> profiles = {};
  String cur = 'الافتراضي';
  void Function(Offset)? _drag;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    try {
      final e = await _ch.invokeMethod<bool>('isEnabled') ?? false;
      final a = await _ch.invokeMethod<bool>('getActive') ?? true;
      if (mounted) setState(() {
            enabled = e;
            active = a;
          });
    } catch (_) {}
  }

  Offset? _o(dynamic v) => v == null
      ? null
      : Offset((v['x'] as num).toDouble(), (v['y'] as num).toDouble());

  void _apply(String? s) {
    keys.clear();
    joy = null;
    look = null;
    ml = null;
    mr = null;
    if (s == null) return;
    try {
      final m = jsonDecode(s) as Map<String, dynamic>;
      for (final k in (m['keys'] as List? ?? [])) {
        keys.add(KeyBind(k['code'] as int, (k['name'] ?? '') as String,
            (k['x'] as num).toDouble(), (k['y'] as num).toDouble()));
      }
      joy = _o(m['joy']);
      if (m['joy'] != null) joyR = (m['joy']['r'] as num).toDouble();
      look = _o(m['look']);
      if (m['look'] != null) {
        lookR = (m['look']['r'] as num).toDouble();
        sens = (m['look']['s'] as num).toDouble();
      }
      ml = _o(m['ml']);
      mr = _o(m['mr']);
    } catch (_) {}
  }

  Future<void> _load() async {
    try {
      final ps = await _ch.invokeMethod<String>('getStr', 'profiles');
      final c = await _ch.invokeMethod<String>('getStr', 'cur');
      final legacy = await _ch.invokeMethod<String>('load');
      final fl = await _ch.invokeMethod<bool>('getFloat') ?? false;
      setState(() {
        if (ps != null) profiles = Map<String, String>.from(jsonDecode(ps) as Map);
        if (profiles.isEmpty) profiles = {cur: legacy ?? '{}'};
        if (c != null && profiles.containsKey(c)) cur = c;
        _apply(profiles[cur]);
        floatOn = fl;
      });
    } catch (_) {}
  }

  Map<String, double>? _p(Offset? o) =>
      o == null ? null : {'x': o.dx, 'y': o.dy};

  String _json() => jsonEncode({
        'keys': [
          for (final k in keys) {'code': k.code, 'name': k.name, 'x': k.x, 'y': k.y}
        ],
        'joy': joy == null ? null : {'x': joy!.dx, 'y': joy!.dy, 'r': joyR},
        'look': look == null
            ? null
            : {'x': look!.dx, 'y': look!.dy, 'r': lookR, 's': sens},
        'ml': _p(ml),
        'mr': _p(mr),
      });

  Future<void> _save() async {
    final j = _json();
    profiles[cur] = j;
    try {
      await _ch.invokeMethod('putStr', {'k': 'profiles', 'v': jsonEncode(profiles)});
      await _ch.invokeMethod('putStr', {'k': 'cur', 'v': cur});
      await _ch.invokeMethod('save', j);
    } catch (_) {}
  }

  Future<void> _switch(String n) async {
    setState(() {
      profiles[cur] = _json();
      cur = n;
      _apply(profiles[n]);
      tool = Tool.none;
      pending = null;
    });
    await _save();
  }

  Future<void> _newProfile() async {
    final c = TextEditingController();
    final n = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('بروفايل جديد'),
        content: TextField(
            controller: c,
            autofocus: true,
            decoration: const InputDecoration(hintText: 'اسم اللعبة')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('إلغاء')),
          FilledButton(
              onPressed: () => Navigator.pop(d, c.text.trim()),
              child: const Text('إنشاء')),
        ],
      ),
    );
    if (n == null || n.isEmpty || profiles.containsKey(n)) return;
    profiles[cur] = _json();
    profiles[n] = '{}';
    await _switch(n);
  }

  Future<void> _delProfile() async {
    if (profiles.length < 2) {
      _msg('لا يمكن حذف البروفايل الوحيد');
      return;
    }
    setState(() {
      profiles.remove(cur);
      cur = profiles.keys.first;
      _apply(profiles[cur]);
    });
    await _save();
  }

  void _msg(String t) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(t)));
  }

  Future<void> _addKey() async {
    if (!enabled) {
      _msg('فعّل الخدمة أولًا من الإعدادات');
      return;
    }
    var cancelled = false;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dctx) => AlertDialog(
        title: const Text('اضغط زرًا'),
        content: const Text('اضغط الآن الزر الذي تريده على الكيبورد.'),
        actions: [
          TextButton(
            onPressed: () {
              cancelled = true;
              _ch.invokeMethod('cancelCapture');
              Navigator.pop(dctx);
            },
            child: const Text('إلغاء'),
          ),
        ],
      ),
    );
    Map? r;
    try {
      r = await _ch.invokeMapMethod<String, dynamic>('startCapture');
    } on PlatformException {
      if (!cancelled && mounted) Navigator.pop(context);
      _msg('الخدمة غير مفعّلة');
      return;
    }
    if (!cancelled && mounted) Navigator.pop(context);
    if (r == null || !mounted) return;
    setState(() {
      tool = Tool.none;
      pending = KeyBind(r!['code'] as int, r['name'] as String, 0.5, 0.5);
    });
  }

  void _panStart(Offset p, double w, double h) {
    _drag = null;
    var best = 30.0;
    double d(Offset o) => (Offset(o.dx * w, o.dy * h) - Offset(p.dx * w, p.dy * h)).distance;
    for (final k in keys) {
      final dd = d(Offset(k.x, k.y));
      if (dd < best) {
        best = dd;
        _drag = (o) {
          k.x = o.dx;
          k.y = o.dy;
        };
      }
    }
    if (joy != null && d(joy!) < best) {
      best = d(joy!);
      _drag = (o) => joy = o;
    }
    if (look != null && d(look!) < best) {
      best = d(look!);
      _drag = (o) => look = o;
    }
    if (ml != null && d(ml!) < best) {
      best = d(ml!);
      _drag = (o) => ml = o;
    }
    if (mr != null && d(mr!) < best) {
      best = d(mr!);
      _drag = (o) => mr = o;
    }
  }

  double _c(double v) => v < 0 ? 0 : (v > 1 ? 1 : v);

  void _place(Offset p) {
    setState(() {
      final pk = pending;
      if (pk != null) {
        pk.x = p.dx;
        pk.y = p.dy;
        keys.removeWhere((k) => k.code == pk.code);
        keys.add(pk);
        pending = null;
        return;
      }
      switch (tool) {
        case Tool.joy:
          joy = p;
        case Tool.look:
          look = p;
        case Tool.ml:
          ml = p;
        case Tool.mr:
          mr = p;
        case Tool.none:
          return;
      }
    });
    _save();
  }

  void _del(VoidCallback f) {
    setState(f);
    _save();
  }

  String get _hint {
    if (pending != null) {
      return 'اضغط على الشاشة أعلاه لتحديد مكان الزر ${pending!.name}';
    }
    switch (tool) {
      case Tool.joy:
        return 'اضغط لتحديد مركز عصا الحركة (WASD / الأسهم)';
      case Tool.look:
        return 'اضغط لتحديد مركز منطقة الكاميرا (حركة الماوس)';
      case Tool.ml:
        return 'اضغط لتحديد مكان زر الماوس الأيسر';
      case Tool.mr:
        return 'اضغط لتحديد مكان زر الماوس الأيمن';
      case Tool.none:
        return 'اختر أداة ثم اضغط على المنطقة لتحديد المكان. اسحب أي نقطة لتحريكها.';
    }
  }

  Widget _canvas() => AspectRatio(
        aspectRatio: 20 / 9,
        child: LayoutBuilder(builder: (ctx, bc) {
          final w = bc.maxWidth, hh = bc.maxHeight;
          Widget dot(Offset o, String t, Color col) => Positioned(
                left: o.dx * w - 19,
                top: o.dy * hh - 19,
                child: Container(
                  width: 38,
                  height: 38,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                      color: col.withAlpha(215), shape: BoxShape.circle),
                  child: Text(t,
                      maxLines: 1,
                      overflow: TextOverflow.clip,
                      style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: Colors.white)),
                ),
              );
          Widget ring(Offset o, double r, Color col, String t) => Positioned(
                left: o.dx * w - r * hh,
                top: o.dy * hh - r * hh,
                child: Container(
                  width: 2 * r * hh,
                  height: 2 * r * hh,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: col.withAlpha(40),
                      border: Border.all(color: col, width: 2)),
                  child: Text(t,
                      style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: col)),
                ),
              );
          return GestureDetector(
            onTapUp: (d) => _place(Offset(
                _c(d.localPosition.dx / w), _c(d.localPosition.dy / hh))),
            onPanStart: (d) => _panStart(
                Offset(_c(d.localPosition.dx / w), _c(d.localPosition.dy / hh)), w, hh),
            onPanUpdate: (d) {
              final f = _drag;
              if (f == null) return;
              setState(() => f(Offset(
                  _c(d.localPosition.dx / w), _c(d.localPosition.dy / hh))));
            },
            onPanEnd: (_) {
              if (_drag != null) _save();
              _drag = null;
            },
            child: Container(
              decoration: BoxDecoration(
                color: const Color(0xFF14141F),
                border: Border.all(color: Colors.white24),
                borderRadius: BorderRadius.circular(12),
              ),
              clipBehavior: Clip.hardEdge,
              child: Stack(children: [
                const Center(
                    child: Text('شاشة اللعبة',
                        style: TextStyle(color: Colors.white24))),
                if (joy != null) ring(joy!, joyR, Colors.lightGreenAccent, 'WASD'),
                if (look != null) ring(look!, lookR, Colors.cyanAccent, 'كاميرا'),
                for (final k in keys)
                  dot(Offset(k.x, k.y), k.name, Colors.deepOrangeAccent),
                if (ml != null) dot(ml!, 'L', Colors.pinkAccent),
                if (mr != null) dot(mr!, 'R', Colors.amber),
              ]),
            ),
          );
        }),
      );

  Widget _slider(String t, double v, double mn, double mx, ValueChanged<double> f) =>
      Row(children: [
        SizedBox(width: 110, child: Text(t)),
        Expanded(
          child: Slider(
            value: v.clamp(mn, mx),
            min: mn,
            max: mx,
            onChanged: (x) => setState(() => f(x)),
            onChangeEnd: (_) => _save(),
          ),
        ),
      ]);

  Widget _tile(String t, double x, double y, VoidCallback del) => ListTile(
        dense: true,
        title: Text(t),
        subtitle: Text('x ${(x * 100).round()}%  ·  y ${(y * 100).round()}%'),
        trailing: IconButton(icon: const Icon(Icons.delete_outline), onPressed: () => _del(del)),
      );

  Widget _chip(String t, Tool v) => ChoiceChip(
        label: Text(t),
        selected: tool == v,
        onSelected: (s) => setState(() {
          tool = s ? v : Tool.none;
          pending = null;
        }),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('G Game Pro')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(enabled ? Icons.check_circle : Icons.error_outline,
                    color: enabled ? Colors.greenAccent : Colors.orangeAccent),
                const SizedBox(width: 8),
                Expanded(
                    child: Text(enabled
                        ? 'الخدمة تعمل'
                        : 'الخدمة غير مفعّلة: افتح الإعدادات ← إمكانية الوصول ← G Game Pro ← تشغيل')),
              ]),
              if (!enabled) ...[
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: () => _ch.invokeMethod('openSettings'),
                  icon: const Icon(Icons.settings),
                  label: const Text('فتح إعدادات إمكانية الوصول'),
                ),
              ],
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('زر عائم للتشغيل/الإيقاف'),
                value: floatOn,
                onChanged: (v) async {
                  setState(() => floatOn = v);
                  try {
                    await _ch.invokeMethod('setFloat', v);
                  } catch (_) {}
                },
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('تشغيل المحاكي'),
                subtitle: const Text('أثناء اللعب اضغط F8 للتشغيل/الإيقاف'),
                value: active,
                onChanged: (v) async {
                  setState(() => active = v);
                  try {
                    await _ch.invokeMethod('setActive', v);
                  } catch (_) {}
                },
              ),
            ]),
          ),
        ),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: DropdownButton<String>(
              value: cur,
              isExpanded: true,
              items: [for (final n in profiles.keys) DropdownMenuItem(value: n, child: Text(n))],
              onChanged: (v) {
                if (v != null && v != cur) _switch(v);
              },
            ),
          ),
          IconButton(icon: const Icon(Icons.add), onPressed: _newProfile),
          IconButton(icon: const Icon(Icons.delete_outline), onPressed: _delProfile),
        ]),
        const SizedBox(height: 8),
        _canvas(),
        const SizedBox(height: 8),
        Text(_hint, style: const TextStyle(color: Colors.white70)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 4, children: [
          _chip('عصا الحركة', Tool.joy),
          _chip('الكاميرا (ماوس)', Tool.look),
          _chip('كلك يسار', Tool.ml),
          _chip('كلك يمين', Tool.mr),
          ActionChip(
              avatar: const Icon(Icons.add, size: 18),
              label: const Text('إضافة زر'),
              onPressed: _addKey),
        ]),
        if (tool == Tool.joy)
          _slider('حجم العصا', joyR, 0.05, 0.4, (v) => joyR = v),
        if (tool == Tool.look) ...[
          _slider('منطقة الكاميرا', lookR, 0.05, 0.5, (v) => lookR = v),
          _slider('حساسية الماوس', sens, 0.3, 5, (v) => sens = v),
        ],
        const Divider(height: 24),
        if (keys.isEmpty && joy == null && look == null && ml == null && mr == null)
          const Padding(
              padding: EdgeInsets.all(8),
              child: Text('لا توجد عناصر بعد.', style: TextStyle(color: Colors.white54))),
        for (final k in keys.toList())
          _tile('زر ${k.name}', k.x, k.y, () => keys.remove(k)),
        if (joy != null)
          _tile('عصا الحركة (WASD / الأسهم)', joy!.dx, joy!.dy, () => joy = null),
        if (look != null) _tile('كاميرا الماوس', look!.dx, look!.dy, () => look = null),
        if (ml != null) _tile('كلك يسار', ml!.dx, ml!.dy, () => ml = null),
        if (mr != null) _tile('كلك يمين', mr!.dx, mr!.dy, () => mr = null),
      ]),
    );
  }
}
