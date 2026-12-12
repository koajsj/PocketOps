class CommandTemplate {
  const CommandTemplate({
    required this.id,
    required this.category,
    required this.title,
    required this.command,
    required this.explanation,
    required this.privileges,
    this.unitFilter = false,
  });

  final String id;
  final String category;
  final String title;
  final String command;
  final String explanation;
  final String privileges;
  final bool unitFilter;

  String? withUnit(String unit) {
    if (!unitFilter ||
        !RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.@:-]{0,127}$').hasMatch(unit)) {
      return null;
    }
    return id == 'status' ? '$command -- $unit' : '$command -u $unit';
  }
}

const _dockerAccess = '请核对 Docker 当前上下文，可能指向其他主机。访问守护进程可能拥有写权限。';
const _podmanAccess = '请核对当前账号的 Podman 连接配置，可能指向其他主机。';

const commandTemplates = <CommandTemplate>[
  CommandTemplate(
    id: 'disk',
    category: '系统资源',
    title: '查看磁盘使用率',
    command: 'df -h',
    explanation: '显示已挂载文件系统的容量和使用率。',
    privileges: '普通用户。',
  ),
  CommandTemplate(
    id: 'block-devices',
    category: '系统资源',
    title: '查看磁盘与分区',
    command: 'lsblk -o NAME,SIZE,TYPE,MOUNTPOINT',
    explanation: '显示块设备及挂载关系，需要 util-linux。',
    privileges: '普通用户。',
  ),
  CommandTemplate(
    id: 'effective-account',
    category: '系统资源',
    title: '核对当前账号与组',
    command: 'id',
    explanation: '显示当前用户 ID 和组。',
    privileges: '普通用户。',
  ),
  CommandTemplate(
    id: 'memory',
    category: '系统资源',
    title: '查看内存',
    command: 'free -h',
    explanation: '显示内存和交换空间，关注 available 列。',
    privileges: '普通用户。',
  ),
  CommandTemplate(
    id: 'load',
    category: '系统资源',
    title: '检查 CPU 负载',
    command: 'uptime',
    explanation: '显示运行时间和 1、5、15 分钟平均负载。',
    privileges: '普通用户。',
  ),
  CommandTemplate(
    id: 'cpu',
    category: '系统资源',
    title: '采样 CPU 与内存',
    command: 'vmstat 1 5',
    explanation: '短时采样系统状态，需要 procps，约持续 4 秒。',
    privileges: '普通用户。',
  ),
  CommandTemplate(
    id: 'large-dirs',
    category: '系统资源',
    title: '检查大目录',
    command: 'du -x -h --max-depth=1 .',
    explanation: '统计工作目录下一级目录，可能产生较多磁盘读取，需要 GNU du。',
    privileges: '仅统计可读取的目录。',
  ),
  CommandTemplate(
    id: 'connections',
    category: '网络',
    title: '查看 TCP 和 UDP',
    command: 'ss -tun',
    explanation: '显示 TCP、UDP 套接字及数字地址。',
    privileges: '普通用户。',
  ),
  CommandTemplate(
    id: 'listening',
    category: '网络',
    title: '查看监听端口',
    command: 'ss -tuln',
    explanation: '显示监听套接字及数字端口。',
    privileges: '普通用户。',
  ),
  CommandTemplate(
    id: 'containers',
    category: '容器',
    title: '查看全部容器',
    command: 'docker ps -a',
    explanation: '列出运行中和已停止的 Docker 容器。',
    privileges: _dockerAccess,
  ),
  CommandTemplate(
    id: 'images',
    category: '容器',
    title: '查看 Docker 镜像',
    command: 'docker image ls',
    explanation: '显示镜像清单。',
    privileges: _dockerAccess,
  ),
  CommandTemplate(
    id: 'services',
    category: '服务与日志',
    title: '查看系统服务',
    command: 'systemctl list-units --type=service --no-pager',
    explanation: '列出已加载的 systemd 服务。',
    privileges: '通常普通用户可读。',
  ),
  CommandTemplate(
    id: 'status',
    category: '服务与日志',
    title: '查看系统运行状态',
    command: 'systemctl status --no-pager',
    explanation: '显示 systemd 状态，可指定服务单元。',
    privileges: '日志受账号权限限制。',
    unitFilter: true,
  ),
  CommandTemplate(
    id: 'failed',
    category: '服务与日志',
    title: '定位失败服务',
    command: 'systemctl --failed --type=service --no-pager',
    explanation: '列出进入失败状态的 systemd 服务。',
    privileges: '通常普通用户可读。',
  ),
  CommandTemplate(
    id: 'journal',
    category: '服务与日志',
    title: '查看最近系统日志',
    command: 'journalctl -n 50 --no-pager',
    explanation: '最多读取最近 50 条日志，可指定服务单元。',
    privileges: '只显示当前账号可读取的日志。',
    unitFilter: true,
  ),
  CommandTemplate(
    id: 'journal-errors',
    category: '服务与日志',
    title: '查看本次启动的错误',
    command: 'journalctl -b -p err -n 50 --no-pager',
    explanation: '读取本次启动的错误日志，可指定服务单元。',
    privileges: '只显示当前账号可读取的日志。',
    unitFilter: true,
  ),
  CommandTemplate(
    id: 'apt-updates',
    category: '软件包',
    title: '检查 Debian / Ubuntu 可用更新',
    command: 'apt list --upgradable',
    explanation: '使用本地 APT 索引列出可升级项。',
    privileges: '普通用户。',
  ),
  CommandTemplate(
    id: 'dnf-updates',
    category: '软件包',
    title: '检查 Fedora / RHEL 可用更新',
    command: 'dnf --cacheonly check-update',
    explanation: '使用现有 DNF 缓存查询更新，退出码 100 表示有更新。',
    privileges: '普通用户，缓存不足时可能失败。',
  ),
  CommandTemplate(
    id: 'working-dir',
    category: '文件系统',
    title: '查看当前目录',
    command: 'pwd',
    explanation: '显示当前工作目录的路径。',
    privileges: '普通用户。',
  ),
  CommandTemplate(
    id: 'directory-list',
    category: '文件系统',
    title: '查看当前目录内容',
    command: 'ls -la',
    explanation: '显示当前目录文件、隐藏项与权限，需要 GNU 或兼容的 ls。',
    privileges: '需要目录读取权限。',
  ),
  CommandTemplate(
    id: 'mounts',
    category: '文件系统',
    title: '查看文件系统类型',
    command: 'df -Th',
    explanation: '显示挂载点、文件系统类型与容量，需要 GNU df。',
    privileges: '普通用户。',
  ),
  CommandTemplate(
    id: 'processes',
    category: '进程',
    title: '查看进程概况',
    command: 'ps aux',
    explanation: '显示进程账号、CPU、内存和命令，需要兼容的 ps。输出较大时可能截断。',
    privileges: '可见范围由系统权限决定。',
  ),
  CommandTemplate(
    id: 'interfaces',
    category: '网络',
    title: '查看网络接口',
    command: 'ip -brief address',
    explanation: '显示网络接口状态及地址，需要 iproute2。',
    privileges: '通常普通用户可读。',
  ),
  CommandTemplate(
    id: 'routes',
    category: '网络',
    title: '查看路由',
    command: 'ip route show',
    explanation: '显示 IPv4 路由表，需要 iproute2。',
    privileges: '通常普通用户可读。',
  ),
  CommandTemplate(
    id: 'dns-config',
    category: '网络',
    title: '查看 DNS 配置',
    command: 'cat /etc/resolv.conf',
    explanation: '显示本机解析器配置，实际解析行为可能由系统服务管理。',
    privileges: '需要文件读取权限。',
  ),
  CommandTemplate(
    id: 'ssh-service',
    category: 'SSH',
    title: '查看 SSH 服务状态',
    command: 'systemctl status ssh.service --no-pager',
    explanation: '查看 systemd 下 ssh.service 的状态，部分发行版使用 sshd.service。',
    privileges: '日志受账号权限限制。',
  ),
  CommandTemplate(
    id: 'podman-containers',
    category: '容器',
    title: '查看 Podman 容器',
    command: 'podman ps -a',
    explanation: '列出当前账号可见的 Podman 容器，需要 Podman。',
    privileges: _podmanAccess,
  ),
  CommandTemplate(
    id: 'container-stats',
    category: '容器',
    title: '查看容器资源快照',
    command: 'docker stats --no-stream',
    explanation: '显示一次 Docker 容器资源使用情况，需要 Docker CLI 和可访问的守护进程。',
    privileges: _dockerAccess,
  ),
  CommandTemplate(
    id: 'docker-version',
    category: '容器',
    title: '查看 Docker 版本',
    command: 'docker version',
    explanation: '显示客户端和可访问的服务端版本。',
    privileges: _dockerAccess,
  ),
  CommandTemplate(
    id: 'apt-installed',
    category: '软件包',
    title: '查看 Debian 已安装软件包',
    command: 'dpkg --get-selections',
    explanation: '列出 dpkg 软件包选择状态，需要 Debian 系软件包工具，输出可能截断。',
    privileges: '通常普通用户可读。',
  ),
  CommandTemplate(
    id: 'nginx-version',
    category: 'Web 服务',
    title: '查看 Nginx 版本',
    command: 'nginx -v',
    explanation: '显示 Nginx 版本，需要 nginx 在 PATH 中。',
    privileges: '通常普通用户可执行。',
  ),
  CommandTemplate(
    id: 'caddy-version',
    category: 'Web 服务',
    title: '查看 Caddy 版本',
    command: 'caddy version',
    explanation: '显示 Caddy 版本，需要 caddy 在 PATH 中。',
    privileges: '通常普通用户可执行。',
  ),
  CommandTemplate(
    id: 'backup-space',
    category: '备份与恢复',
    title: '核对备份前剩余空间',
    command: 'df -h',
    explanation: '显示挂载文件系统剩余空间，用于评估备份位置；不会创建或验证备份。',
    privileges: '普通用户。',
  ),
  CommandTemplate(
    id: 'route-diagnosis',
    category: '网络',
    title: '检查默认路由选择',
    command: 'ip route get 1.1.1.1',
    explanation: '查询内核将如何路由到示例地址，不发送网络探测包。需要 iproute2，示例地址可在草稿中修改。',
    privileges: '通常普通用户可读。',
  ),
  CommandTemplate(
    id: 'certificate-dates',
    category: 'Web 服务',
    title: '查看证书有效期',
    command:
        'openssl x509 -in /etc/ssl/certs/ssl-cert-snakeoil.pem -noout -dates',
    explanation:
        '显示指定 PEM 证书的起止时间，需要 OpenSSL。示例路径仅适用于安装了该证书的 Debian 系系统，请在草稿中改为实际证书路径。',
    privileges: '需要证书文件读取权限。',
  ),
  CommandTemplate(
    id: 'compose-projects',
    category: '容器',
    title: '查看 Compose 项目',
    command: 'docker compose ls',
    explanation: '列出可见的 Docker Compose 项目，需要 Docker Compose 插件。',
    privileges: _dockerAccess,
  ),
  CommandTemplate(
    id: 'podman-version',
    category: '容器',
    title: '查看 Podman 版本',
    command: 'podman version',
    explanation: '显示 Podman 客户端及可用服务端版本，输出取决于安装方式。',
    privileges: _podmanAccess,
  ),
  CommandTemplate(
    id: 'rpm-installed',
    category: '软件包',
    title: '查看 RPM 已安装软件包',
    command: 'rpm -qa',
    explanation: '列出 RPM 数据库中的软件包，需要 RPM 系发行版，输出较大时可能截断。',
    privileges: '通常普通用户可读。',
  ),
];

final templatesById = <String, CommandTemplate>{
  for (final template in commandTemplates) template.id: template,
};

// Literal examples only. No shell, path expansion, or server capability claims.
List<String> catalogCompletions(
  List<String> preceding,
  String prefix,
  String token,
) {
  final literal = RegExp(r'^[a-zA-Z0-9_.+=/-]*$');
  if (!literal.hasMatch(token)) return const [];
  final matches = <String>{};
  for (final example in [
    ...commandTemplates.map((template) => template.command),
    'git status --short',
    'git log --oneline',
    'git diff --stat',
  ]) {
    final words = example.split(' ');
    if (preceding.length >= words.length) continue;
    var index = 0;
    while (index < preceding.length && words[index] == preceding[index]) {
      index++;
    }
    if (index != preceding.length) continue;
    final next = words[index];
    if (next != token && next.startsWith(prefix) && literal.hasMatch(next)) {
      matches.add(next);
    }
  }
  final sorted = matches.toList()..sort();
  return sorted.take(32).toList();
}
