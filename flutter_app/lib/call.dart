import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc show navigator;
import 'package:flutter_webrtc/flutter_webrtc.dart' hide navigator;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'data.dart';
import 'live.dart';
import 'media.dart';
import 'notify.dart';
import 'push.dart';
import 'widgets.dart';

final appNavigator = GlobalKey<NavigatorState>();
final calls = Calls();

const _ice = {
  'iceServers': [
    {'urls': 'stun:stun.l.google.com:19302'},
    {'urls': 'stun:stun.cloudflare.com:3478'},
  ],
  'sdpSemantics': 'unified-plan',
};

/// المكالمات. نفس صيغة الإشارات في نسخة الويب
class Calls extends ChangeNotifier {
  StreamSubscription<Object?>? _feed, _again;
  String? _me;
  final _seen = <String>{};
  List<Map<String, dynamic>> _relays = [];
  Timer? _link, _poll;
  Future<void> _queue = Future.value();
  final _waiting = <String, List<Json>>{};

  Json? peer;
  bool video = false, incoming = false, caller = false, muted_ = false, cameraOff = false, speaker = false, described = false;
  String status = '';
  String? _offer;
  RTCPeerConnection? _pc;
  MediaStream? _stream;
  RTCVideoRenderer? local, remote;
  Timer? _ring, _clock, _buzz;
  DateTime? _started;
  int _generation = 0;

  bool get active => peer != null;

  /// يبدأ الاستماع لإشارات هذا الحساب
  void listen(String? userId) {
    hangUp(tell: false);
    _feed?.cancel();
    _again?.cancel();
    _me = userId;
    if (userId == null) return;
    _feed = live.signals.listen(_enqueue);
    _again = live.resync.listen((_) => _fetch());
    _loadRelays();
    // مكالمة بدأت قبل فتح التطبيق بلحظات
    _fetch();
  }

  Future<void> _fetch() async {
    final me = _me;
    if (me == null) return;
    try {
      final rows = await sb.from('signals').select().eq('recipient', me).order('created_at', ascending: true);
      for (final r in rows) {
        _enqueue(r);
      }
    } catch (_) {}
  }

  /// خوادم تمرير المكالمة (TURN) لازمة على شبكة الهاتف. تُقرأ من جدول الإعدادات
  Future<void> _loadRelays() async {
    try {
      final row = await sb.from('app_config').select('value').eq('key', 'ice').maybeSingle();
      final v = row?['value'];
      if (v is List) _relays = [for (final s in v) if (s is Map) s.cast<String, dynamic>()];
    } catch (_) {}
  }

  void _enqueue(Json signal) {
    final id = signal['id'];
    if (id is! String || !_seen.add(id)) return;
    _queue = _queue.then((_) => _handle(signal)).catchError((Object e) => debugPrint('$e'));
  }

  /// أثناء المكالمة نسأل عن الإشارات إن انقطعت القناة الفورية
  void _watchSignals() {
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(seconds: 2), (_) {
      if (!live.online) _fetch();
    });
  }

  void _expectLink() {
    _link?.cancel();
    _link = Timer(const Duration(seconds: 30), () {
      if (_started != null) return;
      _say(_relays.isEmpty ? 'تعذر الربط على هذه الشبكة: خادم المكالمات غير مُعدّ بعد' : 'تعذر الربط، حاول مرة أخرى');
      hangUp();
    });
  }

  Future<void> _send(String to, String type, [Json data = const {}]) =>
      sb.from('signals').insert({'sender': myId, 'recipient': to, 'type': type, 'data': data});

  Future<void> _handle(Json s) async {
    final from = s['sender'] as String;
    final type = s['type'] as String;
    final data = (s['data'] as Map).cast<String, dynamic>();
    sb.from('signals').delete().eq('id', s['id'] as String).then((_) {}).catchError((Object _) {});
    if (DateTime.now().toUtc().difference(DateTime.parse(s['created_at'] as String)).inSeconds > 60) return;
    final mine = peer?['id'] == from;
    if (type == 'offer') {
      if (active) return _send(from, 'busy');
      final who = await sb.from('profiles').select().eq('id', from).single();
      peer = who;
      video = data['video'] == true;
      incoming = true;
      caller = false;
      _offer = data['sdp'] as String;
      status = video ? 'مكالمة فيديو واردة' : 'مكالمة صوتية واردة';
      HapticFeedback.vibrate();
      _buzz = Timer.periodic(const Duration(milliseconds: 1500), (_) => HapticFeedback.vibrate());
      _ring = Timer(const Duration(seconds: 45), () => hangUp(tell: false));
      _watchSignals();
      _show();
      if (!live.foreground && !pushReady) notify(from, who['username'] as String, status);
    } else if (type == 'ice') {
      if (mine && described) {
        await _addIce(data);
      } else {
        _waiting.putIfAbsent(from, () => []).add(data);
      }
    } else if (!mine) {
      return;
    } else if (type == 'answer') {
      await _pc?.setRemoteDescription(RTCSessionDescription(data['sdp'] as String, 'answer'));
      await _flushIce(from);
      _ring?.cancel();
      status = 'جارٍ الربط…';
      notifyListeners();
      _expectLink();
    } else {
      if (type == 'busy') _say('المستخدم في مكالمة أخرى');
      hangUp(tell: false);
    }
  }

  Future<void> _addIce(Json c) async {
    try {
      await _pc?.addCandidate(RTCIceCandidate(c['candidate'] as String?, c['sdpMid'] as String?, c['sdpMLineIndex'] as int?));
    } catch (e) {
      debugPrint('$e');
    }
  }

  Future<void> _flushIce(String from) async {
    described = true;
    for (final c in _waiting.remove(from) ?? <Json>[]) {
      await _addIce(c);
    }
  }

  void _say(String message) {
    final context = appNavigator.currentContext;
    if (context != null) toast(context, message);
  }

  void _show() {
    notifyListeners();
    appNavigator.currentState?.push(MaterialPageRoute<void>(settings: const RouteSettings(name: 'call'), builder: (_) => const CallScreen()));
  }

  Future<void> _connect() async {
    final generation = _generation;
    final to = peer!['id'] as String;
    final stream = await rtc.navigator.mediaDevices.getUserMedia({
      'audio': true,
      'video': video ? {'facingMode': 'user'} : false,
    });
    if (generation != _generation) {
      await stream.dispose();
      return;
    }
    _stream = stream;
    final here = RTCVideoRenderer(), there = RTCVideoRenderer();
    await here.initialize();
    await there.initialize();
    here.srcObject = video ? stream : null;
    local = here;
    remote = there;
    if (_relays.isEmpty) await _loadRelays();
    final pc = await createPeerConnection({..._ice, 'iceServers': [..._ice['iceServers'] as List, ..._relays]});
    _pc = pc;
    for (final track in stream.getTracks()) {
      await pc.addTrack(track, stream);
    }
    pc.onIceCandidate = (c) {
      if (c.candidate == null || generation != _generation) return;
      _send(to, 'ice', {'candidate': c.candidate, 'sdpMid': c.sdpMid, 'sdpMLineIndex': c.sdpMLineIndex}).catchError((Object _) {});
    };
    pc.onTrack = (e) {
      if (generation != _generation || e.streams.isEmpty) return;
      there.srcObject = e.streams.first;
      notifyListeners();
    };
    pc.onConnectionState = (state) {
      if (generation != _generation) return;
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnected && _started == null) {
        _started = DateTime.now();
        _ring?.cancel();
        _link?.cancel();
        status = '0:00';
        _clock = Timer.periodic(const Duration(seconds: 1), (_) {
          status = _duration();
          notifyListeners();
        });
        Helper.setSpeakerphoneOn(speaker = video);
        notifyListeners();
      } else if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
        _say(_relays.isEmpty ? 'تعذر الربط على هذه الشبكة: خادم المكالمات غير مُعدّ بعد' : 'انقطع الاتصال بين الشبكتين');
        hangUp();
      }
    };
    notifyListeners();
  }

  String _duration() {
    final s = DateTime.now().difference(_started!).inSeconds;
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  Future<void> start(Json who, {required bool video}) async {
    if (active) return;
    peer = who;
    this.video = video;
    caller = true;
    incoming = false;
    status = 'جارٍ الاتصال…';
    _show();
    _watchSignals();
    final generation = _generation;
    try {
      await _connect();
      if (generation != _generation) return;
      final offer = await _pc!.createOffer();
      await _pc!.setLocalDescription(offer);
      await _send(who['id'] as String, 'offer', {'sdp': offer.sdp, 'video': video});
      _ring = Timer(const Duration(seconds: 45), () => hangUp());
    } catch (e) {
      _say('تعذر بدء المكالمة. تأكد من إذن المايك والكاميرا');
      hangUp(tell: false);
    }
  }

  Future<void> accept() async {
    final from = peer!['id'] as String;
    incoming = false;
    status = 'جارٍ الربط…';
    _ring?.cancel();
    _buzz?.cancel();
    notifyListeners();
    final generation = _generation;
    try {
      await _connect();
      if (generation != _generation) return;
      await _pc!.setRemoteDescription(RTCSessionDescription(_offer!, 'offer'));
      final answer = await _pc!.createAnswer();
      await _pc!.setLocalDescription(answer);
      await _send(from, 'answer', {'sdp': answer.sdp});
      await _flushIce(from);
      _expectLink();
    } catch (e) {
      _say('تعذر الرد. تأكد من إذن المايك والكاميرا');
      hangUp();
    }
  }

  void toggleMute() {
    muted_ = !muted_;
    for (final t in _stream?.getAudioTracks() ?? <MediaStreamTrack>[]) {
      t.enabled = !muted_;
    }
    notifyListeners();
  }

  void toggleCamera() {
    cameraOff = !cameraOff;
    for (final t in _stream?.getVideoTracks() ?? <MediaStreamTrack>[]) {
      t.enabled = !cameraOff;
    }
    notifyListeners();
  }

  void toggleSpeaker() {
    Helper.setSpeakerphoneOn(speaker = !speaker);
    notifyListeners();
  }

  void flip() {
    final tracks = _stream?.getVideoTracks();
    if (tracks != null && tracks.isNotEmpty) Helper.switchCamera(tracks.first);
  }

  void hangUp({bool tell = true}) {
    final who = peer;
    if (who == null) return;
    final to = who['id'] as String;
    if (tell) _send(to, 'end').catchError((Object _) {});
    if (caller && _pc != null) {
      final body = '${video ? 'مكالمة فيديو' : 'مكالمة صوتية'} · ${_started == null ? 'لم يُرد عليها' : _duration()}';
      sendMessage(to, kind: 'call', body: body).catchError((Object _) {});
    }
    _generation++;
    _ring?.cancel();
    _clock?.cancel();
    _buzz?.cancel();
    _link?.cancel();
    _poll?.cancel();
    for (final t in _stream?.getTracks() ?? <MediaStreamTrack>[]) {
      t.stop();
    }
    _stream?.dispose();
    _pc?.close();
    final renderers = [local, remote];
    local = remote = null;
    _stream = null;
    _pc = null;
    _started = null;
    _offer = null;
    _waiting.remove(to);
    peer = null;
    muted_ = cameraOff = speaker = described = incoming = caller = false;
    notifyListeners();
    for (final r in renderers) {
      r?.srcObject = null;
      // يُتلف بعد إغلاق الشاشة
      if (r != null) Timer(const Duration(seconds: 1), r.dispose);
    }
  }
}

class CallScreen extends StatefulWidget {
  const CallScreen({super.key});

  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen> {
  bool closed = false;
  bool wasMuted = false;

  @override
  void initState() {
    super.initState();
    wasMuted = muted.value;
    muted.value = true;
    calls.addListener(update);
  }

  void update() {
    if (!mounted) return;
    if (!calls.active && !closed) {
      closed = true;
      final route = ModalRoute.of(context);
      if (route != null && route.isActive) Navigator.of(context).removeRoute(route);
      return;
    }
    setState(() {});
  }

  @override
  void dispose() {
    calls.removeListener(update);
    muted.value = wasMuted;
    super.dispose();
  }

  Widget button(IconData icon, VoidCallback onTap, {Color color = const Color(0x44FFFFFF)}) => IconButton.filled(
        style: IconButton.styleFrom(backgroundColor: color, foregroundColor: Colors.white, padding: const EdgeInsets.all(16)),
        onPressed: onTap,
        icon: Icon(icon, size: 28),
      );

  @override
  Widget build(BuildContext context) {
    final who = calls.peer;
    if (who == null) return const Scaffold(backgroundColor: Color(0xFF050F2E));
    final remote = calls.remote, local = calls.local;
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: const Color(0xFF050F2E),
        body: SafeArea(
          child: Stack(children: [
            if (calls.video && remote != null && remote.srcObject != null)
              Positioned.fill(child: RTCVideoView(remote, objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover)),
            if (calls.video && local != null && local.srcObject != null && !calls.cameraOff)
              Positioned(top: 16, left: 16, width: 110, height: 160, child: RTCVideoView(local, mirror: true, objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover)),
            Align(
              alignment: const Alignment(0, -.55),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                if (!calls.video) Avatar(who, size: 110, story: false),
                const SizedBox(height: 14),
                Text(who['username'] as String, style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w700, shadows: [Shadow(blurRadius: 8)])),
                Text(calls.status, style: const TextStyle(color: Colors.white70, shadows: [Shadow(blurRadius: 8)])),
              ]),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 36,
              child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                if (calls.incoming) ...[
                  button(Icons.call, calls.accept, color: Colors.green),
                  button(Icons.call_end, calls.hangUp, color: Colors.red),
                ] else ...[
                  button(calls.muted_ ? Icons.mic_off : Icons.mic, calls.toggleMute),
                  button(calls.speaker ? Icons.volume_up : Icons.hearing, calls.toggleSpeaker),
                  if (calls.video) button(calls.cameraOff ? Icons.videocam_off : Icons.videocam, calls.toggleCamera),
                  if (calls.video) button(Icons.cameraswitch, calls.flip),
                  button(Icons.call_end, calls.hangUp, color: Colors.red),
                ],
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}
