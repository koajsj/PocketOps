part of 'workspace.dart';

enum ManagementArea {
  system('系统与磁盘'),
  network('网络'),
  processes('进程与服务'),
  packages('软件包'),
  docker('Docker'),
  podman('Podman');

  const ManagementArea(this.label);
  final String label;
}

enum ManagementProbe {
  system(ManagementArea.system, '系统概览', _systemSnapshot),
  disks(ManagementArea.system, '磁盘和挂载点', 'df -Pk'),
  interfaces(ManagementArea.network, '网卡及 IP 地址', 'ip -brief address show'),
  routes(ManagementArea.network, '网络路由', 'ip route show'),
  dns(ManagementArea.network, 'DNS 解析器配置', 'cat /etc/resolv.conf'),
  listeners(ManagementArea.network, '监听端口', 'ss -lntu'),
  connections(ManagementArea.network, 'TCP 连接', 'ss -tn'),
  processes(
    ManagementArea.processes,
    '进程（按 CPU 排序）',
    'ps -eo pid,user,pcpu,pmem,args --sort=-pcpu',
  ),
  processesByMemory(
    ManagementArea.processes,
    '进程（按内存排序）',
    'ps -eo pid,user,pcpu,pmem,args --sort=-pmem',
  ),
  processesByPid(
    ManagementArea.processes,
    '进程（按 PID 排序）',
    'ps -eo pid,user,pcpu,pmem,args --sort=pid',
  ),
  services(
    ManagementArea.processes,
    'systemd 服务',
    'systemctl list-units --all --type=service --no-pager --plain --no-legend',
  ),
  serviceFailures(
    ManagementArea.processes,
    'systemd 失败服务',
    'systemctl list-units --failed --type=service --no-pager --plain --no-legend',
  ),
  systemLogs(
    ManagementArea.processes,
    '最近系统日志',
    'journalctl -n 100 --no-pager --output=short-iso',
  ),
  aptPackages(
    ManagementArea.packages,
    'Debian / Ubuntu 已安装包',
    "dpkg-query -W -f='\${binary:Package}\t\${Version}\n'",
  ),
  aptUpdates(ManagementArea.packages, 'APT 缓存中可更新的包', 'apt list --upgradable'),
  rpmPackages(ManagementArea.packages, 'Fedora / RPM 已安装包', 'rpm -qa'),
  dockerVersion(ManagementArea.docker, 'Docker 版本与服务端', '$_docker version'),
  dockerInfo(ManagementArea.docker, 'Docker 服务信息', '$_docker info'),
  dockerContainers(
    ManagementArea.docker,
    'Docker 容器',
    "$_docker ps --all --no-trunc --format '{{.ID}} {{.Names}} {{.Image}} {{.Status}}'",
  ),
  dockerImages(ManagementArea.docker, 'Docker 镜像', '$_docker image ls'),
  dockerVolumes(ManagementArea.docker, 'Docker 卷', '$_docker volume ls'),
  dockerNetworks(ManagementArea.docker, 'Docker 网络', '$_docker network ls'),
  dockerResources(
    ManagementArea.docker,
    'Docker 容器资源',
    '$_docker stats --no-stream',
  ),
  dockerCompose(
    ManagementArea.docker,
    'Docker Compose 项目',
    '$_docker compose ls --all',
  ),
  podmanVersion(ManagementArea.podman, 'Podman 版本', '$_podman version'),
  podmanInfo(ManagementArea.podman, 'Podman 服务信息', '$_podman info'),
  podmanContainers(
    ManagementArea.podman,
    'Podman 容器',
    '$_podman ps --all --no-trunc',
  ),
  podmanImages(ManagementArea.podman, 'Podman 镜像', '$_podman image ls'),
  podmanVolumes(ManagementArea.podman, 'Podman 卷', '$_podman volume ls'),
  podmanNetworks(ManagementArea.podman, 'Podman 网络', '$_podman network ls'),
  podmanResources(
    ManagementArea.podman,
    'Podman 容器资源',
    '$_podman stats --no-stream',
  ),
  podmanCompose(
    ManagementArea.podman,
    'Podman 容器的 Compose 项目',
    _podmanProjects,
  );

  const ManagementProbe(this.area, this.label, this._command);
  final ManagementArea area;
  final String label;
  final String _command;

  bool acceptsResourceId(String id) => switch (this) {
    processes ||
    processesByMemory ||
    processesByPid => _processId.matchAsPrefix(id)?.end == id.length,
    dockerContainers ||
    podmanContainers => _containerId.matchAsPrefix(id)?.end == id.length,
    _ => false,
  };
}

final _processId = RegExp(r'^[1-9][0-9]{0,9}$');
final _containerId = RegExp(r'^[0-9a-f]{64}$');
const _docker =
    'env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME=/nonexistent '
    'LC_ALL=C docker --host unix:///var/run/docker.sock';
const _podman = 'podman --remote=false';

// Discover projects from the local engine. 'podman compose' starts an external
// provider that can inherit DOCKER_HOST and query a different endpoint.
const _podmanProjects =
    "$_podman ps --all --format "
    "'{{if .Label \"com.docker.compose.project\"}}"
    "{{.Label \"com.docker.compose.project\"}}"
    "{{else}}{{.Label \"io.podman.compose.project\"}}{{end}}'";

// Keep the same procfs sources as ServerBox's sbm_parser. Exclude guest ticks
// (already counted in user/nice) and combine idle with iowait for deltas.
// Read os-release as data, since shell-sourcing it would execute its contents.
const _systemSnapshot = r'''
uname -srnm || exit
grep -m 1 '^PRETTY_NAME=' /etc/os-release || grep -m 1 '^PRETTY_NAME=' /usr/lib/os-release || :
if [ -r /proc/sys/kernel/random/boot_id ]; then
  awk 'NR == 1 {print "BOOT", $1}' /proc/sys/kernel/random/boot_id
fi
awk 'NR == 1 {print "UPTIME", $1}' /proc/uptime || exit
if [ -r /proc/net/dev ]; then
  awk 'NR > 2 {sub(/.*:/, ""); rx+=$1; tx+=$9} END {printf "NET %.0f %.0f\n", rx, tx}' /proc/net/dev
fi
awk 'NR == 1 {print "LOAD", $1, $2, $3}' /proc/loadavg || exit
awk 'NR == 1 && $1 == "cpu" {print "CPU", $2, $3, $4, $5, $6, $7, $8, $9}' /proc/stat || exit
awk '/^(MemTotal|MemAvailable|SwapTotal|SwapFree):/ {gsub(/:/,"",$1); print $1, $2}' /proc/meminfo || exit
if root_df=$(df -Pk /); then
  printf '%s\n' "$root_df" | awk 'NR == 2 {gsub(/%/,"",$5); print "ROOT", $5}'
fi
''';

enum ProbeStatus {
  ready,
  empty,
  busy,
  permission,
  unavailable,
  timedOut,
  tooLarge,
  cancelled,
  expired,
  failed,
}

class ProbeResult {
  const ProbeResult(this.status, {this.output = '', this.exitCode});
  final ProbeStatus status;
  final String output;
  final int? exitCode;
}

final _probeControls = RegExp(
  r'[\x00-\x08\x0b-\x1f\x7f-\x9f\u061c\u200e\u200f\u2028-\u202e\u2066-\u2069]',
);

extension ManagementQueries on VerifiedConnection {
  Future<ProbeResult> query(ManagementProbe probe, Future<void> cancel) =>
      _queryManagement(
        probe._command,
        cancel,
        uniqueLines: probe == ManagementProbe.podmanCompose,
      );

  Future<ProbeResult> queryResource(
    ManagementProbe probe,
    String id,
    Future<void> cancel,
  ) {
    if (!probe.acceptsResourceId(id)) {
      return Future.value(const ProbeResult(ProbeStatus.unavailable));
    }
    // Only a PID or full container ID from the accepted grammar enters argv.
    // Inspect only named fields, excluding environment, mounts and secrets.
    const fields =
        "'{{.Id}}\n{{.Name}}\n{{.State.Status}}\n{{.State.StartedAt}}'";
    final command = switch (probe) {
      ManagementProbe.dockerContainers =>
        '$_docker container inspect --format $fields $id',
      ManagementProbe.podmanContainers =>
        '$_podman container inspect --format $fields $id',
      _ => 'ps -p $id -o pid,ppid,user,stat,etime,pcpu,pmem,comm',
    };
    return _queryManagement(command, cancel);
  }

  Future<ProbeResult> _queryManagement(
    String command,
    Future<void> cancel, {
    bool uniqueLines = false,
  }) async {
    if (!isActive) return const ProbeResult(ProbeStatus.expired);
    if ((_channels[_ChannelKind.command] ?? 0) != 0)
      return const ProbeResult(ProbeStatus.busy);
    // No free-form arguments or editable drafts enter management commands.
    final capture = await _captureExec(
      this,
      'export LC_ALL=C PAGER=cat; $command',
      cancel: cancel,
      separateStderr: true,
    );
    if (!isActive) return const ProbeResult(ProbeStatus.expired);
    final result = capture.result;
    final output = result.output.replaceAll(_probeControls, '');
    final stderr = capture.stderr.toLowerCase();
    final status = switch (capture.stop) {
      _CaptureStop.cancelled => ProbeStatus.cancelled,
      _CaptureStop.timeout => ProbeStatus.timedOut,
      _CaptureStop.outputLimit => ProbeStatus.tooLarge,
      _CaptureStop.none
          when result.exitCode == 126 ||
              (result.outcome != CommandOutcome.succeeded &&
                  (stderr.contains('permission denied') ||
                      stderr.contains('access denied') ||
                      stderr.contains('insufficient permissions'))) =>
        ProbeStatus.permission,
      _CaptureStop.none
          when result.exitCode == 127 ||
              stderr.contains('not been booted with systemd') ||
              stderr.contains('cannot connect to the docker daemon') =>
        ProbeStatus.unavailable,
      _CaptureStop.none when result.outcome != CommandOutcome.succeeded =>
        ProbeStatus.failed,
      _CaptureStop.none =>
        output.trim().isEmpty ? ProbeStatus.empty : ProbeStatus.ready,
    };
    final text = switch (status) {
      ProbeStatus.ready => output.trimRight(),
      ProbeStatus.tooLarge when output.contains('\n') => output.substring(
        0,
        output.lastIndexOf('\n'),
      ),
      _ => '',
    };
    final display = uniqueLines
        ? const LineSplitter()
              .convert(text)
              .map((line) => line.trim())
              .where((line) => line.isNotEmpty)
              .toSet()
              .join('\n')
        : text;
    return ProbeResult(status, output: display, exitCode: result.exitCode);
  }
}
