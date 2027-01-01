import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class DirectoryRoot {
  const DirectoryRoot({required this.path, required this.label});

  final String path;
  final String label;
}

class DirectoryEntry {
  const DirectoryEntry({required this.name, required this.path});

  final String name;
  final String path;
}

class DirectoryPickerPage extends StatefulWidget {
  const DirectoryPickerPage({super.key, required this.roots});

  final List<DirectoryRoot> roots;

  @override
  State<DirectoryPickerPage> createState() => _DirectoryPickerPageState();
}

class _DirectoryPickerPageState extends State<DirectoryPickerPage> {
  static const MethodChannel _channel = MethodChannel(
    'com.example.asmr_club_client/path_resolver',
  );

  late DirectoryRoot _root;
  String _currentPath = '';
  List<DirectoryEntry> _directories = const [];
  bool _loading = false;
  String? _error;
  int _requestId = 0;

  @override
  void initState() {
    super.initState();
    if (widget.roots.isNotEmpty) {
      _root = widget.roots.first;
      _currentPath = _root.path;
      _loadDirectories();
    } else {
      _root = const DirectoryRoot(path: '', label: '存储目录');
      _error = '没有可访问的存储目录';
    }
  }

  Future<void> _loadDirectories() async {
    final requestId = ++_requestId;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final List<dynamic>? result = await _channel.invokeListMethod<dynamic>(
        'listDirectoriesNative',
        <String, Object>{'path': _currentPath},
      );
      final entries = <DirectoryEntry>[];
      for (final item in result ?? const <dynamic>[]) {
        if (item is Map) {
          final name = item['name'];
          final path = item['path'];
          if (name is String &&
              path is String &&
              name.isNotEmpty &&
              path.isNotEmpty) {
            entries.add(DirectoryEntry(name: name, path: path));
          }
        }
      }
      if (!mounted || requestId != _requestId) return;
      setState(() {
        _directories = entries;
        _loading = false;
      });
    } on PlatformException catch (error) {
      if (!mounted || requestId != _requestId) return;
      setState(() {
        _loading = false;
        _error = error.code == 'ACCESS_DENIED'
            ? '无法读取该目录，请确认已开启“所有文件访问权限”'
            : '读取目录失败：${error.message ?? error.code}';
      });
    } catch (error) {
      if (!mounted || requestId != _requestId) return;
      setState(() {
        _loading = false;
        _error = '读取目录失败：$error';
      });
    }
  }

  bool get _canGoUp =>
      _currentPath.isNotEmpty &&
      _currentPath != _root.path &&
      _currentPath.startsWith('${_root.path}/');

  void _goUp() {
    if (!_canGoUp) return;
    final parent = _currentPath.substring(0, _currentPath.lastIndexOf('/'));
    if (parent.length < _root.path.length) return;
    setState(() {
      _currentPath = parent;
    });
    _loadDirectories();
  }

  void _openDirectory(DirectoryEntry entry) {
    setState(() {
      _currentPath = entry.path;
    });
    _loadDirectories();
  }

  void _switchRoot(DirectoryRoot root) {
    if (root.path == _root.path) return;
    setState(() {
      _root = root;
      _currentPath = root.path;
    });
    _loadDirectories();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('选择扫描目录'),
        actions: [
          if (widget.roots.length > 1)
            PopupMenuButton<DirectoryRoot>(
              tooltip: '切换存储位置',
              icon: const Icon(Icons.sd_storage_outlined),
              onSelected: _switchRoot,
              itemBuilder: (context) => widget.roots
                  .map(
                    (root) => PopupMenuItem<DirectoryRoot>(
                      value: root,
                      child: Text(root.label),
                    ),
                  )
                  .toList(),
            ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: '上一级',
                      onPressed: _canGoUp ? _goUp : null,
                      icon: const Icon(Icons.arrow_upward),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _root.label,
                            style: Theme.of(context).textTheme.labelMedium,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _currentPath,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '进入 Android/data/tv.danmaku.bili/download 等目录后，点击下方按钮选择当前目录。',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ),
          Expanded(child: _buildContent()),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: SizedBox(
                width: double.infinity,
                height: 50,
                child: FilledButton.icon(
                  onPressed: _loading || _error != null || _currentPath.isEmpty
                      ? null
                      : () => Navigator.of(context).pop(_currentPath),
                  icon: const Icon(Icons.check),
                  label: const Text('选择当前目录'),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildContent() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, size: 48),
              const SizedBox(height: 12),
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _loadDirectories,
                icon: const Icon(Icons.refresh),
                label: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }
    if (_directories.isEmpty) {
      return const Center(child: Text('当前目录下没有子文件夹'));
    }
    return ListView.separated(
      itemCount: _directories.length,
      separatorBuilder: (context, index) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final entry = _directories[index];
        return ListTile(
          leading: const Icon(Icons.folder_outlined),
          title: Text(entry.name),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _openDirectory(entry),
        );
      },
    );
  }
}
