import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../providers/sleep_timer_provider.dart';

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
  String? _errorText;
  late final bool _showCountdown;

  @override
  void initState() {
    super.initState();
    _showCountdown = context.read<SleepTimerProvider>().isActive;
  }

  @override
  void dispose() {
    _hoursController.dispose();
    super.dispose();
  }

  void _fillHours(String hours) {
    _hoursController.text = hours;
    _hoursController.selection = TextSelection.collapsed(offset: hours.length);
    setState(() {
      _errorText = null;
    });
  }

  void _submit() {
    final hours = SleepTimerProvider.parseHours(_hoursController.text);
    if (hours == null) {
      setState(() {
        _errorText = '请输入 1-99 的整数小时';
      });
      return;
    }

    final timer = context.read<SleepTimerProvider>();
    if (!timer.start(Duration(hours: hours))) {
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
        TextField(
          controller: _hoursController,
          autofocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(2),
          ],
          decoration: InputDecoration(
            labelText: '小时',
            hintText: '1-99',
            suffixText: '小时',
            errorText: _errorText,
            border: const OutlineInputBorder(),
          ),
          onChanged: (_) {
            if (_errorText != null) {
              setState(() {
                _errorText = null;
              });
            }
          },
          onSubmitted: (_) => _submit(),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          children: [
            ActionChip(
              label: const Text('1 小时'),
              onPressed: () => _fillHours('1'),
            ),
            ActionChip(
              label: const Text('2 小时'),
              onPressed: () => _fillHours('2'),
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
