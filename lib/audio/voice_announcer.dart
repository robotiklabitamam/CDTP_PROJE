import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ble/robot_link.dart';
import '../protocol/robot_protocol.dart';

/// Metni telefonun hoparlöründen okur. Süren cümle kesilir, kuyruk tutulmaz.
abstract interface class SpeechOutput {
  Future<void> speak(String text);
  Future<void> stop();
}

/// iOS'un yerel konuşma sentezi (tr-TR, internetsiz): ios/Runner/AppDelegate.swift.
class PlatformSpeech implements SpeechOutput {
  const PlatformSpeech();

  static const _channel = MethodChannel('cdtp/speech');

  @override
  Future<void> speak(String text) => _channel.invokeMethod<void>('speak', text);

  @override
  Future<void> stop() => _channel.invokeMethod<void>('stop');
}

/// Robotun yaptığı hareketi söyler. Düğmeyi değil robotun `CMD_EVENT`
/// (status = uygulandı) cevabını dinler: eldiven komutları da söylenir,
/// reddedilenler söylenmez. Hiçbir çağıranı bekletmez; ses hatası yutulur.
class VoiceAnnouncer extends ChangeNotifier {
  VoiceAnnouncer({this._output = const PlatformSpeech()});

  static const _prefKey = 'voice_announcements';

  final SpeechOutput _output;
  StreamSubscription<Object?>? _sub;
  bool _changedByUser = false;

  bool _enabled = true;
  bool get enabled => _enabled;

  /// Son işlenen olay (aynı bildirim iki kez gelirse okunmaz).
  (int, int, int, CommandSource)? _last;

  /// Eldivenin başlattığı hareketin en geç biteceği an.
  Duration _gloveMotionUntil = Duration.zero;

  static String? textFor(RobotCommand? c) => switch (c) {
    RobotCommand.forward => 'İleri gidiyor',
    RobotCommand.backward => 'Geri gidiyor',
    RobotCommand.left => 'Sola dönüyor',
    RobotCommand.right => 'Sağa dönüyor',
    RobotCommand.stop => 'Duruyor',
    _ => null,
  };

  Future<void> load() async {
    try {
      final v = (await SharedPreferences.getInstance()).getBool(_prefKey);
      if (v == null || _changedByUser || v == _enabled) return;
      _enabled = v;
      notifyListeners();
    } catch (e) {
      debugPrint('Sesli bildirim ayarı okunamadı: $e');
    }
  }

  Future<void> setEnabled(bool on) async {
    _changedByUser = true;
    _enabled = on;
    notifyListeners();
    if (!on) _run(_output.stop);
    try {
      await (await SharedPreferences.getInstance()).setBool(_prefKey, on);
    } catch (e) {
      debugPrint('Sesli bildirim ayarı yazılamadı: $e');
    }
  }

  /// [link]'in komut olaylarını dinler (önceki bağlantı bırakılır).
  void attach(RobotLink link) {
    _sub?.cancel();
    _last = null;
    _gloveMotionUntil = Duration.zero;
    _sub = link.cmdEvents.listen((e) => _onEvent(e.at, e.event));
  }

  /// Harekete bağlı olmayan bir cümle söyler (anahtar kapalıysa susar).
  void announce(String text) {
    if (_enabled) _run(() => _output.speak(text));
  }

  void _onEvent(Duration at, CmdEventPacket ev) {
    final id = (ev.cmdSeq, ev.robotMs, ev.cmdCode, ev.source);
    if (id == _last) return;
    _last = id;
    if (ev.status != CommandStatus.applied) return;

    final cmd = ev.command;
    final glove = ev.source == CommandSource.glove;
    if (glove && cmd == RobotCommand.stop) {
      // El düzelince gelen DUR süren ölçülü hareketi kesmez (uygulama.md 3.2):
      // robot giderken "Duruyor" demek yanlış olur ve yön cümlesini keserdi.
      if (at < _gloveMotionUntil) return;
    } else {
      _gloveMotionUntil = glove && cmd != null && cmd.isMotion ? at + cmd.motionTime : Duration.zero;
    }
    final text = textFor(cmd);
    if (_enabled && text != null) _run(() => _output.speak(text));
  }

  /// Beklemeden çalıştırır; olay akışı eşzamanlı olduğu için hata dışarı sızmaz.
  void _run(Future<void> Function() action) {
    unawaited(Future.microtask(action).catchError((Object e) => debugPrint('Sesli bildirim: $e')));
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}
