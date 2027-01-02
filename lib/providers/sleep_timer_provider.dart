import 'dart:async';

import 'package:flutter/foundation.dart';

import '../services/diagnostics/diagnostic_logger.dart';

/// 定时关闭状态管理。
///
/// 同一时间只允许存在一个定时任务；倒计时结束后回调 onExpire 暂停播放。
class SleepTimerProvider extends ChangeNotifier {
  SleepTimerProvider({
    required Future<void> Function() onExpire,
    DateTime Function()? now,
    Duration tickInterval = const Duration(seconds: 1),
  })  : _onExpire = onExpire,
        _now = now ?? DateTime.now,
        _tickInterval = tickInterval;

  static const int maxHours = 99;
  static const int maxMinutes = 59;

  final Future<void> Function() _onExpire;
  final DateTime Function() _now;
  final Duration _tickInterval;

  Timer? _ticker;
  DateTime? _endsAt;

  bool get isActive => _endsAt != null;

  DateTime? get endsAt => _endsAt;

  /// 距离停止播放的剩余时间，未激活时为 Duration.zero。
  Duration get remaining {
    final endsAt = _endsAt;
    if (endsAt == null) return Duration.zero;
    final remaining = endsAt.difference(_now());
    return remaining.isNegative ? Duration.zero : remaining;
  }

  /// 启动定时。已有任务激活或时长非正时返回 false，不会创建第二个任务。
  bool start(Duration duration) {
    if (duration <= Duration.zero || isActive) return false;

    _endsAt = _now().add(duration);
    _ticker?.cancel();
    _ticker = Timer.periodic(_tickInterval, (_) => _onTick());
    DiagnosticLogger.instance.info(
      'sleep_timer.start',
      data: <String, Object?>{
        'durationSeconds': duration.inSeconds,
        'endsAt': _endsAt!.toIso8601String(),
      },
    );
    notifyListeners();
    return true;
  }

  /// 取消定时，未激活时无副作用。
  void cancel() {
    if (!isActive) return;

    _clear();
    DiagnosticLogger.instance.info('sleep_timer.cancel');
    notifyListeners();
  }

  void _onTick() {
    final endsAt = _endsAt;
    if (endsAt == null) return;

    if (_now().isBefore(endsAt)) {
      notifyListeners();
      return;
    }

    _clear();
    DiagnosticLogger.instance.info('sleep_timer.expired');
    notifyListeners();
    unawaited(_handleExpire());
  }

  Future<void> _handleExpire() async {
    try {
      await _onExpire();
    } catch (error, stackTrace) {
      DiagnosticLogger.instance.error(
        'sleep_timer.expire_failed',
        message: '定时关闭停止播放失败',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  void _clear() {
    _ticker?.cancel();
    _ticker = null;
    _endsAt = null;
  }

  /// 格式化为 HH:MM:SS。不足一秒的部分向上取整，避免提前显示 00:00:00。
  static String formatRemaining(Duration duration) {
    var totalSeconds = duration.inSeconds;
    if (duration - Duration(seconds: totalSeconds) > Duration.zero) {
      totalSeconds += 1;
    }
    if (totalSeconds < 0) totalSeconds = 0;

    final hours = totalSeconds ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    final seconds = totalSeconds % 60;
    return '${hours.toString().padLeft(2, '0')}:'
        '${minutes.toString().padLeft(2, '0')}:'
        '${seconds.toString().padLeft(2, '0')}';
  }

  /// 解析用户输入的小时数，空值按 0 处理，仅接受 0-99 的整数。
  static int? parseHours(String input) => _parseUnit(input, maxValue: maxHours);

  /// 解析用户输入的分钟数，空值按 0 处理，仅接受 0-59 的整数。
  static int? parseMinutes(String input) =>
      _parseUnit(input, maxValue: maxMinutes);

  /// 解析小时和分钟输入，返回总时长；非法、为 0 或超过 99 小时时返回 null。
  static Duration? parseDuration({
    required String hours,
    required String minutes,
  }) {
    final hoursValue = parseHours(hours);
    final minutesValue = parseMinutes(minutes);
    if (hoursValue == null || minutesValue == null) return null;
    if (hoursValue * 60 + minutesValue > maxHours * 60) return null;
    final duration = Duration(hours: hoursValue, minutes: minutesValue);
    return duration <= Duration.zero ? null : duration;
  }

  static int? _parseUnit(String input, {required int maxValue}) {
    final text = input.trim();
    if (text.isEmpty) return 0;
    if (!RegExp(r'^\d{1,2}$').hasMatch(text)) return null;
    final value = int.tryParse(text);
    if (value == null || value < 0 || value > maxValue) return null;
    return value;
  }

  @override
  void dispose() {
    _clear();
    super.dispose();
  }
}
