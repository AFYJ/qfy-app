import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'data.dart';

final live = Live();

/// الاتصال الفوري: قناة خاصة تدفع إليها قاعدة البيانات، وقناة احتياطية، وإشارة لإعادة المزامنة
class Live with WidgetsBindingObserver {
  final _messages = StreamController<Json>.broadcast();
  final _gone = StreamController<String>.broadcast();
  final _signals = StreamController<Json>.broadcast();
  final _resync = StreamController<void>.broadcast();
  RealtimeChannel? _direct, _backup;
  bool _watching = false;

  /// القناة الخاصة متصلة. عند انقطاعها تسأل الشاشات الخادم بنفسها
  bool online = false;
  bool foreground = true;

  Stream<Json> get messages => _messages.stream;
  Stream<String> get gone => _gone.stream;
  Stream<Json> get signals => _signals.stream;
  Stream<void> get resync => _resync.stream;

  void start(String? userId) {
    if (!_watching) {
      _watching = true;
      WidgetsBinding.instance.addObserver(this);
    }
    if (_direct != null) sb.removeChannel(_direct!);
    if (_backup != null) sb.removeChannel(_backup!);
    _direct = _backup = null;
    online = false;
    if (userId == null) return;
    sb.realtime.setAuth(sb.auth.currentSession?.accessToken);

    Json body(Map<String, dynamic> p) => p['payload'] is Map ? (p['payload'] as Map).cast<String, dynamic>() : p;
    final direct = sb
        .channel('user:$userId', opts: const RealtimeChannelConfig(private: true))
        .onBroadcast(event: 'message', callback: (p) => _messages.add(body(p)))
        .onBroadcast(event: 'signal', callback: (p) => _signals.add(body(p)))
        .onBroadcast(
            event: 'gone',
            callback: (p) {
              final id = body(p)['id'];
              if (id is String) _gone.add(id);
            });
    _direct = direct;
    direct.subscribe((status, _) {
      if (_direct != direct) return;
      online = status == RealtimeSubscribeStatus.subscribed;
      if (online) _resync.add(null);
    });

    var backup = sb.channel('backup-${newId()}');
    for (final column in ['sender', 'recipient']) {
      for (final event in [PostgresChangeEvent.insert, PostgresChangeEvent.update]) {
        backup = backup.onPostgresChanges(
            event: event,
            schema: 'public',
            table: 'messages',
            filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: column, value: userId),
            callback: (p) => _messages.add(p.newRecord));
      }
    }
    _backup = backup
        .onPostgresChanges(
            event: PostgresChangeEvent.delete,
            schema: 'public',
            table: 'messages',
            callback: (p) {
              final id = p.oldRecord['id'];
              if (id is String) _gone.add(id);
            })
        .onPostgresChanges(
            event: PostgresChangeEvent.insert,
            schema: 'public',
            table: 'signals',
            filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'recipient', value: userId),
            callback: (p) => _signals.add(p.newRecord))
        .subscribe();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    if (foreground) _resync.add(null);
  }
}
