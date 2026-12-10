class SystemSample {
  SystemSample._(this.system, this.distribution, this._fields);
  final String system;
  final String? distribution;
  final Map<String, List<String>> _fields;

  factory SystemSample.parse(String output) {
    final fields = <String, List<String>>{};
    final lines = output.split('\n');
    String? distribution;
    for (final line in lines.skip(1)) {
      if (line.startsWith('PRETTY_NAME=')) {
        distribution = line
            .substring('PRETTY_NAME='.length)
            .replaceAll(RegExp(r'^"|"$'), '');
        continue;
      }
      final tokens = line.trim().split(RegExp(r'\s+'));
      fields.putIfAbsent(tokens.first, () => tokens.skip(1).toList());
    }
    return SystemSample._(lines.first, distribution, fields);
  }

  int? _counter(String key, [int index = 0]) {
    final row = _fields[key];
    if (row == null || row.length <= index) return null;
    final value = int.tryParse(row[index]);
    return value == null || value < 0 ? null : value;
  }

  static final _bootIdPattern = RegExp(
    r'^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$',
  );

  String? get _bootId {
    final values = _fields['BOOT'];
    if (values == null || values.length != 1) return null;
    final id = values.single;
    return _bootIdPattern.hasMatch(id) ? id : null;
  }

  bool sameBootAs(SystemSample previous) {
    final id = _bootId;
    return id != null && id == previous._bootId;
  }

  int? get memoryKiB => _counter('MemTotal');
  int? get availableKiB => _counter('MemAvailable');
  int? get swapKiB => _counter('SwapTotal');
  int? get freeSwapKiB => _counter('SwapFree');
  Duration? get uptime {
    final values = _fields['UPTIME'];
    if (values == null || values.isEmpty) return null;
    final seconds = double.tryParse(values.first);
    return seconds == null || !seconds.isFinite || seconds < 0 || seconds > 1e12
        ? null
        : Duration(milliseconds: (seconds * 1000).round());
  }

  String? get load => _fields['LOAD']?.join(' / ');
  int? get receivedBytes => _counter('NET');
  int? get sentBytes => _counter('NET', 1);
  double? get diskUsage {
    final percent = _counter('ROOT');
    return percent == null ? null : percent / 100;
  }

  double? get memoryUsage {
    final total = memoryKiB;
    final available = availableKiB;
    return total == null || available == null
        ? null
        : _ratio(total - available, total);
  }

  List<int>? get _ticks {
    final row = _fields['CPU'];
    if (row == null || row.length != 8) return null;
    final parsed = row.map(int.tryParse).toList();
    if (parsed.any((value) => value == null || value < 0 || value > (1 << 55)))
      return null;
    return parsed.cast<int>();
  }

  double? cpuSince(SystemSample previous) {
    if (!sameBootAs(previous)) return null;
    final current = _ticks;
    final prior = previous._ticks;
    if (current == null || prior == null) return null;
    final deltas = [
      for (var index = 0; index < current.length; index++)
        current[index] - prior[index],
    ];
    if (deltas.any((value) => value < 0)) return null;
    final total = deltas.reduce((first, next) => first + next);
    return _ratio(total - deltas[3] - deltas[4], total);
  }
}

double? _ratio(int? used, int max) =>
    used == null || max <= 0 || used < 0 || used > max ? null : used / max;
