import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../providers/sleep_timer_provider.dart';
import '../services/diagnostics/diagnostic_logger.dart';

/// 显示定时关闭弹窗，返回是否开启了新的定时关闭。
Future<bool?> showSleepTimerDialog(BuildContext context) {
  return showDialog<bool>(
    context: context,
    builder: (_) => const SleepTimerDialog(),
  );
}

/// 定时关闭弹窗：未开启时设置时长，已开启时显示倒计时和取消入口。
class SleepTimerDialog extends StatefulWidget {
  const SleepTimerDialog({super.key});

  @override
  State<SleepTimerDialog> createState() => _SleepTimerDialogState();
}

class _SleepTimerDialogState extends State<SleepTimerDialog> {
  final TextEditingController _hoursController =
      TextEditingController(text: '1');
  final TextEditingController _minutesController =
      TextEditingController(text: '0');
  String? _errorText;
  late final bool _showCountdown;

  @override
  void initState() {
    super.initState();
    _showCountdown = context.read<SleepTimerProvider>().isActive;
    DiagnosticLogger.instance.info(
      'sleep_timer.dialog.init',
      data: <String, Object?>{'countdownMode': _showCountdown},
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      DiagnosticLogger.instance.info('sleep_timer.dialog.first_frame');
    });
  }

  @override
  void dispose() {
    _hoursController.dispose();
    _minutesController.dispose();
    super.dispose();
  }

  void _fillDuration(int hours, int minutes) {
    final hoursText = hours.toString();
    final minutesText = minutes.toString();
    _hoursController.text = hoursText;
    _hoursController.selection =
        TextSelection.collapsed(offset: hoursText.length);
    _minutesController.text = minutesText;
    _minutesController.selection =
        TextSelection.collapsed(offset: minutesText.length);
    setState(() {
      _errorText = null;
    });
  }

  void _clearError() {
    if (_errorText != null) {
      setState(() {
        _errorText = null;
      });
    }
  }

  void _submit() {
    final duration = SleepTimerProvider.parseDuration(
      hours: _hoursController.text,
      minutes: _minutesController.text,
    );
    if (duration == null) {
      DiagnosticLogger.instance.info('sleep_timer.dialog.invalid_input');
      setState(() {
        _errorText = '请输入有效时长（最长 99 小时，分钟 0-59）';
      });
      return;
    }

    final timer = context.read<SleepTimerProvider>();
    if (!timer.start(duration)) {
      DiagnosticLogger.instance.info('sleep_timer.dialog.start_rejected');
      setState(() {
        _errorText = '已有定时关闭任务';
      });
      return;
    }

    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final timer = context.watch<SleepTimerProvider>();

    return AlertDialog(
      title: const Text('定时关闭'),
      content: _showCountdown
          ? _buildCountdownContent(context, timer)
          : _buildSetupContent(context),
      actions: _showCountdown
          ? _buildCountdownActions(context, timer)
          : _buildSetupActions(context),
    );
  }

  Widget _buildSetupContent(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('倒计时结束后自动暂停播放'),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _hoursController,
                keyboardType: TextInputType.number,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(2),
                ],
                decoration: const InputDecoration(
                  labelText: '小时',
                  hintText: '0-99',
                  border: OutlineInputBorder(),
                ),
                onChanged: (_) => _clearError(),
                onSubmitted: (_) => _submit(),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                controller: _minutesController,
                keyboardType: TextInputType.number,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(2),
                ],
                decoration: const InputDecoration(
                  labelText: '分钟',
                  hintText: '0-59',
                  border: OutlineInputBorder(),
                ),
                onChanged: (_) => _clearError(),
                onSubmitted: (_) => _submit(),
              ),
            ),
          ],
        ),
        if (_errorText != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _errorText!,
              style: TextStyle(
                color: Theme.of(context).colorScheme.error,
                fontSize: 12,
              ),
            ),
          ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ActionChip(
              label: const Text('30 分钟'),
              onPressed: () => _fillDuration(0, 30),
            ),
            ActionChip(
              label: const Text('1 小时'),
              onPressed: () => _fillDuration(1, 0),
            ),
            ActionChip(
              label: const Text('2 小时'),
              onPressed: () => _fillDuration(2, 0),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildCountdownContent(
    BuildContext context,
    SleepTimerProvider timer,
  ) {
    final endsAt = timer.endsAt;
    if (!timer.isActive || endsAt == null) {
      return const Text('定时关闭已结束');
    }

    final endTime = '${endsAt.hour.toString().padLeft(2, '0')}:'
        '${endsAt.minute.toString().padLeft(2, '0')}:'
        '${endsAt.second.toString().padLeft(2, '0')}';
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          SleepTimerProvider.formatRemaining(timer.remaining),
          style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
        ),
        const SizedBox(height: 4),
        Text(
          '剩余时间',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        Text('将在 $endTime 停止播放'),
      ],
    );
  }

  List<Widget> _buildSetupActions(BuildContext context) {
    return [
      TextButton(
        onPressed: () => Navigator.of(context).pop(false),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: _submit,
        child: const Text('开始倒计时'),
      ),
    ];
  }

  List<Widget> _buildCountdownActions(
    BuildContext context,
    SleepTimerProvider timer,
  ) {
    return [
      TextButton(
        onPressed: () => Navigator.of(context).pop(false),
        child: const Text('关闭'),
      ),
      if (timer.isActive)
        FilledButton(
          onPressed: () {
            timer.cancel();
            Navigator.of(context).pop(false);
          },
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.error,
            foregroundColor: Theme.of(context).colorScheme.onError,
          ),
          child: const Text('取消倒计时'),
        ),
    ];
  }
}
