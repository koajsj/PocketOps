part of 'workspace.dart';

enum ManagementProbe {
  system('系统概览', _systemSnapshot),
  disks('磁盘和挂载点', 'df -Pk'),
  interfaces('网卡及 IP 地址', 'ip -brief address show'),
  routes('网络路由', 'ip route show'),
  dns('DNS 解析器配置', 'cat /etc/resolv.conf'),
  listeners('监听端口', 'ss -lntu'),
  connections('TCP 连接', 'ss -tn'),
  processes('进程（按 CPU 排序）', 'ps -eo pid,user,pcpu,pmem,args --sort=-pcpu'),
  processesByMemory('进程（按内存排序）', 'ps -eo pid,user,pcpu,pmem,args --sort=-pmem'),
  processesByPid('进程（按 PID 排序）', 'ps -eo pid,user,pcpu,pmem,args --sort=pid'),
  services(
    'systemd 服务',
    'systemctl list-units --all --type=service --no-pager --plain --no-legend',
  ),
  serviceFailures(
    'systemd 失败服务',
    'systemctl list-units --failed --type=service --no-pager --plain --no-legend',
  ),
  systemLogs('最近系统日志', 'journalctl -n 100 --no-pager --output=short-iso'),
  aptPackages(
    'Debian / Ubuntu 已安装包',
    "dpkg-query -W -f='\${binary:Package}\t\${Version}\n'",
  ),
  aptUpdates('APT 缓存中可更新的包', 'apt list --upgradable'),
  rpmPackages('Fedora / RPM 已安装包', 'rpm -qa'),
  dockerVersion('Docker 版本与服务端', '$_docker version'),
  dockerInfo('Docker 服务信息', '$_docker info'),
  dockerContainers(
    'Docker 容器',
    "$_docker ps --all --no-trunc --format '{{.ID}} {{.Names}} {{.Image}} {{.Status}}'",
  ),
  dockerImages('Docker 镜像', '$_docker image ls'),
  dockerVolumes('Docker 卷', '$_docker volume ls'),
  dockerNetworks('Docker 网络', '$_docker network ls'),
  dockerResources('Docker 容器资源', '$_docker stats --no-stream'),
  dockerCompose('Docker Compose 项目', '$_docker compose ls --all'),
  podmanVersion('Podman 版本', '$_podman version'),
  podmanInfo('Podman 服务信息', '$_podman info'),
  podmanContainers('Podman 容器', '$_podman ps --all --no-trunc'),
  podmanImages('Podman 镜像', '$_podman image ls'),
  podmanVolumes('Podman 卷', '$_podman volume ls'),
  podmanNetworks('Podman 网络', '$_podman network ls'),
  podmanResources('Podman 容器资源', '$_podman stats --no-stream'),
  podmanCompose('Podman Compose 项目', '$_podman compose ls --all');

  const ManagementProbe(this.label, this._command);
  final String label;
  final String _command;
}

const _docker =
    'env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME=/nonexistent '
    'LC_ALL=C docker --host unix:///var/run/docker.sock';
const _podman = 'podman --remote=false';

// Keep the same procfs sources as ServerBox's sbm_parser. Exclude guest ticks
// (already counted in user/nice) and combine idle with iowait for deltas.
// Read os-release as data, since shell-sourcing it would execute its contents.
const _systemSnapshot = r'''
uname -srnm || exit
grep -m 1 '^PRETTY_NAME=' /etc/os-release || grep -m 1 '^PRETTY_NAME=' /usr/lib/os-release || :
awk 'NR == 1 {print "UPTIME", $1}' /proc/uptime || exit
awk 'NR == 1 {print "LOAD", $1, $2, $3}' /proc/loadavg || exit
awk 'NR == 1 && $1 == "cpu" {print "CPU", $2, $3, $4, $5, $6, $7, $8, $9}' /proc/stat || exit
awk '/^(MemTotal|MemAvailable|SwapTotal|SwapFree):/ {gsub(/:/,"",$1); print $1, $2}' /proc/meminfo || exit
if root_df=$(df -Pk /); then
  printf '%s\n' "$root_df" | awk 'NR == 2 {gsub(/%/,"",$5); print "ROOT", $5}'
fi
if [ -r /proc/net/dev ]; then
  awk 'NR > 2 {sub(/.*:/, ""); rx+=$1; tx+=$9} END {printf "NET %.0f %.0f\n", rx, tx}' /proc/net/dev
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
  Future<ProbeResult> query(ManagementProbe probe, Future<void> cancel) async {
    if (!isActive) return const ProbeResult(ProbeStatus.expired);
    if ((_channels[_ChannelKind.command] ?? 0) != 0)
      return const ProbeResult(ProbeStatus.busy);
    // The command comes solely from the fixed enum and contains no endpoint,
    // resource name, remote text or editable draft.
    final capture = await _captureExec(
      this,
      'export LC_ALL=C PAGER=cat; ${probe._command}',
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
                  stderr.contains('permission denied')) =>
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
    return ProbeResult(status, output: text, exitCode: result.exitCode);
  }
}
